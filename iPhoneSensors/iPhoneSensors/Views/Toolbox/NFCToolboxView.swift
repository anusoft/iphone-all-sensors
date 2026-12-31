import SwiftUI
import UIKit

/// NFC Toolbox: read / write / advanced raw commands / history / capabilities.
/// All Core NFC work lives in `NFCToolbox` (Services/NFCToolbox.swift); this view
/// only binds to its plain-Swift surface.
struct NFCToolboxView: View {
    @ObservedObject private var nfc = NFCToolbox.shared

    @State private var section: NFCSection = .read
    @State private var dumpMemory = false

    // Write
    @State private var editing = NDEFDraft()
    @State private var drafts: [NDEFDraft] = []
    @State private var composeError: String?
    @State private var showEraseConfirm = false
    @State private var showLockAlert = false
    @State private var lockConfirmText = ""

    // Advanced
    @State private var command: NFCAdvancedCommand = .ntagGetVersion
    @State private var params = NFCCommandParams()

    // History
    @State private var expanded: Set<UUID> = []
    @State private var exportURL: URL?
    @State private var copiedFlash: String?

    private let accent = TB.nfc

    var body: some View {
        TBPage(title: L("NFC Toolbox"), api: "CoreNFC · NFCNDEFReaderSession · NFCTagReaderSession", sectioned: true) {
            statusPanel
            if !nfc.isReadingAvailable {
                TBLimitNote(text: L("\(LS(nfc.unavailableReason)) All NFC actions are disabled; History and Capabilities still work."),
                            icon: "wave.3.right.circle")
            }
            Picker(L("Section"), selection: $section) {
                ForEach(NFCSection.allCases) { Text(LS($0.rawValue)).tag($0) }
            }
            .toolboxSegments(minWidth: 406)
            .accessibilityIdentifier("sections")

            switch section {
            case .read: readSection
            case .write: writeSection
            case .advanced: advancedSection
            case .history: historySection
            case .capabilities: capabilitiesSection
            }
        }
        .task(id: nfc.history.count) { exportURL = writeExportFile() }
    }

    private var canScan: Bool { nfc.isReadingAvailable && !nfc.isBusy }

    // MARK: - Status

    private var statusPanel: some View {
        TBPanel(title: L("Core NFC"), icon: "wave.3.right.circle.fill", accent: accent,
                trailing: nfc.isBusy ? L("SESSION ACTIVE") : nil) {
            BadgeRows {
                TBPill(text: nfc.isReadingAvailable ? L("Reader available") : L("Unavailable"),
                       color: nfc.isReadingAvailable ? accent : .orange)
                if nfc.isBusy { TBPill(text: L("Scanning"), color: .yellow) }
            }
            TBRow(label: L("Status"), value: nfc.statusText, accent: nfc.isBusy ? .yellow : nil)
            TBRow(label: L("Polling"), value: nfc.pollingSummary.isEmpty ? L("none") : nfc.pollingSummary)
            if let c = nfc.lastCapacity { TBRow(label: L("Last tag capacity"), value: L("\(c) bytes")) }
            if nfc.isBusy {
                nfcButton(L("Cancel session"), icon: "xmark.circle", tint: .gray, enabled: true) { nfc.cancel() }
            }
            if let title = nfc.lastErrorTitle {
                VStack(alignment: .leading, spacing: 4) {
                    Label(title, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.orange)
                    if let d = nfc.lastErrorDetail {
                        Text(LS(d)).font(.caption).foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    // MARK: - Read

    private var readSection: some View {
        TBPanelGrid {
            TBPanel(title: L("Read a tag"), icon: "sensor.tag.radiowaves.forward", accent: accent) {
                Text(L("Detects ISO 14443 (MIFARE, ISO 7816), ISO 15693 and FeliCa tags, decodes every NDEF record and queries chip details (GET_VERSION, READ_SIG, system info, PMm)."))
                    .font(.caption).foregroundStyle(TB.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $dumpMemory) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Full memory dump")).font(.subheadline)
                        Text(L("Ultralight / NTAG pages and ISO 15693 blocks; slower")).font(.caption2).foregroundStyle(TB.dim)
                    }
                }
                .tint(accent)
                .frame(minHeight: 44)
                nfcButton(L("Scan tag"), icon: "wave.3.right", enabled: canScan, busy: nfc.isBusy) {
                    nfc.start(.read(dumpMemory: dumpMemory))
                }
            }

            if let r = nfc.lastRecord {
                NFCScanResultView(record: r, accent: accent, onCopy: { copy(TBJSON.string(r.jsonObject), what: L("Scan JSON")) })
            } else {
                TBPanel(title: L("Result"), icon: "doc.text.magnifyingglass", accent: accent) {
                    Text(L("No tag scanned yet in this session.")).font(.footnote).foregroundStyle(TB.dim)
                }
            }
            consolePanel
        }
    }

    private var consolePanel: some View {
        TBPanel(title: L("Session log"), icon: "terminal", accent: accent, trailing: L("\(nfc.console.count) lines")) {
            TBConsole(lines: nfc.console.isEmpty ? [L("(no session yet)")] : nfc.console, accent: accent, minHeight: 120)
            HStack {
                Button(L("Copy log")) { copy(nfc.console.joined(separator: "\n"), what: L("Log")) }
                Spacer()
                Button(L("Clear"), role: .destructive) { nfc.clearConsole() }
            }
            .font(.footnote.weight(.semibold))
            .tint(accent)
            .frame(minHeight: 44)
        }
    }

    // MARK: - Write

    private var writeSection: some View {
        TBPanelGrid {
            TBPanel(title: L("Compose record"), icon: "square.and.pencil", accent: accent) {
                Picker(L("Record type"), selection: $editing.kind) {
                    ForEach(NDEFDraftKind.allCases) { k in
                        Label(LS(k.rawValue), systemImage: k.icon).tag(k)
                    }
                }
                .pickerStyle(.menu)
                .tint(accent)
                .frame(minHeight: 44)

                draftFields

                if let composeError {
                    Text(LS(composeError)).font(.caption).foregroundStyle(.orange)
                }
                nfcButton(L("Add to message"), icon: "plus.circle", enabled: true) { addDraft() }
            }

            messagePanel

            TBPanel(title: L("Write to tag"), icon: "arrow.down.doc", accent: accent) {
                nfcButton(drafts.count == 1 ? L("Write 1 record") : L("Write \(drafts.count) records"), icon: "wave.3.right",
                          enabled: canScan && !drafts.isEmpty && builtRecords != nil, busy: nfc.isBusy) {
                    if let recs = builtRecords { nfc.start(.write(recs)) }
                }
                AdaptiveCardGrid(minWidth: 126, spacing: 10) {
                    nfcButton(L("Erase"), icon: "eraser", tint: .orange, enabled: canScan) { showEraseConfirm = true }
                    nfcButton(L("Lock…"), icon: "lock.fill", tint: .red, enabled: canScan) {
                        lockConfirmText = ""
                        showLockAlert = true
                    }
                }
                TBLimitNote(text: L("Before writing, the tag's NDEF capacity is checked against the message size; read-only or unformatted tags are refused. Erase writes a single empty NDEF record. Lock is PERMANENT — the tag can never be written again."),
                            icon: "info.circle")
            }
            .confirmationDialog(L("Erase this tag?"), isPresented: $showEraseConfirm, titleVisibility: .visible) {
                Button(L("Erase tag"), role: .destructive) { nfc.start(.erase) }
            } message: {
                Text(L("Replaces the NDEF message with a single empty record."))
            }
            .alert(L("Permanently lock tag?"), isPresented: $showLockAlert) {
                TextField(L("Type LOCK"), text: $lockConfirmText)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button(L("Lock forever"), role: .destructive) {
                    if lockConfirmText.trimmingCharacters(in: .whitespaces).uppercased() == "LOCK" { nfc.start(.lock) }
                }
                Button(L("Cancel"), role: .cancel) {}
            } message: {
                Text(L("This makes the tag read-only. It cannot be undone, erased or rewritten by any app. Type LOCK to confirm."))
            }
            consolePanel
        }
    }

    private var builtRecords: [NDEFRawRecord]? {
        try? drafts.map { try $0.build() }
    }

    private func addDraft() {
        do {
            _ = try editing.build()
            drafts.append(editing)
            composeError = nil
            var next = NDEFDraft()
            next.kind = editing.kind
            editing = next
        } catch {
            composeError = error.localizedDescription
        }
    }

    @ViewBuilder private var draftFields: some View {
        switch editing.kind {
        case .url:
            field(L("URL"), "https://example.com", $editing.url, .URL)
        case .text:
            field(L("Text"), L("Hello from All Sensors"), $editing.text, .default)
            field(L("Language (BCP 47)"), "en", $editing.language, .asciiCapable)
        case .phone:
            field(L("Phone number"), "+1 555 0100", $editing.phone, .phonePad)
        case .email:
            field(L("To", meaning: "recipient"), L("name@example.com"), $editing.email, .emailAddress)
            field(L("Subject"), L("optional"), $editing.subject, .default)
            field(L("Body"), L("optional"), $editing.body, .default)
        case .sms:
            field(L("Phone number"), "+1 555 0100", $editing.phone, .phonePad)
            field(L("Message"), L("optional"), $editing.body, .default)
        case .geo:
            field(L("Latitude"), "37.3349", $editing.latitude, .numbersAndPunctuation)
            field(L("Longitude"), "-122.0090", $editing.longitude, .numbersAndPunctuation)
        case .wifi:
            field(L("SSID"), L("MyNetwork"), $editing.ssid, .asciiCapable)
            Picker(L("Security"), selection: $editing.wifiAuth) {
                ForEach(WSC.Auth.allCases) { Text(LS($0.rawValue)).tag($0.rawValue) }
            }
            .toolboxSegments(minWidth: 280)
            if editing.wifiAuth != WSC.Auth.open.rawValue {
                field(L("Passphrase"), L("8+ characters"), $editing.wifiKey, .asciiCapable)
            }
            TBLimitNote(text: L("Writes a Wi-Fi Simple Config (application/vnd.wfa.wsc) record, best effort. Android joins from it; iOS does not auto-join networks from NFC tags. The passphrase is stored in clear text on the tag."))
        case .vcard:
            field(L("Full name"), L("Jane Appleseed"), $editing.name, .default)
            field(L("Phone"), L("optional"), $editing.phone, .phonePad)
            field(L("Email"), L("optional"), $editing.email, .emailAddress)
            field(L("Organization"), L("optional"), $editing.org, .default)
            field(L("Website"), L("optional"), $editing.website, .URL)
        case .mime:
            field(L("MIME type"), "text/plain", $editing.mimeType, .URL)
            Toggle(L("Payload is hex"), isOn: $editing.mimePayloadIsHex).tint(accent).frame(minHeight: 44)
            field(L("Payload"), editing.mimePayloadIsHex ? "48 65 6C 6C 6F" : L("Hello"), $editing.mimePayload, editing.mimePayloadIsHex ? .asciiCapable : .default)
        case .appLink:
            field(L("App URL"), L("allsensors://…"), $editing.appPath, .URL)
            TBLimitNote(text: L("Writes a URI record with the app's allsensors:// scheme. Scanning it inside this toolbox only decodes it. Whether iOS background tag reading offers to open a custom-scheme URL is not verified; Universal Links are the documented way for a tag to launch an app."))
        }
    }

    private func field(_ label: String, _ placeholder: String, _ text: Binding<String>, _ keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LS(label)).font(.caption).foregroundStyle(TB.dim)
            TBField(placeholder: placeholder, text: text, keyboard: keyboard)
                .accessibilityLabel(LS(label))
        }
    }

    private var messagePanel: some View {
        let length = builtRecords.map { nfc.messageLength($0) }
        return TBPanel(title: L("NDEF message"), icon: "list.bullet.rectangle", accent: accent,
                       trailing: length.map { L("\($0) bytes") }) {
            if drafts.isEmpty {
                Text(L("Add one or more records above. Multi-record messages are written in order."))
                    .font(.footnote).foregroundStyle(TB.dim)
            } else {
                ForEach(Array(drafts.enumerated()), id: \.element.id) { i, d in
                    AdaptiveCardGrid(minWidth: 156, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: d.kind.icon).foregroundStyle(accent).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(i + 1). \(LS(d.kind.rawValue))").font(.subheadline.weight(.semibold))
                                Text(d.summary).font(TB.mono(11)).foregroundStyle(TB.dim).lineLimit(2)
                            }
                        }
                        HStack(spacing: 6) {
                            iconButton("chevron.up", L("Move record \(i + 1) up"), enabled: i > 0) {
                                drafts.swapAt(i, i - 1)
                            }
                            iconButton("chevron.down", L("Move record \(i + 1) down"), enabled: i < drafts.count - 1) {
                                drafts.swapAt(i, i + 1)
                            }
                            iconButton("trash", L("Remove record \(i + 1)"), enabled: true, tint: .red) {
                                drafts.remove(at: i)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                if let length {
                    capacityCheck(length)
                }
            }
        }
    }

    @ViewBuilder private func capacityCheck(_ length: Int) -> some View {
        if let cap = nfc.lastCapacity {
            let fits = length <= cap
            Label(fits ? L("Fits the last scanned tag (\(length) / \(cap) bytes)") : L("Too large for the last scanned tag (\(length) / \(cap) bytes)"),
                  systemImage: fits ? "checkmark.circle" : "xmark.octagon")
                .font(.caption.weight(.semibold))
                .foregroundStyle(fits ? accent : .orange)
        }
        Text(L("Typical NDEF capacity: NTAG213 \(fitMark(length, 137)) 137 B · NTAG215 \(fitMark(length, 496)) 496 B · NTAG216 \(fitMark(length, 868)) 868 B. The tag's real capacity is re-checked before writing."))
            .font(.caption2).foregroundStyle(TB.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fitMark(_ length: Int, _ cap: Int) -> String { length <= cap ? "✓" : "✗" }

    // MARK: - Advanced

    private var advancedSection: some View {
        TBPanelGrid {
            TBPanel(title: L("Polling"), icon: "dot.radiowaves.left.and.right", accent: accent) {
                Toggle(L("ISO 14443 (MIFARE, ISO 7816)"), isOn: $nfc.pollISO14443).tint(accent).frame(minHeight: 44)
                Toggle(L("ISO 15693 (NFC-V)"), isOn: $nfc.pollISO15693).tint(accent).frame(minHeight: 44)
                Toggle(L("ISO 18092 (FeliCa)"), isOn: $nfc.pollISO18092).tint(accent).frame(minHeight: 44)
                Text(L("Applies to every scan, write and command. Narrow it to skip unwanted tag types."))
                    .font(.caption2).foregroundStyle(TB.dim)
            }

            TBPanel(title: L("Raw command"), icon: "chevron.left.forwardslash.chevron.right", accent: accent) {
                Picker(L("Command"), selection: $command) {
                    ForEach(NFCAdvancedCommand.allCases) { Text(LS($0.rawValue)).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(accent)
                .frame(minHeight: 44)
                TBRow(label: L("Tag family"), value: command.family)
                commandFields
                nfcButton(L("Run on tag"), icon: "bolt.horizontal.circle", enabled: canScan, busy: nfc.isBusy) {
                    nfc.start(.command(command, params))
                }
            }

            if let r = nfc.lastRecord, !r.dumps.isEmpty || !r.fields.isEmpty {
                NFCScanResultView(record: r, accent: accent, onCopy: { copy(TBJSON.string(r.jsonObject), what: L("Result JSON")) })
            }
            consolePanel
        }
    }

    @ViewBuilder private var commandFields: some View {
        switch command {
        case .ultralightReadPages:
            AdaptiveCardGrid(minWidth: 124) {
                field(L("Start page"), "4", $params.startPage, .numberPad)
                field(L("Pages"), "4", $params.pageCount, .numberPad)
            }
        case .apduSelect:
            Picker(L("AID"), selection: $params.aid) {
                ForEach(NFCChipInfo.selectableAIDs, id: \.self) { aid in
                    Text("\(aid) · \(LS(NFCChipInfo.aidName(aid)))").tag(aid)
                }
            }
            .pickerStyle(.menu)
            .tint(accent)
            .frame(minHeight: 44)
            aidNote
        case .apduRaw:
            field(L("APDU (hex)"), "00 A4 04 00 07 D2760000850101 00", $params.apduHex, .asciiCapable)
            aidNote
        case .iso15693ReadSingle:
            field(L("Block number"), "0", $params.block, .numberPad)
        case .iso15693ReadMultiple:
            AdaptiveCardGrid(minWidth: 124) {
                field(L("Start block"), "0", $params.block, .numberPad)
                field(L("Count"), "4", $params.blockCount, .numberPad)
            }
        case .felicaPolling:
            field(L("System code (hex)"), "FFFF", $params.systemCode, .asciiCapable)
        case .felicaRequestService:
            field(L("Node codes (2-byte LE hex, comma-separated)"), "0B00, 0900", $params.nodeCodes, .asciiCapable)
        case .felicaRead:
            field(L("Service code (2-byte LE hex)"), "0B00", $params.serviceCode, .asciiCapable)
            AdaptiveCardGrid(minWidth: 124) {
                field(L("Start block"), "0", $params.block, .numberPad)
                field(L("Count (≤12)"), "4", $params.blockCount, .numberPad)
            }
            TBLimitNote(text: L("Only services that allow reading without encryption respond (e.g. FeliCa Lite-S NDEF 0x000B). Transit / e-money services are encrypted."))
        case .ultralightDump, .iso15693Dump:
            Text(L("Reads memory until the end or the first protected page/block.")).font(.caption).foregroundStyle(TB.dim)
        case .desfireGetVersion:
            Text(L("Sends 90 60 00 00 00 + 90 AF frames and decodes HW/SW version, storage and production batch."))
                .font(.caption).foregroundStyle(TB.dim)
        case .ntagGetVersion, .ultralightReadSig, .iso15693SystemInfo, .felicaRequestSystemCode:
            EmptyView()
        }
    }

    private var aidNote: some View {
        TBLimitNote(text: L("iOS only surfaces ISO 7816 tags whose AID appears in Info.plist (\(NFCChipInfo.selectableAIDs.joined(separator: ", "))), and per the SDK rejects SELECT-by-name (P1 = 04) of any other AID with a security-violation error. Secure-messaging (eMRTD BAC/PACE) isn't performed here."))
    }

    // MARK: - History

    private var historySection: some View {
        TBPanelGrid {
            TBPanel(title: L("Session history"), icon: "clock.arrow.circlepath", accent: accent, trailing: L("\(nfc.history.count) scans")) {
                Text(L("Kept in memory for this app session only; nothing is uploaded."))
                    .font(.caption).foregroundStyle(TB.dim)
                AdaptiveCardGrid(minWidth: 126, spacing: 10) {
                    nfcButton(L("Copy JSON"), icon: "doc.on.doc", enabled: !nfc.history.isEmpty) {
                        copy(nfc.historyJSON, what: L("History JSON"))
                    }
                    if let url = exportURL, !nfc.history.isEmpty {
                        ShareLink(item: url) {
                            Label(L("Export"), systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                                .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    } else {
                        nfcButton(L("Export"), icon: "square.and.arrow.up", enabled: false) {}
                    }
                }
                if !nfc.history.isEmpty {
                    Button(L("Clear history"), role: .destructive) { nfc.clearHistory(); expanded.removeAll() }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
                if let copiedFlash {
                    Text(LS(copiedFlash)).font(.caption.weight(.semibold)).foregroundStyle(accent)
                }
            }

            if nfc.history.isEmpty {
                TBPanel(accent: accent) {
                    Text(L("No scans yet.")).font(.footnote).foregroundStyle(TB.dim)
                }
            }
            ForEach(nfc.history) { r in
                VStack(spacing: 8) {
                    Button {
                        if expanded.contains(r.id) { expanded.remove(r.id) } else { expanded.insert(r.id) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: r.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(r.success ? accent : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(LS(r.operation)) · \(LS(r.tagType))").font(.subheadline.weight(.semibold))
                                Text(L("\(r.date.formatted(date: .omitted, time: .standard)) · UID \(r.uid)"))
                                    .font(TB.mono(11)).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: expanded.contains(r.id) ? "chevron.up" : "chevron.down")
                                .foregroundStyle(TB.dim)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(TB.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHint(expanded.contains(r.id) ? L("Collapse details") : L("Expand details"))

                    if expanded.contains(r.id) {
                        NFCScanResultView(record: r, accent: accent, onCopy: { copy(TBJSON.string(r.jsonObject), what: L("Scan JSON")) })
                    }
                }
            }
        }
    }

    private func writeExportFile() -> URL? {
        guard !nfc.history.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nfc-scans.json")
        do {
            try Data(nfc.historyJSON.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Capabilities

    private var capabilitiesSection: some View {
        TBPanelGrid {
            TBPanel(title: L("This device"), icon: "iphone.radiowaves.left.and.right", accent: accent) {
                TBRow(label: L("Device"), value: UIDevice.current.model)
                TBRow(label: "iOS", value: UIDevice.current.systemVersion)
                TBRow(label: L("Entitlement formats"), value: "TAG")
                TBRow(label: L("ISO 7816 AIDs"), value: L("\(NFCChipInfo.selectableAIDs.count) declared"))
                TBRow(label: L("FeliCa system codes"), value: "12FC, 8008, FE00, 0003")
            }
            TBPanel(title: L("Card emulation probe"), icon: "creditcard.and.123", accent: accent) {
                Text(L("Queries CardSession.isSupported / isEligible only. No card session is started."))
                    .font(.caption).foregroundStyle(TB.dim)
                nfcButton(L("Check HCE eligibility"), icon: "checkmark.shield", enabled: true) {
                    Task { await nfc.probeCardEmulation() }
                }
            }
            TBPanel(title: L("Capabilities"), icon: "list.bullet.clipboard", accent: accent) {
                ForEach(nfc.capabilities) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        ReadingPair {
                            Text(LS(c.name)).font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        } reading: {
                            TBPill(text: c.status, color: c.ok == true ? accent : (c.ok == false ? .orange : TB.dim))
                        }
                        Text(LS(c.note)).font(.caption).foregroundStyle(TB.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    if c.id != nfc.capabilities.last?.id { Divider().overlay(TB.stroke) }
                }
            }
            TBLimitNote(text: L("Card emulation (HCE) and Apple VAS need entitlements Apple grants on request, plus region eligibility for HCE. Payment-tag reading is not used. This app shows their status and doesn't implement them."))
        }
    }

    // MARK: - Helpers

    private func nfcButton(_ title: String, icon: String, tint: Color? = nil, enabled: Bool, busy: Bool = false,
                           action: @escaping () -> Void) -> some View {
        TBButton(title: title, icon: icon, accent: tint ?? accent, busy: busy, action: action)
            .disabled(!enabled)
    }

    private func iconButton(_ icon: String, _ label: String, enabled: Bool, tint: Color = .white,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.footnote.weight(.bold))
                .foregroundStyle(tint.opacity(enabled ? 0.9 : 0.25))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(LS(label))
    }

    private func copy(_ text: String, what: String) {
        UIPasteboard.general.string = text
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        copiedFlash = L("\(what) copied")
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedFlash = nil
        }
    }
}

private enum NFCSection: String, CaseIterable, Identifiable {
    case read = "Read"
    case write = "Write"
    case advanced = "Advanced"
    case history = "History"
    case capabilities = "Caps"
    var id: String { rawValue }
}

// MARK: - Scan result card

private struct NFCScanResultView: View {
    let record: NFCScanRecord
    let accent: Color
    let onCopy: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            TBPanel(title: record.tagType, icon: record.success ? "checkmark.seal" : "xmark.octagon",
                    accent: record.success ? accent : .orange,
                    trailing: record.date.formatted(date: .omitted, time: .standard)) {
                TBRow(label: L("Operation"), value: record.operation)
                TBRow(label: L("UID / ID"), value: record.uid, accent: accent)
                ForEach(Array(record.fields.enumerated()), id: \.offset) { _, f in
                    TBRow(label: f.label, value: f.value, translates: !f.isContent)
                }
                if let s = record.ndefStatus { TBRow(label: L("NDEF status"), value: s) }
                if let c = record.capacity { TBRow(label: L("NDEF capacity"), value: L("\(c) bytes")) }
                if let l = record.ndefLength { TBRow(label: L("NDEF message"), value: L("\(l) bytes")) }
                if let e = record.errorText {
                    Text(LS(e)).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    Button(action: onCopy) { Label(L("Copy JSON"), systemImage: "doc.on.doc") }
                    ShareLink(item: TBJSON.string(record.jsonObject)) { Label(L("Share"), systemImage: "square.and.arrow.up") }
                    Spacer()
                }
                .font(.footnote.weight(.semibold))
                .tint(accent)
                .frame(minHeight: 44)
            }

            ForEach(record.records) { r in
                TBPanel(title: L("Record \(r.index + 1) · \(LS(r.kind))"), icon: "doc.plaintext", accent: accent,
                        trailing: "\(r.payloadLength) B") {
                    Text(r.holdsContent ? r.summary : LS(r.summary))
                        .font(TB.mono(13, .semibold))
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    TBRow(label: L("TNF"), value: "\(r.tnf) · \(LS(r.tnfName))")
                    TBRow(label: L("Type"), value: r.typeString.isEmpty ? "—" : r.typeString)
                    if !r.idHex.isEmpty { TBRow(label: L("ID"), value: r.idHex) }
                    ForEach(Array(r.details.enumerated()), id: \.offset) { _, f in
                        TBRow(label: f.label, value: f.value, translates: !f.isContent)
                    }
                    DisclosureGroup(L("Payload hex")) {
                        Text(r.payloadHex.isEmpty ? L("(empty)") : r.payloadHex)
                            .font(TB.mono(11))
                            .foregroundStyle(accent.opacity(0.9))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.footnote)
                    .tint(accent)
                }
            }

            ForEach(record.dumps) { d in
                TBPanel(title: d.title, icon: "memorychip", accent: accent) {
                    TBConsole(lines: d.lines, accent: accent, minHeight: 60)
                }
            }
        }
    }
}
