import SwiftUI
import UIKit

// MARK: - Toolbox design tokens
//
// Shared look for every Toolbox screen (Network, Bluetooth, NFC, Camera, AI):
// a dark "instrument panel" aesthetic with mono readouts, consistent with
// Show-Off / AR, but built from standard SwiftUI containers so it stays
// accessible (Dynamic Type, VoiceOver) and works on iPhone + iPad.

enum TB {
    static let bg = Color(red: 0.03, green: 0.04, blue: 0.07)
    static let panel = Color.white.opacity(0.045)
    static let stroke = Color.white.opacity(0.09)
    static let dim = Color.white.opacity(0.55)

    static let network = Color(red: 0.25, green: 0.78, blue: 1.0)
    static let bluetooth = Color(red: 0.35, green: 0.55, blue: 1.0)
    static let nfc = Color(red: 0.30, green: 0.95, blue: 0.62)
    static let camera = Color(red: 1.0, green: 0.78, blue: 0.25)
    static let ai = Color(red: 0.86, green: 0.45, blue: 1.0)

    static func mono(_ size: CGFloat = 13, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Independent panels keep their controls and state through rotation. Section
/// headings and navigation strips live outside the grid and span the page.
struct TBPanelGrid<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        AdaptivePanelGrid(minWidth: 300, maximumColumns: 2) { content }
    }
}

extension View {
    /// Keep all options accessible when equal-width segments would truncate.
    func toolboxSegments(minWidth: CGFloat) -> some View {
        ViewThatFits(in: .horizontal) {
            self.pickerStyle(.segmented).frame(minWidth: minWidth)
            self.pickerStyle(.menu).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}

/// Rounded translucent container used for every Toolbox section.
struct TBPanel<Content: View>: View {
    var title: String? = nil
    var icon: String? = nil
    var accent: Color = TB.network
    var trailing: String? = nil
    @ViewBuilder var content: Content

    @State private var hasCopyable = false
    @State private var copyBox = CopyBox()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(accent)
                    }
                    ReadingPair {
                        Text(LS(title).uppercased())
                            .font(.caption.weight(.heavy))
                            .tracking(ScreenText.spacing(0.8))
                            .foregroundStyle(.white.opacity(0.85))
                    } reading: {
                        if let trailing {
                            Text(LS(trailing))
                                .font(TB.mono(11))
                                .foregroundStyle(TB.dim)
                        }
                    }
                    if hasCopyable {
                        Button {
                            Clipboard.copy(CopyFormat.text(copyBox.sections), what: title)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(accent.opacity(0.9))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, -6)
                        .accessibilityLabel(String(format: cl("copy.section"), title))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) { content }
                .onPreferenceChange(CopySectionsKey.self) { sections in
                    copyBox.sections = sections
                    let has = sections.contains { !$0.items.isEmpty }
                    if has != hasCopyable { hasCopyable = has }
                }
                .transformPreference(CopySectionsKey.self) { value in
                    let items = value.flatMap(\.items)
                    value = items.isEmpty ? [] : [CopySection(title: title, items: items)]
                }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TB.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(TB.stroke, lineWidth: 0.6)
        )
    }
}

/// Label / mono value row. Long values wrap and are selectable.
struct TBRow: View {
    let label: String
    let value: String
    var accent: Color? = nil
    /// False for a name or text that belongs to someone (a Wi-Fi name, a text on a tag): it is shown as it is.
    var translates = true

    private var shown: String { translates ? LS(value) : value }

    var body: some View {
        ReadingPair {
            Text(LS(label))
                .font(.footnote)
                .foregroundStyle(TB.dim)
        } reading: {
            Text(shown)
                .font(TB.mono(13, .semibold))
                .foregroundStyle(accent ?? .white)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .copyable(label: LS(label), value: shown)
    }
}

/// Small status capsule (e.g. "ON", "DENIED", "LIVE").
struct TBPill: View {
    let text: String
    var color: Color = TB.network

    var body: some View {
        Text(LS(text).uppercased())
            .font(.system(size: 10, weight: .heavy).width(.condensed))
            .tracking(ScreenText.spacing(1))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 0.6))
    }
}

/// Honest platform-limit callout: shown wherever iOS does not expose a value,
/// instead of faking it.
struct TBLimitNote: View {
    let text: String
    var icon: String = "lock.shield"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(.yellow.opacity(0.85))
            Text(LS(text))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Scrolling monospaced console (ping / traceroute / dig output, NFC logs…).
struct TBConsole: View {
    let lines: [String]
    var accent: Color = TB.network
    var minHeight: CGFloat = 140

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        Text(line)
                            .font(TB.mono(11))
                            .foregroundStyle(accent.opacity(0.92))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id(i)
                    }
                }
                .padding(10)
            }
            .frame(minHeight: minHeight, maxHeight: 320)
            .contextMenu {
                Button { Clipboard.copy(lines.joined(separator: "\n"), what: "console output") } label: {
                    Label(cl("copy.console"), systemImage: "doc.on.doc")
                }
            }
            .preference(key: CopySectionsKey.self,
                        value: lines.isEmpty ? [] : [CopySection(title: L("Console"), items: lines.map { CopyItem(label: "line", value: $0) })])
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.25), lineWidth: 0.6))
            .onChange(of: lines.count) { _, n in
                guard n > 0 else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(n - 1, anchor: .bottom) }
            }
        }
    }
}

/// Primary action button in a toolbox panel.
struct TBButton: View {
    let title: String
    var icon: String? = nil
    var accent: Color = TB.network
    var busy: Bool = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.small).tint(isEnabled ? .black : .white)
                } else if let icon {
                    Image(systemName: icon)
                }
                Text(LS(title))
                    .allowsTightening(true)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(isEnabled ? .black : .white.opacity(0.72))
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                if isEnabled {
                    shape.fill(accent)
                } else {
                    // Fading the whole button would take its label with it.
                    shape.fill(accent.opacity(0.12)).overlay(shape.strokeBorder(accent.opacity(0.35), lineWidth: 1))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TBPressStyle())
    }
}

/// `.plain` fades a disabled label a second time; this only answers a press.
private struct TBPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Mono text field styled for the console look.
struct TBField: View {
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .URL

    var body: some View {
        TextField(placeholder, text: $text)
            .font(TB.mono(14))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(keyboard)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(TB.stroke, lineWidth: 0.6))
    }
}

/// A menu whose current choice may need two lines, such as "английский (Соединенные Штаты Америки)".
/// A plain menu picker cuts the second line off.
struct TBChoice<Value: Hashable, Options: View>: View {
    let title: String
    let shown: String
    @Binding var selection: Value
    let accent: Color
    @ViewBuilder let options: Options

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { options }
        } label: {
            HStack(spacing: 6) {
                Text(shown).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
        }
        .tint(accent)
        .accessibilityLabel(title)
        .accessibilityValue(shown)
    }
}

/// Page scaffold with one scroll view. Hubs and sectioned tools arrange
/// their own panel groups under page-wide navigation and headings.
struct TBPage<Content: View>: View {
    let title: String
    /// Apple framework / class the page is built on — offered by the copy menu.
    var api: String? = nil
    /// Hub / menu pages with no data of their own turn the copy menu off.
    var showsCopy: Bool = true
    var sectioned: Bool = false
    @ViewBuilder var content: Content

    @State private var copyBox = CopyBox()
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if sectioned {
                    content
                } else {
                    TBPanelGrid { content }
                }
            }
            .padding(.horizontal, verticalSize == .compact ? 12 : 16)
            .padding(.vertical, verticalSize == .compact ? 8 : 16)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onPreferenceChange(CopySectionsKey.self) { copyBox.sections = $0 }
        .toolbar {
            if showsCopy {
                ToolbarItem(placement: .topBarTrailing) {
                    CopyMenu(box: copyBox, title: title, api: api, accent: TB.network)
                }
            }
        }
        .copyToast()
        // Force dark for controls inside the page (segmented pickers, toggles…)
        // and for the navigation bar: `preferredColorScheme` alone doesn't reach
        // a page pushed onto a light-mode NavigationStack.
        .environment(\.colorScheme, .dark)
        .background(TB.bg.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(TB.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

struct ToolboxPlaceholder: View {
    let title: String
    var body: some View {
        TBPage(title: title) {
            TBPanel(title: title) { Text(Translations.get("toolbox.comingSoon", language: .current)).foregroundStyle(TB.dim) }
        }
    }
}

/// Pretty-prints any JSON-compatible value (dictionaries, arrays, scalars).
enum TBJSON {
    static func string(_ object: Any) -> String {
        let sanitized = sanitize(object)
        guard JSONSerialization.isValidJSONObject(sanitized),
              let data = try? JSONSerialization.data(withJSONObject: sanitized,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else {
            return String(describing: object)
        }
        return s
    }

    /// Converts non-JSON leaves (Date, Data, UUID, NaN, enums…) into JSON-safe values.
    static func sanitize(_ value: Any) -> Any {
        switch value {
        case let d as [String: Any]:
            return d.mapValues { sanitize($0) }
        case let a as [Any]:
            return a.map { sanitize($0) }
        case let n as Double:
            return n.isFinite ? n : String(describing: n)
        case let n as Float:
            return n.isFinite ? Double(n) : String(describing: n)
        case let n as CGFloat:
            return n.isFinite ? Double(n) : String(describing: n)
        case is Int, is Int8, is Int16, is Int32, is Int64, is UInt, is UInt8, is UInt16, is UInt32, is UInt64, is Bool, is String, is NSNull:
            return value
        case let n as NSNumber:
            return n
        case let date as Date:
            return ISO8601DateFormatter().string(from: date)
        case let data as Data:
            return data.map { String(format: "%02X", $0) }.joined()
        case let uuid as UUID:
            return uuid.uuidString
        case Optional<Any>.none:
            return NSNull()
        default:
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .optional {
                if let child = mirror.children.first { return sanitize(child.value) }
                return NSNull()
            }
            return String(describing: value)
        }
    }
}
