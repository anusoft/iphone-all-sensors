import XCTest
import CoreLocation
import UIKit
@testable import iPhoneSensors

/// Pure-logic tests for the Toolbox engines, GPS fix state and deep links.
/// Everything here runs without hardware (simulator-safe).
@MainActor
final class ToolboxParserTests: XCTestCase {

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
