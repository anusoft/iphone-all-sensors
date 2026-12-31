import XCTest
import CoreLocation
import Network
import UIKit
import ImageIO
import UniformTypeIdentifiers
@testable import iPhoneSensors

/// Pure-logic tests for the Toolbox engines, GPS fix state and deep links.
/// Everything here runs without hardware (simulator-safe).
@MainActor
final class ToolboxParserTests: XCTestCase {

    // MARK: Port list

    /// "65500-65535" used to stop the app: the end of the range wrapped around.
    func testPortListReachesTheLastPort() {
        XCTAssertEqual(NetPortCheck.parsePorts("65500-65535"), Array(65500...65535))
        XCTAssertEqual(NetPortCheck.parsePorts("80, 443 8000-8002"), [80, 443, 8000, 8001, 8002])
        XCTAssertEqual(NetPortCheck.parsePorts("1-65535").count, 64)
        XCTAssertEqual(NetPortCheck.parsePorts("0-1, 9-3, 70000"), [1])
    }

    /// The WebSocket tool offers 0 pings, which used to stop the app. A server
    /// that stays silent, or never answers a ping, used to keep it running forever.
    /// So did every second ping, because nothing was reading its answer.
    func testWebSocketProbeAlwaysFinishes() async throws {
        for (pings, listen, answers) in [(0, 0.0, true), (3, 0.0, true), (0, 1.0, true), (1, 0.0, false)] {
            let options = NWProtocolWebSocket.Options()
            options.autoReplyPing = answers
            let parameters = NWParameters.tcp
            parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
            let server = try NWListener(using: parameters)
            server.newConnectionHandler = { connection in
                @Sendable func read() { connection.receiveMessage { _, _, _, error in if error == nil { read() } } }
                connection.start(queue: .global())
                read()
            }
            let ready = expectation(description: "listening")
            server.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
            server.start(queue: .global())
            defer { server.cancel() }
            await fulfillment(of: [ready], timeout: 5)
            let port = try XCTUnwrap(server.port?.rawValue)
            let lines = LogLines(), finished = expectation(description: "finished")
            Task.detached {
                await WebSocketProbe.run(url: "ws://127.0.0.1:\(port)", message: "", pings: pings, listen: listen,
                                         subprotocols: "", cancel: NetCancelFlag(), log: { lines.add($0) })
                finished.fulfill()
            }
            await fulfillment(of: [finished], timeout: 12)
            XCTAssertEqual(lines.all.filter { $0.contains("pong in") }.count, answers ? pings : 0,
                           lines.all.joined(separator: "\n"))
        }
    }

    private final class LogLines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    }

    // MARK: Cloudflare trace

    func testCloudflareTraceParsesKeyValueLines() {
        let text = "fl=123\nh=1.1.1.1\nip=203.0.113.7\nts=1700000000.0\nloc=TH\ncolo=BKK\nhttp=http/2\ntls=TLSv1.3\nwarp=off\n"
        let trace = IPGeoService.parseTrace(text)
        XCTAssertEqual(trace.ip, "203.0.113.7")
        XCTAssertEqual(trace.country, "TH")
        XCTAssertEqual(trace.colo, "BKK")
        XCTAssertEqual(trace.warp, "off")
        XCTAssertEqual(trace.tls, "TLSv1.3")
    }

    func testCloudflareTraceIgnoresGarbage() {
        let trace = IPGeoService.parseTrace("not a trace\n=\nip=")
        XCTAssertEqual(trace.ip, "")
        XCTAssertNil(trace.colo)
    }

    // MARK: GPS fix state

    func testFixQualityBuckets() {
        XCTAssertEqual(GeoFixQuality(horizontalAccuracy: 5), .excellent)
        XCTAssertEqual(GeoFixQuality(horizontalAccuracy: 20), .good)
        XCTAssertEqual(GeoFixQuality(horizontalAccuracy: 60), .fair)
        XCTAssertEqual(GeoFixQuality(horizontalAccuracy: 500), .poor)
    }

    func testFixStateHUDLabels() {
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(GeoFixState.searching(since: start, error: nil).hudLabel(now: start.addingTimeInterval(12)), "ACQUIRING 12s")
        XCTAssertEqual(GeoFixState.denied.hudLabel(), "LOCATION DENIED")
        XCTAssertEqual(GeoFixState.fix(.good).hudLabel(), "FIX · GOOD")
        XCTAssertFalse(GeoFixState.denied.isFix)
        XCTAssertTrue(GeoFixState.fix(.excellent).isFix)
    }

    func testFreshManagerHasNoFixAndNeverReportsGreatAccuracy() {
        let m = LocationSensorManager()
        XCTAssertFalse(m.hasFix)
        XCTAssertFalse(m.fixState.isFix, "no fix may be presented as a fix")
    }

    func testHeadingOrientationMirrorsLandscape() {
        XCTAssertEqual(LocationSensorManager.headingOrientation(for: .portrait), .portrait)
        XCTAssertEqual(LocationSensorManager.headingOrientation(for: .landscapeLeft), .landscapeRight)
        XCTAssertEqual(LocationSensorManager.headingOrientation(for: .landscapeRight), .landscapeLeft)
        XCTAssertEqual(LocationSensorManager.headingOrientation(for: .unknown), .portrait)
    }

    // MARK: Deep link router

    func testToolboxRouterAcceptsKnownToolsOnly() throws {
        let router = ToolboxRouter()
        XCTAssertTrue(router.handle(try XCTUnwrap(URL(string: "allsensors://1moby.allsensors/toolbox/nfc"))))
        XCTAssertEqual(router.route?.id, "nfc")
        XCTAssertTrue(router.handle(try XCTUnwrap(URL(string: "allsensors://1moby.allsensors/toolbox"))))
        XCTAssertEqual(router.route?.id, "hub")
        router.route = nil
        XCTAssertFalse(router.handle(try XCTUnwrap(URL(string: "allsensors://1moby.allsensors/toolbox/rm-rf"))))
        XCTAssertFalse(router.handle(try XCTUnwrap(URL(string: "allsensors://1moby.allsensors/screenshots/dashboard"))))
        XCTAssertFalse(router.handle(try XCTUnwrap(URL(string: "https://example.com/toolbox/nfc"))))
        XCTAssertNil(router.route)
    }

    // MARK: DNS wire format

    func testDNSQueryRoundTripsThroughParser() throws {
        let q = DNSWire.buildQuery(name: "example.com", type: DNSType.a.rawValue, id: 0xBEEF, edns: false)
        // Header: id, RD flag, 1 question.
        XCTAssertEqual(Array(q.prefix(6)), [0xBE, 0xEF, 0x01, 0x00, 0x00, 0x01])
        // QNAME: 7"example"3"com"0, then QTYPE A, QCLASS IN.
        var qname: [UInt8] = [7]
        qname.append(contentsOf: Array("example".utf8))
        qname.append(3)
        qname.append(contentsOf: Array("com".utf8))
        qname.append(contentsOf: [0, 0, 1, 0, 1] as [UInt8])
        XCTAssertEqual(Array(q[12...]), qname)

        // Build a response to that query with one compressed A answer (93.184.216.34, TTL 300).
        var r = q
        r[2] = 0x81; r[3] = 0x80          // QR, RD, RA
        r[7] = 1                          // ANCOUNT = 1
        r += [0xC0, 0x0C, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x01, 0x2C, 0x00, 0x04, 93, 184, 216, 34]
        let resp = try DNSWire.parse(r)
        XCTAssertEqual(resp.id, 0xBEEF)
        XCTAssertEqual(resp.rcode, 0)
        XCTAssertEqual(resp.answers.count, 1)
        XCTAssertEqual(resp.answers.first?.ttl, 300)
        XCTAssertEqual(resp.answers.first?.data, "93.184.216.34")
        XCTAssertEqual(resp.answers.first?.name.trimmingCharacters(in: CharacterSet(charactersIn: ".")), "example.com")
    }

    func testDNSParserRejectsTruncatedPacket() {
        XCTAssertThrowsError(try DNSWire.parse([0x00, 0x01, 0x81]))
    }

    // MARK: NFC / NDEF

    func testNDEFURIPrefixCompressionRoundTrip() {
        let payload = NDEFURIPrefix.encode("https://www.apple.com/iphone")
        XCTAssertEqual(payload.first, 0x02, "https://www. is prefix code 2")
        XCTAssertEqual(NDEFURIPrefix.decode(payload), "https://www.apple.com/iphone")
    }

    /// "Home" on a tag is what its owner wrote, although this app has a translation of that word.
    func testTextOnATagIsMarkedAsContent() {
        let text = NDEFRawRecord(tnf: 1, type: Data("T".utf8), payload: Data([0x02]) + Data("en".utf8) + Data("Home".utf8))
        let written = NDEFDecoder.decode(text, index: 0)
        XCTAssertTrue(written.holdsContent)
        XCTAssertEqual(written.details.filter(\.isContent).map(\.value), ["Home"])
        XCTAssertFalse(NDEFDecoder.decode(NDEFRawRecord(tnf: 0, type: Data(), payload: Data()), index: 0).holdsContent)
    }

    func testNDEFMessageSerializeParseRoundTrip() throws {
        let uri = NDEFRawRecord(tnf: 1, type: Data("U".utf8), payload: NDEFURIPrefix.encode("tel:+6621234567"))
        let text = NDEFRawRecord(tnf: 1, type: Data("T".utf8), payload: Data([0x02]) + Data("en".utf8) + Data("hello".utf8))
        let data = NDEFSerializer.serialize([uri, text])
        let parsed = try XCTUnwrap(NDEFSerializer.parse(data))
        XCTAssertEqual(parsed, [uri, text])

        let decoded = NDEFDecoder.decodeText(text.payload)
        XCTAssertEqual(decoded.text, "hello")
        XCTAssertEqual(decoded.lang, "en")
        XCTAssertFalse(decoded.utf16)
    }

    func testNDEFParserRejectsMalformedInput() {
        XCTAssertNil(NDEFSerializer.parse(Data([0xD1, 0x01, 0xFF])))
    }

    // MARK: Bluetooth advertisement decoding

    func testHexParsingAcceptsCommonFormats() {
        XCTAssertEqual(BTDecode.parseHex("0A ff 12"), [0x0A, 0xFF, 0x12])
        XCTAssertEqual(BTDecode.parseHex("0x0aff12"), [0x0A, 0xFF, 0x12])
        XCTAssertNil(BTDecode.parseHex("zz"))
    }

    func testAppleIBeaconManufacturerDataDecodes() throws {
        let uuid = try XCTUnwrap(UUID(uuidString: "E2C56DB5-DFFB-48D2-B060-D0F5A71096E0"))
        let u = uuid.uuid
        let uuidBytes: [UInt8] = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
        // Company 0x004C (LE), type 0x02, len 0x15, UUID, major 1, minor 2, power -59.
        let bytes: [UInt8] = [0x4C, 0x00, 0x02, 0x15] + uuidBytes + [0x00, 0x01, 0x00, 0x02, 0xC5]
        let info = try XCTUnwrap(BTDecode.manufacturer(Data(bytes)))
        XCTAssertEqual(info.companyID, 0x004C)
        XCTAssertEqual(info.iBeacon?.uuid, uuid)
        XCTAssertEqual(info.iBeacon?.major, 1)
        XCTAssertEqual(info.iBeacon?.minor, 2)
        XCTAssertEqual(info.iBeacon?.measuredPower, -59)
    }

    func testBatteryLevelCharacteristicDecodes() {
        XCTAssertNotNil(BTDecode.decodeCharacteristic(uuid: "2A19", bytes: [87]))
        XCTAssertTrue(BTDecode.decodeCharacteristic(uuid: "2A19", bytes: [87])?.contains("87") ?? false)
        XCTAssertNil(BTDecode.decodeCharacteristic(uuid: "2A19", bytes: []))
    }

    func testRSSIDistanceEstimateIsMonotonic() {
        let near = BTDecode.distance(rssi: -50, powerAt1m: -59)
        let far = BTDecode.distance(rssi: -85, powerAt1m: -59)
        XCTAssertLessThan(near, far)
        XCTAssertEqual(BTDecode.distance(rssi: -59, powerAt1m: -59), 1, accuracy: 0.01)
    }

    // MARK: Show-Off navigation swipes

    func testSwipeResolverNavigatesOnClearAxisDrags() {
        let p = CGPoint(x: 200, y: 400)
        func r(_ w: CGFloat, _ h: CGFloat, regions: [CGRect] = []) -> SOSwipeAction {
            SOSwipeResolver.resolve(start: p, translation: CGSize(width: w, height: h),
                                    predicted: CGSize(width: w, height: h), regions: regions)
        }
        XCTAssertEqual(r(-120, 10), .variant(1))
        XCTAssertEqual(r(120, -10), .variant(-1))
        XCTAssertEqual(r(8, -130), .sensor(1))
        XCTAssertEqual(r(-8, 130), .sensor(-1))
        XCTAssertEqual(r(-30, 4), .none, "too short")
        XCTAssertEqual(r(-90, 85), .none, "diagonal is ambiguous")
    }

    func testSwipeResolverCountsFlicksButNotReversals() {
        let p = CGPoint(x: 200, y: 400)
        let flick = SOSwipeResolver.resolve(start: p, translation: CGSize(width: -30, height: 2),
                                            predicted: CGSize(width: -300, height: 5), regions: [])
        XCTAssertEqual(flick, .variant(1))
        let reversed = SOSwipeResolver.resolve(start: p, translation: CGSize(width: -30, height: 2),
                                               predicted: CGSize(width: 300, height: 5), regions: [])
        XCTAssertEqual(reversed, .none)
    }

    func testSwipeStartingInsideInteractiveRegionNeverNavigates() {
        let map = CGRect(x: 0, y: 100, width: 400, height: 500)
        let inside = SOSwipeResolver.resolve(start: CGPoint(x: 200, y: 300), translation: CGSize(width: -200, height: 0),
                                             predicted: CGSize(width: -400, height: 0), regions: [map])
        XCTAssertEqual(inside, .none)
        let outside = SOSwipeResolver.resolve(start: CGPoint(x: 200, y: 700), translation: CGSize(width: -200, height: 0),
                                              predicted: CGSize(width: -400, height: 0), regions: [map])
        XCTAssertEqual(outside, .variant(1))
        XCTAssertNil(SOSwipeResolver.axis(for: CGSize(width: 5, height: 5)))
    }

    // MARK: JSON sanitizer

    func testTBJSONSanitizesNonJSONLeaves() {
        let s = TBJSON.string(["nan": Double.nan, "data": Data([0xDE, 0xAD]), "none": Optional<Int>.none as Any])
        XCTAssertTrue(s.contains("\"DEAD\""))
        XCTAssertTrue(s.contains("nan"))
        XCTAssertTrue(s.contains("null"))
    }
}

// MARK: - Depth kit (no camera needed)

final class DepthKitTests: XCTestCase {

    private func grid2x3() -> DepthGrid {
        var g = DepthGrid(width: 2, height: 3, meters: [1, 2, 3, 4, 5, 6])
        g.intrinsics = DepthIntrinsics(fx: 100, fy: 120, cx: 1.0, cy: 1.6)
        return g
    }

    /// Back-projects pixel (x,y) with the grid's own intrinsics (pixel-centre convention).
    private func point(_ g: DepthGrid, x: Int, y: Int) throws -> (Double, Double, Double) {
        let k = try XCTUnwrap(g.intrinsics), z = Double(g.meters[y * g.width + x])
        return ((Double(x) + 0.5 - k.cx) * z / k.fx, (Double(y) + 0.5 - k.cy) * z / k.fy, z)
    }

    func testOrientationMovesPixelsAndKeepsGeometryConsistent() throws {
        let g = grid2x3()
        // (X, Y) of a source point maps to this under each EXIF orientation of the upright image.
        let expected: [Int: (Double, Double) -> (Double, Double)] = [
            2: { (-$0, $1) }, 3: { (-$0, -$1) }, 4: { ($0, -$1) },
            5: { ($1, $0) }, 6: { (-$1, $0) }, 7: { (-$1, -$0) }, 8: { ($1, -$0) },
        ]
        for exif in 2...8 {
            let o = g.oriented(exif)
            XCTAssertEqual(o.count, g.count)
            XCTAssertEqual(o.orientation, exif)
            XCTAssertEqual(Set(o.meters), Set(g.meters), "no samples lost for \(exif)")
            // Find where each source sample went by value (all distinct) and compare 3D points.
            for y in 0..<g.height { for x in 0..<g.width {
                let src = try point(g, x: x, y: y)
                let idx = try XCTUnwrap(o.meters.firstIndex(of: g.meters[y * g.width + x]))
                let dst = try point(o, x: idx % o.width, y: idx / o.width)
                let e = try XCTUnwrap(expected[exif])(src.0, src.1)
                XCTAssertEqual(dst.0, e.0, accuracy: 1e-5, "X for orientation \(exif)")
                XCTAssertEqual(dst.1, e.1, accuracy: 1e-5, "Y for orientation \(exif)")
                XCTAssertEqual(dst.2, src.2, accuracy: 1e-6)
            } }
        }
        XCTAssertEqual(g.oriented(6).width, 3)
        XCTAssertEqual(g.oriented(1).meters, g.meters)
    }

    func testOrientationAngleMappingAndComposition() {
        XCTAssertEqual(DepthOrientation.exif(angle: 0, mirrored: false), 1)
        XCTAssertEqual(DepthOrientation.exif(angle: 90, mirrored: false), 6)
        XCTAssertEqual(DepthOrientation.exif(angle: 180, mirrored: false), 3)
        XCTAssertEqual(DepthOrientation.exif(angle: 270, mirrored: false), 8)
        XCTAssertEqual(DepthOrientation.exif(angle: 90, mirrored: true), 5)
        XCTAssertEqual(DepthOrientation.exif(angle: -90, mirrored: false), 8)
        XCTAssertEqual(DepthOrientation.compose(6, 6), 3)
        XCTAssertEqual(DepthOrientation.compose(6, 8), 1)
        XCTAssertEqual(DepthOrientation.compose(1, 5), 5)
        let g = grid2x3()
        XCTAssertEqual(g.oriented(6).oriented(6).meters, g.oriented(3).meters)
    }

    func testPixelBufferConversionDepthAndDisparity() throws {
        func buffer(_ type: OSType, _ w: Int, _ h: Int, fill: (Int, Int) -> Float) throws -> CVPixelBuffer {
            var pb: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferCreate(nil, w, h, type, nil, &pb), kCVReturnSuccess)
            let buf = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(buf, [])
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buf)), rb = CVPixelBufferGetBytesPerRow(buf)
            for y in 0..<h { for x in 0..<w {
                let v = fill(x, y)
                let p = base.advanced(by: y * rb)
                if type == kCVPixelFormatType_DepthFloat32 || type == kCVPixelFormatType_DisparityFloat32 {
                    p.assumingMemoryBound(to: Float.self)[x] = v
                } else {
                    #if arch(arm64)
                    p.assumingMemoryBound(to: Float16.self)[x] = Float16(v)
                    #endif
                }
            } }
            CVPixelBufferUnlockBaseAddress(buf, [])
            return buf
        }
        let depth = try DepthGrid.make(pixelBuffer: buffer(kCVPixelFormatType_DepthFloat32, 4, 2) { x, y in x == 0 ? .nan : Float(x + y) }, formatType: kCVPixelFormatType_DepthFloat32)
        XCTAssertEqual(depth?.width, 4)
        XCTAssertEqual(depth?.meters[0], 0, "NaN is an invalid pixel")
        XCTAssertEqual(depth?.meters[1], 1)
        XCTAssertEqual(depth?.wasDisparity, false)

        let disp = try DepthGrid.make(pixelBuffer: buffer(kCVPixelFormatType_DisparityFloat32, 2, 2) { x, _ in x == 0 ? 0 : 0.5 }, formatType: kCVPixelFormatType_DisparityFloat32)
        XCTAssertEqual(disp?.meters, [0, 2, 0, 2], "disparity 0.5 /m is 2 m; 0 is invalid")
        XCTAssertEqual(disp?.wasDisparity, true)
        XCTAssertEqual(disp?.sourceType, "DisparityFloat32")

        #if arch(arm64)
        let half = try DepthGrid.make(pixelBuffer: buffer(kCVPixelFormatType_DisparityFloat16, 2, 1) { _, _ in 0.25 }, formatType: kCVPixelFormatType_DisparityFloat16)
        XCTAssertEqual(half?.meters.first ?? 0, 4, accuracy: 0.01)
        #endif
        XCTAssertNil(DepthGrid.make(pixelBuffer: try buffer(kCVPixelFormatType_DepthFloat32, 1, 1) { _, _ in 1 }, formatType: kCVPixelFormatType_32BGRA))
    }

    func testStatsAndProbe() {
        let g = DepthGrid(width: 2, height: 2, meters: [0, 1, 2, 3])
        let s = g.stats
        XCTAssertEqual(s.minM, 1); XCTAssertEqual(s.maxM, 3); XCTAssertEqual(s.meanM, 2)
        XCTAssertEqual(s.validFraction, 0.75, accuracy: 1e-9)
        XCTAssertNil(g.value(atNormalizedX: 0.1, y: 0.1), "hole")
        XCTAssertEqual(g.value(atNormalizedX: 0.9, y: 0.9), 3)
        XCTAssertEqual(g.value(atNormalizedX: 5, y: -2), 1, "clamped to the nearest edge pixel (top-right)")
        XCTAssertEqual(DepthGrid(width: 1, height: 1, meters: [0]).stats, DepthStats())
    }

    func testColorMappingNearIsWarmAndHolesTransparent() {
        let g = DepthGrid(width: 3, height: 1, meters: [0, 1, 5])
        let heat = DepthColor.rgba(g, style: .heat, near: 1, far: 5)
        XCTAssertEqual(heat[3], 0, "invalid pixel is transparent")
        XCTAssertEqual(heat[7], 255)
        XCTAssertGreaterThan(Int(heat[4]), Int(heat[6]), "near is red-ish")
        XCTAssertGreaterThan(Int(heat[10]), Int(heat[8]), "far is blue-ish")
        let gray = DepthColor.rgba(g, style: .gray, near: 1, far: 5)
        XCTAssertEqual(gray[4], 255, "near is white")
        XCTAssertEqual(gray[8], 0, "far is black")
        XCTAssertNotNil(DepthColor.image(g, style: .bands, near: 1, far: 5))
        let r = DepthColor.autoRange(DepthDemo.grid())
        XCTAssertLessThan(r.near, r.far)
        XCTAssertEqual(DepthColor.autoRange(DepthGrid(width: 1, height: 1, meters: [0])).far, 0.1, accuracy: 1e-6)
    }

    private func decodeGray16(_ data: Data) throws -> (w: Int, h: Int, values: [UInt16]) {
        let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(img.bitsPerComponent, 16, "PNG keeps 16 bits")
        var vals = [UInt16](repeating: 0, count: img.width * img.height)
        try vals.withUnsafeMutableBytes { buf in
            let ctx = try XCTUnwrap(CGContext(data: buf.baseAddress, width: img.width, height: img.height, bitsPerComponent: 16,
                                              bytesPerRow: img.width * 2, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        }
        return (img.width, img.height, vals)
    }

    func testPNG16RoundTripInMillimeters() throws {
        let g = DepthGrid(width: 3, height: 2, meters: [0, 0.5, 1.234, 2, 10, 70])
        let decoded = try decodeGray16(try XCTUnwrap(DepthEncode.png16Millimeters(g)))
        XCTAssertEqual(decoded.w, 3); XCTAssertEqual(decoded.h, 2)
        XCTAssertEqual(decoded.values, [0, 500, 1234, 2000, 10000, 65535], "mm, 0 = invalid, clamped at 65.535 m")
    }

    func testFloat32BinaryRoundTrip() {
        let g = DepthGrid(width: 2, height: 2, meters: [0, 1.5, 2.25, 8])
        let d = DepthEncode.float32Meters(g)
        XCTAssertEqual(d.count, 16)
        let back = (0..<4).map { i in Float(bitPattern: UInt32(littleEndian: d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) })) }
        XCTAssertEqual(back, g.meters)
    }

    func testPLYHeaderCountAndFirstPoint() throws {
        var g = DepthGrid(width: 2, height: 2, meters: [0, 2, 2, 2])
        g.intrinsics = DepthIntrinsics(fx: 1, fy: 1, cx: 1, cy: 1)
        let ply = try XCTUnwrap(DepthEncode.plyPointCloud(g, rgb: nil))
        let text = String(decoding: ply.prefix(200), as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("ply\nformat binary_little_endian 1.0"))
        XCTAssertTrue(text.contains("element vertex 3"))
        let headerEnd = try XCTUnwrap(ply.range(of: Data("end_header\n".utf8))).upperBound
        XCTAssertEqual(ply.count - headerEnd, 3 * 12)
        func f(_ i: Int) -> Float { Float(bitPattern: UInt32(littleEndian: ply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: headerEnd + i * 4, as: UInt32.self) })) }
        // First valid pixel is (x=1, y=0), z=2: x = (1+0.5-1)*2/1 = 1, y = (0+0.5-1)*2/1 = -1
        XCTAssertEqual(f(0), 1, accuracy: 1e-6); XCTAssertEqual(f(1), -1, accuracy: 1e-6); XCTAssertEqual(f(2), 2, accuracy: 1e-6)

        let colored = try XCTUnwrap(DepthEncode.plyPointCloud(g, rgb: [UInt8](repeating: 200, count: 12)))
        XCTAssertTrue(String(decoding: colored.prefix(300), as: UTF8.self).contains("property uchar red"))
        g.intrinsics = nil
        XCTAssertNil(DepthEncode.plyPointCloud(g, rgb: nil), "no calibration → no point cloud")
    }

    func testRGBSampleFromEncodedPhotoIsUprightAndSized() throws {
        // A 40×20 image: left half red, right half blue, saved with EXIF orientation 6 (rotate CW).
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        let img = try XCTUnwrap(ctx.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        // Upright result is 20 wide × 40 tall: red on top, blue at the bottom.
        let rgb = try XCTUnwrap(DepthEncode.rgbSample(fromImageData: data as Data, width: 20, height: 40))
        XCTAssertEqual(rgb.count, 20 * 40 * 3)
        let top = Int(rgb[(2 * 20 + 10) * 3]), bottom = Int(rgb[(37 * 20 + 10) * 3 + 2])
        XCTAssertGreaterThan(top, 150, "top is red")
        XCTAssertGreaterThan(bottom, 150, "bottom is blue")
        XCTAssertNil(DepthEncode.rgbSample(fromImageData: Data([1, 2, 3]), width: 4, height: 4))
    }

    func testExportBundleWritesDecodableFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("depth-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let grid = DepthDemo.grid(width: 64, height: 48).oriented(6)
        let rgb = DepthDemo.rgb(width: grid.width, height: grid.height)
        let result = try DepthExporter.export(grid, rgb: rgb, photoData: Data("photo".utf8), label: "T1", root: root)
        let names = Set(result.files.map(\.lastPathComponent))
        for n in ["T1_depth16_mm.png", "T1_depth_f32_m.bin", "T1_depth_color.png", "T1_pointcloud.ply", "T1_photo.heic", "T1_depth.json"] {
            XCTAssertTrue(names.contains(n), "missing \(n)")
        }
        let png = try decodeGray16(Data(contentsOf: result.folder.appendingPathComponent("T1_depth16_mm.png")))
        XCTAssertEqual(png.w, 48); XCTAssertEqual(png.h, 64, "exported upright (rotated)")
        XCTAssertEqual(png.values.filter { $0 == 0 }.count, grid.meters.filter { $0 == 0 }.count)
        XCTAssertEqual(try Data(contentsOf: result.folder.appendingPathComponent("T1_depth_f32_m.bin")).count, grid.count * 4)

        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: result.folder.appendingPathComponent("T1_depth.json"))) as? [String: Any]
        XCTAssertEqual(json?["width"] as? Int, 48)
        XCTAssertEqual(json?["exifOrientationApplied"] as? Int, 6)
        XCTAssertEqual(json?["accuracy"] as? String, "absolute")
        XCTAssertEqual(json?["invalidPixelValue"] as? Int, 0)
        XCTAssertNotNil(json?["intrinsics"])
        XCTAssertTrue(result.summary.contains("48×64"))

        // Without calibration the point cloud is skipped and the JSON says why.
        var noCal = grid; noCal.intrinsics = nil
        let r2 = try DepthExporter.export(noCal, rgb: nil, photoData: nil, label: "T2", root: root)
        XCTAssertFalse(r2.files.contains { $0.lastPathComponent.hasSuffix(".ply") })
        let j2 = try JSONSerialization.jsonObject(with: Data(contentsOf: r2.folder.appendingPathComponent("T2_depth.json"))) as? [String: Any]
        XCTAssertTrue(((j2?["pointCloud"] as? [String: Any])?["status"] as? String ?? "").contains("no calibration"))
    }

    func testPruneKeepsNewestFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("depth-prune-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for i in 0..<5 {
            let dir = root.appendingPathComponent("e\(i)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(i) * 10)], ofItemAtPath: dir.path)
        }
        DepthExporter.prune(root: root, keeping: 2)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        XCTAssertEqual(left, ["e4", "e3"])
    }

    func testDemoSceneHasDepthRangeAndHoles() {
        let g = DepthDemo.grid()
        let s = g.stats
        XCTAssertLessThan(s.minM, 0.9); XCTAssertGreaterThan(s.maxM, 3)
        XCTAssertLessThan(s.validFraction, 1); XCTAssertGreaterThan(s.validFraction, 0.8)
        XCTAssertEqual(DepthDemo.rgb(width: 4, height: 3).count, 36)
    }

    func testDecimationKeepsAspectAndScalesIntrinsics() {
        let big = DepthDemo.grid(width: 640, height: 480)
        let small = big.decimated(maxEdge: 256)
        XCTAssertLessThanOrEqual(max(small.width, small.height), 256)
        XCTAssertEqual(Double(small.width) / Double(small.height), 640.0 / 480.0, accuracy: 0.02)
        XCTAssertEqual(small.intrinsics?.cx ?? 0, Double(small.width) / 2, accuracy: 0.6)
        XCTAssertEqual(DepthDemo.grid(width: 160, height: 120).decimated(maxEdge: 256).width, 160, "small maps are untouched")
    }

    func testLiveFrameBuilderEasesRangeAndReportsCenter() {
        let g = DepthDemo.grid(width: 320, height: 240)
        let first = DepthLive.build(g, settings: DepthRenderSettings(), previousRange: nil)
        XCTAssertNotNil(first.image)
        XCTAssertLessThanOrEqual(max(first.grid.width, first.grid.height), DepthLive.displayEdge)
        XCTAssertNotNil(first.center)
        let eased = DepthLive.build(g, settings: DepthRenderSettings(), previousRange: (near: 0, far: 10))
        XCTAssertGreaterThan(eased.near, 0); XCTAssertLessThan(eased.far, 10)
        var fixed = DepthRenderSettings(); fixed.autoRange = false; fixed.near = 1; fixed.far = 2
        let f = DepthLive.build(g, settings: fixed, previousRange: nil)
        XCTAssertEqual(f.near, 1); XCTAssertEqual(f.far, 2)
    }
}

@MainActor
final class DemoLifecycleTests: XCTestCase {
    func testFeedStopsAndRestarts() async throws {
        let manager = SensorManager()
        let feed = DemoSensorFeed()
        feed.start(manager)
        feed.stop()
        let stopped = manager.locationManager.headingCount
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(manager.locationManager.headingCount, stopped)
        feed.start(manager)
        XCTAssertGreaterThan(manager.locationManager.headingCount, stopped)
        feed.stop()
    }
}
