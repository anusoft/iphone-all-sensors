// Network diagnostics engine: ping, traceroute, DNS, VPN, interfaces (owned by the Network work package).
//
// Everything in here is on-device. Nothing contacts a host unless the user
// explicitly taps Run / Start in the Network Toolbox. All blocking socket work
// runs on `NetQueues.work` (never the main thread), is bounded by timeouts,
// checks a `NetCancelFlag` at least every 250 ms, and closes its sockets.

import Foundation
import Network
import Darwin
#if os(iOS)
import CoreTelephony
import NetworkExtension
import CoreLocation
import SwiftUI
#endif

// MARK: - Shared plumbing

enum NetQueues {
    /// Concurrent queue for blocking BSD-socket work (ping / traceroute / DNS / interface reads).
    static let work = DispatchQueue(label: "com.1moby.allsensors.net.work", qos: .userInitiated, attributes: .concurrent)
    /// Serial queue for Network.framework callbacks.
    static let nw = DispatchQueue(label: "com.1moby.allsensors.net.nw", qos: .userInitiated)
}

/// Thread-safe "first caller wins" latch for completion callbacks.
final class NetOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    /// Returns true exactly once.
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if fired { return false }; fired = true; return true }
    var isClaimed: Bool { lock.lock(); defer { lock.unlock() }; return fired }
}

/// Thread-safe cancellation flag shared between the UI and a socket loop.
final class NetCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
}

enum NetError: LocalizedError {
    case resolve(String)
    case socket(String)
    case timeout
    case cancelled
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .resolve(let s): return "Could not resolve \(s)"
        case .socket(let s): return s
        case .timeout: return "Timed out"
        case .cancelled: return "Cancelled"
        case .malformed(let s): return "Malformed response: \(s)"
        }
    }

    static func posix(_ what: String, _ code: Int32 = errno) -> NetError {
        var msg = "\(what) failed: \(String(cString: strerror(code))) (errno \(code))"
        if code == EHOSTUNREACH || code == EPERM || code == ENETUNREACH {
            msg += ". If the target is on your local network, iOS may be blocking it because Local Network access is off (Settings › Privacy & Security › Local Network)."
        }
        return .socket(msg)
    }
}

/// Runs a blocking closure on the socket queue and awaits it.
func netRunBlocking<T>(_ body: @escaping () -> T) async -> T {
    await withCheckedContinuation { cont in
        NetQueues.work.async { cont.resume(returning: body()) }
    }
}

func netNow() -> Double { CFAbsoluteTimeGetCurrent() }

func fmtMs(_ v: Double) -> String {
    v < 10 ? String(format: "%.2f", v) : (v < 100 ? String(format: "%.1f", v) : String(format: "%.0f", v))
}

// MARK: - Socket addresses

struct NetAddress: Hashable {
    var storage: sockaddr_storage
    var family: Int32 { Int32(storage.ss_family) }
    var isIPv6: Bool { family == AF_INET6 }
    var length: socklen_t {
        socklen_t(isIPv6 ? MemoryLayout<sockaddr_in6>.size : MemoryLayout<sockaddr_in>.size)
    }

    var text: String {
        var s = storage
        return withUnsafePointer(to: &s) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { NetAddress.numericHost($0, length) }
        } ?? "?"
    }

    static func numericHost(_ sa: UnsafePointer<sockaddr>, _ len: socklen_t) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        let bytes = host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Reverse DNS (PTR) through the system resolver. Blocking — call off-main only.
    func reverseName() -> String? {
        var s = storage
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let rc = withUnsafePointer(to: &s) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, length, &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
            }
        }
        guard rc == 0 else { return nil }
        let bytes = host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    func withPort(_ port: UInt16) -> NetAddress {
        var copy = self
        withUnsafeMutablePointer(to: &copy.storage) { p in
            if isIPv6 {
                p.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_port = port.bigEndian }
            } else {
                p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_port = port.bigEndian }
            }
        }
        return copy
    }

    static func == (a: NetAddress, b: NetAddress) -> Bool { a.text == b.text }
    func hash(into h: inout Hasher) { h.combine(text) }
}

enum NetResolver {
    struct Result {
        var canonicalName: String?
        var addresses: [NetAddress]
        var elapsedMs: Double
    }

    /// getaddrinfo through the system resolver (honours VPN / profile DNS). Blocking.
    static func resolve(_ host: String, family: Int32 = AF_UNSPEC, numericOnly: Bool = false) throws -> Result {
        var hints = addrinfo()
        hints.ai_family = family
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_flags = AI_CANONNAME | (numericOnly ? AI_NUMERICHOST : 0)
        var res: UnsafeMutablePointer<addrinfo>?
        let t0 = netNow()
        let rc = getaddrinfo(host, nil, &hints, &res)
        let elapsed = (netNow() - t0) * 1000
        guard rc == 0, let first = res else {
            let msg = rc != 0 ? String(cString: gai_strerror(rc)) : "no result"
            throw NetError.resolve("\(host): \(msg)")
        }
        defer { freeaddrinfo(first) }
        var out: [NetAddress] = []
        var canon: String?
        var cur: UnsafeMutablePointer<addrinfo>? = first
        while let ai = cur {
            if canon == nil, let c = ai.pointee.ai_canonname { canon = String(cString: c) }
            if let sa = ai.pointee.ai_addr, ai.pointee.ai_family == AF_INET || ai.pointee.ai_family == AF_INET6 {
                var ss = sockaddr_storage()
                withUnsafeMutableBytes(of: &ss) { dst in
                    dst.copyMemory(from: UnsafeRawBufferPointer(start: sa, count: Int(ai.pointee.ai_addrlen)))
                }
                let a = NetAddress(storage: ss)
                if !out.contains(a) { out.append(a) }
            }
            cur = ai.pointee.ai_next
        }
        if out.isEmpty { throw NetError.resolve("\(host): no IPv4/IPv6 address") }
        return Result(canonicalName: canon, addresses: out, elapsedMs: elapsed)
    }

    static func isIPLiteral(_ s: String) -> Bool {
        var a4 = in_addr(), a6 = in6_addr()
        return inet_pton(AF_INET, s, &a4) == 1 || inet_pton(AF_INET6, s, &a6) == 1
    }
}

// MARK: - Interfaces (getifaddrs)

enum NetIfaceKind: String {
    case wifi = "Wi-Fi"
    case cellular = "Cellular"
    case vpn = "VPN / tunnel"
    case awdl = "AirDrop / AWDL"
    case lowLatencyWLAN = "Low-latency WLAN"
    case loopback = "Loopback"
    case bridge = "Bridge / Hotspot"
    case hotspotAP = "Personal Hotspot AP"
    case ethernet = "Ethernet / USB"
    case anpi = "Apple private link"
    case tunnel6 = "IPv6 tunnel"
    case other = "Other"

    static func classify(_ name: String) -> NetIfaceKind {
        if name == "en0" { return .wifi }
        if name.hasPrefix("pdp_ip") { return .cellular }
        if ["utun", "ipsec", "ppp", "tap", "tun"].contains(where: { name.hasPrefix($0) }) { return .vpn }
        if name.hasPrefix("awdl") { return .awdl }
        if name.hasPrefix("llw") { return .lowLatencyWLAN }
        if name.hasPrefix("lo") { return .loopback }
        if name.hasPrefix("bridge") { return .bridge }
        if name.hasPrefix("ap") { return .hotspotAP }
        if name.hasPrefix("en") { return .ethernet }
        if name.hasPrefix("anpi") { return .anpi }
        if name.hasPrefix("gif") || name.hasPrefix("stf") { return .tunnel6 }
        return .other
    }

    var icon: String {
        switch self {
        case .wifi: return "wifi"
        case .cellular: return "antenna.radiowaves.left.and.right"
        case .vpn: return "lock.shield"
        case .awdl: return "dot.radiowaves.left.and.right"
        case .lowLatencyWLAN: return "bolt.horizontal"
        case .loopback: return "arrow.triangle.2.circlepath"
        case .bridge, .hotspotAP: return "personalhotspot"
        case .ethernet: return "cable.connector"
        case .anpi: return "link"
        case .tunnel6: return "point.3.connected.trianglepath.dotted"
        case .other: return "questionmark.circle"
        }
    }
}

struct NetIfaceAddress: Hashable {
    var family: String // "IPv4" / "IPv6"
    var address: String
    var netmask: String?
    var destination: String?
    var isLinkLocal: Bool { address.hasPrefix("fe80") || address.hasPrefix("169.254.") }
}

struct NetIfaceInfo: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var kind: NetIfaceKind
    var flags: UInt32
    var mtu: Int?
    var rxBytes: UInt64?
    var txBytes: UInt64?
    var addresses: [NetIfaceAddress]

    var isUp: Bool { flags & UInt32(IFF_UP) != 0 }
    var isRunning: Bool { flags & UInt32(IFF_RUNNING) != 0 }
    var isLoopback: Bool { flags & UInt32(IFF_LOOPBACK) != 0 }
    var isPointToPoint: Bool { flags & UInt32(IFF_POINTOPOINT) != 0 }
    var hasRoutableAddress: Bool { addresses.contains { !$0.isLinkLocal } }

    var flagSummary: String {
        var f: [String] = []
        if isUp { f.append("UP") }
        if isRunning { f.append("RUNNING") }
        if isLoopback { f.append("LOOPBACK") }
        if isPointToPoint { f.append("POINTOPOINT") }
        if flags & UInt32(IFF_BROADCAST) != 0 { f.append("BROADCAST") }
        if flags & UInt32(IFF_MULTICAST) != 0 { f.append("MULTICAST") }
        return f.isEmpty ? "DOWN" : f.joined(separator: ",")
    }
}

enum NetInterfaces {
    /// Snapshot of every interface with its addresses, flags, MTU and byte counters.
    /// Cheap (no I/O) — safe to call once per second off the main thread.
    static func snapshot() -> [NetIfaceInfo] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }
        var map: [String: NetIfaceInfo] = [:]
        var order: [String] = []
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cur {
            defer { cur = ifa.pointee.ifa_next }
            let name = String(cString: ifa.pointee.ifa_name)
            if map[name] == nil {
                map[name] = NetIfaceInfo(name: name, kind: .classify(name), flags: ifa.pointee.ifa_flags,
                                         mtu: nil, rxBytes: nil, txBytes: nil, addresses: [])
                order.append(name)
            }
            guard let sa = ifa.pointee.ifa_addr else { continue }
            let fam = Int32(sa.pointee.sa_family)
            if fam == AF_LINK, let data = ifa.pointee.ifa_data {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                map[name]?.mtu = Int(d.ifi_mtu)
                map[name]?.rxBytes = UInt64(d.ifi_ibytes)
                map[name]?.txBytes = UInt64(d.ifi_obytes)
            } else if fam == AF_INET || fam == AF_INET6 {
                let len = socklen_t(fam == AF_INET6 ? MemoryLayout<sockaddr_in6>.size : MemoryLayout<sockaddr_in>.size)
                guard var addr = NetAddress.numericHost(sa, len) else { continue }
                if let pct = addr.firstIndex(of: "%") { addr = String(addr[..<pct]) }
                let mask = ifa.pointee.ifa_netmask.flatMap { NetAddress.numericHost($0, len) }
                let dst = ifa.pointee.ifa_dstaddr.flatMap { d -> String? in
                    guard Int32(d.pointee.sa_family) == fam else { return nil }
                    return NetAddress.numericHost(d, len)
                }
                let entry = NetIfaceAddress(family: fam == AF_INET ? "IPv4" : "IPv6", address: addr, netmask: mask,
                                            destination: (map[name]?.isPointToPoint ?? false) ? dst : nil)
                if !(map[name]?.addresses.contains(entry) ?? true) { map[name]?.addresses.append(entry) }
            }
        }
        return order.compactMap { map[$0] }
    }
}

// MARK: - Proxy + VPN heuristic

struct NetProxyInfo: Equatable {
    var httpEnabled = false
    var httpHost: String?
    var httpPort: Int?
    var pacEnabled = false
    var pacURL: String?
    var autoDiscovery = false
    var exceptions: [String] = []
    var scopedInterfaces: [String] = []
    var raw: [String: String] = [:]

    var summary: String {
        if httpEnabled, let h = httpHost { return L("HTTP proxy \(h):\(httpPort.map(String.init) ?? "?")") }
        if pacEnabled { return "PAC \(pacURL ?? "(auto)")" }
        if autoDiscovery { return L("WPAD auto-discovery") }
        return "None"
    }

    static func current() -> NetProxyInfo {
        var p = NetProxyInfo()
        guard let dict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return p }
        func num(_ k: String) -> Int? { (dict[k] as? NSNumber)?.intValue }
        p.httpEnabled = num("HTTPEnable") == 1
        p.httpHost = dict["HTTPProxy"] as? String
        p.httpPort = num("HTTPPort")
        p.pacEnabled = num("ProxyAutoConfigEnable") == 1
        p.pacURL = dict["ProxyAutoConfigURLString"] as? String
        p.autoDiscovery = num("ProxyAutoDiscoveryEnable") == 1
        p.exceptions = dict["ExceptionsList"] as? [String] ?? []
        if let scoped = dict["__SCOPED__"] as? [String: Any] { p.scopedInterfaces = scoped.keys.sorted() }
        for (k, v) in dict where k != "__SCOPED__" { p.raw[k] = "\(v)" }
        return p
    }
}

struct VPNAssessment: Equatable {
    enum Verdict: String { case likely = "Likely ON", unlikely = "Not detected", unknown = "Unknown" }
    var verdict: Verdict = .unknown
    var evidence: [String] = []
    var tunnelInterfaces: [String] = []
    /// Always a heuristic: iOS has no public API that reports another app's VPN state.
    static let disclaimer = "Heuristic: iOS has no public API for another app's VPN state. Detection looks for tunnel interfaces (utun/ipsec/ppp/tap/tun) carrying a routable address, tunnel keys in the scoped proxy table, and a system path routed over an 'other' interface. iCloud Private Relay, Wi-Fi Calling and system services also use utun interfaces, so treat this as an indication, not proof."

    static func assess(interfaces: [NetIfaceInfo], proxy: NetProxyInfo, pathUsesOther: Bool) -> VPNAssessment {
        var a = VPNAssessment()
        let tunnels = interfaces.filter { $0.kind == .vpn && $0.isUp }
        let routable = tunnels.filter { $0.hasRoutableAddress }
        a.tunnelInterfaces = tunnels.map(\.name)
        var score = 0
        if !routable.isEmpty {
            score += 2
            let list = routable.map { "\($0.name) (\($0.addresses.filter { !$0.isLinkLocal }.map(\.address).joined(separator: ", ")))" }
                .joined(separator: "; ")
            a.evidence.append(L("Tunnel interface with routable address: \(list)"))
        } else if !tunnels.isEmpty {
            a.evidence.append(L("\(tunnels.count) tunnel interface(s) up with link-local only (\(tunnels.map(\.name).joined(separator: ", "))) — typical for idle system services, not a VPN on its own."))
        }
        let scopedTunnels = proxy.scopedInterfaces.filter { k in ["utun", "ipsec", "ppp", "tap", "tun"].contains { k.hasPrefix($0) } }
        if !scopedTunnels.isEmpty {
            score += 2
            a.evidence.append(L("Scoped proxy table lists tunnel key(s): \(scopedTunnels.joined(separator: ", "))"))
        }
        if pathUsesOther {
            score += 1
            a.evidence.append(L("System path uses an 'other' (virtual) interface type."))
        }
        a.verdict = score >= 2 ? .likely : .unlikely
        if a.evidence.isEmpty { a.evidence.append(L("No tunnel indicators found.")) }
        return a
    }
}

// MARK: - System DNS resolvers (libresolv via dlopen)

enum SystemDNS {
    private typealias NInit = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias GetServers = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, Int32) -> Int32
    private typealias NDestroy = @convention(c) (UnsafeMutableRawPointer) -> Void

    /// Reads the resolver list the system hands to `res_ninit` (`res_9_getservers`).
    /// libresolv is not exposed as a Swift module and the project has no bridging header,
    /// so it is loaded dynamically. Returns nil if unavailable. Blocking but fast.
    static func servers() -> [String]? {
        guard let lib = dlopen("/usr/lib/libresolv.9.dylib", RTLD_NOW) ?? dlopen("libresolv.9.dylib", RTLD_NOW) else { return nil }
        defer { dlclose(lib) }
        guard let pInit = dlsym(lib, "res_9_ninit"), let pGet = dlsym(lib, "res_9_getservers") else { return nil }
        let ninit = unsafeBitCast(pInit, to: NInit.self)
        let getservers = unsafeBitCast(pGet, to: GetServers.self)
        let ndestroy = dlsym(lib, "res_9_ndestroy").map { unsafeBitCast($0, to: NDestroy.self) }
        // struct __res_state is ~550 bytes on 64-bit; over-allocate generously.
        let state = UnsafeMutableRawPointer.allocate(byteCount: 8192, alignment: 16)
        state.initializeMemory(as: UInt8.self, repeating: 0, count: 8192)
        defer { state.deallocate() }
        guard ninit(state) == 0 else { return nil }
        defer { ndestroy?(state) }
        let unionSize = 128, maxServers = 16
        let buf = UnsafeMutableRawPointer.allocate(byteCount: unionSize * maxServers, alignment: 16)
        buf.initializeMemory(as: UInt8.self, repeating: 0, count: unionSize * maxServers)
        defer { buf.deallocate() }
        let n = Int(getservers(state, buf, Int32(maxServers)))
        guard n > 0 else { return [] }
        var out: [String] = []
        for i in 0..<min(n, maxServers) {
            let sa = (buf + i * unionSize).assumingMemoryBound(to: sockaddr.self)
            let fam = Int32(sa.pointee.sa_family)
            let len = socklen_t(fam == AF_INET6 ? MemoryLayout<sockaddr_in6>.size : MemoryLayout<sockaddr_in>.size)
            if fam == AF_INET || fam == AF_INET6, let s = NetAddress.numericHost(sa, len), !out.contains(s) { out.append(s) }
        }
        return out
    }
}

// MARK: - ICMP (unprivileged SOCK_DGRAM, like Apple's SimplePing)

struct ICMPReply {
    enum Kind: Equatable { case echoReply, timeExceeded, unreachable(code: Int), other(type: Int) }
    var kind: Kind
    var from: String
    var fromAddress: NetAddress?
    var seq: UInt16
    var ttl: Int?
    var bytes: Int
    var rttMs: Double
}

/// One ICMP/ICMPv6 echo socket bound to a destination. Not thread-safe; use from one queue.
final class ICMPProbe {
    let destination: NetAddress
    let ident: UInt16 = UInt16.random(in: 1...0xFFFE)
    private(set) var fd: Int32 = -1
    private var sendTimes: [UInt16: Double] = [:]
    var payloadSize = 56

    init(destination: NetAddress) throws {
        self.destination = destination
        let fam = destination.family
        fd = socket(fam, SOCK_DGRAM, fam == AF_INET6 ? IPPROTO_ICMPV6 : IPPROTO_ICMP)
        guard fd >= 0 else { throw NetError.posix("socket(ICMP)") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        if fam == AF_INET {
            // Ask for the TTL of replies when the kernel strips the IP header.
            setsockopt(fd, IPPROTO_IP, IP_RECVTTL, &on, socklen_t(MemoryLayout<Int32>.size))
        }
    }

    deinit { if fd >= 0 { close(fd) } }

    /// Sets the outgoing TTL / hop limit. Returns false if the kernel refuses.
    @discardableResult
    func setTTL(_ ttl: Int) -> Bool {
        var v = Int32(ttl)
        let rc = destination.isIPv6
            ? setsockopt(fd, IPPROTO_IPV6, IPV6_UNICAST_HOPS, &v, socklen_t(MemoryLayout<Int32>.size))
            : setsockopt(fd, IPPROTO_IP, IP_TTL, &v, socklen_t(MemoryLayout<Int32>.size))
        return rc == 0
    }

    static func checksum(_ b: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < b.count { sum &+= UInt32(b[i]) << 8 | UInt32(b[i + 1]); i += 2 }
        if i < b.count { sum &+= UInt32(b[i]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) &+ (sum >> 16) }
        return ~UInt16(sum & 0xFFFF)
    }

    func send(seq: UInt16) throws {
        var pkt = [UInt8](repeating: 0, count: 8 + payloadSize)
        pkt[0] = destination.isIPv6 ? 128 : 8
        pkt[4] = UInt8(ident >> 8); pkt[5] = UInt8(ident & 0xFF)
        pkt[6] = UInt8(seq >> 8); pkt[7] = UInt8(seq & 0xFF)
        for i in 0..<payloadSize { pkt[8 + i] = UInt8(truncatingIfNeeded: i + 0x20) }
        if !destination.isIPv6 { // ICMPv6 checksum is computed by the kernel.
            let c = ICMPProbe.checksum(pkt)
            pkt[2] = UInt8(c >> 8); pkt[3] = UInt8(c & 0xFF)
        }
        var dst = destination.storage
        let len = destination.length
        let t = netNow()
        let n = withUnsafePointer(to: &dst) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, pkt, pkt.count, 0, $0, len) }
        }
        guard n == pkt.count else { throw NetError.posix("sendto") }
        sendTimes[seq] = t
        if sendTimes.count > 512 { sendTimes.removeAll() }
    }

    /// Waits for a reply that matches `seq` (echo reply, or time-exceeded/unreachable quoting our probe).
    func receive(seq: UInt16, timeout: Double, cancel: NetCancelFlag?) -> ICMPReply? {
        let deadline = netNow() + timeout
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            if cancel?.isCancelled == true { return nil }
            let remaining = deadline - netNow()
            if remaining <= 0 { return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let r = poll(&pfd, 1, Int32(min(remaining, 0.25) * 1000) + 1)
            if r < 0 { if errno == EINTR { continue }; return nil }
            if r == 0 { continue }
            var from = sockaddr_storage()
            var fromLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            var ttl: Int?
            var cmsgBuf = [UInt8](repeating: 0, count: 128)
            let n: Int = buf.withUnsafeMutableBytes { bp in
                cmsgBuf.withUnsafeMutableBytes { cp in
                    withUnsafeMutablePointer(to: &from) { fp in
                        var iov = iovec(iov_base: bp.baseAddress, iov_len: bp.count)
                        return withUnsafeMutablePointer(to: &iov) { iovp in
                            var msg = msghdr(msg_name: UnsafeMutableRawPointer(fp), msg_namelen: fromLen,
                                             msg_iov: iovp, msg_iovlen: 1,
                                             msg_control: cp.baseAddress, msg_controllen: socklen_t(cp.count), msg_flags: 0)
                            let got = recvmsg(fd, &msg, 0)
                            fromLen = msg.msg_namelen
                            if got > 0 { ttl = ICMPProbe.ttlFromControl(&msg) }
                            return got
                        }
                    }
                }
            }
            let tRecv = netNow()
            guard n > 0 else { continue }
            let pkt = Array(buf[0..<n])
            guard let parsed = destination.isIPv6 ? parseV6(pkt) : parseV4(pkt) else { continue }
            guard parsed.ident == ident, parsed.seq == seq else { continue }
            let fromAddr = NetAddress(storage: from)
            let sent = sendTimes[seq] ?? tRecv
            return ICMPReply(kind: parsed.kind, from: fromAddr.text, fromAddress: fromAddr, seq: seq,
                             ttl: parsed.ttl ?? ttl, bytes: parsed.icmpBytes, rttMs: (tRecv - sent) * 1000)
        }
    }

    private static func ttlFromControl(_ msg: inout msghdr) -> Int? {
        guard msg.msg_controllen > 0, let ctl = msg.msg_control else { return nil }
        let hdr = ctl.assumingMemoryBound(to: cmsghdr.self).pointee
        guard hdr.cmsg_level == IPPROTO_IP, hdr.cmsg_type == IP_RECVTTL else { return nil }
        let dataOffset = (MemoryLayout<cmsghdr>.size + 3) & ~3
        return Int(ctl.load(fromByteOffset: dataOffset, as: UInt8.self))
    }

    private struct Parsed { var kind: ICMPReply.Kind; var ident: UInt16; var seq: UInt16; var ttl: Int?; var icmpBytes: Int }

    private func parseV4(_ p: [UInt8]) -> Parsed? {
        var icmp = p[...]
        var ttl: Int?
        // Darwin's DGRAM ICMP sockets may deliver the IP header too — skip it if present.
        if let f = p.first, f >> 4 == 4, p.count >= 20 {
            let ihl = Int(f & 0x0F) * 4
            guard p.count >= ihl + 8 else { return nil }
            ttl = Int(p[8])
            icmp = p[ihl...]
        }
        let b = Array(icmp)
        guard b.count >= 8 else { return nil }
        switch b[0] {
        case 0:
            return Parsed(kind: .echoReply, ident: be16(b, 4), seq: be16(b, 6), ttl: ttl, icmpBytes: b.count)
        case 11, 3:
            // Quoted original datagram: IP header + first 8 bytes of our echo request.
            guard b.count >= 8 + 20 + 8 else { return nil }
            let inner = Array(b[8...])
            let ihl = Int(inner[0] & 0x0F) * 4
            guard inner.count >= ihl + 8, inner[ihl] == 8 else { return nil }
            let kind: ICMPReply.Kind = b[0] == 11 ? .timeExceeded : .unreachable(code: Int(b[1]))
            return Parsed(kind: kind, ident: be16(inner, ihl + 4), seq: be16(inner, ihl + 6), ttl: ttl, icmpBytes: b.count)
        default:
            return nil
        }
    }

    private func parseV6(_ b: [UInt8]) -> Parsed? {
        guard b.count >= 8 else { return nil }
        switch b[0] {
        case 129:
            return Parsed(kind: .echoReply, ident: be16(b, 4), seq: be16(b, 6), ttl: nil, icmpBytes: b.count)
        case 3, 1:
            guard b.count >= 8 + 40 + 8 else { return nil }
            let inner = Array(b[8...])
            guard inner[40] == 128 else { return nil }
            let kind: ICMPReply.Kind = b[0] == 3 ? .timeExceeded : .unreachable(code: Int(b[1]))
            return Parsed(kind: kind, ident: be16(inner, 44), seq: be16(inner, 46), ttl: nil, icmpBytes: b.count)
        default:
            return nil
        }
    }
}

@inline(__always) func be16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) << 8 | UInt16(b[i + 1]) }
@inline(__always) func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
    UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
}

// MARK: - Ping

struct PingStats: Equatable {
    var sent = 0
    var received = 0
    var rtts: [Double] = []
    var lossPercent: Double { sent == 0 ? 0 : Double(sent - received) / Double(sent) * 100 }
    var min: Double? { rtts.min() }
    var max: Double? { rtts.max() }
    var avg: Double? { rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count) }
    var stddev: Double? {
        guard let a = avg, rtts.count > 1 else { return rtts.isEmpty ? nil : 0 }
        return sqrt(rtts.map { ($0 - a) * ($0 - a) }.reduce(0, +) / Double(rtts.count))
    }
    /// Mean absolute difference between consecutive RTTs (RFC 3550-style jitter).
    var jitter: Double? {
        guard rtts.count > 1 else { return nil }
        var s = 0.0
        for i in 1..<rtts.count { s += abs(rtts[i] - rtts[i - 1]) }
        return s / Double(rtts.count - 1)
    }
    var summaryLine: String {
        var s = "\(sent) sent, \(received) received, \(String(format: "%.1f", lossPercent))% loss"
        if let mn = min, let a = avg, let mx = max, let sd = stddev {
            s += "\nrtt min/avg/max/stddev = \(fmtMs(mn))/\(fmtMs(a))/\(fmtMs(mx))/\(fmtMs(sd)) ms"
        }
        if let j = jitter { s += ", jitter \(fmtMs(j)) ms" }
        return s
    }
}

enum NetPing {
    /// Blocking ping loop. `log` is called from the worker queue.
    // swiftlint:disable:next function_parameter_count - one argument per command-line flag
    static func run(host: String, count: Int, interval: Double, timeout: Double, preferIPv6: Bool,
                    payload: Int, cancel: NetCancelFlag, log: @escaping (String) -> Void,
                    stats: @escaping (PingStats) -> Void) -> PingStats {
        var st = PingStats()
        let resolved: NetResolver.Result
        do {
            resolved = try NetResolver.resolve(host, family: preferIPv6 ? AF_INET6 : AF_INET)
        } catch {
            if !preferIPv6, let r6 = try? NetResolver.resolve(host, family: AF_INET6) {
                resolved = r6
                log("No IPv4 address — falling back to IPv6.")
            } else {
                log("ping: \(error.localizedDescription)")
                return st
            }
        }
        guard let dst = resolved.addresses.first else { return st }
        let probe: ICMPProbe
        do { probe = try ICMPProbe(destination: dst) } catch {
            log("ping: \(error.localizedDescription)")
            return st
        }
        probe.payloadSize = max(0, min(payload, 1400))
        log("PING\(dst.isIPv6 ? "6" : "") \(host) (\(dst.text)): \(probe.payloadSize) data bytes  [resolve \(fmtMs(resolved.elapsedMs)) ms]")
        let n = max(1, min(count, 1000))
        for i in 0..<n {
            if cancel.isCancelled { break }
            let seq = UInt16(i & 0xFFFF)
            let start = netNow()
            do {
                try probe.send(seq: seq)
                st.sent += 1
            } catch {
                st.sent += 1
                log("icmp_seq=\(seq) \(error.localizedDescription)")
                stats(st)
                sleepSliced(until: start + interval, cancel: cancel)
                continue
            }
            if let r = probe.receive(seq: seq, timeout: timeout, cancel: cancel) {
                switch r.kind {
                case .echoReply:
                    st.received += 1
                    st.rtts.append(r.rttMs)
                    log("\(r.bytes) bytes from \(r.from): icmp_seq=\(seq)\(r.ttl.map { " ttl=\($0)" } ?? "") time=\(fmtMs(r.rttMs)) ms")
                case .timeExceeded:
                    log("From \(r.from) icmp_seq=\(seq) Time to live exceeded")
                case .unreachable(let c):
                    log("From \(r.from) icmp_seq=\(seq) Destination unreachable (code \(c))")
                case .other(let t):
                    log("From \(r.from) icmp_seq=\(seq) ICMP type \(t)")
                }
            } else if !cancel.isCancelled {
                log("Request timeout for icmp_seq \(seq)")
            }
            stats(st)
            if i < n - 1 { sleepSliced(until: start + interval, cancel: cancel) }
        }
        log("--- \(host) ping statistics ---")
        log(st.summaryLine)
        return st
    }

    static func sleepSliced(until t: Double, cancel: NetCancelFlag) {
        while !cancel.isCancelled {
            let rem = t - netNow()
            if rem <= 0 { return }
            usleep(useconds_t(min(rem, 0.2) * 1_000_000))
        }
    }
}

// MARK: - Traceroute

struct TraceHop: Identifiable, Equatable {
    var id: Int { ttl }
    var ttl: Int
    var address: String?
    var name: String?
    var rtts: [Double?]
    var reachedDestination = false
}

enum NetTraceroute {
    // swiftlint:disable:next function_parameter_count - one argument per command-line flag
    static func run(host: String, maxHops: Int, probesPerHop: Int, timeout: Double, resolveNames: Bool,
                    preferIPv6: Bool, cancel: NetCancelFlag, log: @escaping (String) -> Void,
                    hop: @escaping (TraceHop) -> Void) {
        let resolved: NetResolver.Result
        do { resolved = try NetResolver.resolve(host, family: preferIPv6 ? AF_INET6 : AF_INET) } catch {
            if let any = try? NetResolver.resolve(host) {
                resolved = any
            } else {
                log("traceroute: \(error.localizedDescription)")
                return
            }
        }
        guard let dst = resolved.addresses.first else { return }
        let probe: ICMPProbe
        do { probe = try ICMPProbe(destination: dst) } catch {
            log("traceroute: \(error.localizedDescription)")
            return
        }
        probe.payloadSize = 32
        if !probe.setTTL(1) {
            log("traceroute: this OS refused to set IP_TTL on an unprivileged ICMP socket (errno \(errno)). Traceroute is not possible here without raw sockets.")
            return
        }
        log("traceroute to \(host) (\(dst.text)), \(maxHops) hops max, ICMP echo, \(probesPerHop) probes/hop")
        var seq: UInt16 = 0
        var sawTimeExceeded = false
        var reached = false
        var silentStreak = 0
        for ttl in 1...max(1, min(maxHops, 64)) {
            if cancel.isCancelled { break }
            probe.setTTL(ttl)
            var h = TraceHop(ttl: ttl, address: nil, name: nil, rtts: [])
            for _ in 0..<max(1, min(probesPerHop, 5)) {
                if cancel.isCancelled { break }
                seq &+= 1
                do { try probe.send(seq: seq) } catch {
                    log("\(ttl)  send failed: \(error.localizedDescription)")
                    h.rtts.append(nil)
                    continue
                }
                if let r = probe.receive(seq: seq, timeout: timeout, cancel: cancel) {
                    h.rtts.append(r.rttMs)
                    if h.address == nil { h.address = r.from }
                    switch r.kind {
                    case .timeExceeded: sawTimeExceeded = true
                    case .echoReply: h.reachedDestination = true
                    case .unreachable: h.reachedDestination = true
                    case .other: break
                    }
                    if resolveNames, h.name == nil, let a = r.fromAddress { h.name = a.reverseName() }
                } else {
                    h.rtts.append(nil)
                }
            }
            let times = h.rtts.map { $0.map { "\(fmtMs($0)) ms" } ?? "*" }.joined(separator: "  ")
            let who = h.address.map { a in h.name.map { "\($0) (\(a))" } ?? a } ?? ""
            log(String(format: "%2d  ", ttl) + (who.isEmpty ? "" : who + "  ") + times)
            hop(h)
            silentStreak = h.address == nil ? silentStreak + 1 : 0
            if h.reachedDestination { reached = true; break }
            if silentStreak >= 6 {
                log("Stopping: 6 consecutive silent hops.")
                break
            }
        }
        if cancel.isCancelled { log("Cancelled."); return }
        if reached && !sawTimeExceeded {
            log("Note: the destination answered but no router returned ICMP time-exceeded. Either every hop filters ICMP, or this iOS build does not deliver time-exceeded messages to unprivileged ICMP sockets — intermediate hops can't be shown.")
        } else if !reached && !sawTimeExceeded {
            log("No ICMP replies at all — the network may block ICMP, or iOS isn't delivering ICMP errors to this socket.")
        }
    }
}

// MARK: - DNS (hand-built wire format over UDP, TCP fallback)

enum DNSType: UInt16, CaseIterable, Identifiable {
    case a = 1, ns = 2, cname = 5, soa = 6, ptr = 12, mx = 15, txt = 16, aaaa = 28, srv = 33, ds = 43, dnskey = 48, svcb = 64, https = 65, caa = 257, any = 255
    var id: UInt16 { rawValue }
    var label: String {
        switch self {
        case .a: return "A"; case .ns: return "NS"; case .cname: return "CNAME"; case .soa: return "SOA"
        case .ptr: return "PTR"; case .mx: return "MX"; case .txt: return "TXT"; case .aaaa: return "AAAA"
        case .srv: return "SRV"; case .svcb: return "SVCB"; case .https: return "HTTPS"; case .caa: return "CAA"
        case .ds: return "DS"; case .dnskey: return "DNSKEY"; case .any: return "ANY"
        }
    }
    static func name(_ v: UInt16) -> String {
        if let t = DNSType(rawValue: v) { return t.label }
        if v == 41 { return "OPT" }
        if v == 46 { return "RRSIG" }
        return "TYPE\(v)"
    }
}

struct DNSRecord: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var type: UInt16
    var cls: UInt16
    var ttl: UInt32
    var data: String
    var typeName: String { DNSType.name(type) }
    var digLine: String { "\(name)\t\(ttl)\t\(cls == 1 ? "IN" : "CLASS\(cls)")\t\(typeName)\t\(data)" }
    static func == (a: DNSRecord, b: DNSRecord) -> Bool { a.id == b.id }
}

struct DNSResponse {
    var id: UInt16 = 0
    var flags: UInt16 = 0
    var questions = 0
    var answers: [DNSRecord] = []
    var authority: [DNSRecord] = []
    var additional: [DNSRecord] = []
    var elapsedMs: Double = 0
    var server = ""
    var transport = "UDP"
    var size = 0

    var rcode: Int { Int(flags & 0x000F) }
    var truncated: Bool { flags & 0x0200 != 0 }
    var rcodeName: String {
        ["NOERROR", "FORMERR", "SERVFAIL", "NXDOMAIN", "NOTIMP", "REFUSED", "YXDOMAIN", "YXRRSET", "NXRRSET", "NOTAUTH", "NOTZONE"]
            .indices.contains(rcode) ? ["NOERROR", "FORMERR", "SERVFAIL", "NXDOMAIN", "NOTIMP", "REFUSED", "YXDOMAIN", "YXRRSET", "NXRRSET", "NOTAUTH", "NOTZONE"][rcode] : "RCODE\(rcode)"
    }
    var flagNames: [String] {
        var f: [String] = []
        if flags & 0x8000 != 0 { f.append("qr") }
        if flags & 0x0400 != 0 { f.append("aa") }
        if flags & 0x0200 != 0 { f.append("tc") }
        if flags & 0x0100 != 0 { f.append("rd") }
        if flags & 0x0080 != 0 { f.append("ra") }
        if flags & 0x0020 != 0 { f.append("ad") }
        if flags & 0x0010 != 0 { f.append("cd") }
        return f
    }
}

enum DNSWire {
    static func buildQuery(name: String, type: UInt16, id: UInt16, recursionDesired: Bool = true, edns: Bool = true,
                           dnssecOK: Bool = false, checkingDisabled: Bool = false) -> [UInt8] {
        var b: [UInt8] = [UInt8(id >> 8), UInt8(id & 0xFF), recursionDesired ? 0x01 : 0x00, checkingDisabled ? 0x10 : 0x00,
                          0, 1, 0, 0, 0, 0, 0, edns ? 1 : 0]
        for label in name.split(separator: ".") where !label.isEmpty {
            let bytes = Array(label.utf8.prefix(63))
            b.append(UInt8(bytes.count))
            b.append(contentsOf: bytes)
        }
        b.append(0)
        b += [UInt8(type >> 8), UInt8(type & 0xFF), 0, 1]
        if edns { // OPT RR: root name, type 41, UDP payload 4096, no flags.
            b += [0, 0, 41, 0x10, 0x00, 0, 0, dnssecOK ? 0x80 : 0, 0, 0, 0]
        }
        return b
    }

    /// Reads a (possibly compressed) domain name. Guards against pointer loops.
    static func readName(_ b: [UInt8], _ offset: inout Int) throws -> String {
        var labels: [String] = []
        var pos = offset
        var jumped = false
        var hops = 0
        while true {
            guard pos < b.count else { throw NetError.malformed("name past end") }
            let len = Int(b[pos])
            if len == 0 { pos += 1; break }
            if len & 0xC0 == 0xC0 {
                guard pos + 1 < b.count else { throw NetError.malformed("bad pointer") }
                let ptr = (len & 0x3F) << 8 | Int(b[pos + 1])
                if !jumped { offset = pos + 2 }
                jumped = true
                hops += 1
                guard hops < 64, ptr < b.count else { throw NetError.malformed("pointer loop") }
                pos = ptr
                continue
            }
            guard pos + 1 + len <= b.count else { throw NetError.malformed("label past end") }
            labels.append(String(decoding: b[(pos + 1)..<(pos + 1 + len)], as: UTF8.self))
            pos += 1 + len
            guard labels.count < 128 else { throw NetError.malformed("too many labels") }
        }
        if !jumped { offset = pos }
        return labels.isEmpty ? "." : labels.joined(separator: ".") + "."
    }

    static func parse(_ b: [UInt8]) throws -> DNSResponse {
        guard b.count >= 12 else { throw NetError.malformed("short header") }
        var r = DNSResponse()
        r.id = be16(b, 0)
        r.flags = be16(b, 2)
        r.questions = Int(be16(b, 4))
        let an = Int(be16(b, 6)), ns = Int(be16(b, 8)), ar = Int(be16(b, 10))
        r.size = b.count
        var off = 12
        for _ in 0..<r.questions {
            _ = try readName(b, &off)
            off += 4
        }
        func readRR() throws -> DNSRecord {
            let name = try readName(b, &off)
            guard off + 10 <= b.count else { throw NetError.malformed("RR header") }
            let type = be16(b, off), cls = be16(b, off + 2), ttl = be32(b, off + 4), rdlen = Int(be16(b, off + 8))
            off += 10
            guard off + rdlen <= b.count else { throw NetError.malformed("rdata") }
            let data = (try? formatRData(b, type: type, start: off, length: rdlen)) ?? hex(Array(b[off..<(off + rdlen)]))
            off += rdlen
            if type == 41 {
                return DNSRecord(name: ".", type: 41, cls: cls, ttl: ttl, data: "EDNS udp=\(cls) ver=\((ttl >> 16) & 0xFF)\(ttl & 0x8000 != 0 ? " do" : "")")
            }
            return DNSRecord(name: name, type: type, cls: cls, ttl: ttl, data: data)
        }
        for _ in 0..<an { r.answers.append(try readRR()) }
        for _ in 0..<ns { if let rr = try? readRR() { r.authority.append(rr) } else { break } }
        for _ in 0..<ar { if let rr = try? readRR() { r.additional.append(rr) } else { break } }
        return r
    }

    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    static func ip(_ b: [UInt8], _ start: Int, v6: Bool) -> String {
        let n = v6 ? 16 : 4
        guard start + n <= b.count else { return "?" }
        var out = [CChar](repeating: 0, count: 64)
        let slice = Array(b[start..<(start + n)])
        _ = slice.withUnsafeBytes { inet_ntop(v6 ? AF_INET6 : AF_INET, $0.baseAddress, &out, socklen_t(out.count)) }
        return String(decoding: out.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func formatRData(_ b: [UInt8], type: UInt16, start: Int, length: Int) throws -> String {
        let end = start + length
        var o = start
        switch type {
        case 1: return length == 4 ? ip(b, start, v6: false) : hex(Array(b[start..<end]))
        case 28: return length == 16 ? ip(b, start, v6: true) : hex(Array(b[start..<end]))
        case 2, 5, 12: return try readName(b, &o)
        case 15:
            guard length >= 3 else { throw NetError.malformed("MX") }
            let pref = be16(b, o); o += 2
            return "\(pref) \(try readName(b, &o))"
        case 16:
            var parts: [String] = []
            while o < end {
                let l = Int(b[o]); o += 1
                guard o + l <= end else { break }
                parts.append("\"" + String(decoding: b[o..<(o + l)], as: UTF8.self) + "\"")
                o += l
            }
            return parts.joined(separator: " ")
        case 6:
            let mname = try readName(b, &o)
            let rname = try readName(b, &o)
            guard o + 20 <= b.count else { throw NetError.malformed("SOA") }
            return "\(mname) \(rname) \(be32(b, o)) \(be32(b, o + 4)) \(be32(b, o + 8)) \(be32(b, o + 12)) \(be32(b, o + 16))"
        case 33:
            guard length >= 7 else { throw NetError.malformed("SRV") }
            let prio = be16(b, o), weight = be16(b, o + 2), port = be16(b, o + 4); o += 6
            return "\(prio) \(weight) \(port) \(try readName(b, &o))"
        case 257:
            guard length >= 2 else { throw NetError.malformed("CAA") }
            let flags = b[o], tagLen = Int(b[o + 1]); o += 2
            guard o + tagLen <= end else { throw NetError.malformed("CAA tag") }
            let tag = String(decoding: b[o..<(o + tagLen)], as: UTF8.self); o += tagLen
            return "\(flags) \(tag) \"\(String(decoding: b[o..<end], as: UTF8.self))\""
        case 64, 65:
            guard length >= 3 else { throw NetError.malformed("SVCB") }
            let prio = be16(b, o); o += 2
            let target = try readName(b, &o)
            var params: [String] = []
            while o + 4 <= end {
                let key = be16(b, o), len = Int(be16(b, o + 2)); o += 4
                guard o + len <= end else { break }
                let v = Array(b[o..<(o + len)]); o += len
                switch key {
                case 1:
                    var alpn: [String] = []; var i = 0
                    while i < v.count { let l = Int(v[i]); i += 1; if i + l <= v.count { alpn.append(String(decoding: v[i..<(i + l)], as: UTF8.self)) }; i += l }
                    params.append("alpn=\(alpn.joined(separator: ","))")
                case 2: params.append("no-default-alpn")
                case 3 where v.count == 2: params.append("port=\(be16(v, 0))")
                case 4: params.append("ipv4hint=" + stride(from: 0, to: v.count - 3, by: 4).map { ip(v, $0, v6: false) }.joined(separator: ","))
                case 5: params.append("ech=\(Data(v).base64EncodedString().prefix(24))…")
                case 6: params.append("ipv6hint=" + stride(from: 0, to: v.count - 15, by: 16).map { ip(v, $0, v6: true) }.joined(separator: ","))
                default: params.append("key\(key)=\(hex(v))")
                }
            }
            return "\(prio) \(target)" + (params.isEmpty ? "" : " " + params.joined(separator: " "))
        default:
            return hex(Array(b[start..<end]))
        }
    }

    /// in-addr.arpa / ip6.arpa name for a PTR lookup, or nil if `ip` isn't an address.
    static func reverseName(for ip: String) -> String? {
        var a4 = in_addr()
        if inet_pton(AF_INET, ip, &a4) == 1 {
            return ip.split(separator: ".").reversed().joined(separator: ".") + ".in-addr.arpa"
        }
        var a6 = in6_addr()
        if inet_pton(AF_INET6, ip, &a6) == 1 {
            let bytes = withUnsafeBytes(of: &a6) { Array($0) }
            let nibbles = bytes.flatMap { [String($0 >> 4, radix: 16), String($0 & 0x0F, radix: 16)] }
            return nibbles.reversed().joined(separator: ".") + ".ip6.arpa"
        }
        return nil
    }
}

enum DNSClient {
    static func query(server: String, port: UInt16 = 53, name: String, type: UInt16, timeout: Double,
                      cancel: NetCancelFlag, recursionDesired: Bool = true, dnssecOK: Bool = false,
                      checkingDisabled: Bool = false) throws -> DNSResponse {
        let srv = try NetResolver.resolve(server, numericOnly: NetResolver.isIPLiteral(server))
        guard let addr = srv.addresses.first?.withPort(port) else { throw NetError.resolve(server) }
        let id = UInt16.random(in: 0...0xFFFF)
        let q = DNSWire.buildQuery(name: name, type: type, id: id, recursionDesired: recursionDesired,
                                   dnssecOK: dnssecOK, checkingDisabled: checkingDisabled)
        let t0 = netNow()
        var bytes = try udpExchange(addr, q, id: id, timeout: timeout, cancel: cancel)
        var transport = "UDP"
        var resp = try DNSWire.parse(bytes)
        if resp.truncated {
            if let tcp = try? tcpExchange(addr, q, timeout: timeout, cancel: cancel) {
                bytes = tcp
                resp = try DNSWire.parse(bytes)
                transport = "TCP (UDP answer was truncated)"
            } else {
                transport = "UDP (truncated; TCP retry failed)"
            }
        }
        resp.elapsedMs = (netNow() - t0) * 1000
        resp.server = "\(addr.text)#\(port)"
        resp.transport = transport
        return resp
    }

    private static func waitReadable(_ fd: Int32, events: Int16, deadline: Double, cancel: NetCancelFlag) throws {
        while true {
            if cancel.isCancelled { throw NetError.cancelled }
            let rem = deadline - netNow()
            if rem <= 0 { throw NetError.timeout }
            var pfd = pollfd(fd: fd, events: events, revents: 0)
            let r = poll(&pfd, 1, Int32(min(rem, 0.25) * 1000) + 1)
            if r > 0 { return }
            if r < 0 && errno != EINTR { throw NetError.posix("poll") }
        }
    }

    private static func udpExchange(_ addr: NetAddress, _ q: [UInt8], id: UInt16, timeout: Double, cancel: NetCancelFlag) throws -> [UInt8] {
        let fd = socket(addr.family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw NetError.posix("socket(UDP)") }
        defer { close(fd) }
        var dst = addr.storage
        let sent = withUnsafePointer(to: &dst) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, q, q.count, 0, $0, addr.length) }
        }
        guard sent == q.count else { throw NetError.posix("sendto") }
        let deadline = netNow() + timeout
        var buf = [UInt8](repeating: 0, count: 65535)
        while true {
            try waitReadable(fd, events: Int16(POLLIN), deadline: deadline, cancel: cancel)
            let n = recv(fd, &buf, buf.count, 0)
            if n < 0 { throw NetError.posix("recv") }
            if n >= 12, be16(buf, 0) == id { return Array(buf[0..<n]) }
        }
    }

    private static func tcpExchange(_ addr: NetAddress, _ q: [UInt8], timeout: Double, cancel: NetCancelFlag) throws -> [UInt8] {
        let fd = socket(addr.family, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw NetError.posix("socket(TCP)") }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let deadline = netNow() + timeout
        try tcpConnect(fd, addr, deadline: deadline, cancel: cancel)
        let framed = [UInt8(q.count >> 8), UInt8(q.count & 0xFF)] + q
        guard send(fd, framed, framed.count, 0) == framed.count else { throw NetError.posix("send") }
        var out: [UInt8] = []
        var buf = [UInt8](repeating: 0, count: 65535)
        while true {
            try waitReadable(fd, events: Int16(POLLIN), deadline: deadline, cancel: cancel)
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            out += buf[0..<n]
            if out.count >= 2, out.count >= 2 + Int(be16(out, 0)) { break }
        }
        guard out.count >= 2 else { throw NetError.malformed("empty TCP answer") }
        return Array(out[2..<min(out.count, 2 + Int(be16(out, 0)))])
    }

    /// Non-blocking connect with deadline; leaves the socket non-blocking.
    static func tcpConnect(_ fd: Int32, _ addr: NetAddress, deadline: Double, cancel: NetCancelFlag) throws {
        let fl = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
        var dst = addr.storage
        let rc = withUnsafePointer(to: &dst) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, addr.length) }
        }
        if rc != 0 && errno != EINPROGRESS { throw NetError.posix("connect") }
        if rc != 0 {
            try waitReadable(fd, events: Int16(POLLOUT), deadline: deadline, cancel: cancel)
            var err: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
            if err != 0 { throw NetError.posix("connect", err) }
        }
    }

    static func digText(_ r: DNSResponse, name: String, type: String) -> [String] {
        var l: [String] = []
        l.append(";; ->>HEADER<<- opcode: QUERY, status: \(r.rcodeName), id: \(r.id)")
        l.append(";; flags: \(r.flagNames.joined(separator: " ")); QUERY: \(r.questions), ANSWER: \(r.answers.count), AUTHORITY: \(r.authority.count), ADDITIONAL: \(r.additional.count)")
        l.append(";; QUESTION SECTION:")
        l.append(";\(name.hasSuffix(".") ? name : name + ".")\t\tIN\t\(type)")
        for (title, recs) in [("ANSWER", r.answers), ("AUTHORITY", r.authority), ("ADDITIONAL", r.additional)] where !recs.isEmpty {
            l.append("")
            l.append(";; \(title) SECTION:")
            l += recs.map(\.digLine)
        }
        l.append("")
        l.append(";; Query time: \(fmtMs(r.elapsedMs)) msec")
        l.append(";; SERVER: \(r.server) (\(r.transport))")
        l.append(";; WHEN: \(Date().formatted(date: .abbreviated, time: .standard))")
        l.append(";; MSG SIZE  rcvd: \(r.size)")
        return l
    }
}

/// DNS-over-HTTPS (Cloudflare JSON API). Third-party call — user-initiated only.
enum DoHClient {
    static func query(name: String, type: String) async throws -> [String] {
        var c = URLComponents(string: "https://cloudflare-dns.com/dns-query")
        c?.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "type", value: type)]
        guard let url = c?.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let t0 = netNow()
        let (data, resp) = try await session.data(for: req)
        let ms = (netNow() - t0) * 1000
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
        var out: [String] = [";; DoH \(url.host ?? "") → HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"]
        let status = (obj["Status"] as? Int) ?? -1
        let rc = ["NOERROR", "FORMERR", "SERVFAIL", "NXDOMAIN", "NOTIMP", "REFUSED"]
        let flags = ["TC", "RD", "RA", "AD", "CD"].filter { (obj[$0] as? Bool) == true }.map { $0.lowercased() }
        out.append(";; status: \(rc.indices.contains(status) ? rc[status] : "\(status)"), flags: \(flags.joined(separator: " "))")
        for (key, title) in [("Answer", "ANSWER"), ("Authority", "AUTHORITY")] {
            guard let arr = obj[key] as? [[String: Any]], !arr.isEmpty else { continue }
            out.append("")
            out.append(";; \(title) SECTION:")
            for a in arr {
                let t = (a["type"] as? Int).map { DNSType.name(UInt16(clamping: $0)) } ?? "?"
                out.append("\(a["name"] ?? "?")\t\(a["TTL"] ?? "?")\tIN\t\(t)\t\(a["data"] ?? "")")
            }
        }
        if let comment = obj["Comment"] { out.append(";; \(comment)") }
        out.append("")
        out.append(";; Round trip (HTTPS, incl. TLS): \(fmtMs(ms)) msec")
        return out
    }
}

// MARK: - TCP port check (Network.framework)

enum PortCheckResult: Equatable {
    case open(ms: Double)
    case closed(String)
    case timeout
    var label: String {
        switch self {
        case .open(let ms): return "open  (\(fmtMs(ms)) ms)"
        case .closed(let why): return "closed (\(why))"
        case .timeout: return "filtered / no answer (timeout)"
        }
    }
}

enum NetPortCheck {
    static func check(host: String, port: UInt16, timeout: Double) async -> PortCheckResult {
        guard let p = Network.NWEndpoint.Port(rawValue: port) else { return .closed("bad port") }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = Int(max(1, timeout.rounded(.up)))
        let conn = NWConnection(host: Network.NWEndpoint.Host(host), port: p, using: NWParameters(tls: nil, tcp: tcp))
        let t0 = netNow()
        return await withCheckedContinuation { cont in
            let once = NetOnce()
            let finish: @Sendable (PortCheckResult) -> Void = { r in
                guard once.claim() else { return }
                conn.cancel()
                cont.resume(returning: r)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.open(ms: (netNow() - t0) * 1000))
                case .failed(let e), .waiting(let e):
                    if case .posix(let code) = e {
                        switch code {
                        case .ECONNREFUSED: finish(.closed("refused — host is up"))
                        case .ETIMEDOUT: finish(.timeout)
                        default: finish(.closed(e.debugDescription))
                        }
                    } else { finish(.closed(e.debugDescription)) }
                default: break
                }
            }
            conn.start(queue: NetQueues.nw)
            NetQueues.nw.asyncAfter(deadline: .now() + timeout) { finish(.timeout) }
        }
    }

    static let wellKnown: [UInt16: String] = [21: "ftp", 22: "ssh", 23: "telnet", 25: "smtp", 53: "dns", 80: "http",
        110: "pop3", 143: "imap", 443: "https", 445: "smb", 548: "afp", 587: "submission", 853: "dns-over-tls",
        993: "imaps", 995: "pop3s", 1883: "mqtt", 3306: "mysql", 3389: "rdp", 5000: "upnp/airplay", 5432: "postgres",
        5900: "vnc", 6379: "redis", 7000: "airplay", 8008: "http-alt", 8080: "http-alt", 8443: "https-alt", 8883: "mqtts", 62078: "iphone-sync"]

    static func parsePorts(_ s: String) -> [UInt16] {
        var out: [UInt16] = []
        for part in s.split(whereSeparator: { $0 == "," || $0 == " " }) {
            let bits = part.split(separator: "-")
            if bits.count == 2, let a = UInt16(bits[0]), let b = UInt16(bits[1]), a <= b {
                // In Int, because a + 63 does not fit in UInt16 near port 65535.
                for p in Int(a)...min(Int(b), Int(a) + 63) where p > 0 { out.append(UInt16(p)) }
            } else if let p = UInt16(part), p > 0 {
                out.append(p)
            }
            if out.count >= 64 { break }
        }
        return Array(NSOrderedSet(array: out).compactMap { $0 as? UInt16 }.prefix(64))
    }
}

// MARK: - HTTP(S) probe (URLSessionTaskMetrics)

private final class MetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    var metrics: URLSessionTaskMetrics?
    var redirects: [String] = []
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        self.metrics = metrics
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects.append("\(response.statusCode) → \(request.url?.absoluteString ?? "?")")
        completionHandler(request)
    }
}

enum NetHTTPProbe {
    static func tlsName(_ n: tls_protocol_version_t?) -> String {
        guard let v = n?.rawValue else { return "—" }
        switch v {
        case 0x0301: return "TLS 1.0"
        case 0x0302: return "TLS 1.1"
        case 0x0303: return "TLS 1.2"
        case 0x0304: return "TLS 1.3"
        default: return String(format: "0x%04x", v)
        }
    }

    static func run(urlString: String, method: String) async -> [String] {
        var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), url.host != nil else { return ["Invalid URL: \(urlString)"] }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.httpMethod = method
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        let collector = MetricsCollector()
        let session = URLSession(configuration: cfg, delegate: collector, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var out: [String] = ["\(method) \(url.absoluteString)"]
        let t0 = netNow()
        do {
            let (data, resp) = try await session.data(for: req)
            let total = (netNow() - t0) * 1000
            guard let http = resp as? HTTPURLResponse else { return out + ["Non-HTTP response"] }
            out.append("HTTP \(http.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: http.statusCode))  ·  \(data.count) bytes  ·  \(fmtMs(total)) ms total")
            for r in collector.redirects { out.append("redirect: \(r)") }
            if let m = collector.metrics {
                for (i, t) in m.transactionMetrics.enumerated() {
                    out.append("")
                    out.append("— transaction \(i + 1): \(t.request.url?.host ?? "?") —")
                    out.append("protocol: \(t.networkProtocolName ?? "?")  fetch: \(fetchType(t.resourceFetchType))")
                    out.append("remote: \(t.remoteAddress ?? "?"):\(t.remotePort.map { "\($0)" } ?? "?")  local: \(t.localAddress ?? "?")")
                    out.append("TLS: \(tlsName(t.negotiatedTLSProtocolVersion))  cipher: \(t.negotiatedTLSCipherSuite.map { String(format: "0x%04x", $0.rawValue) } ?? "—")")
                    var flags: [String] = []
                    if t.isReusedConnection { flags.append("reused") }
                    if t.isProxyConnection { flags.append("proxy / Private Relay") }
                    if t.isCellular { flags.append("cellular") }
                    if t.isExpensive { flags.append("expensive") }
                    if t.isConstrained { flags.append("low-data") }
                    if t.isMultipath { flags.append("multipath") }
                    if !flags.isEmpty { out.append("flags: " + flags.joined(separator: ", ")) }
                    func span(_ a: Date?, _ b: Date?) -> String {
                        guard let a, let b else { return "—" }
                        return fmtMs(b.timeIntervalSince(a) * 1000) + " ms"
                    }
                    out.append("DNS \(span(t.domainLookupStartDate, t.domainLookupEndDate))  ·  TCP \(span(t.connectStartDate, t.secureConnectionStartDate ?? t.connectEndDate))  ·  TLS \(span(t.secureConnectionStartDate, t.secureConnectionEndDate))")
                    out.append("request→first byte \(span(t.requestStartDate, t.responseStartDate))  ·  download \(span(t.responseStartDate, t.responseEndDate))")
                }
            }
            out.append("")
            out.append("— response headers —")
            for (k, v) in http.allHeaderFields.map({ ("\($0.key)", "\($0.value)") }).sorted(by: { $0.0.lowercased() < $1.0.lowercased() }) {
                out.append("\(k): \(v)")
            }
        } catch {
            let ns = error as NSError
            out.append("Error: \(error.localizedDescription) (\(ns.domain) \(ns.code))")
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
                out.append("App Transport Security blocks plain http:// in this app. Use https://, or the Port tool to test reachability.")
            }
        }
        return out
    }

    private static func fetchType(_ t: URLSessionTaskMetrics.ResourceFetchType) -> String {
        switch t {
        case .networkLoad: return "network"
        case .serverPush: return "server push"
        case .localCache: return "cache"
        default: return "unknown"
        }
    }
}

// MARK: - Bonjour / mDNS LAN browser

struct BonjourService: Identifiable, Hashable {
    var id: String { "\(name)|\(type)|\(domain)" }
    var name: String
    var type: String
    var domain: String
    var interfaces: [String]
    var txt: [String: String]
    var endpoint: Network.NWEndpoint
    static func == (a: BonjourService, b: BonjourService) -> Bool { a.id == b.id && a.interfaces == b.interfaces && a.txt == b.txt }
    func hash(into h: inout Hasher) { h.combine(id) }
}

@MainActor
final class BonjourBrowserModel: ObservableObject {
    @Published private(set) var services: [BonjourService] = []
    @Published private(set) var isBrowsing = false
    @Published private(set) var status = "Idle"
    @Published private(set) var resolved: [String: String] = [:]
    @Published private(set) var errors: [String] = []

    private var browsers: [NWBrowser] = []
    private var byType: [String: [BonjourService]] = [:]

    /// Service types declared in Info.plist `NSBonjourServices` (iOS only lets us browse those).
    static var declaredTypes: [String] {
        (Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String]) ?? ["_http._tcp"]
    }

    func start() {
        stop()
        isBrowsing = true
        errors = []
        byType = [:]
        services = []
        status = L("Browsing \(Self.declaredTypes.count) service types…")
        for type in Self.declaredTypes {
            let params = NWParameters()
            params.includePeerToPeer = false
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: params)
            browser.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.handle(state: state, type: type) }
            }
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let list: [BonjourService] = results.compactMap { r in
                    guard case let .service(name, t, domain, _) = r.endpoint else { return nil }
                    var txt: [String: String] = [:]
                    if case let .bonjour(rec) = r.metadata {
                        for (k, v) in rec.dictionary { txt[k] = v }
                    }
                    return BonjourService(name: name, type: t, domain: domain,
                                          interfaces: r.interfaces.map(\.name), txt: txt, endpoint: r.endpoint)
                }
                Task { @MainActor in self?.update(type: type, list: list) }
            }
            browser.start(queue: NetQueues.nw)
            browsers.append(browser)
        }
    }

    func stop() {
        browsers.forEach { $0.cancel() }
        browsers = []
        if isBrowsing { status = L("Stopped — \(services.count) service(s)") }
        isBrowsing = false
    }

    private func handle(state: NWBrowser.State, type: String) {
        switch state {
        case .failed(let e), .waiting(let e):
            let msg = "\(type): \(e.debugDescription)"
            if !errors.contains(msg) { errors.append(msg) }
            if case .dns(let code) = e, code == -65570 { // kDNSServiceErr_PolicyDenied
                status = "Local Network access denied — enable it in Settings › Privacy & Security › Local Network."
            }
        case .ready:
            if errors.isEmpty { status = L("Browsing \(browsers.count) service types…") }
        default: break
        }
    }

    private func update(type: String, list: [BonjourService]) {
        byType[type] = list
        services = byType.values.flatMap { $0 }.sorted { ($0.type, $0.name) < ($1.type, $1.name) }
    }

    /// Resolves a service to an address by briefly connecting to it (no data is sent).
    func resolve(_ s: BonjourService) {
        guard resolved[s.id] == nil else { return }
        resolved[s.id] = "resolving…"
        let conn = NWConnection(to: s.endpoint, using: s.type.hasSuffix("_udp") ? .udp : .tcp)
        let id = s.id
        let once = NetOnce()
        let finish: @Sendable (String) -> Void = { [weak self] text in
            guard once.claim() else { return }
            conn.cancel()
            Task { @MainActor in self?.resolved[id] = text }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if case let .hostPort(host, port)? = conn.currentPath?.remoteEndpoint {
                    finish("\(host):\(port)")
                } else { finish("connected (address hidden)") }
            case .failed(let e): finish(L("failed: \(e.debugDescription)"))
            default: break
            }
        }
        conn.start(queue: NetQueues.nw)
        NetQueues.nw.asyncAfter(deadline: .now() + 5) { finish("timeout") }
    }
}

// MARK: - Live network status engine (Network.NWPath + getifaddrs + VPN + proxy + DNS + Wi-Fi + cellular)

struct NetPathSnapshot: Equatable, Identifiable {
    var id: Date { date }
    var date = Date()
    var status = "unknown"
    var satisfied = false
    var unsatisfiedReason: String?
    var isExpensive = false
    var isConstrained = false
    var isUltraConstrained: Bool?
    var linkQuality: String?
    var supportsIPv4 = false
    var supportsIPv6 = false
    var supportsDNS = false
    var primaryType = "Disconnected"
    var interfaces: [String] = []
    var gateways: [String] = []
    var usesOther = false

    /// 0…3 score for the path-quality timeline (status + iOS 26 linkQuality when present).
    var qualityScore: Double {
        guard satisfied else { return 0 }
        switch linkQuality {
        case "minimal": return 1
        case "moderate": return 2
        case "good": return 3
        default: return isConstrained ? 2 : 3
        }
    }

    static func make(_ path: Network.NWPath) -> NetPathSnapshot {
        var s = NetPathSnapshot()
        switch path.status {
        case .satisfied: s.status = "satisfied"; s.satisfied = true
        case .unsatisfied: s.status = "unsatisfied"
        case .requiresConnection: s.status = "requires connection"
        @unknown default: s.status = "unknown"
        }
        if path.status != .satisfied {
            switch path.unsatisfiedReason {
            case .notAvailable: s.unsatisfiedReason = "no network available"
            case .cellularDenied: s.unsatisfiedReason = "cellular data denied for this app"
            case .wifiDenied: s.unsatisfiedReason = "Wi-Fi denied for this app"
            case .localNetworkDenied: s.unsatisfiedReason = "local network denied"
            case .vpnInactive: s.unsatisfiedReason = "required VPN is inactive"
            @unknown default: s.unsatisfiedReason = "unknown"
            }
        }
        s.isExpensive = path.isExpensive
        s.isConstrained = path.isConstrained
        if #available(iOS 26.0, macOS 26.0, *) {
            s.isUltraConstrained = path.isUltraConstrained
            switch path.linkQuality {
            case .minimal: s.linkQuality = "minimal"
            case .moderate: s.linkQuality = "moderate"
            case .good: s.linkQuality = "good"
            case .unknown: s.linkQuality = "unknown"
            @unknown default: s.linkQuality = "unknown"
            }
        }
        s.supportsIPv4 = path.supportsIPv4
        s.supportsIPv6 = path.supportsIPv6
        s.supportsDNS = path.supportsDNS
        s.interfaces = path.availableInterfaces.map { "\($0.name) · \(typeName($0.type)) · #\($0.index)" }
        s.gateways = path.gateways.map { ep in
            if case let .hostPort(host, _) = ep { return "\(host)" }
            return "\(ep)"
        }
        s.usesOther = path.usesInterfaceType(.other)
        if !s.satisfied { s.primaryType = "Disconnected" }
        else if path.usesInterfaceType(.wifi) { s.primaryType = "Wi-Fi" }
        else if path.usesInterfaceType(.cellular) { s.primaryType = "Cellular" }
        else if path.usesInterfaceType(.wiredEthernet) { s.primaryType = "Ethernet" }
        else { s.primaryType = "Other" }
        return s
    }

    static func typeName(_ t: NWInterface.InterfaceType) -> String {
        switch t {
        case .wifi: return "Wi-Fi"
        case .cellular: return "Cellular"
        case .wiredEthernet: return "Ethernet"
        case .loopback: return "Loopback"
        case .other: return "Other/virtual"
        @unknown default: return "Unknown"
        }
    }

    /// First IPv4 gateway (falls back to any gateway) — used as the surveyor's local target.
    var primaryGateway: String? {
        gateways.first { !$0.contains(":") } ?? gateways.first
    }
}

#if os(iOS)
struct WiFiInfo: Equatable {
    enum State: Equatable { case notFetched, notOnWiFi, needsLocation, unavailable, ok }
    var state: State = .notFetched
    var ssid: String?
    var bssid: String?
    var signalStrength: Double?
    var security: String?
    var fetchedAt: Date?
}

struct CellularServiceInfo: Identifiable, Equatable {
    var id: String
    var radioRaw: String
    var radio: String
    var generation: String
    var isDataService: Bool
}

struct CellularInfo: Equatable {
    var services: [CellularServiceInfo] = []
    var dataServiceIdentifier: String?
    var restrictedState = "unknown"
    var supportsEmbeddedSIM: Bool?
    var subscriberCount = 0

    static func friendly(_ rat: String) -> (name: String, gen: String) {
        switch rat {
        case CTRadioAccessTechnologyNR: return ("5G NR (standalone)", "5G")
        case CTRadioAccessTechnologyNRNSA: return ("5G NR NSA (LTE anchor)", "5G")
        case CTRadioAccessTechnologyLTE: return ("LTE", "4G")
        case CTRadioAccessTechnologyeHRPD: return ("eHRPD", "3G")
        case CTRadioAccessTechnologyHSDPA: return ("HSDPA", "3.5G")
        case CTRadioAccessTechnologyHSUPA: return ("HSUPA", "3.5G")
        case CTRadioAccessTechnologyWCDMA: return ("WCDMA / UMTS", "3G")
        case CTRadioAccessTechnologyCDMAEVDORev0: return ("CDMA EV-DO Rev 0", "3G")
        case CTRadioAccessTechnologyCDMAEVDORevA: return ("CDMA EV-DO Rev A", "3G")
        case CTRadioAccessTechnologyCDMAEVDORevB: return ("CDMA EV-DO Rev B", "3G")
        case CTRadioAccessTechnologyCDMA1x: return ("CDMA 1x", "2G")
        case CTRadioAccessTechnologyEdge: return ("EDGE", "2G")
        case CTRadioAccessTechnologyGPRS: return ("GPRS", "2G")
        default: return (rat.replacingOccurrences(of: "CTRadioAccessTechnology", with: ""), "?")
        }
    }
}

/// Single source of live network state. Owned by `ConnectivitySensorManager.netStatus`;
/// the Network detail view and toolbox observe it directly.
@MainActor
final class NetworkStatusEngine: NSObject, ObservableObject {
    @Published private(set) var path = NetPathSnapshot()
    @Published private(set) var pathHistory: [NetPathSnapshot] = []
    @Published private(set) var interfaces: [NetIfaceInfo] = []
    @Published private(set) var vpn = VPNAssessment()
    @Published private(set) var proxy = NetProxyInfo()
    /// nil = libresolv unavailable; [] = none reported.
    @Published private(set) var dnsServers: [String]?
    @Published private(set) var wifi = WiFiInfo()
    @Published private(set) var cellular = CellularInfo()
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var isRunning = false

    var onPathUpdate: ((NetPathSnapshot) -> Void)?
    var onWiFiUpdate: ((WiFiInfo) -> Void)?
    var onCellularUpdate: ((CellularInfo) -> Void)?

    private var monitor: NWPathMonitor?
    private let telephony = CTTelephonyNetworkInfo()
    private let cellularData = CTCellularData()
    private let locationManager = CLLocationManager()
    private var ratObserver: NSObjectProtocol?

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] p in
            let snap = NetPathSnapshot.make(p)
            Task { @MainActor in self?.apply(path: snap) }
        }
        m.start(queue: NetQueues.nw)
        monitor = m
        telephony.delegate = self
        locationManager.delegate = self
        ratObserver = NotificationCenter.default.addObserver(forName: .CTServiceRadioAccessTechnologyDidChange,
                                                             object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshCellular() }
        }
        cellularData.cellularDataRestrictionDidUpdateNotifier = { [weak self] _ in
            Task { @MainActor in self?.refreshCellular() }
        }
        refreshCellular()
        refresh()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        monitor?.cancel()
        monitor = nil
        if let o = ratObserver { NotificationCenter.default.removeObserver(o) }
        ratObserver = nil
        cellularData.cellularDataRestrictionDidUpdateNotifier = nil
        telephony.delegate = nil
    }

    /// Re-reads interfaces, proxy, resolvers, VPN heuristic and Wi-Fi (off-main for the C calls).
    func refresh() {
        let usesOther = path.usesOther
        Task {
            let (ifs, px, dns) = await netRunBlocking { (NetInterfaces.snapshot(), NetProxyInfo.current(), SystemDNS.servers()) }
            self.interfaces = ifs
            self.proxy = px
            self.dnsServers = dns
            self.vpn = VPNAssessment.assess(interfaces: ifs, proxy: px, pathUsesOther: usesOther)
            self.lastRefresh = Date()
        }
        refreshWiFi()
    }

    private func apply(path snap: NetPathSnapshot) {
        let changed = snap.primaryType != path.primaryType || snap.satisfied != path.satisfied || snap.interfaces != path.interfaces
        path = snap
        pathHistory.append(snap)
        if pathHistory.count > 120 { pathHistory.removeFirst(pathHistory.count - 120) }
        onPathUpdate?(snap)
        if changed || lastRefresh == nil { refresh() }
    }

    var locationAuthorized: Bool {
        let s = locationManager.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    func refreshWiFi() {
        guard path.primaryType == "Wi-Fi" || interfaces.contains(where: { $0.kind == .wifi && $0.isRunning && $0.hasRoutableAddress }) else {
            wifi = WiFiInfo(state: path.satisfied || !pathHistory.isEmpty ? .notOnWiFi : .notFetched)
            onWiFiUpdate?(wifi)
            return
        }
        guard locationAuthorized else {
            wifi = WiFiInfo(state: .needsLocation)
            onWiFiUpdate?(wifi)
            return
        }
        NEHotspotNetwork.fetchCurrent { [weak self] net in
            let info: WiFiInfo
            if let net {
                let sec: String
                switch net.securityType {
                case .open: sec = "Open"
                case .WEP: sec = "WEP"
                case .personal: sec = "WPA/WPA2/WPA3 Personal"
                case .enterprise: sec = "WPA/WPA2/WPA3 Enterprise"
                case .unknown: sec = "Unknown"
                @unknown default: sec = "Unknown"
                }
                info = WiFiInfo(state: .ok, ssid: net.ssid, bssid: net.bssid, signalStrength: net.signalStrength,
                                security: sec, fetchedAt: Date())
            } else {
                info = WiFiInfo(state: .unavailable, fetchedAt: Date())
            }
            Task { @MainActor in
                self?.wifi = info
                self?.onWiFiUpdate?(info)
            }
        }
    }

    func refreshCellular() {
        var c = CellularInfo()
        c.dataServiceIdentifier = telephony.dataServiceIdentifier
        let rats = telephony.serviceCurrentRadioAccessTechnology ?? [:]
        c.services = rats.keys.sorted().map { key in
            let raw = rats[key] ?? ""
            let f = CellularInfo.friendly(raw)
            return CellularServiceInfo(id: key, radioRaw: raw, radio: f.name, generation: f.gen,
                                       isDataService: key == c.dataServiceIdentifier)
        }
        switch cellularData.restrictedState {
        case .restricted: c.restrictedState = "restricted (cellular data off for this app)"
        case .notRestricted: c.restrictedState = "not restricted"
        case .restrictedStateUnknown: c.restrictedState = "unknown"
        @unknown default: c.restrictedState = "unknown"
        }
        c.supportsEmbeddedSIM = CTCellularPlanProvisioning().supportsEmbeddedSIM
        c.subscriberCount = CTSubscriberInfo.subscribers().count
        cellular = c
        onCellularUpdate?(c)
    }

    /// JSON-friendly dump for the raw inspector.
    var snapshotJSON: [String: Any] {
        [
            "path": [
                "status": path.status, "unsatisfiedReason": path.unsatisfiedReason as Any,
                "isExpensive": path.isExpensive, "isConstrained": path.isConstrained,
                "isUltraConstrained": path.isUltraConstrained as Any, "linkQuality": path.linkQuality as Any,
                "supportsIPv4": path.supportsIPv4, "supportsIPv6": path.supportsIPv6, "supportsDNS": path.supportsDNS,
                "availableInterfaces": path.interfaces, "gateways": path.gateways, "primaryType": path.primaryType,
            ],
            "interfaces": interfaces.map { i in
                ["name": i.name, "kind": i.kind.rawValue, "flags": i.flagSummary, "mtu": i.mtu as Any,
                 "rxBytes": i.rxBytes as Any, "txBytes": i.txBytes as Any,
                 "addresses": i.addresses.map { "\($0.family) \($0.address)\($0.netmask.map { " mask \($0)" } ?? "")" }]
            },
            "vpn": ["verdict": vpn.verdict.rawValue, "evidence": vpn.evidence, "tunnels": vpn.tunnelInterfaces],
            "proxy": proxy.raw,
            "dnsServers": dnsServers as Any,
            "wifi": ["ssid": wifi.ssid as Any, "bssid": wifi.bssid as Any, "signalStrength": wifi.signalStrength as Any,
                     "security": wifi.security as Any],
            "cellular": ["dataServiceIdentifier": cellular.dataServiceIdentifier as Any,
                         "services": cellular.services.map { ["id": $0.id, "rat": $0.radioRaw] },
                         "restrictedState": cellular.restrictedState,
                         "supportsEmbeddedSIM": cellular.supportsEmbeddedSIM as Any,
                         "subscribers": cellular.subscriberCount],
        ]
    }
}

extension NetworkStatusEngine: CLLocationManagerDelegate {
    /// SSID/BSSID need Location permission (owned by the GPS manager — never requested here);
    /// re-fetch as soon as the user grants it.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if self.isRunning { self.refreshWiFi() } }
    }
}

extension NetworkStatusEngine: CTTelephonyNetworkInfoDelegate {
    nonisolated func dataServiceIdentifierDidChange(_ identifier: String) {
        Task { @MainActor in self.refreshCellular() }
    }
}

// MARK: - Surveyor (rolling latency / jitter / loss + interface throughput)

struct SurveySample: Identifiable {
    let id = UUID()
    var t: Date
    var target: String
    var rtt: Double?
}

struct ThroughputSample: Identifiable {
    let id = UUID()
    var t: Date
    var link: String
    var kbps: Double
}

struct QualitySample: Identifiable {
    let id = UUID()
    var t: Date
    var score: Double
    var label: String
}

@MainActor
final class NetworkSurveyor: ObservableObject {
    @Published private(set) var samples: [SurveySample] = []
    @Published private(set) var throughput: [ThroughputSample] = []
    @Published private(set) var quality: [QualitySample] = []
    @Published private(set) var isRunning = false
    @Published private(set) var targets: [(label: String, host: String)] = []
    @Published private(set) var lastError: String?

    let window = 120
    private var task: Task<Void, Never>?
    private var cancel = NetCancelFlag()
    private var lastCounters: [String: (rx: UInt64, tx: UInt64, t: Double)] = [:]

    func stats(for label: String) -> PingStats {
        var s = PingStats()
        for x in samples where x.target == label {
            s.sent += 1
            if let r = x.rtt { s.received += 1; s.rtts.append(r) }
        }
        return s
    }

    func start(gateway: String?, publicTarget: String = "1.1.1.1", status: NetworkStatusEngine) {
        stop()
        samples = []; throughput = []; quality = []; lastError = nil; lastCounters = [:]
        var t: [(String, String)] = []
        if let g = gateway { t.append(("Gateway", g)) }
        t.append(("Internet", publicTarget))
        targets = t
        isRunning = true
        let flag = NetCancelFlag()
        cancel = flag
        let targetList = t
        task = Task { [weak self] in
            // One persistent ICMP socket per target (each with its own identifier).
            let probes: [(String, ICMPProbe?)] = await netRunBlocking {
                targetList.map { label, host in
                    let addr = ((try? NetResolver.resolve(host, family: AF_INET)) ?? (try? NetResolver.resolve(host)))?.addresses.first
                    return (label, addr.flatMap { try? ICMPProbe(destination: $0) })
                }
            }
            if probes.allSatisfy({ $0.1 == nil }) {
                self?.lastError = "Could not open an ICMP socket to any target."
            }
            var seq: UInt16 = 0
            while !flag.isCancelled && !Task.isCancelled {
                let tick = Date()
                seq &+= 1
                let s = seq
                let results: [(String, Double?)] = await withTaskGroup(of: (String, Double?).self) { group in
                    for (label, probe) in probes {
                        group.addTask {
                            await netRunBlocking {
                                guard let probe else { return (label, nil) }
                                do { try probe.send(seq: s) } catch { return (label, nil) }
                                let r = probe.receive(seq: s, timeout: 0.9, cancel: flag)
                                return (label, r?.kind == .echoReply ? r?.rttMs : nil)
                            }
                        }
                    }
                    var out: [(String, Double?)] = []
                    for await r in group { out.append(r) }
                    return out
                }
                if flag.isCancelled { break }
                let ifs = await netRunBlocking { NetInterfaces.snapshot() }
                guard let self else { break }
                self.record(results: results, at: tick, interfaces: ifs, path: status.path)
                let elapsed = Date().timeIntervalSince(tick)
                if elapsed < 1 { try? await Task.sleep(nanoseconds: UInt64((1 - elapsed) * 1_000_000_000)) }
            }
            withExtendedLifetime(probes) {}
        }
    }

    func stop() {
        cancel.cancel()
        task?.cancel()
        task = nil
        isRunning = false
    }

    private func record(results: [(String, Double?)], at t: Date, interfaces: [NetIfaceInfo], path: NetPathSnapshot) {
        for (label, rtt) in results { samples.append(SurveySample(t: t, target: label, rtt: rtt)) }
        let maxSamples = window * max(1, targets.count)
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }

        let now = netNow()
        var byLink: [String: (rx: UInt64, tx: UInt64)] = [:]
        for i in interfaces where i.isUp {
            let link: String
            switch i.kind {
            case .wifi: link = "Wi-Fi"
            case .cellular: link = "Cellular"
            case .vpn where i.hasRoutableAddress: link = "VPN"
            default: continue
            }
            let cur = byLink[link] ?? (0, 0)
            byLink[link] = (cur.rx &+ (i.rxBytes ?? 0), cur.tx &+ (i.txBytes ?? 0))
        }
        for (link, c) in byLink {
            if let prev = lastCounters[link], now > prev.t {
                // 32-bit kernel counters wrap; treat negative deltas as wrap-around.
                let drx = c.rx >= prev.rx ? c.rx - prev.rx : (c.rx &+ (1 << 32)) &- prev.rx
                let dtx = c.tx >= prev.tx ? c.tx - prev.tx : (c.tx &+ (1 << 32)) &- prev.tx
                let kbps = Double(drx + dtx) * 8 / 1000 / (now - prev.t)
                throughput.append(ThroughputSample(t: t, link: link, kbps: kbps))
            }
            lastCounters[link] = (c.rx, c.tx, now)
        }
        if throughput.count > window * 3 { throughput.removeFirst(throughput.count - window * 3) }

        quality.append(QualitySample(t: t, score: path.qualityScore,
                                     label: path.satisfied ? (path.linkQuality ?? path.primaryType) : "offline"))
        if quality.count > window { quality.removeFirst(quality.count - window) }
    }
}
#endif
