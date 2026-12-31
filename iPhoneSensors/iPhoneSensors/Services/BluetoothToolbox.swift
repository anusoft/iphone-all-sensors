// Bluetooth LE toolbox engine (owned by the Bluetooth work package).
//
// Independent of `ConnectivitySensorManager`: this engine owns its own
// `CBCentralManager` (created lazily when the toolbox opens), a
// `CBPeripheralManager` for beacon / GATT-server mode, and a
// `CLLocationManager` for iBeacon ranging.
//
// Threading: the central runs on a private serial queue. Advertisement parsing
// and GATT-tree snapshots happen on that queue; only value types are published
// to the main actor. Scan results are coalesced and flushed ~3×/s so
// `AllowDuplicates` scanning doesn't flood SwiftUI.

import Foundation
import CoreBluetooth
import CoreLocation
#if canImport(AccessorySetupKit)
import AccessorySetupKit
#endif

// MARK: - Pure decoders (bytes in, strings out — no CoreBluetooth objects)

/// iBeacon frame decoded from Apple manufacturer data.
struct BTiBeacon: Equatable {
    let uuid: UUID
    let major: UInt16
    let minor: UInt16
    let measuredPower: Int
}

/// Decoded manufacturer-specific advertisement data.
struct BTManufacturerInfo: Equatable {
    let companyID: UInt16
    let companyName: String?
    let payloadHex: String
    /// Human readable decoded lines (Apple Continuity TLVs, Microsoft beacons…).
    let details: [String]
    let iBeacon: BTiBeacon?
    /// Short label for list rows ("Apple · Find My").
    let summary: String
}

enum BTDecode {
    static func hex(_ bytes: [UInt8], separator: String = " ") -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: separator)
    }

    static func hex(_ data: Data?, separator: String = " ") -> String {
        guard let data else { return "--" }
        return hex([UInt8](data), separator: separator)
    }

    /// Parses "0A ff 12", "0x0aff12", "0aff12" into bytes. Nil on bad input.
    static func parseHex(_ text: String) -> [UInt8]? {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: "0x", with: "")
        s = s.filter { !" ,:-\n\t".contains($0) }
        guard !s.isEmpty, s.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(s.count / 2)
        var idx = s.startIndex
        while idx < s.endIndex {
            let next = s.index(idx, offsetBy: 2)
            guard let b = UInt8(s[idx..<next], radix: 16) else { return nil }
            out.append(b)
            idx = next
        }
        return out
    }

    /// UTF-8 text when the bytes are printable; nil otherwise.
    static func printableUTF8(_ bytes: [UInt8]) -> String? {
        guard !bytes.isEmpty, let s = String(bytes: bytes, encoding: .utf8) else { return nil }
        let trimmed = s.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        guard !trimmed.isEmpty else { return nil }
        let ok = trimmed.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t" }
        return ok ? trimmed : nil
    }

    // Little-endian helpers with bounds checks.
    static func u16le(_ b: [UInt8], _ i: Int) -> UInt16? {
        guard i >= 0, i + 1 < b.count else { return nil }
        return UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
    }
    static func u16be(_ b: [UInt8], _ i: Int) -> UInt16? {
        guard i >= 0, i + 1 < b.count else { return nil }
        return (UInt16(b[i]) << 8) | UInt16(b[i + 1])
    }
    static func u32be(_ b: [UInt8], _ i: Int) -> UInt32? {
        guard i >= 0, i + 3 < b.count else { return nil }
        return (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])
    }
    static func u32le(_ b: [UInt8], _ i: Int) -> UInt32? {
        guard i >= 0, i + 3 < b.count else { return nil }
        return UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }

    // MARK: Company identifiers (Bluetooth SIG assigned numbers — only well-known entries)

    static let companies: [UInt16: String] = [
        0x0000: "Ericsson",
        0x0001: "Nokia",
        0x0002: "Intel",
        0x0003: "IBM",
        0x0004: "Toshiba",
        0x0006: "Microsoft",
        0x000A: "Qualcomm (CSR)",
        0x000D: "Texas Instruments",
        0x000F: "Broadcom",
        0x001D: "Qualcomm",
        0x004C: "Apple",
        0x0059: "Nordic Semiconductor",
        0x0075: "Samsung",
        0x0087: "Garmin",
        0x009E: "Bose",
        0x00E0: "Google",
        0x012D: "Sony",
        0x0131: "Cypress Semiconductor",
        0x0157: "Huami (Amazfit / Mi Band)",
        0x0171: "Amazon",
        0x027D: "Huawei",
        0x02E5: "Espressif",
        0x038F: "Xiaomi",
        0x0499: "Ruuvi Innovations",
    ]

    static func companyName(_ id: UInt16) -> String? { companies[id] }

    // MARK: Apple Continuity (community-documented, reverse-engineered type bytes)

    static let appleTypes: [UInt8: String] = [
        0x02: "iBeacon",
        0x03: "AirPrint",
        0x05: "AirDrop",
        0x06: "HomeKit",
        0x07: "Proximity Pairing (AirPods / Beats)",
        0x08: "Hey Siri",
        0x09: "AirPlay Target",
        0x0A: "AirPlay Source",
        0x0B: "Magic Switch",
        0x0C: "Handoff",
        0x0D: "Instant Hotspot (target)",
        0x0E: "Instant Hotspot (source)",
        0x0F: "Nearby Action",
        0x10: "Nearby Info",
        0x12: "Find My (offline finding)",
    ]

    /// Decodes manufacturer data (first two bytes = little-endian company ID).
    static func manufacturer(_ data: Data) -> BTManufacturerInfo? {
        let b = [UInt8](data)
        guard let cid = u16le(b, 0) else { return nil }
        let payload = Array(b.dropFirst(2))
        let name = companyName(cid)
        var details: [String] = []
        var beacon: BTiBeacon?
        var kind: String?

        switch cid {
        case 0x004C:
            let r = appleTLVs(payload)
            details = r.lines
            beacon = r.beacon
            kind = r.kinds.first
        case 0x0006:
            if let scenario = payload.first {
                switch scenario {
                case 0x01: kind = "CDP beacon (Windows / Xbox)"
                case 0x03: kind = "Swift Pair"
                default: kind = String(format: "scenario 0x%02X", scenario)
                }
                details.append("Microsoft beacon: \(kind ?? "")")
            }
        default:
            break
        }

        let company = name ?? String(format: "Company 0x%04X", cid)
        let summary = kind.map { "\(company) · \($0)" } ?? company
        return BTManufacturerInfo(companyID: cid, companyName: name, payloadHex: hex(payload),
                                  details: details, iBeacon: beacon, summary: summary)
    }

    /// Apple manufacturer payload is a sequence of [type][length][value…] TLVs.
    static func appleTLVs(_ p: [UInt8]) -> (lines: [String], kinds: [String], beacon: BTiBeacon?) {
        var lines: [String] = []
        var kinds: [String] = []
        var beacon: BTiBeacon?
        var i = 0
        while i + 1 < p.count {
            let type = p[i]
            let len = Int(p[i + 1])
            let start = i + 2
            let end = min(start + len, p.count)
            let value = start <= end ? Array(p[start..<end]) : []
            let truncated = start + len > p.count
            let typeName = appleTypes[type] ?? String(format: "type 0x%02X", type)
            kinds.append(typeName)
            var line = String(format: "0x%02X ", type) + typeName + " (\(len) B)"
            if truncated { line += " — truncated" }
            switch type {
            case 0x02 where value.count >= 21:
                let uuidBytes = Array(value[0..<16])
                let u = uuidFrom(uuidBytes)
                if let u, let major = u16be(value, 16), let minor = u16be(value, 18) {
                    let power = Int(Int8(bitPattern: value[20]))
                    beacon = BTiBeacon(uuid: u, major: major, minor: minor, measuredPower: power)
                    line += ": \(u.uuidString) major \(major) minor \(minor) @1m \(power) dBm"
                }
            case 0x07 where value.count >= 3:
                if let model = u16be(value, 1) {
                    line += String(format: ": model 0x%04X", model)
                }
            case 0x12:
                if let status = value.first {
                    line += String(format: ": status 0x%02X, rotating key %@", status, value.count > 2 ? "present" : "absent")
                }
            case 0x10 where value.count >= 1:
                line += String(format: ": status flags 0x%02X", value[0])
            default:
                if !value.isEmpty { line += ": " + hex(value) }
            }
            lines.append(line)
            i = start + len
        }
        return (lines, kinds, beacon)
    }

    static func uuidFrom(_ b: [UInt8]) -> UUID? {
        guard b.count == 16 else { return nil }
        let t: uuid_t = (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                         b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])
        return UUID(uuid: t)
    }

    // MARK: GATT names (Bluetooth SIG assigned numbers)

    static let services: [String: String] = [
        "1800": "Generic Access",
        "1801": "Generic Attribute",
        "1802": "Immediate Alert",
        "1803": "Link Loss",
        "1804": "Tx Power",
        "1805": "Current Time",
        "1809": "Health Thermometer",
        "180A": "Device Information",
        "180D": "Heart Rate",
        "180F": "Battery",
        "1810": "Blood Pressure",
        "1812": "Human Interface Device",
        "1814": "Running Speed and Cadence",
        "1816": "Cycling Speed and Cadence",
        "1818": "Cycling Power",
        "1819": "Location and Navigation",
        "181A": "Environmental Sensing",
        "181C": "User Data",
        "181D": "Weight Scale",
        "1826": "Fitness Machine",
        "FD6F": "Exposure Notification",
        "FE2C": "Google Fast Pair",
        "FE59": "Nordic DFU",
        "FE95": "Xiaomi",
        "FEAA": "Eddystone",
        "A11505E0-0001-4B1D-9E2F-0D5E5A11C0DE": "All Sensors test service",
    ]

    static let characteristics: [String: String] = [
        "2A00": "Device Name",
        "2A01": "Appearance",
        "2A04": "Preferred Connection Parameters",
        "2A05": "Service Changed",
        "2A06": "Alert Level",
        "2A07": "Tx Power Level",
        "2A19": "Battery Level",
        "2A1C": "Temperature Measurement",
        "2A23": "System ID",
        "2A24": "Model Number",
        "2A25": "Serial Number",
        "2A26": "Firmware Revision",
        "2A27": "Hardware Revision",
        "2A28": "Software Revision",
        "2A29": "Manufacturer Name",
        "2A2B": "Current Time",
        "2A37": "Heart Rate Measurement",
        "2A38": "Body Sensor Location",
        "2A39": "Heart Rate Control Point",
        "2A4A": "HID Information",
        "2A4B": "Report Map",
        "2A4D": "Report",
        "2A50": "PnP ID",
        "2A6D": "Pressure",
        "2A6E": "Temperature",
        "2A6F": "Humidity",
        "2AA6": "Central Address Resolution",
        CBUUIDL2CAPPSMCharacteristicString: "L2CAP PSM",
        "A11505E0-0002-4B1D-9E2F-0D5E5A11C0DE": "Counter (read / notify)",
        "A11505E0-0003-4B1D-9E2F-0D5E5A11C0DE": "Echo (write / read)",
    ]

    static let descriptors: [String: String] = [
        "2900": "Extended Properties",
        "2901": "User Description",
        "2902": "Client Configuration (CCCD)",
        "2903": "Server Configuration",
        "2904": "Presentation Format",
    ]

    static func serviceName(_ uuid: String) -> String? { services[uuid.uppercased()] }
    static func characteristicName(_ uuid: String) -> String? { characteristics[uuid.uppercased()] }
    static func descriptorName(_ uuid: String) -> String? { descriptors[uuid.uppercased()] }

    /// Known characteristic decoders. Returns nil when unknown or malformed.
    static func decodeCharacteristic(uuid: String, bytes b: [UInt8]) -> String? {
        switch uuid.uppercased() {
        case "2A19":
            guard let v = b.first else { return nil }
            return "\(v) %"
        case "2A00", "2A24", "2A25", "2A26", "2A27", "2A28", "2A29":
            return printableUTF8(b).map { "\"\($0)\"" }
        case "2A01":
            guard let v = u16le(b, 0) else { return nil }
            return String(format: "appearance 0x%04X (category %d)", v, v >> 6)
        case "2A07":
            guard let v = b.first else { return nil }
            return "\(Int(Int8(bitPattern: v))) dBm"
        case "2A06":
            guard let v = b.first else { return nil }
            return ["No Alert", "Mild Alert", "High Alert"][btSafe: Int(v)] ?? "level \(v)"
        case "2A37":
            return heartRate(b)
        case "2A38":
            guard let v = b.first else { return nil }
            return ["Other", "Chest", "Wrist", "Finger", "Hand", "Ear Lobe", "Foot"][btSafe: Int(v)] ?? "location \(v)"
        case "2A6E":
            guard let v = u16le(b, 0) else { return nil }
            return String(format: "%.2f °C", Double(Int16(bitPattern: v)) / 100)
        case "2A6F":
            guard let v = u16le(b, 0) else { return nil }
            return String(format: "%.2f %%RH", Double(v) / 100)
        case "2A6D":
            guard let v = u32le(b, 0) else { return nil }
            return String(format: "%.1f hPa", Double(v) / 10 / 100)
        case "2A50":
            guard b.count >= 7, let vid = u16le(b, 1), let pid = u16le(b, 3), let ver = u16le(b, 5) else { return nil }
            let src = b[0] == 1 ? "Bluetooth SIG" : (b[0] == 2 ? "USB-IF" : "source \(b[0])")
            return String(format: "%@ vendor 0x%04X product 0x%04X version 0x%04X", src, vid, pid, ver)
        case "2A23":
            return b.count == 8 ? "System ID " + hex(b, separator: ":") : nil
        case CBUUIDL2CAPPSMCharacteristicString.uppercased():
            guard let v = u16le(b, 0) else { return nil }
            return "PSM \(v) (0x\(String(format: "%04X", v)))"
        case "A11505E0-0002-4B1D-9E2F-0D5E5A11C0DE":
            guard let v = u32le(b, 0) else { return nil }
            return "counter \(v)"
        default:
            return nil
        }
    }

    /// Heart Rate Measurement (0x2A37) per the Bluetooth HRS spec.
    static func heartRate(_ b: [UInt8]) -> String? {
        guard let flags = b.first else { return nil }
        var i = 1
        var parts: [String] = []
        if flags & 0x01 == 0 {
            guard i < b.count else { return nil }
            parts.append("\(b[i]) bpm"); i += 1
        } else {
            guard let v = u16le(b, i) else { return nil }
            parts.append("\(v) bpm"); i += 2
        }
        let contact = (flags >> 1) & 0x03
        if contact == 2 { parts.append("no skin contact") }
        if contact == 3 { parts.append("skin contact") }
        if flags & 0x08 != 0, let e = u16le(b, i) {
            parts.append("energy \(e) kJ"); i += 2
        }
        if flags & 0x10 != 0 {
            var rr: [String] = []
            while let v = u16le(b, i) {
                rr.append(String(format: "%.0f", Double(v) / 1024 * 1000)); i += 2
            }
            if !rr.isEmpty { parts.append("RR " + rr.joined(separator: "/") + " ms") }
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Service data

    static func serviceData(uuid: String, bytes: [UInt8]) -> [String] {
        switch uuid.uppercased() {
        case "FEAA": return eddystone(bytes)
        default: return []
        }
    }

    static let eddystoneSchemes = ["http://www.", "https://www.", "http://", "https://"]
    static let eddystoneExpansions = [".com/", ".org/", ".edu/", ".net/", ".info/", ".biz/", ".gov/",
                                      ".com", ".org", ".edu", ".net", ".info", ".biz", ".gov"]

    /// Eddystone UID / URL / TLM / EID frame decoding (Google spec).
    static func eddystone(_ b: [UInt8]) -> [String] {
        guard let frame = b.first else { return [] }
        switch frame {
        case 0x00:
            guard b.count >= 18 else { return ["Eddystone-UID (truncated)"] }
            let tx = Int(Int8(bitPattern: b[1]))
            return ["Eddystone-UID",
                    "namespace " + hex(Array(b[2..<12]), separator: ""),
                    "instance " + hex(Array(b[12..<18]), separator: ""),
                    "Tx @0m \(tx) dBm"]
        case 0x10:
            guard b.count >= 3 else { return ["Eddystone-URL (truncated)"] }
            let tx = Int(Int8(bitPattern: b[1]))
            var url = eddystoneSchemes[btSafe: Int(b[2])] ?? "?"
            for c in b.dropFirst(3) {
                if Int(c) < eddystoneExpansions.count {
                    url += eddystoneExpansions[Int(c)]
                } else if c >= 0x21 && c <= 0x7E {
                    url += String(UnicodeScalar(c))
                } else {
                    url += "?"
                }
            }
            return ["Eddystone-URL", url, "Tx @0m \(tx) dBm"]
        case 0x20:
            guard b.count >= 14, b[1] == 0x00,
                  let mv = u16be(b, 2), let adv = u32be(b, 6), let sec = u32be(b, 10) else {
                return ["Eddystone-TLM (encrypted or truncated)"]
            }
            let temp = Double(Int8(bitPattern: b[4])) + Double(b[5]) / 256
            var lines = ["Eddystone-TLM"]
            lines.append(mv == 0 ? "battery: not reported" : "battery \(mv) mV")
            lines.append(b[4] == 0x80 && b[5] == 0x00 ? "temp: not reported" : String(format: "temp %.2f °C", temp))
            lines.append("adv count \(adv)")
            lines.append(String(format: "uptime %.0f s", Double(sec) / 10))
            return lines
        case 0x30:
            guard b.count >= 10 else { return ["Eddystone-EID (truncated)"] }
            return ["Eddystone-EID", "ephemeral id " + hex(Array(b[2..<10]), separator: "")]
        default:
            return [String(format: "Eddystone frame 0x%02X", frame)]
        }
    }

    // MARK: Distance

    /// Log-distance path-loss estimate: d = 10^((P1m − RSSI) / (10·n)).
    static func distance(rssi: Int, powerAt1m: Int, exponent n: Double = 2.5) -> Double {
        guard rssi < 0 else { return 0.1 }
        let d = pow(10, Double(powerAt1m - rssi) / (10 * n))
        return min(max(d, 0.05), 200)
    }

    static func distanceText(_ m: Double) -> String {
        m < 10 ? String(format: "≈%.1f m", m) : String(format: "≈%.0f m", m)
    }

    /// Stable 0..<1 hash of a string (FNV-1a) — used to place devices on the radar.
    static func stableUnit(_ s: String) -> Double {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x100000001b3
        }
        return Double(h % 10_000) / 10_000
    }
}

fileprivate extension Array {
    subscript(btSafe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}

// MARK: - Scanner models

struct BTRssiSample: Identifiable {
    let id = UUID()
    let t: Date
    let rssi: Int
}

/// One advertisement, parsed on the Core Bluetooth queue.
struct BTAdvert {
    let id: UUID
    let name: String?
    let localName: String?
    let rssi: Int
    let txPower: Int?
    let connectable: Bool?
    let manufacturer: Data?
    let manufacturerInfo: BTManufacturerInfo?
    let services: [String]
    let serviceData: [String: Data]
    let serviceDataLines: [String]
    let overflow: [String]
    let solicited: [String]
    let time: Date
}

struct BTDevice: Identifiable {
    let id: UUID
    var name: String?
    var localName: String?
    var rssi: Int
    var smoothed: Double
    var rssiMin: Int
    var rssiMax: Int
    var rssiSum: Double = 0
    var rssiCount: Int = 0
    var history: [BTRssiSample] = []
    var txPower: Int?
    var connectable: Bool?
    var manufacturer: Data?
    var manufacturerInfo: BTManufacturerInfo?
    var services: [String] = []
    var serviceData: [String: Data] = [:]
    var serviceDataLines: [String] = []
    var overflow: [String] = []
    var solicited: [String] = []
    var firstSeen: Date
    var lastSeen: Date
    var advCount: Int = 0

    var displayName: String {
        if let n = localName, !n.isEmpty { return n }
        if let n = name, !n.isEmpty { return n }
        return L("Unnamed")
    }
    var isNamed: Bool { (localName?.isEmpty == false) || (name?.isEmpty == false) }
    var averageRSSI: Double { rssiCount > 0 ? rssiSum / Double(rssiCount) : Double(rssi) }

    /// Reference power at 1 m and where it came from.
    var reference: (power: Int, source: String) {
        if let b = manufacturerInfo?.iBeacon { return (b.measuredPower, L("iBeacon measured power")) }
        if let tx = txPower { return (tx - 41, L("TX power \(tx) dBm − 41 dB (1 m free-space loss)")) }
        return (-59, L("assumed −59 dBm @1 m (no TX power advertised)"))
    }
    var distance: Double { BTDecode.distance(rssi: Int(smoothed.rounded()), powerAt1m: reference.power) }

    var kindSummary: String {
        if let m = manufacturerInfo { return m.summary }
        if let s = services.first { return BTDecode.serviceName(s) ?? L("Service \(s)") }
        return L("No manufacturer data")
    }

    mutating func apply(_ a: BTAdvert) {
        if let n = a.name { name = n }
        if let n = a.localName { localName = n }
        rssi = a.rssi
        smoothed = smoothed * 0.7 + Double(a.rssi) * 0.3
        rssiMin = min(rssiMin, a.rssi)
        rssiMax = max(rssiMax, a.rssi)
        rssiSum += Double(a.rssi)
        rssiCount += 1
        if let t = a.txPower { txPower = t }
        if let c = a.connectable { connectable = c }
        if let m = a.manufacturer { manufacturer = m; manufacturerInfo = a.manufacturerInfo }
        if !a.services.isEmpty { services = a.services }
        if !a.serviceData.isEmpty { serviceData = a.serviceData; serviceDataLines = a.serviceDataLines }
        if !a.overflow.isEmpty { overflow = a.overflow }
        if !a.solicited.isEmpty { solicited = a.solicited }
        lastSeen = a.time
        advCount += 1
    }
}

/// A peripheral already connected to the system (AirPods, keyboards, watches…).
struct BTSystemDevice: Identifiable {
    let id: UUID
    let name: String
    let matchedServices: [String]
}

/// Thread-safe hand-off between the Core Bluetooth queue and the main actor.
final class BTScanBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var adverts: [BTAdvert] = []
    private var peripherals: [UUID: CBPeripheral] = [:]

    func push(_ a: BTAdvert, _ p: CBPeripheral) {
        lock.lock(); defer { lock.unlock() }
        if adverts.count < 6000 { adverts.append(a) }
        if peripherals[a.id] == nil { peripherals[a.id] = p }
    }

    func drain() -> ([BTAdvert], [UUID: CBPeripheral]) {
        lock.lock(); defer { lock.unlock() }
        let r = (adverts, peripherals)
        adverts.removeAll(keepingCapacity: true)
        peripherals.removeAll()
        return r
    }
}

// MARK: - GATT models

struct BTGattDescriptor: Identifiable {
    let id: ObjectIdentifier
    let uuid: String
    let value: String?
    var name: String { BTDecode.descriptorName(uuid) ?? uuid }
}

struct BTGattCharacteristic: Identifiable {
    let id: ObjectIdentifier
    let uuid: String
    let properties: CBCharacteristicProperties
    let descriptors: [BTGattDescriptor]
    var name: String? { BTDecode.characteristicName(uuid) }

    var propertyNames: [String] {
        var out: [String] = []
        if properties.contains(.broadcast) { out.append("broadcast") }
        if properties.contains(.read) { out.append("read") }
        if properties.contains(.writeWithoutResponse) { out.append("write w/o resp") }
        if properties.contains(.write) { out.append("write") }
        if properties.contains(.notify) { out.append("notify") }
        if properties.contains(.indicate) { out.append("indicate") }
        if properties.contains(.authenticatedSignedWrites) { out.append("signed write") }
        if properties.contains(.extendedProperties) { out.append("extended") }
        return out
    }
    var canRead: Bool { properties.contains(.read) }
    var canWrite: Bool { properties.contains(.write) || properties.contains(.writeWithoutResponse) }
    var canNotify: Bool { properties.contains(.notify) || properties.contains(.indicate) }
}

struct BTGattService: Identifiable {
    let id: ObjectIdentifier
    let uuid: String
    let isPrimary: Bool
    let characteristics: [BTGattCharacteristic]
    var name: String? { BTDecode.serviceName(uuid) }
}

struct BTCharValue {
    let data: Data
    let at: Date
    var bytes: [UInt8] { [UInt8](data) }
}

struct BTDistanceSample: Identifiable {
    let id = UUID()
    let t: Date
    let meters: Double
}

// MARK: - Central engine

@MainActor
final class BluetoothToolbox: NSObject, ObservableObject {
    nonisolated static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    // Manager state
    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var authorization: CBManagerAuthorization = CBManager.authorization
    @Published private(set) var activated = false

    // Scanner
    @Published private(set) var isScanning = false
    @Published private(set) var devices: [UUID: BTDevice] = [:]
    @Published private(set) var scanStartedAt: Date?
    @Published private(set) var advertsReceived = 0
    @Published private(set) var systemDevices: [BTSystemDevice] = []
    @Published private(set) var systemDevicesCheckedAt: Date?
    @Published var pinned: Set<UUID> = []

    // GATT
    @Published private(set) var gattTarget: UUID?
    @Published private(set) var gattTargetName: String = ""
    @Published private(set) var gattState: CBPeripheralState = .disconnected
    @Published private(set) var gattServices: [BTGattService] = []
    @Published private(set) var values: [ObjectIdentifier: BTCharValue] = [:]
    @Published private(set) var notifying: Set<ObjectIdentifier> = []
    @Published private(set) var gattLog: [String] = []
    @Published private(set) var connectionRSSI: Int?
    @Published private(set) var connectionRSSIHistory: [BTRssiSample] = []
    @Published private(set) var writeLimitWithResponse: Int?
    @Published private(set) var writeLimitWithoutResponse: Int?
    @Published private(set) var l2capStatus: String?
    @Published private(set) var l2capPSMHint: UInt16?
    @Published var autoRSSI = false { didSet { configureRSSITimer() } }

    // Channel Sounding (iOS 27)
    @Published private(set) var csActive = false
    @Published private(set) var csStatus: String?
    @Published private(set) var csSamples: [BTDistanceSample] = []

    private var central: CBCentralManager?
    private let queue = DispatchQueue(label: "com.1moby.allsensors.bt-toolbox", qos: .userInitiated)
    private nonisolated let buffer = BTScanBuffer()
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var connected: CBPeripheral?
    private var charRefs: [ObjectIdentifier: CBCharacteristic] = [:]
    private var l2capChannel: CBL2CAPChannel?
    private var flushTimer: Timer?
    private var rssiTimer: Timer?
    private var wantsScan = false

    nonisolated static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    // MARK: Lifecycle

    /// Creates the central on first open (triggers the Bluetooth permission prompt if needed).
    func activate() {
        guard central == nil else { return }
        activated = true
        authorization = CBManager.authorization
        central = CBCentralManager(delegate: self, queue: queue,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    /// Called when the toolbox disappears.
    func suspend() {
        stopScan()
        disconnect()
        autoRSSI = false
    }

    // MARK: Capabilities

    var supportsExtendedScan: Bool { CBCentralManager.supports(.extendedScanAndConnect) }

    var supportsChannelSounding: Bool? {
        if #available(iOS 27.0, *) { return CBCentralManager.supports(.channelSounding) }
        return nil
    }

    // MARK: Scanner

    func startScan() {
        activate()
        wantsScan = true
        guard let central, state == .poweredOn else { return }
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isScanning = true
        if scanStartedAt == nil { scanStartedAt = Date() }
        startFlushTimer()
        refreshSystemDevices()
    }

    func stopScan() {
        wantsScan = false
        central?.stopScan()
        isScanning = false
        flushTimer?.invalidate()
        flushTimer = nil
        flush()
    }

    func clearDevices() {
        devices.removeAll()
        pinned.removeAll()
        advertsReceived = 0
        scanStartedAt = isScanning ? Date() : nil
        peripherals = peripherals.filter { $0.key == gattTarget }
    }

    func togglePin(_ id: UUID) {
        if pinned.contains(id) { pinned.remove(id) } else if pinned.count < 6 { pinned.insert(id) }
    }

    /// Services commonly exposed by system-connected accessories.
    static let systemServiceProbe = ["180F", "1812", "180A", "180D", "1800", "1805", "FE2C"]

    func refreshSystemDevices() {
        guard let central, state == .poweredOn else { return }
        var found: [UUID: (String, [String])] = [:]
        for s in Self.systemServiceProbe {
            for p in central.retrieveConnectedPeripherals(withServices: [CBUUID(string: s)]) {
                peripherals[p.identifier] = p
                var entry = found[p.identifier] ?? (p.name ?? L("Unnamed"), [])
                entry.1.append(BTDecode.serviceName(s) ?? s)
                found[p.identifier] = entry
            }
        }
        systemDevices = found.map { BTSystemDevice(id: $0.key, name: $0.value.0, matchedServices: $0.value.1) }
            .sorted { $0.name < $1.name }
        systemDevicesCheckedAt = Date()
    }

    private func startFlushTimer() {
        guard flushTimer == nil else { return }
        let t = Timer(timeInterval: 0.33, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        // .common mode keeps firing while the user scrolls or drags a slider.
        RunLoop.main.add(t, forMode: .common)
        flushTimer = t
    }

    private func flush() {
        let (adverts, newPeripherals) = buffer.drain()
        for (k, v) in newPeripherals where peripherals[k] == nil { peripherals[k] = v }
        guard !adverts.isEmpty else { return }
        var batch: [UUID: (sum: Int, n: Int, t: Date)] = [:]
        var updated = devices
        for a in adverts {
            if var d = updated[a.id] {
                d.apply(a)
                updated[a.id] = d
            } else {
                var d = BTDevice(id: a.id, name: a.name, localName: a.localName, rssi: a.rssi,
                                 smoothed: Double(a.rssi), rssiMin: a.rssi, rssiMax: a.rssi,
                                 firstSeen: a.time, lastSeen: a.time)
                d.apply(a)
                d.smoothed = Double(a.rssi)
                updated[a.id] = d
            }
            let e = batch[a.id] ?? (0, 0, a.time)
            batch[a.id] = (e.sum + a.rssi, e.n + 1, a.time)
        }
        // One averaged history point per device per flush keeps charts light.
        for (id, e) in batch {
            guard var d = updated[id] else { continue }
            d.history.append(BTRssiSample(t: e.t, rssi: Int((Double(e.sum) / Double(e.n)).rounded())))
            if d.history.count > 240 { d.history.removeFirst(d.history.count - 240) }
            updated[id] = d
        }
        devices = updated
        advertsReceived += adverts.count
    }

    // MARK: GATT actions

    func connect(_ id: UUID) {
        activate()
        guard let central, state == .poweredOn else {
            log("Bluetooth is not powered on")
            return
        }
        if let current = connected, current.identifier != id { central.cancelPeripheralConnection(current) }
        guard let p = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            log("Peripheral \(id.uuidString.prefix(8)) is no longer known — rescan")
            return
        }
        resetGatt()
        peripherals[id] = p
        connected = p
        gattTarget = id
        gattTargetName = devices[id]?.displayName ?? p.name ?? L("Unnamed")
        gattState = .connecting
        p.delegate = self
        log("Connecting to \(gattTargetName)…")
        central.connect(p, options: nil)
    }

    func disconnect() {
        guard let p = connected else { return }
        if #available(iOS 27.0, *), csActive { p.cancelChannelSoundingSession() }
        central?.cancelPeripheralConnection(p)
        // A cancelled *pending* connection may not produce a delegate callback.
        if gattState == .connecting { gattState = .disconnected }
        log("Disconnect requested")
    }

    private func resetGatt() {
        gattServices = []
        values = [:]
        notifying = []
        charRefs = [:]
        connectionRSSI = nil
        connectionRSSIHistory = []
        writeLimitWithResponse = nil
        writeLimitWithoutResponse = nil
        l2capStatus = nil
        l2capPSMHint = nil
        l2capChannel = nil
        csActive = false
        csStatus = nil
        csSamples = []
    }

    func read(_ id: ObjectIdentifier) {
        guard let p = connected, let c = charRefs[id] else { return }
        guard c.properties.contains(.read) else { log("Characteristic is not readable"); return }
        p.readValue(for: c)
    }

    func readAll() {
        guard let p = connected else { return }
        var n = 0
        for c in charRefs.values where c.properties.contains(.read) {
            p.readValue(for: c); n += 1
        }
        log("Reading \(n) readable characteristics…")
    }

    func write(_ id: ObjectIdentifier, bytes: [UInt8], withResponse: Bool) {
        guard let p = connected, let c = charRefs[id] else { return }
        let type: CBCharacteristicWriteType = withResponse ? .withResponse : .withoutResponse
        if withResponse && !c.properties.contains(.write) { log("Characteristic does not support write with response"); return }
        if !withResponse && !c.properties.contains(.writeWithoutResponse) { log("Characteristic does not support write without response"); return }
        let limit = p.maximumWriteValueLength(for: type)
        if !withResponse && bytes.count > limit {
            log("Payload \(bytes.count) B exceeds write-without-response limit \(limit) B")
            return
        }
        p.writeValue(Data(bytes), for: c, type: type)
        log("→ write\(withResponse ? "" : " (no resp)") \(shortUUID(c.uuid.uuidString)): \(BTDecode.hex(bytes))")
    }

    func setNotify(_ id: ObjectIdentifier, _ on: Bool) {
        guard let p = connected, let c = charRefs[id] else { return }
        guard c.properties.contains(.notify) || c.properties.contains(.indicate) else { return }
        p.setNotifyValue(on, for: c)
    }

    func readRSSI() { connected?.readRSSI() }

    func openL2CAP(psm: UInt16) {
        guard let p = connected, gattState == .connected else { return }
        l2capStatus = L("Opening PSM \(psm)…")
        p.openL2CAPChannel(CBL2CAPPSM(psm))
    }

    func closeL2CAP() {
        l2capChannel?.inputStream?.close()
        l2capChannel?.outputStream?.close()
        l2capChannel = nil
        l2capStatus = "Closed"
    }

    func startChannelSounding() {
        guard let p = connected, gattState == .connected else { return }
        if #available(iOS 27.0, *) {
            csStatus = "Starting session…"
            csActive = true
            p.startChannelSoundingSession(CBChannelSoundingSessionConfiguration(role: .initiator))
            log("Channel Sounding session requested (initiator)")
        }
    }

    func cancelChannelSounding() {
        guard let p = connected else { return }
        if #available(iOS 27.0, *) {
            p.cancelChannelSoundingSession()
            csStatus = "Cancel requested"
        }
    }

    private func configureRSSITimer() {
        rssiTimer?.invalidate()
        rssiTimer = nil
        guard autoRSSI else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.gattState == .connected else { return }
                self.connected?.readRSSI()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        rssiTimer = t
    }

    private func updateWriteLimits() {
        guard let p = connected else { return }
        writeLimitWithResponse = p.maximumWriteValueLength(for: .withResponse)
        writeLimitWithoutResponse = p.maximumWriteValueLength(for: .withoutResponse)
    }

    func log(_ s: String, at date: Date = Date()) {
        gattLog.append("\(Self.timeFormatter.string(from: date))  \(s)")
        if gattLog.count > 400 { gattLog.removeFirst(gattLog.count - 400) }
    }

    func clearLog() { gattLog.removeAll() }

    private func shortUUID(_ s: String) -> String {
        BTDecode.characteristicName(s) ?? (s.count > 8 ? String(s.prefix(8)) + "…" : s)
    }

    // MARK: Snapshot helpers (run on the Core Bluetooth queue)

    nonisolated static func snapshot(_ p: CBPeripheral) -> ([BTGattService], [ObjectIdentifier: CBCharacteristic], [ObjectIdentifier: BTCharValue]) {
        var refs: [ObjectIdentifier: CBCharacteristic] = [:]
        var vals: [ObjectIdentifier: BTCharValue] = [:]
        let services: [BTGattService] = (p.services ?? []).map { s in
            let chars: [BTGattCharacteristic] = (s.characteristics ?? []).map { c in
                let cid = ObjectIdentifier(c)
                refs[cid] = c
                if let v = c.value { vals[cid] = BTCharValue(data: v, at: Date()) }
                let descs = (c.descriptors ?? []).map { d in
                    BTGattDescriptor(id: ObjectIdentifier(d), uuid: d.uuid.uuidString, value: describeDescriptor(d.value))
                }
                return BTGattCharacteristic(id: cid, uuid: c.uuid.uuidString, properties: c.properties, descriptors: descs)
            }
            return BTGattService(id: ObjectIdentifier(s), uuid: s.uuid.uuidString, isPrimary: s.isPrimary, characteristics: chars)
        }
        return (services, refs, vals)
    }

    nonisolated static func describeDescriptor(_ v: Any?) -> String? {
        switch v {
        case let s as String: return "\"\(s)\""
        case let n as NSNumber: return n.stringValue
        case let d as Data: return BTDecode.hex(d)
        case nil: return nil
        default: return String(describing: v)
        }
    }

    nonisolated static func parse(peripheral: CBPeripheral, ad: [String: Any], rssi: Int, at time: Date) -> BTAdvert {
        let mfg = ad[CBAdvertisementDataManufacturerDataKey] as? Data
        let sd = (ad[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]) ?? [:]
        var sdStrings: [String: Data] = [:]
        var sdLines: [String] = []
        for (k, v) in sd {
            sdStrings[k.uuidString] = v
            sdLines += BTDecode.serviceData(uuid: k.uuidString, bytes: [UInt8](v))
        }
        func uuids(_ key: String) -> [String] {
            ((ad[key] as? [CBUUID]) ?? []).map(\.uuidString)
        }
        return BTAdvert(
            id: peripheral.identifier,
            name: peripheral.name,
            localName: ad[CBAdvertisementDataLocalNameKey] as? String,
            rssi: rssi,
            txPower: (ad[CBAdvertisementDataTxPowerLevelKey] as? NSNumber)?.intValue,
            connectable: (ad[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue,
            manufacturer: mfg,
            manufacturerInfo: mfg.flatMap { BTDecode.manufacturer($0) },
            services: uuids(CBAdvertisementDataServiceUUIDsKey),
            serviceData: sdStrings,
            serviceDataLines: sdLines,
            overflow: uuids(CBAdvertisementDataOverflowServiceUUIDsKey),
            solicited: uuids(CBAdvertisementDataSolicitedServiceUUIDsKey),
            time: time)
    }

    /// Ordered hop to the main actor (unlike `Task`, `DispatchQueue.main.async` is FIFO).
    nonisolated func onMain(_ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
    }

    nonisolated func publishSnapshot(_ p: CBPeripheral) {
        let (services, refs, vals) = Self.snapshot(p)
        onMain { [weak self] in
            guard let self, self.connected === p else { return }
            self.gattServices = services
            self.charRefs = refs
            for (k, v) in vals where self.values[k] == nil { self.values[k] = v }
        }
    }
}

// MARK: Central delegate

extension BluetoothToolbox: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        onMain { [weak self] in
            guard let self else { return }
            self.state = s
            self.authorization = CBManager.authorization
            if s == .poweredOn {
                if self.wantsScan { self.startScan() } else { self.refreshSystemDevices() }
            } else {
                self.isScanning = false
                if self.gattState != .disconnected {
                    self.gattState = .disconnected
                    self.log("Bluetooth state changed — connection lost")
                }
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let r = RSSI.intValue
        guard r < 0 else { return } // 127 = unavailable
        buffer.push(Self.parse(peripheral: peripheral, ad: advertisementData, rssi: r, at: Date()), peripheral)
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let now = Date()
        peripheral.discoverServices(nil)
        onMain { [weak self] in
            guard let self, self.connected === peripheral else { return }
            self.gattState = .connected
            self.log("Connected — discovering services…", at: now)
            self.updateWriteLimits()
            peripheral.readRSSI()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let msg = error?.localizedDescription ?? "unknown error"
        onMain { [weak self] in
            guard let self, self.connected === peripheral else { return }
            self.gattState = .disconnected
            self.log("✕ Failed to connect: \(msg)")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let msg = error?.localizedDescription
        let now = Date()
        onMain { [weak self] in
            guard let self, self.connected === peripheral else { return }
            self.gattState = .disconnected
            self.notifying = []
            self.csActive = false
            self.l2capChannel = nil
            if self.l2capStatus != nil { self.l2capStatus = "Closed (disconnected)" }
            self.log(msg.map { "✕ Disconnected: \($0)" } ?? "Disconnected", at: now)
        }
    }
}

// MARK: Peripheral delegate

extension BluetoothToolbox: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let msg = error?.localizedDescription
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
        let n = peripheral.services?.count ?? 0
        publishSnapshot(peripheral)
        onMain { [weak self] in
            self?.log(msg.map { "✕ Service discovery: \($0)" } ?? "Found \(n) service(s)")
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] { peripheral.discoverDescriptors(for: c) }
        let msg = error?.localizedDescription
        let svc = service.uuid.uuidString
        let n = service.characteristics?.count ?? 0
        publishSnapshot(peripheral)
        onMain { [weak self] in
            let name = BTDecode.serviceName(svc) ?? svc
            self?.log(msg.map { "✕ \(name): \($0)" } ?? "\(name): \(n) characteristic(s)")
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        // Read only the human-readable descriptors; CCCD state is reflected by `isNotifying`.
        for d in characteristic.descriptors ?? [] {
            let u = d.uuid.uuidString
            if u == CBUUIDCharacteristicUserDescriptionString || u == CBUUIDCharacteristicFormatString {
                peripheral.readValue(for: d)
            }
        }
        publishSnapshot(peripheral)
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: Error?) {
        publishSnapshot(peripheral)
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = ObjectIdentifier(characteristic)
        let uuid = characteristic.uuid.uuidString
        let data = characteristic.value
        let notifyingNow = characteristic.isNotifying
        let msg = error?.localizedDescription
        let now = Date()
        onMain { [weak self] in
            guard let self, self.connected === peripheral else { return }
            let label = self.shortUUID(uuid)
            if let msg { self.log("✕ read \(label): \(msg)", at: now); return }
            guard let data else { return }
            self.values[id] = BTCharValue(data: data, at: now)
            let bytes = [UInt8](data)
            if uuid.uppercased() == CBUUIDL2CAPPSMCharacteristicString.uppercased(), let psm = BTDecode.u16le(bytes, 0) {
                self.l2capPSMHint = psm
            }
            let decoded = BTDecode.decodeCharacteristic(uuid: uuid, bytes: bytes) ?? BTDecode.printableUTF8(bytes).map { "\"\($0)\"" }
            let arrow = notifyingNow ? "⇠ notify" : "← read"
            self.log("\(arrow) \(label): \(BTDecode.hex(bytes))\(decoded.map { "  [\($0)]" } ?? "")", at: now)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid.uuidString
        let msg = error?.localizedDescription
        onMain { [weak self] in
            guard let self else { return }
            self.log(msg.map { "✕ write \(self.shortUUID(uuid)): \($0)" } ?? "✓ write acknowledged \(self.shortUUID(uuid))")
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let id = ObjectIdentifier(characteristic)
        let on = characteristic.isNotifying
        let uuid = characteristic.uuid.uuidString
        let msg = error?.localizedDescription
        onMain { [weak self] in
            guard let self else { return }
            if on { self.notifying.insert(id) } else { self.notifying.remove(id) }
            self.log(msg.map { "✕ notify \(self.shortUUID(uuid)): \($0)" } ?? "Notifications \(on ? "ON" : "OFF") for \(self.shortUUID(uuid))")
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        let r = RSSI.intValue
        let failed = error != nil
        let now = Date()
        onMain { [weak self] in
            guard let self, !failed, r < 0 else { return }
            self.connectionRSSI = r
            self.connectionRSSIHistory.append(BTRssiSample(t: now, rssi: r))
            if self.connectionRSSIHistory.count > 180 { self.connectionRSSIHistory.removeFirst() }
            self.updateWriteLimits()
        }
    }

    nonisolated func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        let n = peripheral.name
        onMain { [weak self] in
            guard let self, self.connected === peripheral, let n else { return }
            self.gattTargetName = n
            self.log("Name changed → \(n)")
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        peripheral.discoverServices(nil)
        onMain { [weak self] in self?.log("Services changed (\(invalidatedServices.count) invalidated) — rediscovering") }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didOpen channel: CBL2CAPChannel?, error: Error?) {
        let msg = error?.localizedDescription
        let psm = channel?.psm
        onMain { [weak self] in
            guard let self else { return }
            if let channel, let psm {
                self.l2capChannel = channel
                self.l2capStatus = L("Open on PSM \(psm) — streams available")
                self.log("L2CAP channel open (PSM \(psm))")
            } else {
                self.l2capStatus = L("Failed: \(msg ?? L("unknown error"))")
                self.log("✕ L2CAP: \(msg ?? "unknown error")")
            }
        }
    }

    @available(iOS 27.0, *)
    nonisolated func peripheral(_ peripheral: CBPeripheral, didReceive results: CBChannelSoundingProcedureResults?, error: Error?) {
        let meters = results?.distance
        let msg = error?.localizedDescription
        let now = Date()
        onMain { [weak self] in
            guard let self else { return }
            if let msg { self.csStatus = L("Procedure error: \(msg)"); return }
            guard let meters, meters.isFinite else { return }
            self.csStatus = LF("Measuring — %.2f m", meters)
            self.csSamples.append(BTDistanceSample(t: now, meters: meters))
            if self.csSamples.count > 240 { self.csSamples.removeFirst() }
        }
    }

    @available(iOS 27.0, *)
    nonisolated func peripheral(_ peripheral: CBPeripheral, didCompleteChannelSoundingSession error: Error?) {
        let msg = error?.localizedDescription
        onMain { [weak self] in
            guard let self else { return }
            self.csActive = false
            self.csStatus = msg.map { L("Session ended: \($0)") } ?? "Session complete"
            self.log(self.csStatus ?? "")
        }
    }
}

// MARK: - Peripheral / beacon mode

@MainActor
final class BTAdvertiser: NSObject, ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case beacon = "iBeacon"
        case gatt = "GATT server"
        var id: String { rawValue }
    }

    static let serviceUUID = CBUUID(string: "A11505E0-0001-4B1D-9E2F-0D5E5A11C0DE")
    static let counterUUID = CBUUID(string: "A11505E0-0002-4B1D-9E2F-0D5E5A11C0DE")
    static let echoUUID = CBUUID(string: "A11505E0-0003-4B1D-9E2F-0D5E5A11C0DE")
    static let psmUUID = CBUUID(string: CBUUIDL2CAPPSMCharacteristicString)
    static let defaultBeaconUUID = "E2C56DB5-DFFB-48D2-B060-D0F5A71096E0"

    @Published var mode: Mode = .beacon
    @Published var beaconUUID = BTAdvertiser.defaultBeaconUUID
    @Published var major = "1"
    @Published var minor = "1"
    /// Blank = let iOS use the device default.
    @Published var measuredPower = ""

    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var isAdvertising = false
    @Published private(set) var activeMode: Mode?
    @Published private(set) var lastError: String?
    @Published private(set) var log: [String] = []
    @Published private(set) var subscribers = 0
    @Published private(set) var counter: UInt32 = 0
    @Published private(set) var readRequests = 0
    @Published private(set) var lastEcho: Data?
    @Published private(set) var publishedPSM: UInt16?

    private var manager: CBPeripheralManager?
    private var pendingStart = false
    private var counterChar: CBMutableCharacteristic?
    private var tick: Timer?
    private var pendingNotify = false
    private var serverChannels: [CBL2CAPChannel] = []

    var isSupportedState: Bool { state != .unsupported }

    func start() {
        lastError = nil
        if manager == nil {
            pendingStart = true
            manager = CBPeripheralManager(delegate: self, queue: nil,
                                          options: [CBPeripheralManagerOptionShowPowerAlertKey: false])
            return
        }
        guard let manager, manager.state == .poweredOn else {
            pendingStart = true
            return
        }
        pendingStart = false
        stopInternal(keepManager: true)
        switch mode {
        case .beacon: startBeacon(manager)
        case .gatt: startGATT(manager)
        }
    }

    func stop() {
        pendingStart = false
        stopInternal(keepManager: true)
        append("Stopped")
    }

    private func stopInternal(keepManager: Bool) {
        tick?.invalidate(); tick = nil
        guard let manager else { return }
        if manager.isAdvertising { manager.stopAdvertising() }
        manager.removeAllServices()
        if let psm = publishedPSM { manager.unpublishL2CAPChannel(CBL2CAPPSM(psm)) }
        publishedPSM = nil
        serverChannels = []
        counterChar = nil
        isAdvertising = false
        activeMode = nil
        subscribers = 0
    }

    private func startBeacon(_ manager: CBPeripheralManager) {
        guard let uuid = UUID(uuidString: beaconUUID.trimmingCharacters(in: .whitespaces)) else {
            lastError = "Invalid proximity UUID"; return
        }
        guard let ma = UInt16(major), let mi = UInt16(minor) else {
            lastError = "Major / minor must be 0–65535"; return
        }
        var power: NSNumber?
        if !measuredPower.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let p = Int(measuredPower), (-127...0).contains(p) else {
                lastError = "Measured power must be −127…0 dBm"; return
            }
            power = NSNumber(value: p)
        }
        let region = CLBeaconRegion(uuid: uuid, major: ma, minor: mi, identifier: "com.1moby.allsensors.beacon")
        let data = region.peripheralData(withMeasuredPower: power)
        guard let ad = data as? [String: Any] else {
            lastError = "Could not build iBeacon advertisement"; return
        }
        activeMode = .beacon
        manager.startAdvertising(ad)
        append("Advertising iBeacon \(uuid.uuidString.prefix(8))… major \(ma) minor \(mi)")
    }

    private func startGATT(_ manager: CBPeripheralManager) {
        let service = CBMutableService(type: Self.serviceUUID, primary: true)
        let counter = CBMutableCharacteristic(type: Self.counterUUID, properties: [.read, .notify],
                                              value: nil, permissions: [.readable])
        counter.descriptors = [CBMutableDescriptor(type: CBUUID(string: CBUUIDCharacteristicUserDescriptionString),
                                                   value: "Counter (uint32 LE, +1/s)")]
        let echo = CBMutableCharacteristic(type: Self.echoUUID, properties: [.read, .write, .writeWithoutResponse],
                                           value: nil, permissions: [.readable, .writeable])
        echo.descriptors = [CBMutableDescriptor(type: CBUUID(string: CBUUIDCharacteristicUserDescriptionString),
                                                value: "Echo: write anything, read it back")]
        let psm = CBMutableCharacteristic(type: Self.psmUUID, properties: [.read], value: nil, permissions: [.readable])
        service.characteristics = [counter, echo, psm]
        counterChar = counter
        activeMode = .gatt
        manager.add(service)
        append("Adding test service…")
    }

    private func value(for uuid: CBUUID) -> Data {
        switch uuid {
        case Self.counterUUID:
            var v = counter.littleEndian
            return Data(bytes: &v, count: 4)
        case Self.echoUUID:
            return lastEcho ?? Data("All Sensors".utf8)
        case Self.psmUUID:
            var v = (publishedPSM ?? 0).littleEndian
            return Data(bytes: &v, count: 2)
        default:
            return Data()
        }
    }

    private func startTicking() {
        tick?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickCounter() }
        }
        RunLoop.main.add(t, forMode: .common)
        tick = t
    }

    private func tickCounter() {
        counter &+= 1
        pushCounter()
    }

    private func pushCounter() {
        guard let manager, let c = counterChar, subscribers > 0 else { return }
        pendingNotify = !manager.updateValue(value(for: Self.counterUUID), for: c, onSubscribedCentrals: nil)
    }

    private func append(_ s: String) {
        log.append("\(BluetoothToolbox.timeFormatter.string(from: Date()))  \(s)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}

extension BTAdvertiser: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let s = peripheral.state
        MainActor.assumeIsolated {
            state = s
            if s == .poweredOn, pendingStart { start() }
            if s != .poweredOn {
                isAdvertising = false
                activeMode = nil
            }
        }
    }

    nonisolated func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            if let msg {
                lastError = msg
                isAdvertising = false
                append("✕ Advertising failed: \(msg)")
            } else {
                isAdvertising = true
                append("Advertising started")
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            if let msg {
                lastError = msg
                append("✕ Add service failed: \(msg)")
                return
            }
            append("Service added — publishing L2CAP channel and advertising")
            peripheral.publishL2CAPChannel(withEncryption: false)
            peripheral.startAdvertising([
                CBAdvertisementDataLocalNameKey: "AllSensors",
                CBAdvertisementDataServiceUUIDsKey: [Self.serviceUUID],
            ])
            startTicking()
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        MainActor.assumeIsolated {
            readRequests += 1
            let v = value(for: request.characteristic.uuid)
            guard request.offset <= v.count else {
                peripheral.respond(to: request, withResult: .invalidOffset)
                return
            }
            request.value = v.subdata(in: request.offset..<v.count)
            peripheral.respond(to: request, withResult: .success)
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        MainActor.assumeIsolated {
            guard let first = requests.first else { return }
            for r in requests where r.characteristic.uuid == Self.echoUUID {
                if let v = r.value {
                    lastEcho = v
                    let text = BTDecode.printableUTF8([UInt8](v)).map { " \"\($0)\"" } ?? ""
                    append("← write from central: \(BTDecode.hex(v))\(text)")
                }
            }
            let ok = requests.allSatisfy { $0.characteristic.uuid == Self.echoUUID }
            peripheral.respond(to: first, withResult: ok ? .success : .writeNotPermitted)
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        let mtu = central.maximumUpdateValueLength
        MainActor.assumeIsolated {
            subscribers += 1
            append("Central \(central.identifier.uuidString.prefix(8)) subscribed (max update \(mtu) B)")
            pushCounter()
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        MainActor.assumeIsolated {
            subscribers = max(0, subscribers - 1)
            append("Central \(central.identifier.uuidString.prefix(8)) unsubscribed")
        }
    }

    nonisolated func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated {
            if pendingNotify { pushCounter() }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didPublishL2CAPChannel PSM: CBL2CAPPSM, error: Error?) {
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            if let msg { append("✕ L2CAP publish: \(msg)"); return }
            publishedPSM = UInt16(PSM)
            append("L2CAP channel published on PSM \(PSM)")
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didOpen channel: CBL2CAPChannel?, error: Error?) {
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            if let channel {
                serverChannels.append(channel)
                append("L2CAP channel opened by central (PSM \(channel.psm))")
            } else if let msg {
                append("✕ L2CAP open: \(msg)")
            }
        }
    }
}

// MARK: - iBeacon ranging (CoreLocation)

struct BTBeaconHit: Identifiable {
    let id: String
    let uuid: UUID
    let major: Int
    let minor: Int
    let proximity: CLProximity
    let accuracy: Double
    let rssi: Int
    let timestamp: Date

    var proximityText: String {
        switch proximity {
        case .immediate: return "Immediate"
        case .near: return "Near"
        case .far: return "Far"
        default: return "Unknown"
        }
    }
}

@MainActor
final class BTBeaconRanger: NSObject, ObservableObject {
    @Published var uuidText = BTAdvertiser.defaultBeaconUUID
    @Published var majorText = ""
    @Published var minorText = ""
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var isRanging = false
    @Published private(set) var beacons: [BTBeaconHit] = []
    @Published private(set) var lastError: String?
    @Published private(set) var updates = 0

    let rangingAvailable = CLLocationManager.isRangingAvailable()

    private var manager: CLLocationManager?
    private var constraint: CLBeaconIdentityConstraint?
    private var pendingStart = false

    private func ensureManager() -> CLLocationManager {
        if let manager { return manager }
        let m = CLLocationManager()
        m.delegate = self
        manager = m
        authorization = m.authorizationStatus
        return m
    }

    /// Reads current authorization without prompting.
    func refreshAuthorization() {
        authorization = ensureManager().authorizationStatus
    }

    func start() {
        lastError = nil
        guard rangingAvailable else { lastError = "Beacon ranging is not available on this device"; return }
        guard let uuid = UUID(uuidString: uuidText.trimmingCharacters(in: .whitespaces)) else {
            lastError = "Invalid proximity UUID"; return
        }
        let m = ensureManager()
        switch m.authorizationStatus {
        case .notDetermined:
            pendingStart = true
            m.requestWhenInUseAuthorization()
            return
        case .denied, .restricted:
            lastError = "Location permission is denied — enable it in Settings to range beacons"
            return
        default:
            break
        }
        stop()
        let c: CLBeaconIdentityConstraint
        if let ma = UInt16(majorText), let mi = UInt16(minorText) {
            c = CLBeaconIdentityConstraint(uuid: uuid, major: ma, minor: mi)
        } else if let ma = UInt16(majorText) {
            c = CLBeaconIdentityConstraint(uuid: uuid, major: ma)
        } else {
            c = CLBeaconIdentityConstraint(uuid: uuid)
        }
        constraint = c
        m.startRangingBeacons(satisfying: c)
        isRanging = true
        updates = 0
    }

    func stop() {
        if let c = constraint { manager?.stopRangingBeacons(satisfying: c) }
        constraint = nil
        isRanging = false
        pendingStart = false
    }
}

extension BTBeaconRanger: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        MainActor.assumeIsolated {
            authorization = s
            if pendingStart, s == .authorizedWhenInUse || s == .authorizedAlways {
                pendingStart = false
                start()
            } else if s == .denied || s == .restricted {
                pendingStart = false
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didRange beacons: [CLBeacon], satisfying beaconConstraint: CLBeaconIdentityConstraint) {
        let hits = beacons.map { b in
            BTBeaconHit(id: "\(b.uuid.uuidString)-\(b.major)-\(b.minor)", uuid: b.uuid,
                        major: b.major.intValue, minor: b.minor.intValue, proximity: b.proximity,
                        accuracy: b.accuracy, rssi: b.rssi, timestamp: b.timestamp)
        }
        MainActor.assumeIsolated {
            self.beacons = hits
            updates += 1
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailRangingFor beaconConstraint: CLBeaconIdentityConstraint, error: Error) {
        let msg = error.localizedDescription
        MainActor.assumeIsolated {
            lastError = msg
            isRanging = false
        }
    }
}

// MARK: - AccessorySetupKit availability (report only — never activates a session)

enum BTAccessorySetup {
    /// True when the framework is linked and the OS supports it (iOS 18+).
    static var frameworkAvailable: Bool {
        #if canImport(AccessorySetupKit)
        if #available(iOS 18.0, *) { return NSClassFromString("ASAccessorySession") != nil }
        #endif
        return false
    }

    /// Whether this app declares accessory identifiers (it does not, so the picker is disabled).
    static var declaresAccessories: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSAccessorySetupKitSupports") != nil
    }
}

// MARK: - Display helpers

extension CBManagerState {
    var btText: String {
        switch self {
        case .poweredOn: return "Powered on"
        case .poweredOff: return "Powered off"
        case .resetting: return "Resetting"
        case .unauthorized: return "Unauthorized"
        case .unsupported: return BluetoothToolbox.isSimulator ? "Unsupported on Simulator" : "Unsupported"
        case .unknown: return "Unknown"
        @unknown default: return "Unknown"
        }
    }
}

extension CBManagerAuthorization {
    var btText: String {
        switch self {
        case .allowedAlways: return "Allowed"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not determined"
        @unknown default: return "Unknown"
        }
    }
}

extension CBPeripheralState {
    var btText: String {
        switch self {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        case .disconnecting: return "Disconnecting…"
        case .disconnected: return "Disconnected"
        @unknown default: return "Unknown"
        }
    }
}

extension CLAuthorizationStatus {
    var btText: String {
        switch self {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "When in use"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not determined"
        @unknown default: return "Unknown"
        }
    }
}
