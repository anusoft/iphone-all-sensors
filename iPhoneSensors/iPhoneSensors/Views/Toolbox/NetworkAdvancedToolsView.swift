import SwiftUI
import UIKit

// MARK: - Advanced network tools (dig · netcat · UDP · WebSocket · SIP · Secure DNS · Router)

/// Tools that go beyond ping/trace/DNS/port/HTTP. They share the Network Toolbox's console runner.
enum NetAdvancedTool: String, CaseIterable, Identifiable {
    case dig = "Dig", secureDNS = "Secure DNS", netcat = "Netcat", udp = "UDP cat", websocket = "WebSocket",
         sip = "SIP", router = "Router"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dig: return "magnifyingglass"
        case .secureDNS: return "lock.shield"
        case .netcat: return "terminal"
        case .udp: return "paperplane"
        case .websocket: return "arrow.left.arrow.right"
        case .sip: return "phone.connection"
        case .router: return "wifi.router"
        }
    }
}

struct NetAdvancedToolView: View {
    let tool: NetAdvancedTool
    @ObservedObject var runner: NetToolRunner
    @ObservedObject var status: NetworkStatusEngine

    // Dig
    @State private var digName = "example.com"
    @State private var digType: DNSType = .a
    @State private var digServer = "1.1.1.1"
    @State private var digTrace = false
    @State private var digShort = false
    @State private var digNoRecurse = false
    @State private var digDNSSEC = false
    // Secure DNS
    @State private var sdName = "example.com"
    @State private var sdType: DNSType = .a
    @State private var sdProvider = SecureDNSProvider.all[0]
    @State private var sdTransport: SecureDNSTransport = .doh
    // Netcat
    @State private var ncHost = "example.com"
    @State private var ncPort = "80"
    @State private var ncTLS = false
    @State private var ncVerify = true
    @State private var ncPayload = "HEAD / HTTP/1.0\\r\\nHost: example.com\\r\\n\\r\\n"
    @State private var ncHex = false
    @State private var ncWait = 4.0
    @State private var ncListen = false
    @State private var ncListenPort = "9000"
    @State private var ncEcho = true
    // UDP
    @State private var udpHost = "time.cloudflare.com"
    @State private var udpPort = "123"
    @State private var udpPayload = "1b00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
    @State private var udpHex = true
    @State private var udpListen = false
    @State private var udpListenPort = "9000"
    // WebSocket
    @State private var wsURL = "wss://echo.websocket.org"
    @State private var wsMessage = "hello from All Sensors"
    @State private var wsPings = 3
    @State private var wsListen = 5.0
    @State private var wsProtocols = ""
    // SIP
    @State private var sipHost = "sip.example.com"
    @State private var sipPort = "5060"
    @State private var sipTransport: SIPProbe.Transport = .udp
    @State private var sipVerify = true
    // Router
    @State private var routerHost = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch tool {
            case .dig: dig
            case .secureDNS: secureDNS
            case .netcat: netcat
            case .udp: udpCat
            case .websocket: websocket
            case .sip: sip
            case .router: router
            }
            TBConsole(lines: runner.lines.isEmpty ? [L("Ready.")] : runner.lines)
        }
    }

    private func runStop(_ title: String, _ action: @escaping () -> Void) -> some View {
        TBButton(title: runner.isRunning ? L("Stop") : title,
                 icon: runner.isRunning ? "stop.fill" : "play.fill",
                 accent: runner.isRunning ? .red : TB.network) {
            if runner.isRunning { runner.stop() } else {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                runner.prepare(); action()
            }
        }
    }

    private func port(_ s: String) -> UInt16? { UInt16(s.trimmingCharacters(in: .whitespaces)) }

    // MARK: Dig

    private var dig: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: L("name (or IP for reverse lookup)"), text: $digName)
            AdaptiveCardGrid(minWidth: 154, spacing: 8) {
                Picker(L("Type"), selection: $digType) { ForEach(DNSType.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.menu).tint(TB.network)
                TBField(placeholder: L("@server"), text: $digServer, keyboard: .numbersAndPunctuation).frame(maxWidth: 180)
            }
            Toggle(L("+trace  (iterate from the root servers)"), isOn: $digTrace).font(.footnote).tint(TB.network)
            Toggle(L("+short  (answers only)"), isOn: $digShort).font(.footnote).tint(TB.network).disabled(digTrace)
            Toggle(L("+dnssec  (request DNSSEC records)"), isOn: $digDNSSEC).font(.footnote).tint(TB.network)
            Toggle(L("+norecurse  (RD flag off)"), isOn: $digNoRecurse).font(.footnote).tint(TB.network).disabled(digTrace)
            runStop("dig") {
                let name = digName, type = digType, trace = digTrace
                var server = digServer.trimmingCharacters(in: .whitespaces)
                if server.hasPrefix("@") { server.removeFirst() }
                if server.isEmpty { server = status.dnsServers?.first ?? "1.1.1.1" }
                let opts = DigTool.Options(recursionDesired: !digNoRecurse, dnssec: digDNSSEC, checkingDisabled: false, short: digShort)
                let log = runner.log
                runner.start { flag in
                    await netRunBlocking { DigTool.run(server: server, name: name, type: type, options: opts, trace: trace, cancel: flag, log: log) }
                }
            }
            Button(L("Use system DNS server")) { digServer = status.dnsServers?.first ?? digServer }
                .font(.caption.weight(.semibold)).frame(minHeight: 44).disabled(status.dnsServers?.first == nil)
            TBLimitNote(text: L("Raw DNS over UDP (TCP retry when truncated) written from scratch — no libresolv. A name server only answers if it is reachable from this network; +trace talks to the public root and TLD servers."), icon: "info.circle")
        }
    }

    // MARK: Secure DNS

    private var secureDNS: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: L("name"), text: $sdName)
            AdaptiveCardGrid(minWidth: 154, spacing: 8) {
                Picker(L("Type"), selection: $sdType) { ForEach(DNSType.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.menu).tint(TB.network)
                Picker(L("Provider"), selection: $sdProvider) { ForEach(SecureDNSProvider.all) { Text($0.name).tag($0) } }
                    .pickerStyle(.menu).tint(TB.network)
            }
            Picker(L("Transport"), selection: $sdTransport) { ForEach(SecureDNSTransport.allCases) { Text(LS($0.rawValue)).tag($0) } }
                .pickerStyle(.menu).tint(TB.network)
            AdaptiveCardGrid(minWidth: 142, spacing: 10) {
                runStop(L("Query")) {
                    let name = sdName.trimmingCharacters(in: .whitespaces), type = sdType, p = sdProvider, t = sdTransport
                    let log = runner.log
                    runner.start { flag in
                        log("; <<>> \(t.rawValue) @ \(p.name) \(name) \(type.label)")
                        let o = await SecureDNS.query(t, provider: p, name: name, type: type.rawValue, cancel: flag)
                        if let r = o.response { DNSClient.digText(r, name: name, type: type.label).forEach(log) }
                        else { log(";; \(o.error ?? "failed")") }
                    }
                }
                if !runner.isRunning {
                    TBButton(title: L("Compare all"), icon: "scalemass", accent: Color.white.opacity(0.75)) {
                        let name = sdName.trimmingCharacters(in: .whitespaces), type = sdType
                        runner.prepare()
                        let log = runner.log
                        runner.start { flag in
                            await SecureDNS.compare(name: name, type: type.rawValue, providers: SecureDNSProvider.all, cancel: flag, log: log)
                        }
                    }
                }
            }
            TBLimitNote(text: L("Sends the name you type to the chosen public resolver (Cloudflare, Google, Quad9 or AdGuard) — only when you tap. DoT = TLS on port 853, DoH = RFC 8484 over HTTPS, HTTP-DNS JSON = the resolver's JSON API (Cloudflare, Google)."), icon: "lock.shield")
        }
    }

    // MARK: Netcat

    private var netcat: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(L("Mode"), selection: $ncListen) { Text(L("Connect")).tag(false); Text(L("Listen")).tag(true) }
                .pickerStyle(.segmented)
            if ncListen {
                TBField(placeholder: L("local port"), text: $ncListenPort, keyboard: .numberPad)
                Toggle(L("Echo received data back"), isOn: $ncEcho).font(.footnote).tint(TB.network)
                Stepper(L("Listen for \(Int(ncWait)) s"), value: $ncWait, in: 5...120, step: 5).font(.footnote)
                runStop(L("Listen (TCP)")) {
                    guard let p = port(ncListenPort) else { runner.append(L("Invalid port.")); return }
                    let secs = ncWait, echo = ncEcho, log = runner.log
                    runner.start { flag in await NetListen.run(port: p, udp: false, seconds: secs, echo: echo, cancel: flag, log: log) }
                }
                TBLimitNote(text: L("Listens on this device only while the screen is open. iOS asks for Local Network access the first time something connects from your LAN."), icon: "info.circle")
            } else {
                HStack {
                    TBField(placeholder: L("host"), text: $ncHost)
                    TBField(placeholder: L("port"), text: $ncPort, keyboard: .numberPad).frame(maxWidth: 90)
                }
                Toggle(L("TLS (like openssl s_client)"), isOn: $ncTLS).font(.footnote).tint(TB.network)
                if ncTLS { Toggle(L("Verify certificate"), isOn: $ncVerify).font(.footnote).tint(TB.network) }
                Toggle(L("Payload is hex bytes"), isOn: $ncHex).font(.footnote).tint(TB.network)
                TextEditor(text: $ncPayload)
                    .font(TB.mono(12)).frame(minHeight: 70).scrollContentBackground(.hidden)
                    .padding(6).background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Stepper(L("Wait for reply: \(Int(ncWait)) s"), value: $ncWait, in: 1...60).font(.footnote)
                runStop(L("Connect & send")) {
                    guard let p = port(ncPort) else { runner.append(L("Invalid port.")); return }
                    let host = ncHost.trimmingCharacters(in: .whitespaces)
                    let data = NetCat.payload(text: ncPayload, hex: ncHex, appendCRLF: false)
                    let tls = ncTLS, verify = ncVerify, wait = ncWait, log = runner.log
                    runner.start { flag in await NetCat.run(host: host, port: p, tls: tls, verifyTLS: verify, payload: data, wait: wait, cancel: flag, log: log) }
                }
                TBLimitNote(text: L("Escapes in text mode: \\r \\n \\t \\xNN. One connection per run: it connects, sends the payload, then prints everything the server sends back."), icon: "info.circle")
            }
        }
    }

    // MARK: UDP

    private var udpCat: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(L("Mode"), selection: $udpListen) { Text(L("Send")).tag(false); Text(L("Listen")).tag(true) }
                .pickerStyle(.segmented)
            if udpListen {
                TBField(placeholder: L("local port"), text: $udpListenPort, keyboard: .numberPad)
                Stepper(L("Listen for \(Int(ncWait)) s"), value: $ncWait, in: 5...120, step: 5).font(.footnote)
                runStop(L("Listen (UDP)")) {
                    guard let p = port(udpListenPort) else { runner.append(L("Invalid port.")); return }
                    let secs = ncWait, log = runner.log
                    runner.start { flag in await NetListen.run(port: p, udp: true, seconds: secs, echo: false, cancel: flag, log: log) }
                }
            } else {
                HStack {
                    TBField(placeholder: L("host"), text: $udpHost)
                    TBField(placeholder: L("port"), text: $udpPort, keyboard: .numberPad).frame(maxWidth: 90)
                }
                Toggle(L("Payload is hex bytes"), isOn: $udpHex).font(.footnote).tint(TB.network)
                TextEditor(text: $udpPayload)
                    .font(TB.mono(12)).frame(minHeight: 70).scrollContentBackground(.hidden)
                    .padding(6).background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip(L("NTP query")) { udpHost = "time.cloudflare.com"; udpPort = "123"; udpHex = true
                            udpPayload = "1b" + String(repeating: "00", count: 47) }
                        chip(L("DNS (example.com A)")) { udpHost = "1.1.1.1"; udpPort = "53"; udpHex = true
                            udpPayload = "abcd01000001000000000000076578616d706c6503636f6d0000010001" }
                        chip(L("Text ping")) { udpHex = false; udpPayload = L("hello\\n") }
                    }
                }
                Stepper(L("Wait for replies: \(Int(ncWait)) s"), value: $ncWait, in: 1...30).font(.footnote)
                runStop(L("Send datagram")) {
                    guard let p = port(udpPort) else { runner.append(L("Invalid port.")); return }
                    let data = NetCat.payload(text: udpPayload, hex: udpHex, appendCRLF: false)
                    guard !data.isEmpty else { runner.append(L("Empty or invalid payload.")); return }
                    let host = udpHost.trimmingCharacters(in: .whitespaces), wait = ncWait, log = runner.log
                    runner.start { flag in await UDPCat.run(host: host, port: p, payload: data, wait: wait, cancel: flag, log: log) }
                }
                TBLimitNote(text: L("UDP has no handshake: “no reply” can mean a closed port, a firewall, or a server that ignores your payload. Broadcast and multicast are not available to apps without a restricted entitlement."), icon: "info.circle")
            }
        }
    }

    private func chip(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(LS(title)).font(.caption.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 44)
                .background(TB.panel, in: Capsule()).overlay(Capsule().strokeBorder(TB.stroke))
        }
        .buttonStyle(.plain).foregroundStyle(TB.network)
    }

    // MARK: WebSocket

    private var websocket: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: "wss://host/path", text: $wsURL)
            TBField(placeholder: L("subprotocols (comma separated, optional)"), text: $wsProtocols)
            TBField(placeholder: L("message to send (optional)"), text: $wsMessage, keyboard: .default)
            Stepper(L("Ping/pong probes: \(wsPings)"), value: $wsPings, in: 0...20).font(.footnote)
            Stepper(L("Listen for messages: \(Int(wsListen)) s"), value: $wsListen, in: 1...60).font(.footnote)
            runStop(L("Connect")) {
                let url = wsURL.trimmingCharacters(in: .whitespaces), msg = wsMessage, pings = wsPings, listen = wsListen, protos = wsProtocols
                let log = runner.log
                runner.start { flag in
                    await WebSocketProbe.run(url: url, message: msg, pings: pings, listen: listen, subprotocols: protos, cancel: flag, log: log)
                }
            }
            TBLimitNote(text: L("Measures the full handshake (DNS + TCP + TLS + HTTP upgrade), ping/pong round trips and message flow. Plain ws:// is blocked by App Transport Security; use wss://."), icon: "info.circle")
        }
    }

    // MARK: SIP

    private var sip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TBField(placeholder: L("SIP server"), text: $sipHost)
                TBField(placeholder: L("port"), text: $sipPort, keyboard: .numberPad).frame(maxWidth: 90)
            }
            Picker(L("Transport"), selection: $sipTransport) { ForEach(SIPProbe.Transport.allCases) { Text(LS($0.rawValue)).tag($0) } }
                .pickerStyle(.segmented)
                .onChange(of: sipTransport) { _, t in sipPort = String(t.defaultPort) }
            if sipTransport == .tls { Toggle(L("Verify certificate"), isOn: $sipVerify).font(.footnote).tint(TB.network) }
            runStop(L("Send OPTIONS")) {
                guard let p = port(sipPort) else { runner.append(L("Invalid port.")); return }
                let host = sipHost.trimmingCharacters(in: .whitespaces), t = sipTransport, verify = sipVerify, log = runner.log
                runner.start { flag in await SIPProbe.run(host: host, port: p, transport: t, verifyTLS: verify, cancel: flag, log: log) }
            }
            TBLimitNote(text: L("Sends one SIP OPTIONS request (a keep-alive/capability ping, no registration, no call) and shows the status, Server / User-Agent and Allow headers. UDP retransmits like RFC 3261 (T1 = 500 ms). For SRV discovery use Dig with _sip._udp.<domain> SRV."), icon: "info.circle")
        }
    }

    // MARK: Router

    private var router: some View {
        let gw = status.path.primaryGateway
        return VStack(alignment: .leading, spacing: 10) {
            TBRow(label: L("Detected gateway"), value: gw ?? L("none — not on Wi-Fi or no route"), accent: gw == nil ? .yellow : .green)
            TBField(placeholder: L("router IP (blank = detected gateway)"), text: $routerHost, keyboard: .numbersAndPunctuation)
            runStop(L("Probe router")) {
                let target = routerHost.trimmingCharacters(in: .whitespaces).isEmpty ? (gw ?? "") : routerHost.trimmingCharacters(in: .whitespaces)
                guard !target.isEmpty else { runner.append(L("No gateway detected. Join Wi-Fi or enter the router's IP.")); return }
                let dns = status.dnsServers ?? [], log = runner.log
                runner.start { flag in await DeviceProbe.run(gateway: target, dnsServers: dns, cancel: flag, log: log) }
            }
            TBLimitNote(text: L("Checks reachability, common management ports, the web admin banner and UPnP identity of your router. Probe only equipment you own or manage. iOS never exposes MAC addresses or ARP tables, so the router's MAC/vendor can't be read. For devices along an internet path, use Trace › Probe hop devices."), icon: "info.circle")
        }
    }
}
