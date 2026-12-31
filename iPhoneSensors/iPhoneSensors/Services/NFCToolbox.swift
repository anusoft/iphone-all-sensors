// Core NFC toolbox engine (owned by the NFC work package).
//
// Layering:
//  1. Plain-Swift layer (always compiled, no CoreNFC types): hex helpers, an NDEF
//     serializer/parser/decoder, an NDEF record composer, APDU status words,
//     NTAG / DESFire version decoding, ISO/IEC 7816-6 manufacturer codes,
//     NFCReaderError explanations and the Sendable scan-record model.
//  2. Session engine (`#if canImport(CoreNFC)`): one `NFCTagReaderSession` per
//     operation (read / write / erase / lock / raw command). All tag I/O runs on
//     the session's private queue; only value types hop to the main actor.
//  3. `NFCToolbox` — the @MainActor ObservableObject the view binds to.
//
// Verified against the iOS 27.2 SDK (CoreNFC headers + swiftinterface).

import Foundation
import SwiftUI
import UIKit
#if canImport(CoreNFC)
import CoreNFC
#endif

// MARK: - Hex helpers

enum NFCHex {
    static func string(_ data: Data, separator: String = " ") -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: separator)
    }

    static func string(_ bytes: [UInt8], separator: String = " ") -> String {
        string(Data(bytes), separator: separator)
    }

    /// Parses "0A 1b:2C 0x3d" style input. Returns nil on odd length / bad digits.
    static func parse(_ text: String) -> Data? {
        var cleaned = text.replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
        cleaned.removeAll { " :,-\n\t".contains($0) }
        guard cleaned.count % 2 == 0 else { return nil }
        var out = Data(capacity: cleaned.count / 2)
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            out.append(byte)
            idx = next
        }
        return out
    }

    /// Classic hex dump lines: "0000  00 11 22 …  |ascii|".
    static func dump(_ data: Data, bytesPerLine: Int = 8, baseOffset: Int = 0) -> [String] {
        guard !data.isEmpty else { return ["(empty)"] }
        let bytes = [UInt8](data)
        var lines: [String] = []
        var i = 0
        while i < bytes.count {
            let chunk = bytes[i..<min(i + bytesPerLine, bytes.count)]
            let hex = chunk.map { String(format: "%02X", $0) }.joined(separator: " ")
            let pad = String(repeating: " ", count: max(0, bytesPerLine * 3 - 1 - hex.count))
            let ascii = String(chunk.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "%04X  ", baseOffset + i) + hex + pad + "  |" + ascii + "|")
            i += bytesPerLine
        }
        return lines
    }

    /// Page-addressed dump for 4-byte page memories (MIFARE Ultralight / NTAG).
    static func pageDump(_ data: Data, firstPage: Int) -> [String] {
        let bytes = [UInt8](data)
        var lines: [String] = []
        var p = 0
        while p * 4 < bytes.count {
            let chunk = bytes[(p * 4)..<min(p * 4 + 4, bytes.count)]
            let hex = chunk.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = String(chunk.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "p%03d  ", firstPage + p) + hex + "  |" + ascii + "|")
            p += 1
        }
        return lines
    }

    static func utf8OrNil(_ data: Data) -> String? {
        guard let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }
}

// MARK: - Shared value types

struct NFCField: Hashable, Sendable {
    let label: String
    let value: String
    /// Written by the owner of the tag, so it is never translated.
    var isContent = false
}

struct NFCDump: Hashable, Sendable, Identifiable {
    var id: String { title }
    let title: String
    let lines: [String]
}

/// Raw NDEF record, independent of CoreNFC (so composer / decoder are testable).
struct NDEFRawRecord: Hashable, Sendable {
    var tnf: UInt8
    var type: Data
    var identifier: Data
    var payload: Data

    init(tnf: UInt8, type: Data, identifier: Data = Data(), payload: Data) {
        self.tnf = tnf
        self.type = type
        self.identifier = identifier
        self.payload = payload
    }

    init(tnf: UInt8, type: String, payload: Data) {
        self.init(tnf: tnf, type: Data(type.utf8), payload: payload)
    }

    static let empty = NDEFRawRecord(tnf: 0, type: Data(), payload: Data())
}

// MARK: - NDEF wire format

enum NDEFSerializer {
    /// Serializes records into an NDEF message (short records when payload < 256 bytes).
    static func serialize(_ records: [NDEFRawRecord]) -> Data {
        var out = Data()
        for (i, r) in records.enumerated() {
            var header: UInt8 = r.tnf & 0x07
            if i == 0 { header |= 0x80 }                    // MB
            if i == records.count - 1 { header |= 0x40 }    // ME
            let short = r.payload.count < 256
            if short { header |= 0x10 }                     // SR
            if !r.identifier.isEmpty { header |= 0x08 }     // IL
            out.append(header)
            out.append(UInt8(min(r.type.count, 255)))
            if short {
                out.append(UInt8(r.payload.count))
            } else {
                let n = UInt32(r.payload.count)
                out.append(contentsOf: [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)])
            }
            if !r.identifier.isEmpty { out.append(UInt8(min(r.identifier.count, 255))) }
            out.append(r.type)
            out.append(r.identifier)
            out.append(r.payload)
        }
        return out
    }

    /// Parses an NDEF message (used for Smart Poster nested messages). Chunked
    /// records are concatenated best-effort. Returns nil on malformed input.
    static func parse(_ data: Data) -> [NDEFRawRecord]? {
        let b = [UInt8](data)
        var i = 0
        var records: [NDEFRawRecord] = []
        var chunk: NDEFRawRecord?
        while i < b.count {
            let header = b[i]; i += 1
            let tnf = header & 0x07
            let cf = header & 0x20 != 0
            let sr = header & 0x10 != 0
            let il = header & 0x08 != 0
            guard i < b.count else { return nil }
            let typeLen = Int(b[i]); i += 1
            var payloadLen = 0
            if sr {
                guard i < b.count else { return nil }
                payloadLen = Int(b[i]); i += 1
            } else {
                guard i + 4 <= b.count else { return nil }
                payloadLen = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]); i += 4
            }
            var idLen = 0
            if il {
                guard i < b.count else { return nil }
                idLen = Int(b[i]); i += 1
            }
            guard i + typeLen + idLen + payloadLen <= b.count else { return nil }
            let type = Data(b[i..<(i + typeLen)]); i += typeLen
            let ident = Data(b[i..<(i + idLen)]); i += idLen
            let payload = Data(b[i..<(i + payloadLen)]); i += payloadLen
            if var c = chunk {
                c.payload.append(payload)
                if cf { chunk = c } else { records.append(c); chunk = nil }
            } else if cf {
                chunk = NDEFRawRecord(tnf: tnf, type: type, identifier: ident, payload: payload)
            } else {
                records.append(NDEFRawRecord(tnf: tnf, type: type, identifier: ident, payload: payload))
            }
            if header & 0x40 != 0 { break }  // ME
        }
        return records
    }
}

// MARK: - NDEF decoding

/// URI Identifier Codes (NFC Forum URI RTD, 0x00–0x23).
enum NDEFURIPrefix {
    static let table: [String] = [
        "", "http://www.", "https://www.", "http://", "https://", "tel:", "mailto:",
        "ftp://anonymous:anonymous@", "ftp://ftp.", "ftps://", "sftp://", "smb://", "nfs://",
        "ftp://", "dav://", "news:", "telnet://", "imap:", "rtsp://", "urn:", "pop:", "sip:",
        "sips:", "tftp:", "btspp://", "btl2cap://", "btgoep://", "tcpobex://", "irdaobex://",
        "file://", "urn:epc:id:", "urn:epc:tag:", "urn:epc:pat:", "urn:epc:raw:", "urn:epc:", "urn:nfc:",
    ]

    static func decode(_ payload: Data) -> String? {
        guard let code = payload.first else { return nil }
        let prefix = Int(code) < table.count ? table[Int(code)] : ""
        let rest = String(data: payload.dropFirst(), encoding: .utf8) ?? NFCHex.string(Data(payload.dropFirst()))
        return prefix + rest
    }

    /// Longest-prefix compression for writing.
    static func encode(_ uri: String) -> Data {
        var best = 0
        var bestLen = 0
        for (i, p) in table.enumerated() where i > 0 && uri.lowercased().hasPrefix(p) && p.count > bestLen {
            best = i
            bestLen = p.count
        }
        var out = Data([UInt8(best)])
        out.append(Data(uri.dropFirst(bestLen).utf8))
        return out
    }
}

struct NDEFRecordInfo: Identifiable, Sendable {
    let id = UUID()
    let index: Int
    let tnf: UInt8
    let tnfName: String
    let typeString: String
    let typeHex: String
    let idHex: String
    let payloadHex: String
    let payloadLength: Int
    let kind: String
    let summary: String
    let details: [NFCField]

    /// The summary is what someone wrote on the tag, not a text of this app.
    var holdsContent: Bool { details.contains { $0.isContent && !$0.value.isEmpty && summary.contains($0.value) } }

    var jsonObject: [String: Any] {
        [
            "index": index,
            "tnf": Int(tnf),
            "tnfName": tnfName,
            "type": typeString,
            "typeHex": typeHex,
            "idHex": idHex,
            "payloadHex": payloadHex,
            "payloadLength": payloadLength,
            "kind": kind,
            "summary": summary,
            "details": Dictionary(details.map { ($0.label, $0.value) }, uniquingKeysWith: { a, b in a + " | " + b }),
        ]
    }
}

enum NDEFDecoder {
    static func tnfName(_ tnf: UInt8) -> String {
        switch tnf {
        case 0: return "Empty"
        case 1: return "NFC Forum well-known"
        case 2: return "Media (MIME)"
        case 3: return "Absolute URI"
        case 4: return "NFC Forum external"
        case 5: return "Unknown"
        case 6: return "Unchanged (chunk)"
        default: return "Reserved"
        }
    }

    static func decodeMessage(_ records: [NDEFRawRecord]) -> [NDEFRecordInfo] {
        records.enumerated().map { decode($1, index: $0) }
    }

    static func decode(_ r: NDEFRawRecord, index: Int) -> NDEFRecordInfo {
        let typeString = String(data: r.type, encoding: .utf8) ?? NFCHex.string(r.type)
        var kind = tnfName(r.tnf)
        var summary = ""
        var details: [NFCField] = []

        switch r.tnf {
        case 0:
            kind = "Empty record"
            summary = "Empty (erased / placeholder)"
        case 1:
            (kind, summary, details) = decodeWellKnown(type: typeString, payload: r.payload)
        case 2:
            (kind, summary, details) = decodeMIME(type: typeString.lowercased(), payload: r.payload)
        case 3:
            kind = "Absolute URI"
            summary = typeString
            if let s = NFCHex.utf8OrNil(r.payload) { details.append(.init(label: "Payload", value: s, isContent: true)) }
        case 4:
            if typeString.lowercased() == "android.com:pkg" {
                kind = "Android Application Record"
                summary = String(data: r.payload, encoding: .utf8) ?? NFCHex.string(r.payload)
                details.append(.init(label: "Package", value: summary, isContent: true))
            } else {
                kind = "External type"
                summary = typeString
                if let s = NFCHex.utf8OrNil(r.payload) { details.append(.init(label: "Payload (UTF-8)", value: s, isContent: true)) }
            }
        default:
            summary = NFCHex.utf8OrNil(r.payload) ?? L("\(r.payload.count) bytes")
        }
        if summary.isEmpty { summary = L("\(r.payload.count) bytes") }

        return NDEFRecordInfo(
            index: index, tnf: r.tnf, tnfName: tnfName(r.tnf), typeString: typeString,
            typeHex: NFCHex.string(r.type), idHex: NFCHex.string(r.identifier),
            payloadHex: NFCHex.string(r.payload), payloadLength: r.payload.count,
            kind: kind, summary: summary, details: details)
    }

    private static func decodeWellKnown(type: String, payload: Data) -> (String, String, [NFCField]) {
        switch type {
        case "U":
            let uri = NDEFURIPrefix.decode(payload) ?? ""
            let code = payload.first.map { String(format: "0x%02X", $0) } ?? "—"
            let prefix = payload.first.flatMap { Int($0) < NDEFURIPrefix.table.count ? NDEFURIPrefix.table[Int($0)] : nil } ?? "?"
            return ("URI", uri, [
                .init(label: "URI", value: uri),
                .init(label: "Prefix code", value: "\(code) → \"\(prefix)\""),
            ])
        case "T":
            let t = decodeText(payload)
            return ("Text", t.text, [
                .init(label: "Text", value: t.text, isContent: true),
                .init(label: "Language", value: t.lang.isEmpty ? "—" : t.lang),
                .init(label: "Encoding", value: t.utf16 ? "UTF-16" : "UTF-8"),
            ])
        case "Sp":
            return decodeSmartPoster(payload)
        case "Hs", "Hr", "Hc", "Hm", "Ha":
            let names = ["Hs": "Handover Select", "Hr": "Handover Request", "Hc": "Handover Carrier",
                         "Hm": "Handover Mediation", "Ha": "Handover Initiate"]
            var details: [NFCField] = []
            if let v = payload.first { details.append(.init(label: "Version", value: "\(v >> 4).\(v & 0x0F)")) }
            return (names[type] ?? "Handover", "Connection handover (Bluetooth / Wi-Fi pairing)", details)
        case "Sig":
            return ("Signature", L("NDEF signature record (\(payload.count) bytes)"), [])
        case "act":
            return ("Action", actionName(payload.first), [])
        default:
            return (L("Well-known \"\(type)\""), NFCHex.utf8OrNil(payload) ?? L("\(payload.count) bytes"), [])
        }
    }

    static func decodeText(_ payload: Data) -> (text: String, lang: String, utf16: Bool) {
        guard let status = payload.first else { return ("", "", false) }
        let utf16 = status & 0x80 != 0
        let langLen = Int(status & 0x3F)
        let bytes = [UInt8](payload)
        guard bytes.count >= 1 + langLen else { return ("", "", utf16) }
        let lang = String(bytes: bytes[1..<(1 + langLen)], encoding: .ascii) ?? ""
        let body = Data(bytes[(1 + langLen)...])
        let text: String
        if utf16 {
            let hasBOM = body.starts(with: [0xFF, 0xFE]) || body.starts(with: [0xFE, 0xFF])
            text = String(data: body, encoding: hasBOM ? .utf16 : .utf16BigEndian) ?? NFCHex.string(body)
        } else {
            text = String(data: body, encoding: .utf8) ?? NFCHex.string(body)
        }
        return (text, lang, utf16)
    }

    private static func actionName(_ b: UInt8?) -> String {
        switch b {
        case 0: return "Do the action (open)"
        case 1: return "Save for later"
        case 2: return "Open for editing"
        case .some(let v): return L("Reserved (\(v))")
        case .none: return "—"
        }
    }

    private static func decodeSmartPoster(_ payload: Data) -> (String, String, [NFCField]) {
        guard let nested = NDEFSerializer.parse(payload) else {
            return ("Smart Poster", "Malformed nested message", [])
        }
        var uri = ""
        var titles: [String] = []
        var details: [NFCField] = []
        for r in nested {
            let t = String(data: r.type, encoding: .utf8) ?? ""
            switch (r.tnf, t) {
            case (1, "U"):
                uri = NDEFURIPrefix.decode(r.payload) ?? ""
                details.append(.init(label: "URI", value: uri))
            case (1, "T"):
                let tx = decodeText(r.payload)
                titles.append(tx.text)
                details.append(.init(label: L("Title [\(tx.lang)]"), value: tx.text, isContent: true))
            case (1, "act"):
                details.append(.init(label: "Action", value: actionName(r.payload.first)))
            case (1, "s"):
                let n = r.payload.reduce(0) { $0 << 8 | Int($1) }
                details.append(.init(label: "Size", value: L("\(n) bytes")))
            case (1, "t"):
                details.append(.init(label: "Target type", value: String(data: r.payload, encoding: .utf8) ?? "—"))
            case (2, _):
                details.append(.init(label: "Icon", value: L("\(t) (\(r.payload.count) bytes)")))
            default:
                details.append(.init(label: L("Record \(t)"), value: L("\(r.payload.count) bytes")))
            }
        }
        let summary = [titles.first, uri.isEmpty ? nil : uri].compactMap { $0 }.joined(separator: " — ")
        return ("Smart Poster", summary.isEmpty ? "Smart Poster" : summary, details)
    }

    private static func decodeMIME(type: String, payload: Data) -> (String, String, [NFCField]) {
        if type == "application/vnd.wfa.wsc" {
            let fields = WSC.parse(payload)
            let ssid = fields.first { $0.label == "SSID" }?.value ?? "?"
            return ("Wi-Fi network (WSC)", "SSID \(ssid)", fields)
        }
        if type == "text/vcard" || type == "text/x-vcard" {
            let fields = VCard.parse(payload)
            let name = fields.first { $0.label == "FN" }?.value ?? "Contact"
            return ("vCard", name, fields)
        }
        if let s = NFCHex.utf8OrNil(payload), type.hasPrefix("text/") || type.contains("json") || type.contains("xml") {
            return ("MIME \(type)", s, [.init(label: "Body", value: s, isContent: true)])
        }
        return ("MIME \(type)", L("\(payload.count) bytes"), [])
    }
}

// MARK: - Wi-Fi Simple Config (application/vnd.wfa.wsc)

enum WSC {
    enum Auth: String, CaseIterable, Identifiable {
        case open = "Open"
        case wpa2 = "WPA2-Personal"
        case wpaWpa2 = "WPA/WPA2-Personal"
        var id: String { rawValue }
        var authType: UInt16 { switch self { case .open: 0x0001; case .wpa2: 0x0020; case .wpaWpa2: 0x0022 } }
        var encType: UInt16 { switch self { case .open: 0x0001; case .wpa2: 0x0008; case .wpaWpa2: 0x000C } }
    }

    private static func tlv(_ type: UInt16, _ value: Data) -> Data {
        var d = Data([UInt8(type >> 8), UInt8(type & 0xFF), UInt8(value.count >> 8 & 0xFF), UInt8(value.count & 0xFF)])
        d.append(value)
        return d
    }

    private static func u16(_ v: UInt16) -> Data { Data([UInt8(v >> 8), UInt8(v & 0xFF)]) }

    /// Version 1.0 + Credential { network index, SSID, auth, encryption, key, broadcast MAC }.
    static func build(ssid: String, key: String, auth: Auth) -> Data {
        var cred = Data()
        cred.append(tlv(0x1026, Data([0x01])))
        cred.append(tlv(0x1045, Data(ssid.utf8)))
        cred.append(tlv(0x1003, u16(auth.authType)))
        cred.append(tlv(0x100F, u16(auth.encType)))
        cred.append(tlv(0x1027, auth == .open ? Data() : Data(key.utf8)))
        cred.append(tlv(0x1020, Data(repeating: 0xFF, count: 6)))
        var out = tlv(0x104A, Data([0x10]))
        out.append(tlv(0x100E, cred))
        return out
    }

    static func parse(_ data: Data) -> [NFCField] {
        var fields: [NFCField] = []
        walk([UInt8](data), into: &fields)
        return fields.isEmpty ? [.init(label: "Raw", value: NFCHex.string(data))] : fields
    }

    private static func walk(_ b: [UInt8], into fields: inout [NFCField]) {
        var i = 0
        while i + 4 <= b.count {
            let t = UInt16(b[i]) << 8 | UInt16(b[i + 1])
            let l = Int(b[i + 2]) << 8 | Int(b[i + 3])
            i += 4
            guard i + l <= b.count else { break }
            let v = Array(b[i..<(i + l)])
            i += l
            let num = v.reduce(0) { $0 << 8 | Int($1) }
            switch t {
            case 0x100E: walk(v, into: &fields)
            case 0x104A: fields.append(.init(label: "WSC version", value: String(format: "%d.%d", num >> 4, num & 0xF)))
            case 0x1026: fields.append(.init(label: "Network index", value: "\(num)"))
            case 0x1045: fields.append(.init(label: "SSID", value: String(bytes: v, encoding: .utf8) ?? NFCHex.string(v), isContent: true))
            case 0x1003: fields.append(.init(label: "Authentication", value: authName(num)))
            case 0x100F: fields.append(.init(label: "Encryption", value: encName(num)))
            case 0x1027:
                let key = String(bytes: v, encoding: .utf8) ?? NFCHex.string(v)
                fields.append(.init(label: "Network key", value: key.isEmpty ? "(none)" : key, isContent: !key.isEmpty))
            case 0x1020: fields.append(.init(label: "MAC address", value: NFCHex.string(v, separator: ":")))
            case 0x1049: fields.append(.init(label: "Vendor extension", value: NFCHex.string(v)))
            default: fields.append(.init(label: String(format: "TLV 0x%04X", t), value: NFCHex.string(v)))
            }
        }
    }

    private static func authName(_ v: Int) -> String {
        switch v {
        case 0x0001: return "Open"
        case 0x0002: return "WPA-Personal"
        case 0x0004: return "Shared (WEP)"
        case 0x0008: return "WPA-Enterprise"
        case 0x0010: return "WPA2-Enterprise"
        case 0x0020: return "WPA2-Personal"
        case 0x0022: return "WPA/WPA2-Personal"
        default: return String(format: "0x%04X", v)
        }
    }

    private static func encName(_ v: Int) -> String {
        switch v {
        case 0x0001: return "None"
        case 0x0002: return "WEP"
        case 0x0004: return "TKIP"
        case 0x0008: return "AES"
        case 0x000C: return "AES/TKIP"
        default: return String(format: "0x%04X", v)
        }
    }
}

// MARK: - vCard

enum VCard {
    static func build(name: String, phone: String, email: String, org: String, url: String) -> Data {
        let parts = name.split(separator: " ")
        let last = parts.count > 1 ? String(parts.last ?? "") : String(parts.first ?? "")
        let first = parts.count > 1 ? parts.dropLast().joined(separator: " ") : ""
        var lines = ["BEGIN:VCARD", "VERSION:3.0", "N:\(escape(last));\(escape(first));;;", "FN:\(escape(name))"]
        if !org.isEmpty { lines.append("ORG:\(escape(org))") }
        if !phone.isEmpty { lines.append("TEL;TYPE=CELL:\(phone)") }
        if !email.isEmpty { lines.append("EMAIL;TYPE=INTERNET:\(email)") }
        if !url.isEmpty { lines.append("URL:\(url)") }
        lines.append("END:VCARD")
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: ";", with: "\\;")
    }

    static func parse(_ data: Data) -> [NFCField] {
        guard let text = String(data: data, encoding: .utf8) else { return [.init(label: "Raw", value: NFCHex.string(data))] }
        // Unfold continuation lines (RFC 6350 §3.2).
        let unfolded = text.replacingOccurrences(of: "\r\n ", with: "").replacingOccurrences(of: "\n ", with: "")
        var out: [NFCField] = []
        for line in unfolded.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard let colon = l.firstIndex(of: ":") else { continue }
            let key = l[..<colon].split(separator: ";").first.map(String.init)?.uppercased() ?? ""
            let value = String(l[l.index(after: colon)...])
            guard !["BEGIN", "END", "VERSION"].contains(key), !key.isEmpty else { continue }
            out.append(.init(label: key, value: value.replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";"), isContent: true))
        }
        return out
    }
}

// MARK: - Record composer

enum NDEFDraftKind: String, CaseIterable, Identifiable, Sendable {
    case url = "URL"
    case text = "Text"
    case phone = "Phone"
    case email = "Email"
    case sms = "SMS"
    case geo = "Location"
    case wifi = "Wi-Fi"
    case vcard = "Contact"
    case mime = "Custom MIME"
    case appLink = "App link"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .url: "link"
        case .text: "text.alignleft"
        case .phone: "phone"
        case .email: "envelope"
        case .sms: "message"
        case .geo: "mappin.and.ellipse"
        case .wifi: "wifi"
        case .vcard: "person.crop.rectangle"
        case .mime: "doc.badge.gearshape"
        case .appLink: "app.badge"
        }
    }
}

struct NDEFComposeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Editable record draft. All fields live here so the form can switch kinds freely.
struct NDEFDraft: Identifiable, Hashable, Sendable {
    var id = UUID()
    var kind: NDEFDraftKind = .url
    var url = "https://"
    var text = ""
    var language = "en"
    var phone = ""
    var email = ""
    var subject = ""
    var body = ""
    var latitude = ""
    var longitude = ""
    var ssid = ""
    var wifiKey = ""
    var wifiAuth = WSC.Auth.wpa2.rawValue
    var name = ""
    var org = ""
    var website = ""
    var mimeType = "text/plain"
    var mimePayload = ""
    var mimePayloadIsHex = false
    var appPath = "allsensors://1moby.allsensors/toolbox/nfc"

    func build() throws -> NDEFRawRecord {
        func require(_ s: String, _ what: String) throws -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { throw NDEFComposeError(message: L("\(LS(kind.rawValue)): \(LS(what)) is empty")) }
            return t
        }
        func uri(_ s: String) -> NDEFRawRecord { NDEFRawRecord(tnf: 1, type: "U", payload: NDEFURIPrefix.encode(s)) }
        func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?+"))) ?? s }

        switch kind {
        case .url:
            let u = try require(url, "URL")
            guard URL(string: u)?.scheme != nil else { throw NDEFComposeError(message: "URL needs a scheme, e.g. https://") }
            return uri(u)
        case .text:
            let t = try require(text, "text")
            let lang = language.trimmingCharacters(in: .whitespaces).isEmpty ? "en" : language.trimmingCharacters(in: .whitespaces)
            let langBytes = Data(lang.utf8)
            guard langBytes.count < 64 else { throw NDEFComposeError(message: "Language code too long") }
            var p = Data([UInt8(langBytes.count)])
            p.append(langBytes)
            p.append(Data(t.utf8))
            return NDEFRawRecord(tnf: 1, type: "T", payload: p)
        case .phone:
            let n = try require(phone, "phone number").filter { "+0123456789*#".contains($0) }
            guard !n.isEmpty else { throw NDEFComposeError(message: "Phone number has no digits") }
            return uri("tel:" + n)
        case .email:
            let to = try require(email, "address")
            var s = "mailto:" + to
            var params: [String] = []
            if !subject.isEmpty { params.append("subject=" + q(subject)) }
            if !body.isEmpty { params.append("body=" + q(body)) }
            if !params.isEmpty { s += "?" + params.joined(separator: "&") }
            return uri(s)
        case .sms:
            let n = try require(phone, "phone number").filter { "+0123456789".contains($0) }
            var s = "sms:" + n
            if !body.isEmpty { s += "?body=" + q(body) }
            return uri(s)
        case .geo:
            guard let lat = Double(latitude.trimmingCharacters(in: .whitespaces)), (-90...90).contains(lat),
                  let lon = Double(longitude.trimmingCharacters(in: .whitespaces)), (-180...180).contains(lon) else {
                throw NDEFComposeError(message: "Location: latitude must be −90…90 and longitude −180…180")
            }
            return uri(String(format: "geo:%.6f,%.6f", lat, lon))
        case .wifi:
            let s = try require(ssid, "SSID")
            let auth = WSC.Auth(rawValue: wifiAuth) ?? .wpa2
            if auth != .open, wifiKey.count < 8 { throw NDEFComposeError(message: "Wi-Fi: WPA passphrase must be at least 8 characters") }
            return NDEFRawRecord(tnf: 2, type: "application/vnd.wfa.wsc", payload: WSC.build(ssid: s, key: wifiKey, auth: auth))
        case .vcard:
            let n = try require(name, "name")
            return NDEFRawRecord(tnf: 2, type: "text/vcard", payload: VCard.build(name: n, phone: phone, email: email, org: org, url: website))
        case .mime:
            let t = try require(mimeType, "MIME type").lowercased()
            guard t.contains("/") else { throw NDEFComposeError(message: "MIME type must look like type/subtype") }
            let payload: Data
            if mimePayloadIsHex {
                guard let d = NFCHex.parse(mimePayload) else { throw NDEFComposeError(message: "MIME payload is not valid hex") }
                payload = d
            } else {
                payload = Data(mimePayload.utf8)
            }
            return NDEFRawRecord(tnf: 2, type: t, payload: payload)
        case .appLink:
            let u = try require(appPath, "link")
            guard URL(string: u)?.scheme != nil else { throw NDEFComposeError(message: "App link must be a URL") }
            return uri(u)
        }
    }

    var summary: String {
        guard let r = try? build() else { return L("Incomplete") }
        return NDEFDecoder.decode(r, index: 0).summary
    }
}

// MARK: - ISO/IEC 7816 status words

enum APDUStatus {
    static func describe(sw1: UInt8, sw2: UInt8) -> String {
        switch (sw1, sw2) {
        case (0x90, 0x00): return "Success"
        case (0x91, 0x00): return "Success (DESFire)"
        case (0x91, 0xAF): return "Additional frame expected (DESFire)"
        case (0x91, 0xAE): return "Authentication error (DESFire)"
        case (0x91, 0x9D): return "Permission denied (DESFire)"
        case (0x61, _): return L("Success, \(sw2) more bytes available (GET RESPONSE)")
        case (0x62, 0x83): return "Selected file invalidated"
        case (0x62, 0x82): return "End of file reached before Le bytes"
        case (0x62, _): return "Warning: memory unchanged"
        case (0x63, 0x00): return "Authentication failed"
        case (0x63, let x) where x & 0xF0 == 0xC0: return L("Verify failed, \(x & 0x0F) tries left")
        case (0x63, _): return "Warning: memory changed"
        case (0x64, _): return "Execution error, memory unchanged"
        case (0x65, 0x81): return "Memory failure"
        case (0x67, 0x00): return "Wrong length (Lc/Le)"
        case (0x68, _): return "CLA function not supported"
        case (0x69, 0x82): return "Security status not satisfied"
        case (0x69, 0x83): return "Authentication method blocked"
        case (0x69, 0x85): return "Conditions of use not satisfied"
        case (0x69, 0x86): return "Command not allowed (no current EF)"
        case (0x69, _): return "Command not allowed"
        case (0x6A, 0x80): return "Incorrect data field"
        case (0x6A, 0x81): return "Function not supported"
        case (0x6A, 0x82): return "File or application not found"
        case (0x6A, 0x83): return "Record not found"
        case (0x6A, 0x86): return "Incorrect P1/P2"
        case (0x6A, 0x88): return "Referenced data not found"
        case (0x6A, _): return "Wrong parameters"
        case (0x6B, 0x00): return "Wrong P1/P2 (offset outside EF)"
        case (0x6C, _): return L("Wrong Le, exact length is \(sw2)")
        case (0x6D, 0x00): return "INS not supported"
        case (0x6E, 0x00): return "CLA not supported"
        case (0x6F, 0x00): return "No precise diagnosis"
        default: return "Unknown status"
        }
    }
}

// MARK: - Chip identification tables

enum NFCChipInfo {
    /// ISO/IEC 7816-6 IC manufacturer codes (first UID byte for ISO 14443-A
    /// 7-byte UIDs, `icManufacturerCode` for ISO 15693).
    static func manufacturer(_ code: Int) -> String {
        let t: [Int: String] = [
            0x01: "Motorola", 0x02: "STMicroelectronics", 0x03: "Hitachi", 0x04: "NXP Semiconductors",
            0x05: "Infineon", 0x06: "Cylink", 0x07: "Texas Instruments", 0x08: "Fujitsu",
            0x09: "Matsushita", 0x0A: "NEC", 0x0B: "Oki", 0x0C: "Toshiba", 0x0D: "Mitsubishi",
            0x0E: "Samsung", 0x0F: "Hynix", 0x10: "LG Semiconductors", 0x11: "Emosyn-EM",
            0x12: "INSIDE Technology", 0x13: "ORGA Kartensysteme", 0x14: "Sharp", 0x15: "Atmel",
            0x16: "EM Microelectronic-Marin", 0x17: "KSW Microtec", 0x19: "Xicor", 0x1A: "Sony",
            0x1F: "Melexis",
        ]
        return t[code] ?? LF("Unknown (0x%02X)", code)
    }

    static func aidName(_ aid: String) -> String {
        switch aid.uppercased() {
        case "D2760000850101": return "NFC Forum Type 4 NDEF application (v2)"
        case "D2760000850100": return "NFC Forum Type 4 NDEF application (v1)"
        case "A0000002471001": return "ICAO eMRTD (ePassport LDS1)"
        default: return "Unregistered here"
        }
    }

    static let selectableAIDs = ["D2760000850101", "D2760000850100", "A0000002471001"]

    /// Size from the GET_VERSION storage byte: 2^n, or "between 2^n and 2^(n+1)" when bit 0 set.
    static func storageText(_ storage: UInt8) -> String {
        let n = Int(storage >> 1)
        guard n < 24 else { return String(format: "0x%02X", storage) }
        let base = 1 << n
        return storage & 1 == 0 ? L("\(base) bytes") : L("\(base)–\(base * 2) bytes")
    }
}

/// MIFARE Ultralight EV1 / NTAG21x / NTAG I2C GET_VERSION (0x60) response.
struct NTAGVersion: Sendable {
    let raw: Data
    let vendor: UInt8, productType: UInt8, subtype: UInt8, major: UInt8, minor: UInt8, storage: UInt8, protocolType: UInt8

    init?(_ d: Data) {
        let b = [UInt8](d)
        guard b.count >= 8 else { return nil }
        raw = d
        vendor = b[1]; productType = b[2]; subtype = b[3]; major = b[4]; minor = b[5]; storage = b[6]; protocolType = b[7]
    }

    /// (name, user memory bytes, total pages)
    var product: (String, Int?, Int?) {
        switch (productType, subtype, storage) {
        case (0x04, 0x05, 0x13): return ("NTAG I2C 1k", 888, 231)
        case (0x04, 0x05, 0x15): return ("NTAG I2C 2k", 1904, nil)
        case (0x04, _, 0x0B): return ("NTAG210", 48, 20)
        case (0x04, _, 0x0E): return ("NTAG212", 128, 41)
        case (0x04, _, 0x0F): return ("NTAG213", 144, 45)
        case (0x04, _, 0x11): return ("NTAG215", 504, 135)
        case (0x04, _, 0x13): return ("NTAG216", 888, 231)
        case (0x03, _, 0x0B): return ("MIFARE Ultralight EV1 (MF0UL11)", 48, 20)
        case (0x03, _, 0x0E): return ("MIFARE Ultralight EV1 (MF0UL21)", 128, 41)
        case (0x03, _, _): return ("MIFARE Ultralight family", nil, nil)
        case (0x04, _, _): return ("NTAG family", nil, nil)
        default: return (LF("Unknown product 0x%02X", productType), nil, nil)
        }
    }

    var fields: [NFCField] {
        let p = product
        var f: [NFCField] = [
            .init(label: "Chip", value: p.0),
            .init(label: "Vendor", value: NFCChipInfo.manufacturer(Int(vendor))),
            .init(label: "Product / subtype", value: String(format: "0x%02X / 0x%02X", productType, subtype)),
            .init(label: "Version", value: "\(major).\(minor)"),
            .init(label: "Storage byte", value: String(format: "0x%02X (%@)", storage, NFCChipInfo.storageText(storage))),
            .init(label: "Protocol", value: protocolType == 0x03 ? "ISO/IEC 14443-3" : String(format: "0x%02X", protocolType)),
        ]
        if let mem = p.1 { f.append(.init(label: "User memory", value: L("\(mem) bytes"))) }
        if let pages = p.2 { f.append(.init(label: "Total pages", value: L("\(pages) (\(pages * 4) bytes)"))) }
        return f
    }
}

enum DESFireVersion {
    /// Decodes the concatenated 28-byte GET_VERSION response (HW 7 + SW 7 + UID/batch 14).
    static func fields(_ b: [UInt8]) -> [NFCField] {
        guard b.count >= 14 else { return [.init(label: "GET_VERSION", value: NFCHex.string(b))] }
        func part(_ o: Int, _ label: String) -> [NFCField] {
            let major = b[o + 3]
            let gen: String
            switch major {
            case 0x00: gen = "EV0"
            case 0x01: gen = "EV1"
            case 0x12: gen = "EV2"
            case 0x22: gen = "EV2 XL"
            case 0x30, 0x33: gen = "EV3"
            default: gen = String(format: "0x%02X", major)
            }
            return [
                .init(label: L("\(label) vendor"), value: NFCChipInfo.manufacturer(Int(b[o]))),
                .init(label: L("\(label) type"), value: String(format: "0x%02X / 0x%02X", b[o + 1], b[o + 2])),
                .init(label: L("\(label) version"), value: "\(major).\(b[o + 4]) (\(gen))"),
                .init(label: L("\(label) storage"), value: NFCChipInfo.storageText(b[o + 5])),
            ]
        }
        var out = part(0, "HW") + part(7, "SW")
        if b.count >= 28 {
            out.append(.init(label: "UID", value: NFCHex.string(Array(b[14..<21]))))
            out.append(.init(label: "Batch", value: NFCHex.string(Array(b[21..<26]))))
            out.append(.init(label: "Production", value: LF("week %02X / 20%02X", b[26], b[27])))
        }
        return out
    }
}

// MARK: - Error explanations

/// NFCReaderError explanations by raw code (so iOS 26+ codes need no availability gates).
enum NFCErrorInfo {
    static let userCanceled = 200

    static func explain(code: Int) -> (title: String, detail: String) {
        switch code {
        case 1: return ("Unsupported feature", "This device or iOS version doesn't support the requested NFC feature.")
        case 2: return ("Security violation", "Missing NFC entitlement or usage description, or the command isn't allowed by iOS (e.g. SELECT of an AID not listed in Info.plist).")
        case 3: return ("Invalid parameter", "A command parameter was rejected by Core NFC.")
        case 4: return ("Invalid parameter length", "The command or payload length is invalid.")
        case 5: return ("Parameter out of bounds", "A block/page number or length is outside the allowed range.")
        case 6: return ("NFC radio disabled", "The NFC radio is turned off — check Control Center / Airplane Mode or try again.")
        case 7: return ("Ineligible", "This device / region / account isn't eligible for this NFC feature (iOS 26+).")
        case 8: return ("Access not accepted", "The user declined the NFC access prompt (iOS 26+).")
        case 100: return ("Tag connection lost", "The tag moved away from the antenna. Hold it still near the top of the iPhone.")
        case 101: return ("Retry exceeded", "The tag didn't answer after several retries.")
        case 102: return ("Tag response error", "The tag replied with an error (NAK / unsupported command / protected memory).")
        case 103: return ("Session invalidated", "The session ended before the command finished.")
        case 104: return ("Tag not connected", "The command was sent before connecting to the tag.")
        case 105: return ("Packet too long", "The command exceeds the maximum frame size.")
        case 200: return ("Cancelled", "The scan sheet was dismissed.")
        case 201: return ("Session timeout", "No tag within 60 seconds — iOS ends NFC sessions automatically.")
        case 202: return ("Session terminated unexpectedly", "iOS ended the session (e.g. app went to background).")
        case 203: return ("System busy", "Another NFC session is active. Close other NFC apps / Wallet and retry.")
        case 204: return ("First NDEF tag read", "Single-read session finished after the first tag.")
        case 300: return ("Invalid command configuration", "Command configuration parameters were rejected.")
        case 400: return ("Tag not writable", "The tag is read-only or locked.")
        case 401: return ("Tag update failure", "Writing failed — keep the tag still and retry.")
        case 402: return ("Tag too small", "The NDEF message is larger than the tag's capacity.")
        case 403: return ("Empty NDEF message", "The tag contains no NDEF message (zero length).")
        case 500, 501, 502: return ("Location required", "Payment tag sessions need location access (iOS 26.6+).")
        default: return (L("NFC error \(code)"), "Unrecognized Core NFC error code.")
        }
    }

    static func describe(_ error: Error) -> (code: Int?, title: String, detail: String) {
        let ns = error as NSError
        #if canImport(CoreNFC)
        if ns.domain == NFCErrorDomain {
            let e = explain(code: ns.code)
            var detail = e.detail
            if let r = ns.userInfo[NFCISO15693TagResponseErrorKey] { detail += L(" (ISO 15693 response error \(r))") }
            return (ns.code, e.title, detail)
        }
        #endif
        return (nil, error.localizedDescription, "")
    }
}

// MARK: - Operations

enum NFCAdvancedCommand: String, CaseIterable, Identifiable, Sendable {
    case ntagGetVersion = "NTAG / Ultralight GET_VERSION (0x60)"
    case ultralightReadPages = "Ultralight READ pages (0x30)"
    case ultralightReadSig = "Ultralight READ_SIG (0x3C)"
    case ultralightDump = "Ultralight / NTAG full memory dump"
    case desfireGetVersion = "DESFire GET_VERSION (ISO-wrapped)"
    case apduSelect = "ISO 7816 SELECT by AID"
    case apduRaw = "ISO 7816 custom APDU"
    case iso15693SystemInfo = "ISO 15693 Get System Info"
    case iso15693ReadSingle = "ISO 15693 Read Single Block"
    case iso15693ReadMultiple = "ISO 15693 Read Multiple Blocks"
    case iso15693Dump = "ISO 15693 full memory dump"
    case felicaPolling = "FeliCa Polling"
    case felicaRequestSystemCode = "FeliCa Request System Code"
    case felicaRequestService = "FeliCa Request Service"
    case felicaRead = "FeliCa Read Without Encryption"

    var id: String { rawValue }

    var family: String {
        switch self {
        case .ntagGetVersion, .ultralightReadPages, .ultralightReadSig, .ultralightDump: "MIFARE Ultralight / NTAG"
        case .desfireGetVersion: "MIFARE DESFire"
        case .apduSelect, .apduRaw: "ISO 7816 (or DESFire / Plus)"
        case .iso15693SystemInfo, .iso15693ReadSingle, .iso15693ReadMultiple, .iso15693Dump: "ISO 15693 (NFC-V)"
        case .felicaPolling, .felicaRequestSystemCode, .felicaRequestService, .felicaRead: "FeliCa (NFC-F)"
        }
    }
}

/// Parameters for an advanced command (strings straight from the form).
struct NFCCommandParams: Sendable, Hashable {
    var startPage = "4"
    var pageCount = "4"
    var aid = NFCChipInfo.selectableAIDs[0]
    var apduHex = "00 A4 04 00 07 D2 76 00 00 85 01 01 00"
    var block = "0"
    var blockCount = "4"
    var systemCode = "FFFF"
    var nodeCodes = "0B00"
    var serviceCode = "0B00"
}

enum NFCOperation: Sendable {
    case read(dumpMemory: Bool)
    case write([NDEFRawRecord])
    case erase
    case lock
    case command(NFCAdvancedCommand, NFCCommandParams)

    var name: String {
        switch self {
        case .read: "Read"
        case .write: "Write"
        case .erase: "Erase"
        case .lock: "Lock"
        case .command(let c, _): c.rawValue
        }
    }

    var prompt: String {
        switch self {
        case .read: L("Hold the top of your iPhone near an NFC tag.")
        case .write: L("Hold near a writable tag to write the NDEF message.")
        case .erase: L("Hold near the tag to erase (write an empty NDEF record).")
        case .lock: L("Hold near the tag to PERMANENTLY lock it.")
        case .command(let c, _): L("Hold near a \(LS(c.family)) tag.")
        }
    }
}

// MARK: - Scan record (history item)

struct NFCScanRecord: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let operation: String
    var tagType = "—"
    var uid = "—"
    var fields: [NFCField] = []
    var ndefStatus: String?
    var capacity: Int?
    var ndefLength: Int?
    var records: [NDEFRecordInfo] = []
    var dumps: [NFCDump] = []
    var log: [String] = []
    var success = false
    var errorText: String?

    var jsonObject: [String: Any] {
        var o: [String: Any] = [
            "date": date,
            "operation": operation,
            "tagType": tagType,
            "uid": uid,
            "success": success,
            "fields": fields.map { ["label": $0.label, "value": $0.value] },
            "records": records.map(\.jsonObject),
            "dumps": Dictionary(dumps.map { ($0.title, $0.lines) }, uniquingKeysWith: { a, _ in a }),
            "log": log,
        ]
        if let ndefStatus { o["ndefStatus"] = ndefStatus }
        if let capacity { o["ndefCapacity"] = capacity }
        if let ndefLength { o["ndefMessageLength"] = ndefLength }
        if let errorText { o["error"] = errorText }
        return o
    }
}

struct NFCCapability: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let status: String
    let ok: Bool?
    let note: String
}

// MARK: - Toolbox (main-actor façade)

@MainActor
final class NFCToolbox: ObservableObject {
    /// Shared so scan history survives leaving and re-entering the toolbox
    /// (kept in memory for the app session only).
    static let shared = NFCToolbox()

    @Published private(set) var isReadingAvailable = false
    @Published private(set) var isBusy = false
    @Published private(set) var statusText = "Idle"
    @Published private(set) var console: [String] = []
    @Published private(set) var history: [NFCScanRecord] = []
    @Published private(set) var lastRecord: NFCScanRecord?
    @Published private(set) var lastCapacity: Int?
    @Published private(set) var lastErrorTitle: String?
    @Published private(set) var lastErrorDetail: String?
    @Published private(set) var cardEmulationSupported = "Not checked"
    @Published private(set) var cardEmulationEligible = "Not checked"

    @Published var pollISO14443 = true
    @Published var pollISO15693 = true
    @Published var pollISO18092 = true

    let unavailableReason: String
    private let haptics = UINotificationFeedbackGenerator()

    #if canImport(CoreNFC)
    private var runner: NFCSessionRunner?
    #endif

    init() {
        #if targetEnvironment(simulator)
        unavailableReason = "NFC not available on this device: the iOS Simulator has no NFC radio. Run on an iPhone 7 or later."
        #else
        if UIDevice.current.userInterfaceIdiom == .pad {
            unavailableReason = "NFC not available on this device: iPad has no NFC reader hardware (Core NFC is iPhone-only)."
        } else {
            unavailableReason = "NFC not available on this device: Core NFC reports tag reading is unsupported (iPhone 7 or later required)."
        }
        #endif
        #if canImport(CoreNFC)
        isReadingAvailable = NFCReaderSession.readingAvailable
        #endif
        statusText = isReadingAvailable ? "Ready" : "Unavailable"
    }

    var pollingSummary: String {
        [pollISO14443 ? "ISO 14443" : nil, pollISO15693 ? "ISO 15693" : nil, pollISO18092 ? "ISO 18092 (FeliCa)" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Byte length of the serialized NDEF message (CoreNFC's own length when available).
    func messageLength(_ records: [NDEFRawRecord]) -> Int {
        #if canImport(CoreNFC)
        let payloads = records.map {
            NFCNDEFPayload(format: NFCTypeNameFormat(rawValue: $0.tnf) ?? .unknown, type: $0.type, identifier: $0.identifier, payload: $0.payload)
        }
        return NFCNDEFMessage(records: payloads).length
        #else
        return NDEFSerializer.serialize(records).count
        #endif
    }

    func start(_ op: NFCOperation) {
        guard isReadingAvailable else {
            lastErrorTitle = "NFC unavailable"
            lastErrorDetail = unavailableReason
            return
        }
        guard !isBusy else { return }
        guard pollISO14443 || pollISO15693 || pollISO18092 else {
            lastErrorTitle = "No tag technology selected"
            lastErrorDetail = "Enable at least one polling option in Advanced."
            return
        }
        #if canImport(CoreNFC)
        var options: NFCTagReaderSession.PollingOption = []
        if pollISO14443 { options.insert(.iso14443) }
        if pollISO15693 { options.insert(.iso15693) }
        if pollISO18092 { options.insert(.iso18092) }

        lastErrorTitle = nil
        lastErrorDetail = nil
        appendConsole("── \(op.name) · polling \(pollingSummary)")
        let r = NFCSessionRunner(operation: op, owner: self)
        guard r.begin(polling: options) else {
            lastErrorTitle = "Couldn't start NFC session"
            lastErrorDetail = "Core NFC refused to create a tag reader session."
            return
        }
        runner = r
        isBusy = true
        statusText = L("Scanning — \(LS(op.name))")
        haptics.prepare()
        #endif
    }

    func cancel() {
        #if canImport(CoreNFC)
        runner?.cancel()
        #endif
    }

    func clearHistory() {
        history.removeAll()
        lastRecord = nil
    }

    func clearConsole() { console.removeAll() }

    var historyJSON: String {
        TBJSON.string(history.map(\.jsonObject))
    }

    // Called by the runner (already on the main actor).
    fileprivate func appendConsole(_ line: String) {
        console.append(line)
        if console.count > 600 { console.removeFirst(console.count - 600) }
    }

    fileprivate func setStatus(_ s: String) { statusText = s }

    fileprivate func finish(record: NFCScanRecord?, errorCode: Int?, errorTitle: String?, errorDetail: String?) {
        #if canImport(CoreNFC)
        runner = nil
        #endif
        isBusy = false
        if let record {
            history.insert(record, at: 0)
            lastRecord = record
            if let c = record.capacity { lastCapacity = c }
        }
        if errorCode == NFCErrorInfo.userCanceled && record == nil {
            statusText = "Cancelled"
            appendConsole("· cancelled")
            return
        }
        if let errorTitle {
            lastErrorTitle = errorTitle
            lastErrorDetail = (errorDetail?.isEmpty ?? true) ? nil : errorDetail
            statusText = L("Failed — \(LS(errorTitle))")
            appendConsole("✗ \(errorTitle)\(lastErrorDetail.map { ": \($0)" } ?? "")")
            haptics.notificationOccurred(.error)
        } else {
            statusText = L("Done — \(LS(record?.operation ?? ""))")
            haptics.notificationOccurred(.success)
        }
    }

    // MARK: Capabilities

    func probeCardEmulation() async {
        #if canImport(CoreNFC)
        if #available(iOS 17.4, *) {
            cardEmulationSupported = CardSession.isSupported ? "Supported" : "Not supported"
            cardEmulationEligible = await CardSession.isEligible ? "Eligible" : "Not eligible"
        } else {
            cardEmulationSupported = "Requires iOS 17.4"
            cardEmulationEligible = "Requires iOS 17.4"
        }
        #else
        cardEmulationSupported = "Core NFC unavailable"
        cardEmulationEligible = "Core NFC unavailable"
        #endif
    }

    var capabilities: [NFCCapability] {
        var c: [NFCCapability] = []
        let os = UIDevice.current.systemVersion
        c.append(.init(name: "Tag reading (NFCReaderSession.readingAvailable)", status: isReadingAvailable ? "Available" : "Unavailable",
                       ok: isReadingAvailable, note: isReadingAvailable ? "iPhone 7 or later with Core NFC." : unavailableReason))
        c.append(.init(name: "NFCTagReaderSession (iOS 13)", status: isReadingAvailable ? "Used by this toolbox" : "Unavailable", ok: isReadingAvailable,
                       note: "Raw ISO 14443 (MIFARE, ISO 7816), ISO 15693 and FeliCa access + NDEF via the NFCNDEFTag protocol. Entitlement: readersession.formats = TAG."))
        var configNote = "Per-session AID / system-code subsets and PACE combined with ISO 14443."
        var configOK = false
        if #available(iOS 26.4, *) { configOK = true; configNote = "Active: sessions use NFCTagReaderSession.Configuration. Per-session AID / system-code subsets and PACE combined with ISO 14443." }
        c.append(.init(name: "Session Configuration API (iOS 26.4)", status: configOK ? "Available" : L("iOS \(os) — legacy init"), ok: configOK, note: configNote))
        c.append(.init(name: "NFCNDEFReaderSession (iOS 11)", status: "Not used", ok: nil,
                       note: "NDEF-only session. Not needed here: the tag session reads/writes NDEF directly through the NFCNDEFTag protocol. Whether it runs with only the TAG format value is not verified (needs a device)."))
        c.append(.init(name: "Background tag reading", status: "System-managed", ok: nil,
                       note: "Newer iPhones read NDEF URL tags without an app session and offer to open them. Per the SDK, a Universal Link record launches its app and arrives as NSUserActivity.ndefMessagePayload (iOS 12). Custom-scheme behaviour is not verified."))
        c.append(.init(name: "PACE polling (iOS 16)", status: "Not enabled", ok: false,
                       note: "Needs \"PACE\" in the readersession.formats entitlement (eID documents). This app only declares TAG."))
        c.append(.init(name: "Card emulation / HCE (CardSession, iOS 17.4)", status: cardEmulationSupported, ok: cardEmulationSupported == "Supported" ? true : nil,
                       note: "Not implemented. Requires an Apple-granted HCE entitlement and an eligible region/account; isEligible reflects that."))
        c.append(.init(name: "HCE eligibility (CardSession.isEligible)", status: cardEmulationEligible, ok: cardEmulationEligible == "Eligible" ? true : nil,
                       note: "Eligibility depends on region, device and Apple approval."))
        c.append(.init(name: "NFCPresentmentIntentAssertion (iOS 17.4)", status: "Entitlement-gated", ok: nil,
                       note: "Suppresses Wallet during contactless presentment. Requires the HCE / NFC & SE platform entitlement — not acquired here."))
        c.append(.init(name: "NFCVASReaderSession (iOS 13)", status: "Not usable", ok: false,
                       note: "Apple VAS (loyalty passes) needs a pass-type ID certificate and Apple's VAS entitlement."))
        c.append(.init(name: "NFCPaymentTagReaderSession (iOS 26)", status: "Entitlement-gated", ok: false,
                       note: "ISO 7816 payment-tag session. Per the SDK it requires the readersession.formats entitlement, a usage string and (iOS 26.6) location access; Apple's eligibility rules are not verified here, so it isn't used."))
        c.append(.init(name: "MIFARE Classic", status: "Not supported", ok: false,
                       note: "Core NFC can't authenticate Crypto-1 sectors; Classic tags appear as unknown MIFARE at best."))
        c.append(.init(name: "NFC write / lock", status: isReadingAvailable ? "Available" : "Unavailable", ok: isReadingAvailable,
                       note: "NDEF write + permanent write-lock via NFCNDEFTag (iOS 13+)."))
        return c
    }
}

// MARK: - Session engine

#if canImport(CoreNFC)

private final class NFCLogBox: @unchecked Sendable { var lines: [String] = [] }

private struct NFCToolError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Wraps a Result-style callback API in async/await.
private func nfcAwait<T>(_ body: (@escaping @Sendable (Result<T, Error>) -> Void) -> Void) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
        body { c.resume(with: $0) }
    }
}

/// One NFCTagReaderSession for one operation. Delegate callbacks arrive on `queue`;
/// all tag I/O stays off the main actor and only Sendable values hop back.
private final class NFCSessionRunner: NSObject, NFCTagReaderSessionDelegate, @unchecked Sendable {
    private let operation: NFCOperation
    private weak var owner: NFCToolbox?
    private let queue = DispatchQueue(label: "com.1moby.allsensors.nfc")
    private var session: NFCTagReaderSession?
    private var delivered = false
    private var working = false

    init(operation: NFCOperation, owner: NFCToolbox) {
        self.operation = operation
        self.owner = owner
    }

    func begin(polling: NFCTagReaderSession.PollingOption) -> Bool {
        let s: NFCTagReaderSession?
        if #available(iOS 26.4, *) {
            // Empty AID / system-code lists = everything declared in Info.plist.
            s = NFCTagReaderSession(configuration: .init(pollingOption: polling), delegate: self, queue: queue)
        } else {
            s = NFCTagReaderSession(pollingOption: polling, delegate: self, queue: queue)
        }
        guard let s else { return false }
        s.alertMessage = operation.prompt
        session = s
        s.begin()
        return true
    }

    func cancel() {
        queue.async { self.session?.invalidate() }
    }

    // MARK: Delegate

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {
        log("· session active — waiting for a tag")
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        self.session = nil
        guard !delivered else { return }
        delivered = true
        let d = NFCErrorInfo.describe(error)
        let owner = self.owner
        Task { @MainActor in
            if d.code == NFCErrorInfo.userCanceled {
                owner?.finish(record: nil, errorCode: d.code, errorTitle: nil, errorDetail: nil)
            } else {
                owner?.finish(record: nil, errorCode: d.code, errorTitle: d.title, errorDetail: d.detail)
            }
        }
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard !working else { return }
        if tags.count > 1 {
            session.alertMessage = L("More than one tag detected. Remove all but one tag.")
            log("! \(tags.count) tags in field — restarting polling")
            queue.asyncAfter(deadline: .now() + .milliseconds(600)) { session.restartPolling() }
            return
        }
        guard let tag = tags.first else { return }
        working = true
        Task { await self.handle(tag, session: session) }
    }

    // MARK: Pipeline

    private func log(_ line: String) {
        let owner = self.owner
        Task { @MainActor in owner?.appendConsole(line) }
    }

    private func handle(_ tag: NFCTag, session: NFCTagReaderSession) async {
        var rec = NFCScanRecord(date: Date(), operation: operation.name)
        // Log lines live in a reference box so `note` never touches `rec`
        // while `rec` is borrowed inout by the pipeline (exclusivity).
        let box = NFCLogBox()
        func note(_ s: String) { box.lines.append(s); log(s) }

        do {
            try await nfcAwait { (done: @escaping @Sendable (Result<Void, Error>) -> Void) in
                session.connect(to: tag) { err in done(err.map { .failure($0) } ?? .success(())) }
            }
            identify(tag, into: &rec)
            note("✓ connected: \(rec.tagType) UID \(rec.uid)")

            switch operation {
            case .read(let dumpMemory):
                session.alertMessage = L("Reading tag…")
                // A failed NDEF query (non-NDEF DESFire / FeliCa / eMRTD) must not
                // abort the read: log it and still collect chip details.
                do {
                    try await readNDEF(tag, into: &rec, note: note)
                } catch {
                    let d = NFCErrorInfo.describe(error)
                    rec.ndefStatus = L("Query failed — \(LS(d.title))")
                    note("· NDEF query failed: \(d.title)")
                }
                await readExtras(tag, into: &rec, dumpMemory: dumpMemory, note: note)
                session.alertMessage = L("Tag read ✓")
            case .write(let records):
                session.alertMessage = L("Writing…")
                try await write(records, to: tag, into: &rec, note: note)
                session.alertMessage = records.count == 1 ? L("Written ✓ (1 record)") : L("Written ✓ (\(records.count) records)")
            case .erase:
                session.alertMessage = L("Erasing…")
                try await write([.empty], to: tag, into: &rec, note: note)
                session.alertMessage = L("Erased ✓")
            case .lock:
                session.alertMessage = L("Locking…")
                try await lock(tag, into: &rec, note: note)
                session.alertMessage = L("Tag locked permanently ✓")
            case .command(let cmd, let params):
                session.alertMessage = L("Running \(LS(cmd.rawValue))…")
                try await run(cmd, params, on: tag, into: &rec, note: note)
                session.alertMessage = L("Command complete ✓")
            }
            rec.success = true
            rec.log = box.lines
            deliver(rec, errorTitle: nil, errorDetail: nil)
            session.invalidate()
        } catch {
            let d = NFCErrorInfo.describe(error)
            rec.errorText = d.title + " — " + d.detail
            note("✗ \(d.title)")
            rec.log = box.lines
            deliver(rec, errorTitle: d.title, errorDetail: d.detail, code: d.code)
            session.invalidate(errorMessage: d.code == nil ? d.title : "\(d.title). \(d.detail)")
        }
    }

    private func deliver(_ rec: NFCScanRecord, errorTitle: String?, errorDetail: String?, code: Int? = nil) {
        queue.async {
            guard !self.delivered else { return }
            self.delivered = true
            let owner = self.owner
            Task { @MainActor in owner?.finish(record: rec, errorCode: code, errorTitle: errorTitle, errorDetail: errorDetail) }
        }
    }

    // MARK: Identification

    private func identify(_ tag: NFCTag, into rec: inout NFCScanRecord) {
        switch tag {
        case .miFare(let t):
            let fam: String
            switch t.mifareFamily {
            case .ultralight: fam = "MIFARE Ultralight / NTAG"
            case .plus: fam = "MIFARE Plus"
            case .desfire: fam = "MIFARE DESFire"
            case .unknown: fam = "Unknown MIFARE / ISO 14443-A (possibly MIFARE Classic — Core NFC can't read Classic sectors)"
            @unknown default: fam = "Unrecognized family"
            }
            rec.tagType = "MIFARE · \(t.mifareFamily == .unknown ? L("unknown family") : fam)"
            rec.uid = NFCHex.string(t.identifier)
            rec.fields += [
                .init(label: "Technology", value: "ISO/IEC 14443-A (NFC-A)"),
                .init(label: "MIFARE family", value: fam),
                .init(label: "UID", value: rec.uid),
                .init(label: "UID length", value: L("\(t.identifier.count) bytes")),
            ]
            if t.identifier.count == 7, let m = t.identifier.first {
                rec.fields.append(.init(label: "UID manufacturer", value: NFCChipInfo.manufacturer(Int(m))))
            }
            if let h = t.historicalBytes, !h.isEmpty {
                rec.fields.append(.init(label: "Historical bytes (ATS)", value: NFCHex.string(h)))
            }
        case .iso7816(let t):
            rec.tagType = "ISO 7816 (ISO 14443-4)"
            rec.uid = NFCHex.string(t.identifier)
            rec.fields += [
                .init(label: "Technology", value: "ISO/IEC 7816 over ISO 14443-4"),
                .init(label: "Identifier", value: rec.uid),
                .init(label: "Initially selected AID", value: "\(t.initialSelectedAID) — \(NFCChipInfo.aidName(t.initialSelectedAID))"),
                .init(label: "Historical bytes", value: t.historicalBytes.map { NFCHex.string($0) } ?? "— (Type A only)"),
                .init(label: "Application data", value: t.applicationData.map { NFCHex.string($0) } ?? "— (Type B only)"),
                .init(label: "Proprietary app data coding", value: t.proprietaryApplicationDataCoding ? "Yes" : "No"),
            ]
            if #available(iOS 26.4, *) {
                rec.fields.append(.init(label: "PACE supported", value: t.supportsPACE ? "Yes" : "No"))
            }
        case .iso15693(let t):
            rec.tagType = "ISO 15693 (NFC-V)"
            rec.uid = NFCHex.string(t.identifier)
            rec.fields += [
                .init(label: "Technology", value: "ISO/IEC 15693 (vicinity)"),
                .init(label: "UID", value: rec.uid),
                .init(label: "IC manufacturer", value: String(format: "0x%02X — %@", t.icManufacturerCode, NFCChipInfo.manufacturer(t.icManufacturerCode))),
                .init(label: "IC serial number", value: NFCHex.string(t.icSerialNumber)),
            ]
        case .feliCa(let t):
            rec.tagType = "FeliCa (NFC-F)"
            rec.uid = NFCHex.string(t.currentIDm)
            rec.fields += [
                .init(label: "Technology", value: "JIS X 6319-4 / ISO 18092 (NFC-F)"),
                .init(label: "IDm", value: rec.uid),
                .init(label: "Current system code", value: NFCHex.string(t.currentSystemCode, separator: "")),
            ]
        @unknown default:
            rec.tagType = "Unknown tag type"
        }
    }

    private func ndefTag(_ tag: NFCTag) -> (any NFCNDEFTag)? {
        switch tag {
        case .miFare(let t): return t
        case .iso7816(let t): return t
        case .iso15693(let t): return t
        case .feliCa(let t): return t
        @unknown default: return nil
        }
    }

    private func status(_ t: any NFCNDEFTag) async throws -> (NFCNDEFStatus, Int) {
        try await nfcAwait { (done: @escaping @Sendable (Result<(NFCNDEFStatus, Int), Error>) -> Void) in
            t.queryNDEFStatus { s, cap, err in done(err.map { .failure($0) } ?? .success((s, cap))) }
        }
    }

    private func statusName(_ s: NFCNDEFStatus) -> String {
        switch s {
        case .notSupported: "Not supported (not NDEF-formatted)"
        case .readWrite: "Read / write"
        case .readOnly: "Read-only (locked)"
        @unknown default: "Unknown"
        }
    }

    // MARK: NDEF read / write / lock

    private func readNDEF(_ tag: NFCTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws {
        guard let t = ndefTag(tag) else { return }
        let (s, cap) = try await status(t)
        rec.ndefStatus = statusName(s)
        rec.capacity = cap
        note("· NDEF status: \(statusName(s)), capacity \(cap) bytes")
        guard s != .notSupported else { return }
        do {
            let message: NFCNDEFMessage? = try await nfcAwait { (done: @escaping @Sendable (Result<NFCNDEFMessage?, Error>) -> Void) in
                t.readNDEF { msg, err in done(err.map { .failure($0) } ?? .success(msg)) }
            }
            guard let message else { note("· NDEF message: none"); return }
            let raws = message.records.map {
                NDEFRawRecord(tnf: $0.typeNameFormat.rawValue, type: $0.type, identifier: $0.identifier, payload: $0.payload)
            }
            rec.records = NDEFDecoder.decodeMessage(raws)
            rec.ndefLength = message.length
            rec.dumps.append(NFCDump(title: L("NDEF message (\(message.length) bytes)"), lines: NFCHex.dump(NDEFSerializer.serialize(raws))))
            note("✓ NDEF: \(raws.count) record(s), \(message.length) bytes")
        } catch let e as NSError where e.domain == NFCErrorDomain && e.code == 403 {
            note("· NDEF message: empty (zero length)")
        }
    }

    private func write(_ records: [NDEFRawRecord], to tag: NFCTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws {
        guard let t = ndefTag(tag) else { throw NFCToolError(message: "Tag does not support NDEF") }
        let (s, cap) = try await status(t)
        rec.ndefStatus = statusName(s)
        rec.capacity = cap
        guard s != .notSupported else { throw NFCToolError(message: "Tag is not NDEF-formatted (status: not supported)") }
        guard s == .readWrite else { throw NFCToolError(message: "Tag is read-only — it was locked and can't be written") }
        let payloads = records.map {
            NFCNDEFPayload(format: NFCTypeNameFormat(rawValue: $0.tnf) ?? .unknown, type: $0.type, identifier: $0.identifier, payload: $0.payload)
        }
        let message = NFCNDEFMessage(records: payloads)
        note("· message \(message.length) bytes / capacity \(cap) bytes")
        guard message.length <= cap else {
            throw NFCToolError(message: L("Message is \(message.length) bytes but the tag holds only \(cap) bytes"))
        }
        try await nfcAwait { (done: @escaping @Sendable (Result<Void, Error>) -> Void) in
            t.writeNDEF(message) { err in done(err.map { .failure($0) } ?? .success(())) }
        }
        rec.ndefLength = message.length
        rec.records = NDEFDecoder.decodeMessage(records)
        rec.dumps.append(NFCDump(title: L("Written NDEF (\(message.length) bytes)"), lines: NFCHex.dump(NDEFSerializer.serialize(records))))
        note("✓ wrote \(records.count) record(s)")
    }

    private func lock(_ tag: NFCTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws {
        guard let t = ndefTag(tag) else { throw NFCToolError(message: "Tag does not support NDEF") }
        let (s, cap) = try await status(t)
        rec.ndefStatus = statusName(s)
        rec.capacity = cap
        guard s == .readWrite else { throw NFCToolError(message: L("Only a read/write NDEF tag can be locked (status: \(LS(statusName(s))))")) }
        try await nfcAwait { (done: @escaping @Sendable (Result<Void, Error>) -> Void) in
            t.writeLock { err in done(err.map { .failure($0) } ?? .success(())) }
        }
        rec.ndefStatus = statusName(.readOnly)
        note("✓ tag permanently write-locked")
    }

    // MARK: Type-specific extras during Read

    private func readExtras(_ tag: NFCTag, into rec: inout NFCScanRecord, dumpMemory: Bool, note: (String) -> Void) async {
        switch tag {
        case .miFare(let t):
            if t.mifareFamily == .ultralight {
                let version = try? await ultralightVersion(t, into: &rec, note: note)
                _ = try? await ultralightSignature(t, into: &rec, note: note)
                if dumpMemory { _ = try? await ultralightDump(t, pages: version?.product.2, into: &rec, note: note) }
            } else if t.mifareFamily == .desfire {
                _ = try? await desfireVersion(t, into: &rec, note: note)
            }
        case .iso15693(let t):
            let info = try? await iso15693Info(t, into: &rec, note: note)
            if dumpMemory, let info { _ = try? await iso15693Dump(t, blocks: info.totalBlocks, into: &rec, note: note) }
        case .feliCa(let t):
            _ = try? await felicaPolling(t, systemCode: t.currentSystemCode, into: &rec, note: note)
            _ = try? await felicaSystemCodes(t, into: &rec, note: note)
        default:
            break
        }
    }

    // MARK: MIFARE Ultralight / NTAG

    private func mifare(_ t: any NFCMiFareTag, _ cmd: [UInt8], note: (String) -> Void) async throws -> Data {
        note("> \(NFCHex.string(cmd))")
        let r: Data = try await nfcAwait { t.sendMiFareCommand(commandPacket: Data(cmd), resultHandler: $0) }
        note("< \(NFCHex.string(r))")
        // A 4-bit NAK arrives as a single byte.
        if r.count == 1 { throw NFCToolError(message: LF("Tag NAK 0x%02X (command not supported or protected)", r[r.startIndex])) }
        return r
    }

    @discardableResult
    private func ultralightVersion(_ t: any NFCMiFareTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> NTAGVersion {
        let r = try await mifare(t, [0x60], note: note)
        guard let v = NTAGVersion(r) else { throw NFCToolError(message: "GET_VERSION response too short") }
        rec.fields += v.fields
        rec.tagType = "MIFARE · \(v.product.0)"
        return v
    }

    @discardableResult
    private func ultralightSignature(_ t: any NFCMiFareTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> Data {
        let r = try await mifare(t, [0x3C, 0x00], note: note)
        rec.fields.append(.init(label: "Originality signature", value: L("\(r.count) bytes (ECC, not verified on-device)")))
        rec.dumps.append(NFCDump(title: L("READ_SIG (\(r.count) bytes)"), lines: NFCHex.dump(r)))
        return r
    }

    private func ultralightPages(_ t: any NFCMiFareTag, start: Int, count: Int, note: (String) -> Void) async throws -> Data {
        var out = Data()
        var page = start
        while page < start + count {
            let r = try await mifare(t, [0x30, UInt8(page & 0xFF)], note: note)
            out.append(r.prefix(16))
            page += 4
        }
        return out.prefix(count * 4)
    }

    @discardableResult
    private func ultralightDump(_ t: any NFCMiFareTag, pages: Int?, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> Data {
        let total = pages ?? 16
        var data = Data()
        var page = 0
        // Read until the end of memory or the first protected / missing page.
        while page < total {
            do {
                let r = try await mifare(t, [0x30, UInt8(page & 0xFF)], note: note)
                data.append(r.prefix(16))
                page += 4
            } catch {
                note("· dump stopped at page \(page): \(error.localizedDescription)")
                break
            }
        }
        data = data.prefix(total * 4)
        if data.count >= 16 {
            let cc = [UInt8](data[12..<16])
            if cc[0] == 0xE1 {
                rec.fields.append(.init(label: "Capability container", value:
                    L("\(NFCHex.string(cc)) — NDEF v\(cc[1] >> 4).\(cc[1] & 0xF), data area \(Int(cc[2]) * 8) bytes, access \(cc[3] == 0 ? L("read/write") : String(format: "0x%02X", cc[3]))")))
            }
        }
        rec.dumps.append(NFCDump(title: L("Memory pages 0–\(max(0, data.count / 4 - 1)) (\(data.count) bytes)"), lines: NFCHex.pageDump(data, firstPage: 0)))
        return data
    }

    // MARK: DESFire / ISO 7816

    private func apdu(_ tag: NFCTag, _ a: NFCISO7816APDU, note: (String) -> Void) async throws -> NFCISO7816ResponseAPDU {
        var raw: [UInt8] = [a.instructionClass, a.instructionCode, a.p1Parameter, a.p2Parameter]
        if let d = a.data, !d.isEmpty { raw.append(UInt8(d.count & 0xFF)); raw += [UInt8](d) }
        note("> \(NFCHex.string(raw))\(a.expectedResponseLength > 0 ? " Le=\(a.expectedResponseLength)" : "")")
        let r: NFCISO7816ResponseAPDU
        switch tag {
        case .iso7816(let t):
            r = try await nfcAwait { t.sendCommand(apdu: a, resultHandler: $0) }
        case .miFare(let t) where t.mifareFamily == .desfire || t.mifareFamily == .plus:
            r = try await nfcAwait { t.sendMiFareISO7816Command(a, resultHandler: $0) }
        default:
            throw NFCToolError(message: "APDUs need an ISO 7816, DESFire or Plus tag")
        }
        let sw = String(format: "%02X%02X", r.statusWord1, r.statusWord2)
        note("< \(r.payload.map { NFCHex.string($0) + " " } ?? "")SW=\(sw) \(APDUStatus.describe(sw1: r.statusWord1, sw2: r.statusWord2))")
        return r
    }

    @discardableResult
    private func desfireVersion(_ t: any NFCMiFareTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> [UInt8] {
        var bytes: [UInt8] = []
        var ins: UInt8 = 0x60
        for _ in 0..<3 {
            let a = NFCISO7816APDU(instructionClass: 0x90, instructionCode: ins, p1Parameter: 0, p2Parameter: 0, data: Data(), expectedResponseLength: 256)
            let r = try await apdu(.miFare(t), a, note: note)
            bytes += [UInt8](r.payload ?? Data())
            guard r.statusWord1 == 0x91, r.statusWord2 == 0xAF else { break }
            ins = 0xAF
        }
        rec.fields += DESFireVersion.fields(bytes)
        rec.dumps.append(NFCDump(title: L("DESFire GET_VERSION (\(bytes.count) bytes)"), lines: NFCHex.dump(Data(bytes))))
        return bytes
    }

    // MARK: ISO 15693

    private func iso15693Info(_ t: any NFCISO15693Tag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> NFCISO15693SystemInfo {
        note("> Get System Info")
        let info: NFCISO15693SystemInfo = try await nfcAwait { t.getSystemInfo(requestFlags: [.highDataRate], resultHandler: $0) }
        func v(_ x: Int, _ fmt: String = "0x%02X") -> String { x < 0 ? "— (not reported)" : String(format: fmt, x) }
        rec.fields += [
            .init(label: "DSFID", value: v(info.dataStorageFormatIdentifier)),
            .init(label: "AFI", value: v(info.applicationFamilyIdentifier)),
            .init(label: "Block size", value: info.blockSize < 0 ? "—" : L("\(info.blockSize) bytes")),
            .init(label: "Block count", value: info.totalBlocks < 0 ? "—" : "\(info.totalBlocks)"),
            .init(label: "IC reference", value: v(info.icReference)),
        ]
        if info.blockSize > 0, info.totalBlocks > 0 {
            rec.fields.append(.init(label: "User memory", value: L("\(info.blockSize * info.totalBlocks) bytes")))
        }
        note("< block size \(info.blockSize), \(info.totalBlocks) blocks")
        return info
    }

    private func iso15693Read(_ t: any NFCISO15693Tag, start: Int, count: Int, note: (String) -> Void) async throws -> [Data] {
        note("> Read Multiple Blocks \(start)…\(start + count - 1)")
        let blocks: [Data] = try await nfcAwait {
            t.readMultipleBlocks(requestFlags: [.highDataRate], blockRange: NSRange(location: start, length: count), resultHandler: $0)
        }
        for (i, b) in blocks.enumerated() { note(String(format: "< #%03d ", start + i) + NFCHex.string(b)) }
        return blocks
    }

    @discardableResult
    private func iso15693Dump(_ t: any NFCISO15693Tag, blocks total: Int, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> Data {
        let limit = min(max(total, 0), 256)  // 8-bit block numbers
        var data = Data()
        var blockSize = 4
        var i = 0
        while i < limit {
            let n = min(8, limit - i)
            do {
                let chunk = try await iso15693Read(t, start: i, count: n, note: note)
                chunk.forEach { data.append($0) }
                if let f = chunk.first { blockSize = max(1, f.count) }
                i += n
            } catch {
                note("· dump stopped at block \(i): \(error.localizedDescription)")
                break
            }
        }
        rec.dumps.append(NFCDump(title: L("Blocks 0–\(max(0, i - 1)) (\(data.count) bytes)"), lines: NFCHex.dump(data, bytesPerLine: blockSize)))
        return data
    }

    // MARK: FeliCa

    private func felicaPolling(_ t: any NFCFeliCaTag, systemCode: Data, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> NFCFeliCaPollingResponse {
        note("> Polling system code \(NFCHex.string(systemCode, separator: ""))")
        let r: NFCFeliCaPollingResponse = try await nfcAwait {
            t.polling(systemCode: systemCode, requestCode: .systemCode, timeSlot: .max1, resultHandler: $0)
        }
        rec.fields.append(.init(label: "PMm (manufacture parameter)", value: NFCHex.string(r.manufactureParameter)))
        if let d = r.requestData { rec.fields.append(.init(label: "Polling request data", value: NFCHex.string(d))) }
        note("< PMm \(NFCHex.string(r.manufactureParameter))")
        return r
    }

    private func felicaSystemCodes(_ t: any NFCFeliCaTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws -> [Data] {
        note("> Request System Code")
        let codes: [Data] = try await nfcAwait { t.requestSystemCode(resultHandler: $0) }
        let text = codes.map { NFCHex.string($0, separator: "") }.joined(separator: ", ")
        rec.fields.append(.init(label: "System codes", value: text.isEmpty ? "—" : text))
        note("< \(text)")
        return codes
    }

    private func le16(_ hex: String) throws -> Data {
        guard let d = NFCHex.parse(hex), d.count == 2 else { throw NFCToolError(message: L("Expected 2-byte hex code, got \"\(hex)\"")) }
        return d
    }

    // MARK: Advanced commands

    private func run(_ cmd: NFCAdvancedCommand, _ p: NFCCommandParams, on tag: NFCTag, into rec: inout NFCScanRecord, note: (String) -> Void) async throws {
        func int(_ s: String, _ what: String, _ range: ClosedRange<Int>) throws -> Int {
            guard let v = Int(s.trimmingCharacters(in: .whitespaces)), range.contains(v) else {
                throw NFCToolError(message: L("\(LS(what)) must be \(range.lowerBound)…\(range.upperBound)"))
            }
            return v
        }
        func requireUltralight() throws -> any NFCMiFareTag {
            guard case .miFare(let t) = tag, t.mifareFamily == .ultralight else {
                throw NFCToolError(message: L("Needs a MIFARE Ultralight / NTAG tag; detected \(rec.tagType)"))
            }
            return t
        }
        func require15693() throws -> any NFCISO15693Tag {
            guard case .iso15693(let t) = tag else { throw NFCToolError(message: L("Needs an ISO 15693 tag; detected \(rec.tagType)")) }
            return t
        }
        func requireFeliCa() throws -> any NFCFeliCaTag {
            guard case .feliCa(let t) = tag else { throw NFCToolError(message: L("Needs a FeliCa tag; detected \(rec.tagType)")) }
            return t
        }

        switch cmd {
        case .ntagGetVersion:
            try await ultralightVersion(try requireUltralight(), into: &rec, note: note)
        case .ultralightReadPages:
            let t = try requireUltralight()
            let start = try int(p.startPage, "Start page", 0...255)
            let count = try int(p.pageCount, "Page count", 1...64)
            let d = try await ultralightPages(t, start: start, count: count, note: note)
            rec.dumps.append(NFCDump(title: L("Pages \(start)–\(start + d.count / 4 - 1)"), lines: NFCHex.pageDump(d, firstPage: start)))
        case .ultralightReadSig:
            try await ultralightSignature(try requireUltralight(), into: &rec, note: note)
        case .ultralightDump:
            let t = try requireUltralight()
            let v = try? await ultralightVersion(t, into: &rec, note: note)
            try await ultralightDump(t, pages: v?.product.2, into: &rec, note: note)
        case .desfireGetVersion:
            guard case .miFare(let t) = tag, t.mifareFamily == .desfire else {
                throw NFCToolError(message: L("Needs a MIFARE DESFire tag; detected \(rec.tagType)"))
            }
            try await desfireVersion(t, into: &rec, note: note)
        case .apduSelect:
            guard let aid = NFCHex.parse(p.aid), (5...16).contains(aid.count) else { throw NFCToolError(message: "AID must be 5–16 bytes of hex") }
            let a = NFCISO7816APDU(instructionClass: 0x00, instructionCode: 0xA4, p1Parameter: 0x04, p2Parameter: 0x00, data: aid, expectedResponseLength: 256)
            let r = try await apdu(tag, a, note: note)
            rec.fields.append(.init(label: "SELECT \(NFCHex.string(aid, separator: ""))", value: String(format: "SW %02X%02X — %@", r.statusWord1, r.statusWord2, APDUStatus.describe(sw1: r.statusWord1, sw2: r.statusWord2))))
            if let d = r.payload { rec.dumps.append(NFCDump(title: "SELECT response (FCI)", lines: NFCHex.dump(d))) }
        case .apduRaw:
            guard let bytes = NFCHex.parse(p.apduHex), bytes.count >= 4, let a = NFCISO7816APDU(data: bytes) else {
                throw NFCToolError(message: "Invalid APDU — need at least CLA INS P1 P2 in hex")
            }
            let r = try await apdu(tag, a, note: note)
            rec.fields.append(.init(label: "Status word", value: String(format: "%02X %02X — %@", r.statusWord1, r.statusWord2, APDUStatus.describe(sw1: r.statusWord1, sw2: r.statusWord2))))
            rec.dumps.append(NFCDump(title: L("Response data (\(r.payload?.count ?? 0) bytes)"), lines: NFCHex.dump(r.payload ?? Data())))
        case .iso15693SystemInfo:
            _ = try await iso15693Info(try require15693(), into: &rec, note: note)
        case .iso15693ReadSingle:
            let t = try require15693()
            let b = try int(p.block, "Block", 0...255)
            note("> Read Single Block \(b)")
            let d: Data = try await nfcAwait { t.readSingleBlock(requestFlags: [.highDataRate], blockNumber: UInt8(b), resultHandler: $0) }
            note("< \(NFCHex.string(d))")
            rec.dumps.append(NFCDump(title: L("Block \(b)"), lines: NFCHex.dump(d, bytesPerLine: max(1, d.count), baseOffset: 0)))
        case .iso15693ReadMultiple:
            let t = try require15693()
            let start = try int(p.block, "Start block", 0...255)
            let count = try int(p.blockCount, "Block count", 1...64)
            let blocks = try await iso15693Read(t, start: start, count: min(count, 256 - start), note: note)
            rec.dumps.append(NFCDump(title: L("Blocks \(start)–\(start + blocks.count - 1)"), lines: blocks.enumerated().map {
                String(format: "#%03d  ", start + $0.offset) + NFCHex.string($0.element)
            }))
        case .iso15693Dump:
            let t = try require15693()
            let info = try await iso15693Info(t, into: &rec, note: note)
            try await iso15693Dump(t, blocks: info.totalBlocks, into: &rec, note: note)
        case .felicaPolling:
            let t = try requireFeliCa()
            _ = try await felicaPolling(t, systemCode: try le16(p.systemCode), into: &rec, note: note)
        case .felicaRequestSystemCode:
            _ = try await felicaSystemCodes(try requireFeliCa(), into: &rec, note: note)
        case .felicaRequestService:
            let t = try requireFeliCa()
            let nodes = try p.nodeCodes.split(whereSeparator: { $0 == "," || $0 == " " }).map { try le16(String($0)) }
            guard !nodes.isEmpty, nodes.count <= 32 else { throw NFCToolError(message: "Enter 1–32 node codes (2 bytes each, little-endian)") }
            note("> Request Service \(nodes.map { NFCHex.string($0, separator: "") }.joined(separator: ","))")
            let versions: [Data] = try await nfcAwait { t.requestService(nodeCodeList: nodes, resultHandler: $0) }
            for (n, v) in zip(nodes, versions) {
                let exists = v != Data([0xFF, 0xFF])
                rec.fields.append(.init(label: L("Node \(NFCHex.string(n, separator: ""))"), value: exists ? L("key version \(NFCHex.string(v, separator: ""))") : "does not exist (FFFF)"))
            }
            note("< \(versions.map { NFCHex.string($0, separator: "") }.joined(separator: ","))")
        case .felicaRead:
            let t = try requireFeliCa()
            let service = try le16(p.serviceCode)
            let count = try int(p.blockCount, "Block count", 1...12)
            let first = try int(p.block, "Start block", 0...255)
            let blockList = (first..<min(first + count, 256)).map { Data([0x80, UInt8($0)]) }
            note("> Read Without Encryption service \(NFCHex.string(service, separator: "")) blocks \(first)…\(first + blockList.count - 1)")
            let (flag, blocks): (NFCFeliCaStatusFlag, [Data]) = try await nfcAwait {
                t.readWithoutEncryption(serviceCodeList: [service], blockList: blockList, resultHandler: $0)
            }
            rec.fields.append(.init(label: "Status flags", value: String(format: "%02X %02X", flag.statusFlag1, flag.statusFlag2)))
            rec.dumps.append(NFCDump(title: L("FeliCa blocks (service \(NFCHex.string(service, separator: "")))"), lines: blocks.enumerated().map {
                String(format: "#%03d  ", first + $0.offset) + NFCHex.string($0.element)
            }))
            note("< \(blocks.count) block(s), status \(flag.statusFlag1)/\(flag.statusFlag2)")
        }
    }
}

#endif
