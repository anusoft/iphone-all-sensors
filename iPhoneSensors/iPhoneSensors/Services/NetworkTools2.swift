// Advanced network tools: netcat (TCP/TLS), UDP cat, local listeners, WebSocket test, SIP OPTIONS,
// secure DNS (DoT / DoH wire / HTTP-DNS JSON), full dig (+trace, +dnssec, -x), router & hop probes.
//
// All traffic is user-initiated (a Run/Send tap) and goes only to the host the user typed, plus the
// public resolvers the user picks in Secure DNS. Nothing runs in the background.
// iOS limits (documented in the UI): no raw sockets, no ARP/MAC of other devices, no SYN scan,
// no multicast SSDP (needs a restricted entitlement) — so UPnP is probed with unicast M-SEARCH to the router.

import Foundation
import Network
import Security

// MARK: - Byte helpers (pure)

enum NetHex {
    /// "\r\n", "\n", "\t", "\\", "\xNN" escapes → bytes. Everything else is UTF-8.
    static func unescape(_ s: String) -> Data {
        var out = Data()
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count {
                let n = chars[i + 1]
                switch n {
                case "r": out.append(13); i += 2; continue
                case "n": out.append(10); i += 2; continue
                case "t": out.append(9); i += 2; continue
                case "0": out.append(0); i += 2; continue
                case "\\": out.append(92); i += 2; continue
                case "x":
                    if i + 3 < chars.count, let b = UInt8(String(chars[i + 2...i + 3]), radix: 16) {
                        out.append(b); i += 4; continue
                    }
                default: break
                }
            }
            out.append(contentsOf: String(c).utf8)
            i += 1
        }
        return out
    }

    /// "de ad be ef", "DEADBEEF", "0xde,0xad" → bytes; nil if not valid hex.
    static func parseHex(_ s: String) -> Data? {
        let cleaned = s.lowercased().replacingOccurrences(of: "0x", with: "")
            .filter { $0.isHexDigit }
        guard !cleaned.isEmpty, cleaned.count % 2 == 0 else { return nil }
        var d = Data()
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let b = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            d.append(b)
            idx = next
        }
        return d
    }

    /// Classic `hexdump -C` lines.
    static func dump(_ d: Data, maxBytes: Int = 512) -> [String] {
        let bytes = Array(d.prefix(maxBytes))
        var lines: [String] = []
        for off in stride(from: 0, to: bytes.count, by: 16) {
            let chunk = bytes[off..<min(off + 16, bytes.count)]
            let hex = chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
            let ascii = String(chunk.map { $0 >= 32 && $0 < 127 ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "%08x  ", off) + hex.padding(toLength: 47, withPad: " ", startingAt: 0) + "  |" + ascii + "|")
        }
        if d.count > maxBytes { lines.append("… \(d.count - maxBytes) more bytes") }
        return lines
    }

    /// Printable text if the data is mostly text, else nil.
    static func text(_ d: Data) -> String? {
        guard let s = String(data: d, encoding: .utf8) else { return nil }
        let printable = s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\r" || $0 == "\t" }.count
        return Double(printable) / Double(max(s.unicodeScalars.count, 1)) > 0.85 ? s : nil
    }
}

// MARK: - IP classification (pure)

enum NetIPClass: String {
    case loopback = "loopback", linkLocal = "link-local", privateLAN = "private LAN", cgnat = "carrier-grade NAT",
         publicIP = "public", ipv6ULA = "IPv6 unique-local", ipv6Public = "IPv6 public", unknown = "unknown"

    static func classify(_ ip: String) -> NetIPClass {
        if ip.contains(":") {
            let l = ip.lowercased()
            if l == "::1" { return .loopback }
            if l.hasPrefix("fe80") { return .linkLocal }
            if l.hasPrefix("fc") || l.hasPrefix("fd") { return .ipv6ULA }
            return .ipv6Public
        }
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return .unknown }
        if p[0] == 127 { return .loopback }
        if p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168) { return .privateLAN }
        if p[0] == 169 && p[1] == 254 { return .linkLocal }
        if p[0] == 100 && (64...127).contains(p[1]) { return .cgnat }
        return .publicIP
    }
}

// MARK: - NWConnection wrapper

enum NetChunk { case data(Data), eof, timeout }

/// One connection with a continuous receive loop, so a timed-out `next()` never loses data.
final class NetConn: @unchecked Sendable {
    enum Mode { case tcp, tls(verify: Bool, alpn: [String]), udp }

    private let conn: NWConnection
    private let lock = NSLock()
    private var buffer: [Data] = []
    private var closed = false
    private var lastError: NWError?
    private var waiter: ((NetChunk) -> Bool)?
    private var waiterToken = 0
    let host: String, port: UInt16, mode: Mode

    init?(host: String, port: UInt16, mode: Mode) {
        guard let p = NWEndpoint.Port(rawValue: port) else { return nil }
        self.host = host; self.port = port; self.mode = mode
        let params: NWParameters
        switch mode {
        case .udp:
            params = .udp
        case .tcp:
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 8
            params = NWParameters(tls: nil, tcp: tcp)
        case .tls(let verify, let alpn):
            let tls = NWProtocolTLS.Options()
            if !verify {
                sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, done in done(true) }, NetQueues.nw)
            }
            for a in alpn { sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, a) }
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 8
            params = NWParameters(tls: tls, tcp: tcp)
        }
        conn = NWConnection(host: NWEndpoint.Host(host), port: p, using: params)
    }

    /// Connect; returns milliseconds until ready (includes TLS handshake).
    func open(timeout: Double) async throws -> Double {
        let t0 = netNow()
        let once = NetOnce()
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Double, Error>) in
            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if once.claim() { self?.armReceive(); cont.resume(returning: (netNow() - t0) * 1000) }
                case .failed(let e):
                    if once.claim() { cont.resume(throwing: NetConn.describe(e)) }
                case .waiting(let e):
                    // Network.framework keeps retrying; surface the reason to the user right away.
                    if once.claim() { self?.conn.cancel(); cont.resume(throwing: NetConn.describe(e)) }
                default: break
                }
            }
            conn.start(queue: NetQueues.nw)
            NetQueues.nw.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if once.claim() { self?.conn.cancel(); cont.resume(throwing: NetError.timeout) }
            }
        }
    }

    static func describe(_ e: NWError) -> NetError {
        if case .posix(let code) = e {
            switch code {
            case .ECONNREFUSED: return .socket("Connection refused — the host is up but nothing listens on that port.")
            case .ETIMEDOUT: return .timeout
            case .EHOSTUNREACH, .ENETUNREACH:
                return .socket("No route to host. If it's on your local network, check Settings › Privacy & Security › Local Network.")
            default: break
            }
        }
        if case .dns = e { return .socket("Could not resolve host.") }
        if case .tls(let status) = e { return .socket("TLS error (OSStatus \(status)) — certificate or protocol problem.") }
        return .socket(e.debugDescription)
    }

    private func armReceive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var deliver: (NetChunk, Data?)?
            self.lock.lock()
            if let d = data, !d.isEmpty {
                if let w = self.waiter {
                    self.waiter = nil
                    self.lock.unlock()
                    if !w(.data(d)) { self.lock.lock(); self.buffer.append(d); self.lock.unlock() }
                    deliver = nil
                    self.lock.lock()
                } else {
                    self.buffer.append(d)
                }
            }
            if complete || error != nil {
                self.closed = true
                self.lastError = error
                if let w = self.waiter, self.buffer.isEmpty { self.waiter = nil; self.lock.unlock(); _ = w(.eof); self.lock.lock() }
            }
            let keep = !self.closed
            self.lock.unlock()
            _ = deliver
            if keep { self.armReceive() }
        }
    }

    func send(_ d: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: d, completion: .contentProcessed { e in
                if let e { cont.resume(throwing: NetConn.describe(e)) } else { cont.resume() }
            })
        }
    }

    /// Next chunk of received data, or `.eof` / `.timeout`.
    func next(timeout: Double) async -> NetChunk {
        await withCheckedContinuation { (cont: CheckedContinuation<NetChunk, Never>) in
            lock.lock()
            if !buffer.isEmpty { let d = buffer.removeFirst(); lock.unlock(); cont.resume(returning: .data(d)); return }
            if closed { lock.unlock(); cont.resume(returning: .eof); return }
            let once = NetOnce()
            waiterToken += 1
            let token = waiterToken
            waiter = { chunk in
                guard once.claim() else { return false }
                cont.resume(returning: chunk)
                return true
            }
            lock.unlock()
            NetQueues.nw.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                if self.waiterToken == token { self.waiter = nil }
                self.lock.unlock()
                if once.claim() { cont.resume(returning: .timeout) }
            }
        }
    }

    /// TLS details after `open` (nil for TCP/UDP).
    func tlsSummary() -> String? {
        guard case .tls = mode,
              let md = conn.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        let sm = md.securityProtocolMetadata
        let ver: String
        switch sec_protocol_metadata_get_negotiated_tls_protocol_version(sm).rawValue {
        case 0x0304: ver = "TLS 1.3"
        case 0x0303: ver = "TLS 1.2"
        case 0x0302: ver = "TLS 1.1"
        case 0x0301: ver = "TLS 1.0"
        default: ver = "TLS"
        }
        var alpn = ""
        if let p = sec_protocol_metadata_get_negotiated_protocol(sm) { alpn = " · ALPN \(String(cString: p))" }
        return ver + alpn
    }

    func close() { conn.cancel() }
}

// MARK: - Netcat (TCP / TLS client)

enum NetCat {
    static func payload(text: String, hex: Bool, appendCRLF: Bool) -> Data {
        var d = hex ? (NetHex.parseHex(text) ?? Data()) : NetHex.unescape(text)
        if appendCRLF, !hex { d.append(contentsOf: [13, 10]) }
        return d
    }

    static func run(host: String, port: UInt16, tls: Bool, verifyTLS: Bool, payload: Data, wait: Double,
                    cancel: NetCancelFlag, log: @escaping (String) -> Void) async {
        guard let c = NetConn(host: host, port: port, mode: tls ? .tls(verify: verifyTLS, alpn: []) : .tcp) else {
            log("Invalid port."); return
        }
        defer { c.close() }
        log("nc \(tls ? "--ssl " : "")\(host) \(port)")
        do {
            let ms = try await c.open(timeout: 8)
            log("✓ connected in \(fmtMs(ms)) ms" + (c.tlsSummary().map { " · \($0)" } ?? ""))
        } catch {
            log("✗ \(error.localizedDescription)"); return
        }
        if !payload.isEmpty {
            do { try await c.send(payload); log("→ sent \(payload.count) bytes") } catch { log("✗ send: \(error.localizedDescription)"); return }
        }
        await readLoop(c, wait: wait, cancel: cancel, log: log)
    }

    static func readLoop(_ c: NetConn, wait: Double, cancel: NetCancelFlag, log: @escaping (String) -> Void) async {
        let deadline = netNow() + wait
        var total = 0
        while !cancel.isCancelled {
            let rem = deadline - netNow()
            if rem <= 0 { log("— waited \(String(format: "%.0f", wait)) s, \(total) bytes received —"); return }
            switch await c.next(timeout: min(rem, 0.5)) {
            case .data(let d):
                total += d.count
                log("← \(d.count) bytes")
                if let t = NetHex.text(d) {
                    t.split(separator: "\n", omittingEmptySubsequences: false).forEach { log("  " + $0.replacingOccurrences(of: "\r", with: "")) }
                } else {
                    NetHex.dump(d).forEach { log("  " + $0) }
                }
            case .eof:
                log("— connection closed by peer after \(total) bytes —"); return
            case .timeout:
                continue
            }
        }
        log("Cancelled.")
    }
}

// MARK: - UDP cat

enum UDPCat {
    static func run(host: String, port: UInt16, payload: Data, wait: Double, cancel: NetCancelFlag,
                    log: @escaping (String) -> Void) async {
        guard let c = NetConn(host: host, port: port, mode: .udp) else { log("Invalid port."); return }
        defer { c.close() }
        log("nc -u \(host) \(port)")
        do { _ = try await c.open(timeout: 5) } catch { log("✗ \(error.localizedDescription)"); return }
        do {
            let t0 = netNow()
            try await c.send(payload)
            log("→ sent \(payload.count) byte datagram")
            let deadline = t0 + wait
            var replies = 0
            while !cancel.isCancelled, netNow() < deadline {
                switch await c.next(timeout: min(deadline - netNow(), 0.5)) {
                case .data(let d):
                    replies += 1
                    log("← reply #\(replies): \(d.count) bytes after \(fmtMs((netNow() - t0) * 1000)) ms")
                    if let t = NetHex.text(d) { t.split(separator: "\n").forEach { log("  " + $0) } }
                    else { NetHex.dump(d).forEach { log("  " + $0) } }
                case .eof: log("— closed —"); return
                case .timeout: continue
                }
            }
            if replies == 0 { log("— no reply in \(String(format: "%.0f", wait)) s (UDP gives no error when nobody listens; ICMP port-unreachable may be reported as refused) —") }
            else { log("— \(replies) repl\(replies == 1 ? "y" : "ies") —") }
        } catch {
            log("✗ \(error.localizedDescription)")
        }
    }
}

// MARK: - Local listener (nc -l / nc -ul)

enum NetListen {
    static func run(port: UInt16, udp: Bool, seconds: Double, echo: Bool, cancel: NetCancelFlag,
                    log: @escaping (String) -> Void) async {
        guard let p = NWEndpoint.Port(rawValue: port) else { log("Invalid port."); return }
        let listener: NWListener
        do { listener = try NWListener(using: udp ? .udp : .tcp, on: p) } catch {
            log("✗ cannot listen on \(port): \(error.localizedDescription)"); return
        }
        let box = ConnBox()
        listener.stateUpdateHandler = { st in
            switch st {
            case .ready: log("✓ listening on \(udp ? "UDP" : "TCP") port \(port) for \(Int(seconds)) s — send to this device's IP (see Interfaces).")
            case .failed(let e): log("✗ listener failed: \(e.debugDescription)")
            default: break
            }
        }
        listener.newConnectionHandler = { c in
            box.add(c)
            log("⇢ connection from \(c.endpoint.debugDescription)")
            c.stateUpdateHandler = { st in
                if case .failed = st { log("  \(c.endpoint.debugDescription) failed") }
                if case .cancelled = st { log("  \(c.endpoint.debugDescription) closed") }
            }
            c.start(queue: NetQueues.nw)
            Self.receive(c, echo: echo, log: log)
        }
        listener.start(queue: NetQueues.nw)
        let end = netNow() + seconds
        while !cancel.isCancelled, netNow() < end { try? await Task.sleep(nanoseconds: 200_000_000) }
        listener.cancel()
        box.cancelAll()
        log("— listener stopped —")
    }

    private final class ConnBox: @unchecked Sendable {
        private let lock = NSLock(); private var conns: [NWConnection] = []
        func add(_ c: NWConnection) { lock.lock(); conns.append(c); lock.unlock() }
        func cancelAll() { lock.lock(); conns.forEach { $0.cancel() }; conns = []; lock.unlock() }
    }

    private static func receive(_ c: NWConnection, echo: Bool, log: @escaping (String) -> Void) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
            if let d = data, !d.isEmpty {
                log("← \(d.count) bytes from \(c.endpoint.debugDescription)")
                if let t = NetHex.text(d) { t.split(separator: "\n").forEach { log("  " + $0) } }
                else { NetHex.dump(d).forEach { log("  " + $0) } }
                if echo { c.send(content: d, completion: .contentProcessed { _ in }) }
            }
            if complete || error != nil { c.cancel() } else { receive(c, echo: echo, log: log) }
        }
    }
}

// MARK: - WebSocket test

private final class WSDelegate: NSObject, URLSessionWebSocketDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var openCont: CheckedContinuation<String?, Error>?
    private var opened: String??
    private var failure: Error?
    var closeInfo: (Int, String)?

    func waitOpen() async throws -> String? {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            if let o = opened { lock.unlock(); cont.resume(returning: o); return }
            if let f = failure { lock.unlock(); cont.resume(throwing: f); return }
            openCont = cont
            lock.unlock()
        }
    }

    func urlSession(_ s: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol proto: String?) {
        lock.lock(); opened = .some(proto); let c = openCont; openCont = nil; lock.unlock()
        c?.resume(returning: proto)
    }

    func urlSession(_ s: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith code: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        lock.lock(); closeInfo = (code.rawValue, reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""); lock.unlock()
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        lock.lock(); failure = error; let c = openCont; openCont = nil; lock.unlock()
        c?.resume(throwing: error)
    }
}

/// Reads from the moment the socket opens. URLSession delivers only the first
/// pong unless a read is pending, so pings need this too.
private final class WSInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [URLSessionWebSocketTask.Message] = []
    private var ended = false

    func read(_ task: URLSessionWebSocketTask) {
        task.receive { [self] result in
            lock.lock()
            guard case .success(let message) = result else { ended = true; lock.unlock(); return }
            messages.append(message)
            lock.unlock()
            read(task)
        }
    }

    /// The next message, or nil when there is none right now.
    func next() -> URLSessionWebSocketTask.Message? {
        lock.lock(); defer { lock.unlock() }
        return messages.isEmpty ? nil : messages.removeFirst()
    }
    var hasEnded: Bool { lock.lock(); defer { lock.unlock() }; return ended && messages.isEmpty }
}

enum WebSocketProbe {
    /// The first answer, or nil after `seconds` or once the user stops the tool.
    /// URLSession never gives up on a missing pong, and may answer one ping
    /// twice when the connection drops.
    private static func firstAnswer<T>(within seconds: Double, cancel: NetCancelFlag,
                                       _ start: (@escaping @Sendable (T) -> Void) -> Void) async -> T? {
        let deadline = netNow() + seconds
        return await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            let once = NetOnce()
            @Sendable func watch() {
                if cancel.isCancelled || netNow() >= deadline {
                    if once.claim() { cont.resume(returning: nil) }
                } else if !once.isClaimed {
                    NetQueues.nw.asyncAfter(deadline: .now() + min(0.2, max(0.01, deadline - netNow()))) { watch() }
                }
            }
            start { if once.claim() { cont.resume(returning: $0) } }
            watch()
        }
    }

    static func run(url: String, message: String, pings: Int, listen: Double, subprotocols: String,
                    cancel: NetCancelFlag, log: @escaping (String) -> Void) async {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else {
            log("Enter a ws:// or wss:// URL."); return
        }
        let protos = subprotocols.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let delegate = WSDelegate()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.webSocketTask(with: u, protocols: protos)
        log("WebSocket \(u.absoluteString)" + (protos.isEmpty ? "" : "  protocols: \(protos.joined(separator: ", "))"))
        let t0 = netNow()
        task.resume()
        do {
            let negotiated = try await delegate.waitOpen()
            log("✓ handshake complete in \(fmtMs((netNow() - t0) * 1000)) ms" + (negotiated.map { " · subprotocol \($0)" } ?? ""))
        } catch {
            let ns = error as NSError
            log("✗ connect failed: \(error.localizedDescription)")
            if ns.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
                log("  Plain ws:// is blocked by App Transport Security — use wss://.")
            }
            return
        }
        let inbox = WSInbox()
        inbox.read(task)
        var rtts: [Double] = []
        for i in stride(from: 1, through: pings, by: 1) {
            if cancel.isCancelled { break }
            let t = netNow()
            let ok = await firstAnswer(within: 5, cancel: cancel) { answer in
                task.sendPing { answer($0 == nil) }
            } ?? false
            if ok { let ms = (netNow() - t) * 1000; rtts.append(ms); log("ping \(i): pong in \(fmtMs(ms)) ms") }
            else { log("ping \(i): no pong"); break }
        }
        if let fastest = rtts.min(), let slowest = rtts.max() {
            log(String(format: "— ping min/avg/max = %@/%@/%@ ms —", fmtMs(fastest), fmtMs(rtts.reduce(0, +) / Double(rtts.count)), fmtMs(slowest)))
        }
        let msg = NetHex.unescape(message)
        if !msg.isEmpty {
            do {
                if let s = String(data: msg, encoding: .utf8) { try await task.send(.string(s)) } else { try await task.send(.data(msg)) }
                log("→ sent \(msg.count) bytes")
            } catch { log("✗ send: \(error.localizedDescription)") }
        }
        let deadline = netNow() + listen
        var received = 0
        while !cancel.isCancelled, netNow() < deadline, !inbox.hasEnded {
            guard let m = inbox.next() else { try? await Task.sleep(for: .milliseconds(50)); continue }
            received += 1
            switch m {
            case .string(let s): log("← text (\(s.utf8.count) bytes): \(s.prefix(500))")
            case .data(let d): log("← binary \(d.count) bytes"); NetHex.dump(d, maxBytes: 128).forEach { log("  " + $0) }
            @unknown default: break
            }
        }
        log("— \(received) message(s) received —")
        task.cancel(with: .normalClosure, reason: nil)
        if let (code, reason) = delegate.closeInfo { log("closed: code \(code)\(reason.isEmpty ? "" : " “\(reason)”")") }
    }
}

// MARK: - SIP OPTIONS probe

enum SIPProbe {
    enum Transport: String, CaseIterable, Identifiable { case udp = "UDP", tcp = "TCP", tls = "TLS"
        var id: String { rawValue }
        var defaultPort: UInt16 { self == .tls ? 5061 : 5060 }
    }

    struct Response: Equatable {
        var statusLine = ""
        var code = 0
        var headers: [(String, String)] = []
        static func == (a: Response, b: Response) -> Bool { a.statusLine == b.statusLine && a.code == b.code }
        func header(_ name: String) -> String? { headers.first { $0.0.lowercased() == name.lowercased() }?.1 }
    }

    static func buildOptions(host: String, transport: Transport, callID: String = UUID().uuidString, branch: String? = nil, tag: String? = nil) -> String {
        let br = branch ?? "z9hG4bK" + String(UUID().uuidString.prefix(8)).lowercased()
        let tg = tag ?? String(UUID().uuidString.prefix(8)).lowercased()
        return [
            "OPTIONS sip:\(host) SIP/2.0",
            "Via: SIP/2.0/\(transport.rawValue) 0.0.0.0;branch=\(br);rport",
            "Max-Forwards: 70",
            "From: <sip:probe@invalid>;tag=\(tg)",
            "To: <sip:\(host)>",
            "Call-ID: \(callID)@allsensors",
            "CSeq: 1 OPTIONS",
            "Contact: <sip:probe@0.0.0.0>",
            "Accept: application/sdp",
            "User-Agent: AllSensors-SIP-Probe",
            "Content-Length: 0", "", "",
        ].joined(separator: "\r\n")
    }

    static func parse(_ raw: String) -> Response? {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, first.hasPrefix("SIP/2.0") else { return nil }
        var r = Response(statusLine: first)
        let parts = first.split(separator: " ", maxSplits: 2)
        if parts.count >= 2 { r.code = Int(parts[1]) ?? 0 }
        for l in lines.dropFirst() {
            if l.isEmpty { break }
            if let i = l.firstIndex(of: ":") {
                r.headers.append((String(l[..<i]).trimmingCharacters(in: .whitespaces), String(l[l.index(after: i)...]).trimmingCharacters(in: .whitespaces)))
            }
        }
        return r
    }

    static func run(host: String, port: UInt16, transport: Transport, verifyTLS: Bool, cancel: NetCancelFlag,
                    log: @escaping (String) -> Void) async {
        let mode: NetConn.Mode = transport == .udp ? .udp : (transport == .tcp ? .tcp : .tls(verify: verifyTLS, alpn: []))
        guard let c = NetConn(host: host, port: port, mode: mode) else { log("Invalid port."); return }
        defer { c.close() }
        let msg = buildOptions(host: host, transport: transport)
        log("SIP OPTIONS → \(host):\(port) over \(transport.rawValue)")
        do { let ms = try await c.open(timeout: 8); if transport != .udp { log("✓ connected in \(fmtMs(ms)) ms" + (c.tlsSummary().map { " · \($0)" } ?? "")) } }
        catch { log("✗ \(error.localizedDescription)"); return }
        // RFC 3261 T1 = 500 ms; UDP retransmits with doubling, TCP/TLS sends once.
        let attempts = transport == .udp ? 3 : 1
        var raw = Data()
        let t0 = netNow()
        for a in 0..<attempts {
            if cancel.isCancelled { return }
            do { try await c.send(Data(msg.utf8)) } catch { log("✗ send: \(error.localizedDescription)"); return }
            if a > 0 { log("↻ retransmit #\(a)") }
            let window = transport == .udp ? 0.5 * pow(2, Double(a)) + 0.5 : 5
            let end = netNow() + window
            while netNow() < end, !cancel.isCancelled {
                switch await c.next(timeout: end - netNow()) {
                case .data(let d):
                    raw.append(d)
                    if let s = String(data: raw, encoding: .utf8), s.contains("\r\n\r\n") || s.contains("\n\n") { break }
                    continue
                case .eof: break
                case .timeout: continue
                }
                break
            }
            if !raw.isEmpty { break }
        }
        let rtt = (netNow() - t0) * 1000
        guard !raw.isEmpty, let text = String(data: raw, encoding: .utf8), let r = parse(text) else {
            log(raw.isEmpty ? "✗ no response (server down, port filtered, or it ignores unauthenticated OPTIONS)" : "✗ got \(raw.count) bytes that are not a SIP response")
            return
        }
        log("← \(r.statusLine)   (\(fmtMs(rtt)) ms)")
        for key in ["Server", "User-Agent", "Allow", "Supported", "Accept", "Contact", "Via", "WWW-Authenticate", "Proxy-Authenticate"] {
            if let v = r.header(key) { log("  \(key): \(v)") }
        }
        switch r.code {
        case 200: log("✓ endpoint is alive and answers OPTIONS")
        case 401, 407: log("✓ alive — it wants authentication")
        case 403, 404, 405, 480, 486, 503: log("• alive but replied \(r.code)")
        default: break
        }
    }
}

// MARK: - Secure DNS (UDP · TCP · DoT · DoH wire · HTTP-DNS JSON)

struct SecureDNSProvider: Identifiable, Hashable {
    let id: String
    let name: String
    let ip: String
    let dotHost: String
    let dohURL: String
    let jsonURL: String

    static let all: [SecureDNSProvider] = [
        .init(id: "cloudflare", name: "Cloudflare", ip: "1.1.1.1", dotHost: "one.one.one.one",
              dohURL: "https://cloudflare-dns.com/dns-query", jsonURL: "https://cloudflare-dns.com/dns-query"),
        .init(id: "google", name: "Google", ip: "8.8.8.8", dotHost: "dns.google",
              dohURL: "https://dns.google/dns-query", jsonURL: "https://dns.google/resolve"),
        .init(id: "quad9", name: "Quad9", ip: "9.9.9.9", dotHost: "dns.quad9.net",
              dohURL: "https://dns.quad9.net/dns-query", jsonURL: ""),
        .init(id: "adguard", name: "AdGuard", ip: "94.140.14.14", dotHost: "dns.adguard-dns.com",
              dohURL: "https://dns.adguard-dns.com/dns-query", jsonURL: ""),
    ]
}

enum SecureDNSTransport: String, CaseIterable, Identifiable {
    case udp = "UDP :53", dot = "DoT :853", doh = "DoH (RFC 8484)", json = "HTTP-DNS JSON"
    var id: String { rawValue }
}

enum SecureDNS {
    struct Outcome { var response: DNSResponse?; var error: String?; var ms: Double }

    static func query(_ t: SecureDNSTransport, provider p: SecureDNSProvider, name: String, type: UInt16,
                      cancel: NetCancelFlag) async -> Outcome {
        let t0 = netNow()
        do {
            var r: DNSResponse
            switch t {
            case .udp:
                r = try await netRunBlocking { Result { try DNSClient.query(server: p.ip, name: name, type: type, timeout: 4, cancel: cancel) } }.get()
            case .dot:
                r = try await dot(host: p.dotHost, name: name, type: type)
            case .doh:
                r = try await doh(url: p.dohURL, name: name, type: type)
            case .json:
                guard !p.jsonURL.isEmpty else { return Outcome(response: nil, error: "no JSON endpoint", ms: 0) }
                r = try await json(url: p.jsonURL, name: name, type: type)
            }
            let ms = (netNow() - t0) * 1000
            r.elapsedMs = ms
            return Outcome(response: r, error: nil, ms: ms)
        } catch {
            return Outcome(response: nil, error: error.localizedDescription, ms: (netNow() - t0) * 1000)
        }
    }

    static func dot(host: String, name: String, type: UInt16) async throws -> DNSResponse {
        guard let c = NetConn(host: host, port: 853, mode: .tls(verify: true, alpn: ["dot"])) else { throw NetError.socket("bad port") }
        defer { c.close() }
        let t0 = netNow()
        _ = try await c.open(timeout: 6)
        let id = UInt16.random(in: 0...0xFFFF)
        let q = DNSWire.buildQuery(name: name, type: type, id: id)
        var framed = Data([UInt8(q.count >> 8), UInt8(q.count & 0xFF)])
        framed.append(contentsOf: q)
        try await c.send(framed)
        var buf = Data()
        let deadline = netNow() + 5
        while netNow() < deadline {
            if buf.count >= 2 {
                let len = Int(buf[buf.startIndex]) << 8 | Int(buf[buf.startIndex + 1])
                if buf.count >= 2 + len {
                    var r = try DNSWire.parse(Array(buf.dropFirst(2).prefix(len)))
                    r.elapsedMs = (netNow() - t0) * 1000
                    r.server = "\(host)#853"
                    r.transport = "DoT · \(c.tlsSummary() ?? "TLS")"
                    r.size = len
                    return r
                }
            }
            switch await c.next(timeout: deadline - netNow()) {
            case .data(let d): buf.append(d)
            case .eof: throw NetError.malformed("connection closed before a full answer")
            case .timeout: throw NetError.timeout
            }
        }
        throw NetError.timeout
    }

    static func doh(url: String, name: String, type: UInt16) async throws -> DNSResponse {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        let id: UInt16 = 0   // RFC 8484 §4.1: use ID 0 for cache friendliness
        let q = DNSWire.buildQuery(name: name, type: type, id: id)
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.httpBody = Data(q)
        req.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
        req.setValue("application/dns-message", forHTTPHeaderField: "Accept")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let t0 = netNow()
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw NetError.malformed("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        var r = try DNSWire.parse(Array(data))
        r.elapsedMs = (netNow() - t0) * 1000
        r.server = u.host ?? url
        r.transport = "DoH · HTTP/\(http.value(forHTTPHeaderField: "alt-svc") != nil ? "2/3" : "2") POST"
        r.size = data.count
        return r
    }

    /// "HTTP DNS": the JSON resolver APIs (Google `/resolve`, Cloudflare `application/dns-json`).
    static func json(url: String, name: String, type: UInt16) async throws -> DNSResponse {
        guard var c = URLComponents(string: url) else { throw URLError(.badURL) }
        c.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "type", value: DNSType.name(type))]
        guard let u = c.url else { throw URLError(.badURL) }
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let t0 = netNow()
        let (data, _) = try await session.data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NetError.malformed("not JSON") }
        var r = DNSResponse()
        r.elapsedMs = (netNow() - t0) * 1000
        r.server = u.host ?? url
        r.transport = "HTTP-DNS JSON"
        r.size = data.count
        var flags: UInt16 = 0x8000 | UInt16(truncatingIfNeeded: (obj["Status"] as? Int) ?? 0) & 0xF
        if (obj["RD"] as? Bool) == true { flags |= 0x0100 }
        if (obj["RA"] as? Bool) == true { flags |= 0x0080 }
        if (obj["AD"] as? Bool) == true { flags |= 0x0020 }
        if (obj["TC"] as? Bool) == true { flags |= 0x0200 }
        r.flags = flags
        r.questions = 1
        func recs(_ key: String) -> [DNSRecord] {
            (obj[key] as? [[String: Any]] ?? []).map {
                DNSRecord(name: ($0["name"] as? String) ?? "?", type: UInt16(clamping: ($0["type"] as? Int) ?? 0), cls: 1,
                          ttl: UInt32(clamping: ($0["TTL"] as? Int) ?? 0), data: ($0["data"] as? String) ?? "")
            }
        }
        r.answers = recs("Answer"); r.authority = recs("Authority"); r.additional = recs("Additional")
        return r
    }

    /// Sorted rdata set used to compare transports.
    static func fingerprint(_ r: DNSResponse) -> [String] {
        r.answers.map { "\($0.typeName) \($0.data)" }.sorted()
    }

    static func compare(name: String, type: UInt16, providers: [SecureDNSProvider], cancel: NetCancelFlag,
                        log: @escaping (String) -> Void) async {
        log("Secure DNS comparison for \(name) \(DNSType.name(type))")
        log("(answers from different resolvers can legitimately differ — CDNs return per-resolver IPs)")
        log("")
        for p in providers {
            if cancel.isCancelled { break }
            log("▸ \(p.name)  (\(p.ip) · \(p.dotHost))")
            var prints: [(SecureDNSTransport, [String])] = []
            for t in SecureDNSTransport.allCases {
                if cancel.isCancelled { break }
                let o = await query(t, provider: p, name: name, type: type, cancel: cancel)
                let label = t.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)
                if let r = o.response {
                    prints.append((t, fingerprint(r)))
                    let ans = r.answers.prefix(3).map(\.data).joined(separator: ", ")
                    log("  \(label) \(fmtMs(o.ms).padding(toLength: 7, withPad: " ", startingAt: 0)) ms  \(r.rcodeName)  \(r.answers.count) answer(s)  \(ans)")
                } else {
                    log("  \(label) ✗ \(o.error ?? "failed")")
                }
            }
            if let first = prints.first, prints.dropFirst().allSatisfy({ $0.1 == first.1 }), prints.count > 1 {
                log("  ✓ all transports agree")
            } else if prints.count > 1 {
                log("  • transports returned different answer sets (often CDN geo/rotation)")
            }
        }
    }
}

// MARK: - dig (full)

enum DigTool {
    struct Options {
        var recursionDesired = true
        var dnssec = false
        var checkingDisabled = false
        var short = false
    }

    /// `1.2.3.4` → `4.3.2.1.in-addr.arpa.`, IPv6 → nibble form `…ip6.arpa.`; nil if not an IP literal.
    static func reverseName(_ ip: String) -> String? {
        let s = ip.trimmingCharacters(in: .whitespaces)
        let v4 = s.split(separator: ".").compactMap { UInt8($0) }
        if v4.count == 4, s.split(separator: ".").count == 4 { return v4.reversed().map(String.init).joined(separator: ".") + ".in-addr.arpa." }
        var addr = in6_addr()
        if s.contains(":"), inet_pton(AF_INET6, s, &addr) == 1 {
            let bytes = withUnsafeBytes(of: &addr) { Array($0) }
            let nibbles = bytes.flatMap { [String($0 >> 4, radix: 16), String($0 & 0xF, radix: 16)] }
            return nibbles.reversed().joined(separator: ".") + ".ip6.arpa."
        }
        return nil
    }

    static func run(server: String, name rawName: String, type: DNSType, options: Options, trace: Bool,
                    cancel: NetCancelFlag, log: @escaping (String) -> Void) {
        var name = rawName.trimmingCharacters(in: .whitespaces)
        var qtype = type
        if let rev = reverseName(name) { name = rev; qtype = .ptr; log("; reverse lookup → \(name) PTR") }
        guard !name.isEmpty else { log("Enter a name."); return }
        if trace { runTrace(name: name, type: qtype, options: options, cancel: cancel, log: log); return }
        let flags = [options.recursionDesired ? nil : "+norecurse", options.dnssec ? "+dnssec" : nil, options.checkingDisabled ? "+cdflag" : nil, options.short ? "+short" : nil]
            .compactMap { $0 }.joined(separator: " ")
        log("; <<>> dig @\(server) \(name) \(qtype.label) \(flags)")
        do {
            let r = try DNSClient.query(server: server, name: name, type: qtype.rawValue, timeout: 4, cancel: cancel,
                                        recursionDesired: options.recursionDesired, dnssecOK: options.dnssec,
                                        checkingDisabled: options.checkingDisabled)
            if options.short {
                if r.answers.isEmpty { log(";; (\(r.rcodeName), no answers)") }
                r.answers.forEach { log($0.data) }
            } else {
                DNSClient.digText(r, name: name, type: qtype.label).forEach(log)
            }
        } catch {
            log(";; \(error.localizedDescription)")
        }
    }

    /// Iterative resolution from the root servers, like `dig +trace`.
    static func runTrace(name: String, type: DNSType, options: Options, cancel: NetCancelFlag, log: @escaping (String) -> Void) {
        let roots: [(String, String)] = [("a.root-servers.net", "198.41.0.4"), ("b.root-servers.net", "170.247.170.2"),
                                         ("k.root-servers.net", "193.0.14.129"), ("e.root-servers.net", "192.203.230.10")]
        log("; <<>> dig +trace \(name) \(type.label)")
        var candidates = roots
        var zone = "."
        for step in 0..<12 {
            if cancel.isCancelled { log("Cancelled."); return }
            var resp: DNSResponse?
            var used = ""
            for (host, ip) in candidates.prefix(3) {
                if let r = try? DNSClient.query(server: ip, name: name, type: type.rawValue, timeout: 3, cancel: cancel,
                                                recursionDesired: false, dnssecOK: options.dnssec) {
                    resp = r; used = "\(host) (\(ip))"; break
                }
            }
            guard let r = resp else { log(";; no server for \(zone) answered"); return }
            if !r.answers.isEmpty {
                log("")
                r.answers.forEach { log($0.digLine) }
                log(";; Received \(r.size) bytes from \(used) in \(fmtMs(r.elapsedMs)) ms")
                log("✓ authoritative answer reached after \(step + 1) step(s)")
                return
            }
            let ns = r.authority.filter { $0.typeName == "NS" }
            log("")
            if ns.isEmpty {
                r.authority.forEach { log($0.digLine) }
                log(";; \(r.rcodeName) — no referral and no answer (\(used))")
                return
            }
            ns.forEach { log($0.digLine) }
            log(";; Received \(r.size) bytes from \(used) in \(fmtMs(r.elapsedMs)) ms")
            zone = ns[0].name
            var next: [(String, String)] = []
            for n in ns {
                let host = n.data.hasSuffix(".") ? String(n.data.dropLast()) : n.data
                if let glue = r.additional.first(where: { $0.typeName == "A" && $0.name.lowercased() == n.data.lowercased() }) {
                    next.append((host, glue.data))
                }
            }
            if next.isEmpty {
                for n in ns.prefix(2) {
                    let host = n.data.hasSuffix(".") ? String(n.data.dropLast()) : n.data
                    if let a = try? NetResolver.resolve(host, family: AF_INET).addresses.first { next.append((host, a.text)) }
                }
            }
            guard !next.isEmpty else { log(";; could not find an address for the next name server"); return }
            candidates = next
        }
        log(";; too many referrals")
    }
}

// MARK: - Router & hop device probes

enum DeviceProbe {
    /// HTTP(S) banner via a raw request (no ATS, accepts self-signed certs — routers always use them).
    static func httpInfo(host: String, port: UInt16, tls: Bool, path: String = "/") async -> (status: String, headers: [String: String], body: String)? {
        guard let c = NetConn(host: host, port: port, mode: tls ? .tls(verify: false, alpn: ["http/1.1"]) : .tcp) else { return nil }
        defer { c.close() }
        guard (try? await c.open(timeout: 3)) != nil else { return nil }
        let req = "GET \(path) HTTP/1.0\r\nHost: \(host)\r\nUser-Agent: AllSensors-Probe\r\nAccept: */*\r\nConnection: close\r\n\r\n"
        guard (try? await c.send(Data(req.utf8))) != nil else { return nil }
        var buf = Data()
        let end = netNow() + 3
        loop: while netNow() < end, buf.count < 32_768 {
            switch await c.next(timeout: end - netNow()) {
            case .data(let d): buf.append(d)
            case .eof, .timeout: break loop
            }
        }
        guard !buf.isEmpty else { return nil }
        let text = String(decoding: buf, as: UTF8.self)
        let parts = text.components(separatedBy: "\r\n\r\n")
        let headLines = parts[0].components(separatedBy: "\r\n")
        var h: [String: String] = [:]
        for l in headLines.dropFirst() { if let i = l.firstIndex(of: ":") { h[String(l[..<i]).lowercased()] = String(l[l.index(after: i)...]).trimmingCharacters(in: .whitespaces) } }
        return (headLines.first ?? "", h, parts.dropFirst().joined(separator: "\r\n\r\n"))
    }

    static func htmlTitle(_ body: String) -> String? {
        guard let r = body.range(of: "<title[^>]*>(.*?)</title>", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let s = String(body[r]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func xmlTag(_ tag: String, in xml: String) -> String? {
        guard let r = xml.range(of: "<\(tag)>(.*?)</\(tag)>", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let inner = String(xml[r]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Unicast SSDP M-SEARCH to the router (multicast needs a restricted entitlement on iOS).
    static func ssdp(host: String, cancel: NetCancelFlag) async -> [String: String] {
        guard let c = NetConn(host: host, port: 1900, mode: .udp), (try? await c.open(timeout: 3)) != nil else { return [:] }
        defer { c.close() }
        let msg = "M-SEARCH * HTTP/1.1\r\nHOST: \(host):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: upnp:rootdevice\r\n\r\n"
        try? await c.send(Data(msg.utf8))
        let end = netNow() + 2.5
        var headers: [String: String] = [:]
        while netNow() < end, !cancel.isCancelled {
            switch await c.next(timeout: end - netNow()) {
            case .data(let d):
                for l in String(decoding: d, as: UTF8.self).components(separatedBy: "\r\n") {
                    if let i = l.firstIndex(of: ":") { headers[String(l[..<i]).lowercased()] = String(l[l.index(after: i)...]).trimmingCharacters(in: .whitespaces) }
                }
                if headers["location"] != nil { return headers }
            case .eof: return headers
            case .timeout: continue
            }
        }
        return headers
    }

    static func rdns(_ ip: String) -> String? {
        guard let a = try? NetResolver.resolve(ip, numericOnly: true).addresses.first else { return nil }
        return a.reverseName()
    }

    static func run(gateway: String, dnsServers: [String], cancel: NetCancelFlag, log: @escaping (String) -> Void) async {
        log("Router / gateway probe: \(gateway)  [\(NetIPClass.classify(gateway).rawValue)]")
        if let n = rdns(gateway) { log("  reverse DNS: \(n)") }
        if !dnsServers.isEmpty { log("  DNS servers handed out: \(dnsServers.joined(separator: ", "))") }
        log("")
        log("▸ Reachability (ICMP echo ×3)")
        _ = await netRunBlocking {
            NetPing.run(host: gateway, count: 3, interval: 0.3, timeout: 1.5, preferIPv6: gateway.contains(":"), payload: 56,
                        cancel: cancel, log: { log("  " + $0) }, stats: { _ in })
        }
        if cancel.isCancelled { return }
        log("")
        log("▸ Management ports (TCP connect)")
        let ports: [UInt16] = [22, 23, 53, 80, 443, 1900, 5000, 7547, 8080, 8443, 49152]
        var open: [UInt16] = []
        await withTaskGroup(of: (UInt16, PortCheckResult).self) { g in
            for p in ports { g.addTask { (p, await NetPortCheck.check(host: gateway, port: p, timeout: 1.5)) } }
            var results: [UInt16: PortCheckResult] = [:]
            for await (p, r) in g { results[p] = r }
            for p in ports.sorted() {
                guard let r = results[p] else { continue }
                if case .open = r { open.append(p) }
                if case .open = r { log("  \(p)\(NetPortCheck.wellKnown[p].map { " (\($0))" } ?? ""): \(r.label)") }
            }
        }
        if open.isEmpty { log("  none of \(ports.count) common ports are open (the router may only answer from its own subnet)") }
        for (port, tls) in [(80, false), (443, true), (8080, false), (8443, true)] where open.contains(UInt16(port)) {
            if cancel.isCancelled { return }
            log("")
            log("▸ \(tls ? "HTTPS" : "HTTP") banner on :\(port)")
            if let info = await httpInfo(host: gateway, port: UInt16(port), tls: tls) {
                log("  \(info.status)")
                for k in ["server", "www-authenticate", "location", "x-powered-by", "content-type"] { if let v = info.headers[k] { log("  \(k): \(v)") } }
                if let t = htmlTitle(info.body) { log("  page title: \(t)") }
            } else { log("  no HTTP answer") }
            break   // one web banner is enough
        }
        log("")
        log("▸ UPnP / SSDP (unicast to \(gateway):1900)")
        let ss = await ssdp(host: gateway, cancel: cancel)
        if let loc = ss["location"], let url = URL(string: loc), let h = url.host {
            log("  LOCATION: \(loc)")
            if let s = ss["server"] { log("  SERVER: \(s)") }
            if let info = await httpInfo(host: h, port: UInt16(url.port ?? 80), tls: url.scheme == "https", path: url.path.isEmpty ? "/" : url.path) {
                for tag in ["friendlyName", "manufacturer", "modelName", "modelNumber", "modelDescription", "deviceType", "UDN"] {
                    if let v = xmlTag(tag, in: info.body) { log("  \(tag): \(v)") }
                }
            }
        } else {
            log("  no UPnP answer (disabled on many routers, or blocked from this interface)")
        }
        log("")
        log("Not available on iOS: MAC address / vendor (OUI) of the router — ARP tables are private to the OS — and DHCP lease details.")
    }

    static func probeHops(_ hops: [TraceHop], cancel: NetCancelFlag, log: @escaping (String) -> Void) async {
        let withAddr = hops.filter { $0.address != nil }
        guard !withAddr.isEmpty else { log("Run a traceroute first — no responding hops to probe."); return }
        log("Probing \(withAddr.count) hop device(s): reverse DNS, common ports, web banner")
        for h in withAddr {
            if cancel.isCancelled { break }
            guard let ip = h.address else { continue }
            let cls = NetIPClass.classify(ip)
            let name = h.name ?? rdns(ip)
            let rtts = h.rtts.compactMap { $0 }
            let avg = rtts.isEmpty ? "—" : fmtMs(rtts.reduce(0, +) / Double(rtts.count)) + " ms"
            log("")
            log(String(format: "%2d  ", h.ttl) + ip + (name.map { "  \($0)" } ?? "") + "  [\(cls.rawValue)]  avg \(avg)")
            let ports: [UInt16] = [22, 53, 80, 443, 179]
            var open: [UInt16] = []
            await withTaskGroup(of: (UInt16, Bool).self) { g in
                for p in ports { g.addTask { if case .open = await NetPortCheck.check(host: ip, port: p, timeout: 1.2) { return (p, true) }; return (p, false) } }
                for await (p, ok) in g where ok { open.append(p) }
            }
            open.sort()
            log("    open ports: " + (open.isEmpty ? "none (typical for transit routers)" : open.map { "\($0)\(NetPortCheck.wellKnown[$0].map { "/\($0)" } ?? "")" }.joined(separator: " ")))
            if let p = open.first(where: { $0 == 80 || $0 == 443 }), let info = await httpInfo(host: ip, port: p, tls: p == 443) {
                var bits = [info.status]
                if let s = info.headers["server"] { bits.append("Server: \(s)") }
                if let t = htmlTitle(info.body) { bits.append("“\(t)”") }
                log("    web: " + bits.joined(separator: " · "))
            }
            if cls == .cgnat { log("    note: 100.64/10 — your carrier is doing carrier-grade NAT") }
        }
        log("")
        log("Only TCP connect + banner checks are possible; hops that drop probes simply look closed. Probe only networks you are allowed to test.")
    }
}
