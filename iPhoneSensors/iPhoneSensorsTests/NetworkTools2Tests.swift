import XCTest
@testable import iPhoneSensors

final class NetworkTools2Tests: XCTestCase {
    func testUnescape() {
        XCTAssertEqual(NetHex.unescape("GET /\\r\\n\\r\\n"), Data("GET /\r\n\r\n".utf8))
        XCTAssertEqual(NetHex.unescape("a\\x41\\\\b"), Data("aA\\b".utf8))
        XCTAssertEqual(NetHex.unescape("\\xZZ"), Data("\\xZZ".utf8))   // invalid escape stays literal
        XCTAssertEqual(NetHex.unescape("héllo"), Data("héllo".utf8))
    }

    func testParseHexAndDump() {
        XCTAssertEqual(NetHex.parseHex("de ad BE ef"), Data([0xde, 0xad, 0xbe, 0xef]))
        XCTAssertEqual(NetHex.parseHex("0x01,0x02"), Data([1, 2]))
        XCTAssertNil(NetHex.parseHex("abc"))
        XCTAssertNil(NetHex.parseHex(""))
        let lines = NetHex.dump(Data("Hello, hex dump!".utf8) + Data([0, 255]))
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("00000000  48 65 6c 6c 6f"))
        XCTAssertTrue(lines[0].hasSuffix("|Hello, hex dump!|"))
        XCTAssertTrue(lines[1].hasSuffix("|..|"))
        XCTAssertNotNil(NetHex.text(Data("plain text\n".utf8)))
        XCTAssertNil(NetHex.text(Data([0, 1, 2, 3, 200, 201])))
    }

    func testIPClassification() {
        XCTAssertEqual(NetIPClass.classify("192.168.1.1"), .privateLAN)
        XCTAssertEqual(NetIPClass.classify("172.20.0.1"), .privateLAN)
        XCTAssertEqual(NetIPClass.classify("172.32.0.1"), .publicIP)
        XCTAssertEqual(NetIPClass.classify("100.64.3.4"), .cgnat)
        XCTAssertEqual(NetIPClass.classify("100.128.0.1"), .publicIP)
        XCTAssertEqual(NetIPClass.classify("169.254.1.1"), .linkLocal)
        XCTAssertEqual(NetIPClass.classify("8.8.8.8"), .publicIP)
        XCTAssertEqual(NetIPClass.classify("fe80::1"), .linkLocal)
        XCTAssertEqual(NetIPClass.classify("fd12::1"), .ipv6ULA)
        XCTAssertEqual(NetIPClass.classify("2606:4700::1111"), .ipv6Public)
        XCTAssertEqual(NetIPClass.classify("not-an-ip"), .unknown)
    }

    func testSIPBuildAndParse() {
        let m = SIPProbe.buildOptions(host: "sip.example.com", transport: .tls, callID: "abc", branch: "z9hG4bKx", tag: "t1")
        XCTAssertTrue(m.hasPrefix("OPTIONS sip:sip.example.com SIP/2.0\r\n"))
        XCTAssertTrue(m.contains("Via: SIP/2.0/TLS 0.0.0.0;branch=z9hG4bKx;rport"))
        XCTAssertTrue(m.contains("Call-ID: abc@allsensors"))
        XCTAssertTrue(m.hasSuffix("Content-Length: 0\r\n\r\n"))
        let resp = "SIP/2.0 200 OK\r\nVia: SIP/2.0/UDP 0.0.0.0;branch=z9hG4bKx\r\nServer: Asterisk PBX 20.1\r\nAllow: INVITE, ACK, OPTIONS\r\n\r\n"
        let r = SIPProbe.parse(resp)
        XCTAssertEqual(r?.code, 200)
        XCTAssertEqual(r?.statusLine, "SIP/2.0 200 OK")
        XCTAssertEqual(r?.header("server"), "Asterisk PBX 20.1")
        XCTAssertNil(SIPProbe.parse("HTTP/1.1 200 OK\r\n\r\n"))
        XCTAssertEqual(SIPProbe.Transport.tls.defaultPort, 5061)
    }

    func testReverseNames() {
        XCTAssertEqual(DigTool.reverseName("1.2.3.4"), "4.3.2.1.in-addr.arpa.")
        XCTAssertEqual(DigTool.reverseName("2001:db8::1"),
                       "1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa.")
        XCTAssertNil(DigTool.reverseName("example.com"))
        XCTAssertNil(DigTool.reverseName("1.2.3"))
    }

    func testDNSQueryFlagBits() {
        let plain = DNSWire.buildQuery(name: "a.b", type: 1, id: 0x1234)
        XCTAssertEqual(plain[2], 0x01)                       // RD
        XCTAssertEqual(plain.suffix(11)[plain.suffix(11).startIndex + 7], 0)   // OPT flags: DO off
        let sec = DNSWire.buildQuery(name: "a.b", type: 1, id: 0x1234, recursionDesired: false, dnssecOK: true, checkingDisabled: true)
        XCTAssertEqual(sec[2], 0x00)                          // RD off
        XCTAssertEqual(sec[3], 0x10)                          // CD
        XCTAssertEqual(sec.suffix(11)[sec.suffix(11).startIndex + 7], 0x80)    // DO
        XCTAssertEqual(DNSType.dnskey.rawValue, 48); XCTAssertEqual(DNSType.name(255), "ANY")
    }

    func testUPnPXMLAndTitle() {
        let xml = "<root><device><friendlyName>Home Router</friendlyName><manufacturer>ACME</manufacturer></device></root>"
        XCTAssertEqual(DeviceProbe.xmlTag("friendlyName", in: xml), "Home Router")
        XCTAssertEqual(DeviceProbe.xmlTag("manufacturer", in: xml), "ACME")
        XCTAssertNil(DeviceProbe.xmlTag("modelName", in: xml))
        XCTAssertEqual(DeviceProbe.htmlTitle("<html><TITLE> Router Login </TITLE></html>"), "Router Login")
        XCTAssertNil(DeviceProbe.htmlTitle("<html></html>"))
    }

    func testProviderTable() {
        XCTAssertEqual(SecureDNSProvider.all.count, 4)
        XCTAssertTrue(SecureDNSProvider.all.allSatisfy { $0.dohURL.hasPrefix("https://") && !$0.dotHost.isEmpty })
        XCTAssertFalse(NetUnsupported.all.isEmpty)
    }

    /// Loopback TCP round trip through NetListen + NetCat (no external network).
    func testNetcatListenerRoundTrip() async throws {
        let flag = NetCancelFlag()
        let lines = LockedLines()
        let listenTask = Task { await NetListen.run(port: 39217, udp: false, seconds: 6, echo: true, cancel: flag, log: { lines.add("L:" + $0) }) }
        try await Task.sleep(nanoseconds: 600_000_000)
        let cflag = NetCancelFlag()
        await NetCat.run(host: "127.0.0.1", port: 39217, tls: false, verifyTLS: true, payload: Data("ping\n".utf8), wait: 1.5, cancel: cflag, log: { lines.add("C:" + $0) })
        flag.cancel()
        await listenTask.value
        let all = lines.all.joined(separator: "\n")
        XCTAssertTrue(all.contains("C:✓ connected"), all)
        XCTAssertTrue(all.contains("L:← 5 bytes"), all)
        XCTAssertTrue(all.contains("C:  ping"), all)    // echoed back
    }

    func testUDPRoundTripOnLoopback() async throws {
        let flag = NetCancelFlag()
        let lines = LockedLines()
        let listenTask = Task { await NetListen.run(port: 39218, udp: true, seconds: 5, echo: false, cancel: flag, log: { lines.add($0) }) }
        try await Task.sleep(nanoseconds: 600_000_000)
        await UDPCat.run(host: "127.0.0.1", port: 39218, payload: Data("dgram".utf8), wait: 1, cancel: NetCancelFlag(), log: { _ in })
        flag.cancel()
        await listenTask.value
        XCTAssertTrue(lines.all.joined().contains("← 5 bytes"), lines.all.joined(separator: "\n"))
    }
}

private final class LockedLines: @unchecked Sendable {
    private let l = NSLock(); private var v: [String] = []
    func add(_ s: String) { l.lock(); v.append(s); l.unlock() }
    var all: [String] { l.lock(); defer { l.unlock() }; return v }
}
