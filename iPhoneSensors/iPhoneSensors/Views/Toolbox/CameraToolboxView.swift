import SwiftUI
import AVFoundation
import AVKit
import UIKit

// MARK: - Manual Camera toolbox
//
// Tall windows put the viewfinder above the controls. Wide windows keep
// the viewfinder next to the controls. All AV work lives in
// `ManualCameraController` (Services/ManualCameraController.swift).

struct CameraToolboxView: View {
    @StateObject private var cam = ManualCameraController()
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: CamTab = .exposure
    @State private var overlays = CamOverlays()
    @State private var tapTarget: TapTarget = .both
    @State private var reticle: CGPoint?
    @State private var flashOverlay = false
    @State private var copyBox = CopyBox()
    @State private var depthProbe: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 540 && geo.size.width >= geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                viewfinder
                    .frame(height: wide ? nil : geo.size.height * (geo.size.height < 440 ? 0.38 : 0.48))
                panel
                    .frame(width: wide ? min(480, max(284, geo.size.width * 0.43)) : nil)
            }
        }
        .background(TB.bg.ignoresSafeArea())
        .navigationTitle(L("Manual Camera"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(TB.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CopyMenu(box: copyBox, title: L("Manual Camera"),
                         api: "AVFoundation · AVCaptureSession · AVCaptureDevice · AVCapturePhotoOutput",
                         accent: TB.camera, rawJSON: { rawCameraJSON() })
            }
        }
        .copyToast()
        .environment(\.colorScheme, .dark)
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("--depth-demo") { tab = .depth }
            cam.start()
        }
        .onDisappear { cam.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { cam.stop() }
            if phase == .active {
                switch cam.status {
                case .denied, .unavailable: break
                default: cam.start()   // no-op while already live / starting
                }
            }
        }
        .onChange(of: cam.capturing) { _, now in
            guard now else { return }
            flashOverlay = true
            withAnimation(.easeOut(duration: 0.25)) { flashOverlay = false }
        }
        .modifier(HardwareShutterModifier { cam.shutter() })
    }

    // MARK: Viewfinder

    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if showsPreview {
                    CamPreview(controller: cam)
                        .gesture(
                            SpatialTapGesture().onEnded { value in handleTap(value.location) }
                        )
                        .accessibilityLabel(L("Camera preview. Double-tap to focus and meter at the center."))
                        .accessibilityAction { handleTap(CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)) }
                }
                if showsPreview {
                    if overlays.zebra || overlays.peaking {
                        CamAnalysisOverlay(analysis: cam.analysis, zebra: overlays.zebra, peaking: overlays.peaking)
                            .allowsHitTesting(false)
                    }
                    if cam.options.depthStream, let frame = cam.depthLive {
                        CamDepthOverlay(frame: frame, opacity: cam.depthOpacity, probe: depthProbe)
                            .allowsHitTesting(false)
                    }
                    if overlays.grid { CamGrid().allowsHitTesting(false) }
                    if overlays.level { CamLevel(roll: cam.rollDegrees).allowsHitTesting(false) }
                    if let reticle {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(TB.camera, lineWidth: 1.5)
                            .frame(width: 72, height: 72)
                            .position(reticle)
                            .allowsHitTesting(false)
                    }
                    VStack(spacing: 0) {
                        if overlays.hud { CamHUD(live: cam.live, limits: cam.limits, mode: cam.mode) }
                        Spacer(minLength: 0)
                        HStack(alignment: .bottom, spacing: 6) {
                            if overlays.histogram {
                                CamHistogram(analysis: cam.analysis, paused: cam.histogramPaused)
                            }
                            Spacer(minLength: 0)
                            if cam.options.depthStream, let frame = cam.depthLive {
                                CamDepthLegend(frame: frame, style: cam.depthStyle, status: cam.depthStatus)
                                    .layoutPriority(1)
                            }
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                    }
                }
                statusOverlay
                if flashOverlay { Color.white.opacity(0.6).allowsHitTesting(false) }
            }
            .clipped()
            .onChange(of: geo.size) { _, _ in
                // These points are in the old, aspect-filled preview's coordinates.
                reticle = nil
                depthProbe = nil
            }
        }
    }

    private var showsPreview: Bool {
        switch cam.status {
        case .live, .interrupted, .failed: return true
        default: return false
        }
    }

    @ViewBuilder private var statusOverlay: some View {
        switch cam.status {
        case .idle, .starting:
            VStack(spacing: 10) {
                ProgressView().tint(TB.camera)
                Text(L("Starting camera…")).font(.footnote).foregroundStyle(TB.dim)
            }
        case .denied:
            CamStatusCard(icon: "camera.badge.ellipsis", title: L("Camera access denied"),
                          message: L("Allow camera access in Settings to use the manual camera. Device capabilities are still listed in the Info tab.")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        case .unavailable(let why):
            CamStatusCard(icon: "camera.metering.unknown", title: L("No camera available"), message: why, action: nil)
        case .interrupted(let why):
            VStack { CamBanner(text: why, color: .orange); Spacer() }.padding(.top, 54)
        case .failed(let why):
            VStack { CamBanner(text: why, color: .red); Spacer() }.padding(.top, 54)
        case .live:
            EmptyView()
        }
    }

    private func handleTap(_ location: CGPoint) {
        if cam.options.depthStream { depthProbe = location }
        guard let layer = cam.previewLayer else { return }
        let p = layer.captureDevicePointConverted(fromLayerPoint: location)
        cam.tapPOI(devicePoint: p, focus: tapTarget != .exposure, expose: tapTarget != .focus)
        reticle = location
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if reticle == location { withAnimation { reticle = nil } }
        }
    }

    // MARK: Panel

    private var panel: some View {
        VStack(spacing: 0) {
            CamShutterBar(cam: cam)
            ScrollView {
                CamTabBar(tab: $tab)
                TBPanelGrid {
                    tabContent
                }
                .padding(12)
            }
            .onPreferenceChange(CopySectionsKey.self) { copyBox.sections = $0 }
        }
        .background(TB.bg)
    }

    private func depthJSON() -> [String: Any] {
        var d: [String: Any] = ["status": cam.depthStatus, "style": cam.depthStyle.rawValue,
                                "formats": cam.depthFormats.map { "\($0.title) · \($0.detail)\($0.active ? L(" (active)") : "")" }]
        if let live = cam.depthLive {
            let g = live.grid, st = live.stats
            d["frame"] = ["width": g.width, "height": g.height, "source": g.source, "mapType": g.sourceType, "accuracy": g.accuracy,
                          "filtered": g.filtered, "minMeters": st.minM, "maxMeters": st.maxM, "validFraction": st.validFraction,
                          "centerMeters": live.center.map { Double($0) as Any } ?? NSNull()]
        }
        return d
    }

    /// Raw state of the camera engine as JSON (live values, limits, SDK info) for the copy menu.
    private func rawCameraJSON() -> String {
        func fields(_ value: Any) -> [String: String] {
            var out: [String: String] = [:]
            for child in Mirror(reflecting: value).children {
                if let label = child.label { out[label] = "\(child.value)" }
            }
            return out
        }
        let root: [String: Any] = [
            "api": L("AVFoundation · AVCaptureSession · AVCaptureDevice · AVCapturePhotoOutput"),
            "status": "\(cam.status)",
            "live": fields(cam.live),
            "limits": fields(cam.limits),
            "options": fields(cam.options),
            "depth": depthJSON(),
            "info": cam.infoSections.map { sec -> [String: Any] in
                ["section": sec.id, "rows": sec.rows.map { ["label": $0.0, "value": $0.1] }]
            },
        ]
        return TBJSON.string(root)
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .lens: CamLensTab(cam: cam)
        case .exposure: CamExposureTab(cam: cam)
        case .focus: CamFocusTab(cam: cam, tapTarget: $tapTarget)
        case .color: CamColorTab(cam: cam)
        case .image: CamImageTab(cam: cam)
        case .format: CamFormatTab(cam: cam)
        case .depth: CamDepthTab(cam: cam)
        case .photo: CamPhotoTab(cam: cam)
        case .video: CamVideoTab(cam: cam)
        case .control: CamControlTab(cam: cam)
        case .overlays: CamOverlayTab(overlays: $overlays)
        case .info: CamInfoTab(cam: cam)
        }
    }
}

// MARK: - Local models

private enum CamTab: String, CaseIterable, Identifiable {
    case lens = "Lens", exposure = "Exposure", focus = "Focus", color = "Color", image = "Image"
    case format = "Format", depth = "Depth", photo = "Photo", video = "Video", control = "Camera Control"
    case overlays = "Overlays", info = "Info"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .lens: return "camera.aperture"
        case .exposure: return "sun.max"
        case .focus: return "scope"
        case .color: return "thermometer.sun"
        case .image: return "camera.filters"
        case .format: return "rectangle.stack"
        case .depth: return "cube.transparent"
        case .photo: return "photo"
        case .video: return "video"
        case .control: return "button.horizontal.top.press"
        case .overlays: return "squareshape.split.3x3"
        case .info: return "info.circle"
        }
    }
}

private enum TapTarget: String, CaseIterable, Identifiable {
    case both = "Focus + Exposure", focus = "Focus only", exposure = "Exposure only"
    var id: String { rawValue }
}

private struct CamOverlays {
    var grid = true
    var level = true
    var histogram = true
    var hud = true
    var zebra = false
    var peaking = false
}

// MARK: - Formatting

private enum CamFmt {
    static func shutter(_ s: Double) -> String { ManualCameraEngine.shutterString(s) }
    static func iso(_ v: Float) -> String { String(format: "%.0f", v) }
    static func ev(_ v: Float) -> String { String(format: "%+.1f", v) }
    static func zoom(_ v: Double) -> String { String(format: v < 10 ? "%.2f×" : "%.1f×", v) }

    /// Log-space mapping for ISO / shutter / zoom sliders.
    static func toLog(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        guard lo > 0, hi > lo, v > 0 else { return 0 }
        return max(0, min(1, log(v / lo) / log(hi / lo)))
    }
    static func fromLog(_ t: Double, _ lo: Double, _ hi: Double) -> Double {
        guard lo > 0, hi > lo else { return lo }
        return lo * pow(hi / lo, t)
    }
}

// MARK: - Reusable controls

/// Slider that mirrors the live device value except while the user is dragging.
private struct CamSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var enabled = true
    let display: (Double) -> String
    let onChange: (Double) -> Void
    @State private var draft: Double?

    var body: some View {
        let valid = range.upperBound > range.lowerBound
        let r = valid ? range : range.lowerBound...(range.lowerBound + 1)
        let shown = min(r.upperBound, max(r.lowerBound, draft ?? (value.isFinite ? value : r.lowerBound)))
        VStack(alignment: .leading, spacing: 2) {
            ReadingPair {
                Text(LS(title)).font(.footnote).foregroundStyle(TB.dim)
            } reading: {
                Text(display(shown)).font(TB.mono(13, .semibold)).foregroundStyle(enabled ? .white : TB.dim)
            }
            Group {
                if let step {
                    Slider(value: binding(shown), in: r, step: step, onEditingChanged: editing)
                } else {
                    Slider(value: binding(shown), in: r, onEditingChanged: editing)
                }
            }
            .tint(TB.camera)
            .disabled(!enabled || !valid)
            .frame(minHeight: 44)
            .accessibilityLabel(title)
            .accessibilityValue(display(shown))
        }
    }

    private func binding(_ shown: Double) -> Binding<Double> {
        Binding(get: { shown }, set: { v in
            draft = v
            onChange(v)
        })
    }

    private func editing(_ active: Bool) {
        if !active {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { draft = nil }
        }
    }
}

/// Horizontal row of selectable capsules (≥ 44 pt tall).
private struct CamChips<T: Hashable>: View {
    let items: [T]
    let selected: T?
    let label: (T) -> String
    var enabled: (T) -> Bool = { _ in true }
    let onSelect: (T) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    let on = item == selected
                    Button { onSelect(item) } label: {
                        Text(label(item))
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .foregroundStyle(on ? Color.black : (enabled(item) ? .white : TB.dim))
                            .background(on ? TB.camera : Color.white.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!enabled(item))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

private struct CamToggle: View {
    let title: String
    let isOn: Bool
    var enabled = true
    var note: String? = nil
    let onChange: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(get: { isOn }, set: onChange)) {
                Text(LS(title)).font(.subheadline).foregroundStyle(enabled ? .white : TB.dim)
            }
            .tint(TB.camera)
            .disabled(!enabled)
            .frame(minHeight: 44)
            if let note {
                Text(LS(note)).font(.caption2).foregroundStyle(TB.dim)
            }
        }
    }
}

private struct CamSmallButton: View {
    let title: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(LS(title))
                .font(.caption.weight(.heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(active ? Color.black : .white)
                .background(active ? TB.camera : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct CamStatusCard: View {
    let icon: String
    let title: String
    let message: String
    let action: (() -> Void)?

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 40)).foregroundStyle(TB.camera)
                    Text(LS(title)).font(.headline)
                    Text(LS(message)).font(.footnote).foregroundStyle(TB.dim).multilineTextAlignment(.center)
                    if let action {
                        Button(L("Open Settings"), action: action)
                            .buttonStyle(.borderedProminent)
                            .tint(TB.camera)
                            .foregroundStyle(.black)
                            .frame(minHeight: 44)
                    }
                }
                .padding(16)
                .frame(maxWidth: 420, minHeight: geo.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct CamBanner: View {
    let text: String
    let color: Color
    var body: some View {
        Text(LS(text))
            .font(.caption.weight(.bold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(color.opacity(0.85), in: Capsule())
            .foregroundStyle(.white)
    }
}

// MARK: - Preview

private struct CamPreview: UIViewRepresentable {
    let controller: ManualCameraController

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = controller.session
        view.previewLayer.videoGravity = .resizeAspectFill
        controller.previewLayer = view.previewLayer
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { unsafeDowncast(layer, to: AVCaptureVideoPreviewLayer.self) }
    }
}

/// Hardware shutter: volume buttons, Camera Control press and (iOS 26) AirPods stem press.
private struct HardwareShutterModifier: ViewModifier {
    let action: () -> Void
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onCameraCaptureEvent { event in
                if event.phase == .ended { action() }
            }
        } else {
            content
        }
    }
}

// MARK: - Overlays

private struct CamGrid: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                for i in 1...2 {
                    let x = g.size.width * CGFloat(i) / 3
                    let y = g.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.28), lineWidth: 0.6)
        }
    }
}

private struct CamLevel: View {
    let roll: Double
    var body: some View {
        // Deviation from the nearest 90° so the level works in portrait and landscape.
        let deviation = roll - (roll / 90).rounded() * 90
        let level = abs(deviation) < 1
        GeometryReader { g in
            ZStack {
                Capsule()
                    .fill(level ? Color.green : Color.white.opacity(0.85))
                    .frame(width: min(g.size.width, g.size.height) * 0.45, height: 1.5)
                    .rotationEffect(.degrees(-deviation))
                Text(String(format: "%+.1f°", deviation))
                    .font(TB.mono(10, .semibold))
                    .foregroundStyle(level ? .green : .white.opacity(0.8))
                    .offset(y: 14)
            }
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }
}

/// Zebra (clipped highlights) and focus-peaking cells from the analysis grid, aspect-fill mapped.
private struct CamAnalysisOverlay: View {
    let analysis: MCAnalysis
    let zebra: Bool
    let peaking: Bool

    var body: some View {
        Canvas { ctx, size in
            let gw = analysis.gridW, gh = analysis.gridH
            guard gw > 0, gh > 0, analysis.flags.count == gw * gh else { return }
            let scale = max(size.width / CGFloat(gw), size.height / CGFloat(gh))
            let ox = (size.width - CGFloat(gw) * scale) / 2
            let oy = (size.height - CGFloat(gh) * scale) / 2
            for y in 0..<gh {
                for x in 0..<gw {
                    let f = analysis.flags[y * gw + x]
                    guard f != 0 else { continue }
                    let rect = CGRect(x: ox + CGFloat(x) * scale, y: oy + CGFloat(y) * scale, width: scale, height: scale)
                    if zebra, f & 1 != 0 {
                        ctx.fill(Path(rect), with: .color(.red.opacity(0.45)))
                    }
                    if peaking, f & 2 != 0 {
                        ctx.fill(Path(ellipseIn: rect.insetBy(dx: scale * 0.3, dy: scale * 0.3)), with: .color(.cyan.opacity(0.9)))
                    }
                }
            }
        }
    }
}

private struct CamHistogram: View {
    let analysis: MCAnalysis
    let paused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Canvas { ctx, size in
                let bins = analysis.bins
                guard !bins.isEmpty else { return }
                let w = size.width / CGFloat(bins.count)
                var path = Path()
                for (i, v) in bins.enumerated() {
                    let h = CGFloat(v) * size.height
                    path.addRect(CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(1, w - 0.5), height: h))
                }
                ctx.fill(path, with: .color(.white.opacity(0.85)))
                if analysis.clipHigh > 0.01 {
                    ctx.fill(Path(CGRect(x: size.width - 3, y: 0, width: 3, height: size.height)), with: .color(.red))
                }
                if analysis.clipLow > 0.01 {
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: 3, height: size.height)), with: .color(.blue))
                }
            }
            .frame(height: 56)
            HStack(spacing: 6) {
                Text(paused ? L("HISTOGRAM PAUSED") : L("LUMA"))
                Spacer(minLength: 0)
                Text(String(format: "▲%.1f%% ▼%.1f%%", analysis.clipHigh * 100, analysis.clipLow * 100))
            }
            .font(TB.mono(9, .semibold))
            .foregroundStyle(paused ? .orange : .white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 150)
        .padding(8)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LF("Histogram. %.1f percent clipped highlights, %.1f percent crushed shadows", analysis.clipHigh * 100, analysis.clipLow * 100))
    }
}

private struct CamHUD: View {
    let live: MCLive
    let limits: MCLimits
    let mode: MCMode

    var body: some View {
        let items: [(String, String, Bool)] = [
            (L("ISO"), CamFmt.iso(live.iso), live.adjustingExposure),
            ("S", CamFmt.shutter(live.duration), live.adjustingExposure),
            (L("EV"), String(format: "%+.2f", live.offset), false),
            (L("WB"), String(format: "%.0fK", live.temperature), live.adjustingWB),
            ("F", String(format: "%.2f", live.lensPosition), live.adjustingFocus),
            ("Z", CamFmt.zoom(live.zoom), false),
            ("f/", String(format: "%.2f", live.aperture), false),
            (L("FOV"), String(format: "%.0f°", live.fov), false),
            ("mm", live.focal35 > 0 ? String(format: "%.0f", live.focal35) : "—", false),
            (L("FPS"), live.measuredFPS > 0 ? String(format: "%.0f", live.measuredFPS) : String(format: "%.0f", live.configuredFPS), false),
        ]
        VStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items, id: \.0) { item in
                        HStack(spacing: 3) {
                            Text(LS(item.0)).foregroundStyle(TB.camera.opacity(0.85))
                            Text(LS(item.1)).foregroundStyle(item.2 ? .yellow : .white)
                        }
                    }
                }
                .font(TB.mono(11, .semibold))
                .padding(.horizontal, 10)
            }
            .fixedSize(horizontal: false, vertical: true)
            BadgeRows {
                TBPill(text: L("AE \(LS(live.exposureMode))"), color: TB.camera)
                TBPill(text: L("AF \(LS(live.focusMode))"), color: TB.camera)
                TBPill(text: L("AWB \(LS(live.wbMode))"), color: TB.camera)
                if live.isRecording {
                    TBPill(text: LF("● REC %02d:%02d", Int(live.recordedSeconds) / 60, Int(live.recordedSeconds) % 60), color: .red)
                }
                if live.pressure != "Nominal" && live.pressure != "—" { TBPill(text: L("Thermal \(LS(live.pressure))"), color: .orange) }
                if live.smudge == "SMUDGED" { TBPill(text: L("Lens smudged"), color: .orange) }
            }
        }
        .padding(.vertical, 6)
        .background(LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shutter bar + tab bar

private struct CamShutterBar: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Picker(L("Mode"), selection: Binding(get: { cam.mode }, set: { cam.setMode($0) })) {
                    ForEach(MCMode.allCases) { Text(LS($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 200)
                Text(cam.lastMessage.isEmpty ? L("Readiness: \(LS(cam.readiness))") : LS(cam.lastMessage))
                    .font(TB.mono(10))
                    .foregroundStyle(TB.dim)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            shutterButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.03))
    }

    private var shutterButton: some View {
        let recording = cam.live.isRecording
        let disabled = cam.status != .live
            || (cam.mode == .photo && (!cam.shutterEnabled || cam.limits.photoBlockedByLog))
        return Button { cam.shutter() } label: {
            ZStack {
                Circle().stroke(Color.white, lineWidth: 3).frame(width: 64, height: 64)
                if cam.mode == .video {
                    RoundedRectangle(cornerRadius: recording ? 6 : 26)
                        .fill(Color.red)
                        .frame(width: recording ? 28 : 52, height: recording ? 28 : 52)
                } else {
                    Circle().fill(Color.white).frame(width: 52, height: 52)
                }
            }
            .opacity(disabled ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(cam.mode == .video ? (recording ? L("Stop recording") : L("Start recording")) : L("Take photo"))
    }
}

private struct CamTabBar: View {
    @Binding var tab: CamTab

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(CamTab.allCases) { t in
                        Button { tab = t } label: {
                            Label(LS(t.rawValue), systemImage: t.icon)
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .foregroundStyle(tab == t ? Color.black : .white)
                                .background(tab == t ? TB.camera : Color.white.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(t)
                        .accessibilityAddTraits(tab == t ? .isSelected : [])
                        .accessibilityIdentifier("section.\(t.rawValue)")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .onChange(of: tab, initial: true) { _, t in withAnimation { proxy.scrollTo(t, anchor: .center) } }
        }
    }
}

// MARK: - Tabs

private struct CamLensTab: View {
    @ObservedObject var cam: ManualCameraController
    @State private var ramp = true

    var body: some View {
        TBPanel(title: L("Cameras"), icon: "camera.aperture", accent: TB.camera, trailing: L("\(cam.devices.count) found")) {
            if cam.devices.isEmpty {
                TBLimitNote(text: L("AVCaptureDevice.DiscoverySession returned no video devices (Simulator, or camera access not granted)."), icon: "camera.metering.unknown")
            }
            ForEach(cam.devices) { d in
                Button { cam.selectDevice(d.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(LS(d.typeName)).font(.subheadline.weight(.bold))
                            Text(LS(d.position)).font(.caption).foregroundStyle(TB.dim)
                            Spacer()
                            if d.id == cam.selectedDeviceID { TBPill(text: L("Active"), color: TB.camera) }
                        }
                        Text(d.name).font(.caption).foregroundStyle(TB.dim)
                        if d.isVirtual {
                            Text(L("Constituents: \(d.constituents.joined(separator: " + "))"))
                                .font(TB.mono(10)).foregroundStyle(.white.opacity(0.7))
                            Text(L("Switch-over zooms: \(d.switchOverZooms.map { String(format: "%.1f×", $0) }.joined(separator: ", ")) · switching: \(d.switchingBehavior)"))
                                .font(TB.mono(10)).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(10)
                    .background(d.id == cam.selectedDeviceID ? TB.camera.opacity(0.12) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }

        if cam.status == .live {
            TBPanel(title: L("Zoom"), icon: "plus.magnifyingglass", accent: TB.camera, trailing: CamFmt.zoom(cam.live.zoom)) {
                let lo = cam.limits.minZoom, hi = max(cam.limits.minZoom, cam.limits.maxZoom)
                CamSlider(title: L("Zoom factor"), value: CamFmt.toLog(cam.live.zoom, lo, hi), range: 0...1,
                          enabled: hi > lo, display: { CamFmt.zoom(CamFmt.fromLog($0, lo, hi)) }) { t in
                    cam.setZoom(CamFmt.fromLog(t, lo, hi), ramp: false)
                }
                let presets = Array(Set([lo, 1] + cam.limits.switchOverZooms + cam.limits.secondaryNativeZooms)).filter { $0 >= lo && $0 <= hi }.sorted()
                CamChips(items: presets, selected: presets.first { abs($0 - cam.live.zoom) < 0.02 }, label: { CamFmt.zoom($0) }) { z in
                    cam.setZoom(z, ramp: ramp)
                }
                CamToggle(title: L("Smooth ramp (rampToVideoZoomFactor)"), isOn: ramp) { ramp = $0 }
                TBRow(label: L("Switch-over factors"), value: cam.limits.switchOverZooms.map { String(format: "%.2f×", $0) }.joined(separator: ", ").ifEmptyDash)
                TBRow(label: L("Secondary native-res factors"), value: cam.limits.secondaryNativeZooms.map { String(format: "%.1f×", $0) }.joined(separator: ", ").ifEmptyDash)
                TBRow(label: L("Active constituent"), value: cam.live.activeConstituent)
            }

            if cam.limits.lockConstituent {
                TBPanel(title: L("Lock constituent (iOS 27)"), icon: "lock", accent: TB.camera) {
                    CamChips(items: ["auto"] + cam.limits.constituents.map(\.id),
                             selected: cam.live.switching == "Locked" ? cam.live.activeConstituentID : "auto",
                             label: { id in id == "auto" ? L("Auto switching") : (cam.limits.constituents.first { $0.id == id }?.name ?? id) }) { id in
                        cam.lockConstituent(id == "auto" ? nil : id)
                    }
                }
            }

            TBPanel(title: L("Torch"), icon: "flashlight.on.fill", accent: TB.camera, trailing: cam.live.torchActive ? L("ON") : L("OFF")) {
                if cam.limits.torch {
                    CamSlider(title: L("Torch level"), value: cam.live.torchActive ? Double(cam.live.torchLevel) : 0, range: 0...1,
                              display: { $0 < 0.01 ? L("Off") : String(format: "%.0f%%", $0 * 100) }) { cam.setTorch(Float($0)) }
                } else {
                    TBLimitNote(text: L("This camera has no torch."), icon: "flashlight.off.fill")
                }
            }
        }
    }
}

private struct CamExposureTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        let l = cam.limits
        TBPanel(title: L("Exposure mode"), icon: "sun.max", accent: TB.camera, trailing: cam.live.exposureMode) {
            AdaptiveCardGrid(minWidth: 72, spacing: 8) {
                CamSmallButton(title: L("AUTO"), active: !cam.exposureManual && cam.live.exposureMode == "Continuous") { cam.setExposureAuto() }
                CamSmallButton(title: L("AE LOCK"), active: cam.live.exposureMode == "Locked") { cam.setExposureLocked() }
                CamSmallButton(title: L("MANUAL"), active: cam.exposureManual) {
                    cam.setManualExposure(iso: cam.live.iso, duration: cam.live.duration)
                }
            }
            if l.priorityModes.count > 1 {
                CamChips(items: MCExposurePriority.allCases.filter { l.priorityModes.contains($0) }, selected: cam.priority, label: { LS($0.rawValue) }) { p in
                    cam.priority = p
                    cam.setManualExposure(iso: cam.live.iso, duration: cam.live.duration,
                                          aperture: p == .aperture ? cam.live.aperture : nil)
                }
            }
            if !l.customExposure && cam.status == .live {
                TBLimitNote(text: L("This camera/format does not support custom exposure (setExposureModeCustom)."))
            }
        }

        TBPanel(title: L("ISO · shutter"), icon: "camera.aperture", accent: TB.camera) {
            let isoEnabled = l.customExposure && cam.priority != .shutter && cam.priority != .aperture
            let durEnabled = l.customExposure && cam.priority != .iso && cam.priority != .aperture
            CamSlider(title: LF("ISO (%.0f – %.0f)", l.minISO, l.maxISO),
                      value: CamFmt.toLog(Double(cam.live.iso), Double(l.minISO), Double(l.maxISO)), range: 0...1,
                      enabled: isoEnabled, display: { CamFmt.iso(Float(CamFmt.fromLog($0, Double(l.minISO), Double(l.maxISO)))) }) { t in
                cam.setManualExposure(iso: Float(CamFmt.fromLog(t, Double(l.minISO), Double(l.maxISO))), duration: nil)
            }
            CamSlider(title: L("Shutter (\(CamFmt.shutter(l.minDuration)) – \(CamFmt.shutter(l.maxDuration)))"),
                      value: CamFmt.toLog(cam.live.duration, l.minDuration, l.maxDuration), range: 0...1,
                      enabled: durEnabled, display: { CamFmt.shutter(CamFmt.fromLog($0, l.minDuration, l.maxDuration)) }) { t in
                cam.setManualExposure(iso: nil, duration: CamFmt.fromLog(t, l.minDuration, l.maxDuration))
            }
            if l.apertureStops.count > 1 {
                Text(L("Aperture (iOS 27 variable aperture)")).font(.footnote).foregroundStyle(TB.dim)
                CamChips(items: l.apertureStops, selected: l.apertureStops.min { abs($0 - cam.live.aperture) < abs($1 - cam.live.aperture) },
                         label: { String(format: "f/%.1f", $0) }) { a in
                    if cam.priority != .aperture && cam.priority != .manual { cam.priority = .manual }
                    cam.setManualExposure(iso: cam.priority == .manual ? cam.live.iso : nil,
                                          duration: cam.priority == .manual ? cam.live.duration : nil, aperture: a)
                }
            } else {
                TBRow(label: L("Aperture"), value: LF("f/%.2f (fixed)", cam.live.aperture))
            }
            TBLimitNote(text: L("With manual exposure, photos use the Speed quality prioritization — AVFoundation only honors custom ISO/shutter at .speed (Balanced/Quality may fuse frames with their own exposure)."), icon: "info.circle")
        }

        TBPanel(title: L("Bias & metering"), icon: "plusminus", accent: TB.camera) {
            CamSlider(title: L("Exposure target bias"), value: Double(cam.live.bias), range: Double(l.minBias)...Double(l.maxBias), step: 0.1,
                      display: { LF("%+.1f EV", $0) }) { cam.setBias(Float($0)) }
            TBRow(label: L("Exposure target offset (meter)"), value: LF("%+.2f EV", cam.live.offset),
                  accent: abs(cam.live.offset) > 1 ? .orange : nil)
            TBRow(label: L("Exposure point of interest"), value: l.exposurePOI ? L("Tap the preview") : L("Unsupported"))
            CamToggle(title: L("Low-light boost (auto when available)"), isOn: cam.live.lowLightBoostAuto, enabled: l.lowLightBoost,
                      note: l.lowLightBoost ? L("Currently \(cam.live.lowLightBoostOn ? L("boosting") : L("idle"))") : L("Not supported by this camera")) { cam.setLowLightBoost($0) }
        }

        if !l.exposureSignals.isEmpty {
            TBPanel(title: L("Exposure signals (iOS 27)"), icon: "waveform.path.ecg", accent: TB.camera) {
                TBRow(label: L("Active now"), value: cam.live.activeSignals.joined(separator: ", ").ifEmptyDash)
                TBRow(label: L("Selection"), value: cam.live.signalsAuto ? L("System (automatic)") : L("Custom"))
                ForEach(l.exposureSignals, id: \.self) { raw in
                    CamToggle(title: L("Enable \(LS(ManualCameraEngine.signalName(raw)))"), isOn: cam.live.enabledSignals.contains(raw)) { cam.setExposureSignal(raw, enabled: $0) }
                }
                TBButton(title: L("Let the system choose signals"), icon: "wand.and.stars", accent: TB.camera) { cam.setExposureSignalsAuto() }
            }
        }
    }
}

private struct CamFocusTab: View {
    @ObservedObject var cam: ManualCameraController
    @Binding var tapTarget: TapTarget

    var body: some View {
        let l = cam.limits
        TBPanel(title: L("Focus"), icon: "scope", accent: TB.camera, trailing: cam.live.focusMode) {
            CamChips(items: l.focusModes, selected: cam.focusManual ? nil : l.focusModes.first { ManualCameraEngine.name($0) == cam.live.focusMode },
                     label: { ManualCameraEngine.name($0) }) { cam.setFocusMode($0) }
            CamSlider(title: L("Lens position (0 = near, 1 = far)"), value: Double(cam.live.lensPosition), range: 0...1,
                      enabled: l.lockLensPosition, display: { String(format: "%.3f", $0) }) { cam.setLensPosition(Float($0)) }
            if !l.lockLensPosition && cam.status == .live {
                TBLimitNote(text: L("Manual lens position is not supported on this camera (fixed-focus or unsupported)."))
            }
            Text(L("Tap on preview sets")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: TapTarget.allCases, selected: tapTarget, label: { LS($0.rawValue) }) { tapTarget = $0 }
            TBRow(label: L("Focus point of interest"), value: l.focusPOI ? L("Supported") : L("Unsupported"))
        }
        TBPanel(title: L("Autofocus behaviour"), icon: "dot.viewfinder", accent: TB.camera) {
            Text(L("AF range restriction")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: [AVCaptureDevice.AutoFocusRangeRestriction.none, .near, .far], selected: l.afRangeRestriction ? cam.live.afRange : nil,
                     label: { $0 == .none ? L("None") : ($0 == .near ? L("Near") : L("Far")) },
                     enabled: { _ in l.afRangeRestriction }) { cam.setAFRange($0) }
            CamToggle(title: L("Smooth autofocus (video)"), isOn: cam.live.smoothAFOn, enabled: l.smoothAF,
                      note: l.smoothAF ? nil : L("Not supported")) { cam.setSmoothAF($0) }
            if l.cafTracking {
                CamToggle(title: L("Continuous AF subject tracking (iOS 27)"), isOn: cam.live.cafTrackingOn,
                          note: L("Subject acquired: \(cam.live.cafAcquired ? L("yes") : L("no"))")) { cam.setCAFTracking($0) }
            }
        }
    }
}

private struct CamColorTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        let l = cam.limits
        TBPanel(title: L("White balance"), icon: "thermometer.sun", accent: TB.camera, trailing: cam.live.wbMode) {
            AdaptiveCardGrid(minWidth: 72, spacing: 8) {
                CamSmallButton(title: L("AUTO"), active: !cam.wbManual && cam.live.wbMode == "Continuous") { cam.setWBAuto() }
                CamSmallButton(title: L("LOCK", meaning: "button"), active: cam.live.wbMode == "Locked" && !cam.wbManual) { cam.setWBLocked() }
                CamSmallButton(title: L("GRAY WORLD"), active: false) { cam.setWBGrayWorld() }
            }
            CamSlider(title: L("Temperature"), value: Double(cam.live.temperature), range: 2000...10000, step: 50,
                      enabled: l.lockCustomWB, display: { String(format: "%.0f K", $0) }) { k in
                cam.setWB(temperature: Float(k), tint: cam.live.tint)
            }
            CamSlider(title: L("Tint"), value: Double(cam.live.tint), range: -150...150, step: 1,
                      enabled: l.lockCustomWB, display: { String(format: "%+.0f", $0) }) { t in
                cam.setWB(temperature: cam.live.temperature, tint: Float(t))
            }
            if l.wbPresets {
                Text(L("Presets (iOS 26 temperature/tint constants)")).font(.footnote).foregroundStyle(TB.dim)
                CamChips(items: ["Tungsten", "Fluorescent", "Daylight", "Cloudy", "Shadow"], selected: nil, label: { LS($0) }) { cam.setWBPreset($0) }
            }
            TBRow(label: L("Max WB gain"), value: LF("%.2f (gains clamped 1…max)", l.maxWBGain))
            if !l.lockCustomWB && cam.status == .live {
                TBLimitNote(text: L("Custom white-balance gains are not supported on this camera."))
            }
        }
        TBPanel(title: L("Color space"), icon: "paintpalette", accent: TB.camera, trailing: cam.live.colorSpace) {
            CamChips(items: l.colorSpaces, selected: l.colorSpaces.first { ManualCameraEngine.name($0) == cam.live.colorSpace },
                     label: { ManualCameraEngine.name($0) }) { cam.setColorSpace($0) }
            if l.colorSpaces.count <= 1 && cam.status == .live {
                TBLimitNote(text: L("Pick an HLG/Apple Log capable format in the Format tab to unlock more color spaces."), icon: "info.circle")
            }
            if l.photoBlockedByLog {
                TBLimitNote(text: L("Photo capture is not supported while Apple Log is active (AVCapturePhotoOutput rule). Switch to Video or another color space."))
            }
        }
    }
}

private struct CamImageTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        let l = cam.limits
        TBPanel(title: L("Dynamic range"), icon: "camera.filters", accent: TB.camera) {
            Text(L("Video HDR")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: ["Auto", "On", "Off"], selected: l.videoHDR ? (cam.live.hdrAuto ? "Auto" : (cam.live.hdrOn ? "On" : "Off")) : nil,
                     label: { LS($0) }, enabled: { _ in l.videoHDR }) { c in
                cam.setVideoHDR(c == "Auto" ? nil : c == "On")
            }
            CamToggle(title: L("Global tone mapping"), isOn: cam.live.toneMappingOn, enabled: l.toneMapping,
                      note: l.toneMapping ? nil : L("Not supported by the active format")) { cam.setToneMapping($0) }
        }
        TBPanel(title: L("Lens & noise"), icon: "camera.macro", accent: TB.camera) {
            CamToggle(title: L("Geometric distortion correction"), isOn: cam.live.gdcOn, enabled: l.gdc,
                      note: l.gdc ? nil : L("Not supported")) { cam.setGDC($0) }
            CamToggle(title: L("Lens smudge detection (iOS 26)"), isOn: cam.live.smudgeDetectionOn, enabled: l.smudgeDetection,
                      note: l.smudgeDetection ? L("Status: \(LS(cam.live.smudge))") : L("Not supported by the active format / iOS")) { cam.setSmudgeDetection($0) }
            CamToggle(title: L("Low-light video noise reduction (iOS 27)"), isOn: cam.live.lowLightNROn, enabled: l.lowLightNR,
                      note: l.lowLightNR ? nil : L("Not supported")) { cam.setLowLightNR($0) }
        }
        TBPanel(title: L("Frame rate"), icon: "speedometer", accent: TB.camera,
                trailing: LF("%.0f fps set · %.0f measured", cam.live.configuredFPS, cam.live.measuredFPS)) {
            CamSlider(title: LF("Frame rate (%.0f – %.0f)", l.fpsMin, l.fpsMax), value: cam.live.configuredFPS,
                      range: l.fpsMin...max(l.fpsMin, l.fpsMax), step: 1, enabled: l.fpsMax > l.fpsMin,
                      display: { String(format: "%.0f fps", $0) }) { cam.setFrameRate($0) }
            TBButton(title: L("Reset to format default"), icon: "arrow.counterclockwise", accent: TB.camera) { cam.setFrameRate(nil) }
            if l.autoFrameRate {
                CamToggle(title: L("Auto video frame rate (iOS 18)"), isOn: cam.live.autoFPSOn) { cam.setAutoFrameRate($0) }
            }
        }
        TBPanel(title: L("System state"), icon: "thermometer.medium", accent: TB.camera) {
            TBRow(label: L("System pressure"), value: cam.live.pressure, accent: cam.live.pressure == "Nominal" ? nil : .orange)
            TBRow(label: L("Center Stage active"), value: cam.live.centerStageActive ? L("Yes") : L("No"))
            TBRow(label: L("Portrait effect active"), value: cam.live.portraitEffectActive ? L("Yes") : L("No"))
            TBRow(label: L("Studio Light active"), value: cam.live.studioLightActive ? L("Yes") : L("No"))
            TBRow(label: L("Background replacement active"), value: cam.live.backgroundReplacementActive ? L("Yes") : L("No"))
            TBRow(label: L("Reactions in progress"), value: "\(cam.live.reactionsInProgress)")
            TBRow(label: L("Cinematic scene status"), value: cam.live.sceneStatus)
            TBLimitNote(text: L("Center Stage, Portrait, Studio Light, Reactions and Background replacement are user-controlled in Control Center → Video Effects; apps can only read their state."), icon: "info.circle")
        }
    }
}

private struct CamFormatTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        TBPanel(title: L("Formats"), icon: "rectangle.stack", accent: TB.camera, trailing: "\(cam.formats.count)") {
            if cam.formats.isEmpty {
                TBLimitNote(text: L("No formats — camera not running."), icon: "camera.metering.unknown")
            }
            TBLimitNote(text: L("Choosing a format sets device.activeFormat; the session switches to the .inputPriority preset."), icon: "info.circle")
            LazyVStack(spacing: 6) {
                ForEach(cam.formats) { f in
                    Button { cam.selectFormat(index: f.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("#\(f.id)  \(f.title)").font(TB.mono(12, .bold))
                                Spacer()
                                if f.isActive { TBPill(text: L("Active"), color: TB.camera) }
                            }
                            Text(f.detail).font(TB.mono(10)).foregroundStyle(TB.dim).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(8)
                        .background(f.isActive ? TB.camera.opacity(0.12) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct CamPhotoTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        let l = cam.limits
        TBPanel(title: L("Photo format"), icon: "photo", accent: TB.camera, trailing: cam.readiness) {
            CamChips(items: l.photoCodecs.filter { $0 == .hevc || $0 == .jpeg }, selected: cam.options.photoCodec,
                     label: { $0 == .hevc ? "HEIF" : "JPEG" }) { cam.options.photoCodec = $0 }
            Text(L("RAW")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: MCRawMode.allCases, selected: cam.options.raw, label: { LS($0.rawValue) },
                     enabled: { m in m == .off || (m == .bayer && l.bayerRAW) || (m == .proRAW && l.proRAW) }) { cam.options.raw = $0 }
            if cam.options.raw == .bayer {
                TBLimitNote(text: L("Bayer RAW requires zoom 1.0× and Speed prioritization — both are applied automatically on capture."), icon: "info.circle")
            }
            if !l.bayerRAW && !l.proRAW && cam.status == .live {
                TBLimitNote(text: L("No RAW formats on this camera. Virtual (multi-lens) cameras don't offer Bayer RAW — pick a physical lens; Apple ProRAW needs an iPhone Pro."))
            }
            if !l.maxPhotoDims.isEmpty {
                Text(L("Max photo dimensions")).font(.footnote).foregroundStyle(TB.dim)
                CamChips(items: Array(l.maxPhotoDims.indices), selected: cam.options.maxDimIndex < 0 ? l.maxPhotoDims.count - 1 : cam.options.maxDimIndex,
                         label: { l.maxPhotoDims[$0] }) { cam.options.maxDimIndex = $0 }
            }
            Text(L("Quality prioritization")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: [AVCapturePhotoOutput.QualityPrioritization.speed, .balanced, .quality], selected: cam.options.quality,
                     label: { ManualCameraEngine.qualityName($0) }) { cam.options.quality = $0 }
            Text(L("Flash")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: [AVCaptureDevice.FlashMode.off, .auto, .on], selected: cam.options.flash,
                     label: { ManualCameraEngine.name($0) }, enabled: { l.flashModes.contains($0) }) { cam.options.flash = $0 }
            CamToggle(title: L("Auto exposure bracket (−2 / 0 / +2 EV)"), isOn: cam.options.bracket, enabled: l.bracketMax >= 3 && cam.options.raw == .off,
                      note: L("Max bracket: \(l.bracketMax)")) { cam.options.bracket = $0 }
            TBRow(label: L("Live Photo"), value: L("Off (not used)"))
        }
        TBPanel(title: L("Depth & color"), icon: "cube.transparent", accent: TB.camera) {
            CamToggle(title: L("Depth data delivery"), isOn: cam.options.depth, enabled: l.depth,
                      note: l.depth ? nil : L("Needs a dual / TrueDepth / LiDAR camera")) { cam.options.depth = $0 }
            CamToggle(title: L("Portrait effects matte"), isOn: cam.options.matte, enabled: l.matte && cam.options.depth,
                      note: l.matte ? L("Requires depth delivery") : L("Not supported")) { cam.options.matte = $0 }
            CamToggle(title: L("Constant color (iOS 18)"), isOn: cam.options.constantColor, enabled: l.constantColor,
                      note: l.constantColor ? L("Fires flash (set Flash to Auto/On); not with RAW") : L("Not supported")) { cam.options.constantColor = $0 }
        }
        TBPanel(title: L("Responsiveness (iOS 17)"), icon: "bolt", accent: TB.camera) {
            CamToggle(title: L("Zero shutter lag"), isOn: cam.options.zeroShutterLag, enabled: l.zeroShutterLag) { cam.options.zeroShutterLag = $0 }
            CamToggle(title: L("Responsive capture"), isOn: cam.options.responsive, enabled: l.responsive,
                      note: L("Requires zero shutter lag")) { cam.options.responsive = $0 }
            CamToggle(title: L("Fast capture prioritization"), isOn: cam.options.fastCapture, enabled: l.fastCapture,
                      note: L("Requires responsive capture")) { cam.options.fastCapture = $0 }
            CamToggle(title: L("Deferred photo delivery"), isOn: cam.options.deferred, enabled: l.deferred,
                      note: L("Saves a proxy that Photos finishes processing later")) { cam.options.deferred = $0 }
            CamToggle(title: L("Suppress shutter sound (iOS 18)"), isOn: cam.options.suppressShutterSound, enabled: l.shutterSuppression,
                      note: l.shutterSuppression ? nil : L("Not allowed in this region / device")) { cam.options.suppressShutterSound = $0 }
            TBRow(label: L("Capture readiness (coordinator)"), value: cam.readiness)
        }
        TBLimitNote(text: L("Photos are saved with add-only Photos access (PHAccessLevel.addOnly) — the app cannot read your library."), icon: "lock.shield")
    }
}

private struct CamVideoTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        let l = cam.limits
        TBPanel(title: L("Recording"), icon: "video", accent: TB.camera, trailing: cam.live.isRecording ? L("REC") : L("Idle")) {
            if cam.mode != .video {
                TBButton(title: L("Switch to Video mode"), icon: "video", accent: TB.camera) { cam.setMode(.video) }
            }
            if cam.micDenied {
                TBLimitNote(text: L("Microphone access denied — videos are recorded without sound."), icon: "mic.slash")
            }
            Text(L("Codec")).font(.footnote).foregroundStyle(TB.dim)
            if l.movieCodecs.isEmpty {
                TBLimitNote(text: L("Codecs appear once Video mode is active."), icon: "info.circle")
            } else {
                CamChips(items: l.movieCodecs, selected: cam.options.movieCodec, label: { codecName($0) }) { cam.options.movieCodec = $0 }
                if !l.movieCodecs.contains(where: { $0.rawValue.hasPrefix("ap") }) {
                    TBLimitNote(text: L("ProRes is only offered on Pro iPhones/iPads with a ProRes-capable format selected."))
                }
            }
            Text(L("Stabilization")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: l.stabilizationModes, selected: cam.options.stabilization, label: { ManualCameraEngine.name($0) }) { cam.options.stabilization = $0 }
            TBRow(label: L("Active stabilization"), value: cam.live.stabilization)
            TBRow(label: L("Cinematic Video (iOS 26) format support"), value: l.cinematicVideo ? L("Yes") : L("No"))
            TBLimitNote(text: L("Cinematic Video recording, spatial video and multi-cam are reported but not recorded by this toolbox (kept simple: one movie file output)."), icon: "info.circle")
        }
    }

    private func codecName(_ c: AVVideoCodecType) -> String {
        switch c {
        case .hevc: return "HEVC"
        case .h264: return "H.264"
        case .proRes422: return "ProRes 422"
        case .proRes422HQ: return "ProRes 422 HQ"
        case .proRes422LT: return "ProRes 422 LT"
        case .proRes422Proxy: return "ProRes Proxy"
        case .proRes4444: return "ProRes 4444"
        case .hevcWithAlpha: return "HEVC α"
        default: return c.rawValue
        }
    }
}

private struct CamControlTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        let l = cam.limits
        TBPanel(title: L("Camera Control (iOS 18)"), icon: "button.horizontal.top.press", accent: TB.camera) {
            TBRow(label: L("Session supports controls"), value: l.controlsSupported ? L("Yes") : L("No"))
            TBRow(label: L("Max controls"), value: "\(l.maxControls)")
            TBRow(label: L("State"), value: cam.controlsState)
            Text(L("Installed (in order, as many as maxControlsCount allows): system zoom slider, system exposure-bias slider, custom ISO and shutter sliders, white-balance slider, white-balance preset index picker, focus slider."))
                .font(.caption).foregroundStyle(TB.dim)
            if !l.controlsSupported {
                TBLimitNote(text: L("The Camera Control button exists on iPhone 16 and later. On other devices the volume buttons still work as a shutter."))
            }
        }
        TBPanel(title: L("Hardware shutter"), icon: "button.programmable", accent: TB.camera) {
            Text(L("Volume buttons and a Camera Control click trigger the shutter via onCameraCaptureEvent. On iOS 26, AirPods Camera Control (stem press) uses the same capture-event path where Apple offers it — it is not available in the EU."))
                .font(.caption).foregroundStyle(TB.dim)
        }
    }
}

private struct CamOverlayTab: View {
    @Binding var overlays: CamOverlays

    var body: some View {
        TBPanel(title: L("Viewfinder overlays"), icon: "squareshape.split.3x3", accent: TB.camera) {
            CamToggle(title: L("Rule-of-thirds grid"), isOn: overlays.grid) { overlays.grid = $0 }
            CamToggle(title: L("Level (horizon)"), isOn: overlays.level) { overlays.level = $0 }
            CamToggle(title: L("Luma histogram (~10 Hz)"), isOn: overlays.histogram) { overlays.histogram = $0 }
            CamToggle(title: L("Metadata HUD"), isOn: overlays.hud) { overlays.hud = $0 }
            CamToggle(title: L("Zebra (≥ 98 % luma)"), isOn: overlays.zebra) { overlays.zebra = $0 }
            CamToggle(title: L("Focus peaking (edge contrast)"), isOn: overlays.peaking) { overlays.peaking = $0 }
            TBLimitNote(text: L("Analysis runs on a downsampled luma grid from an AVCaptureVideoDataOutput; it may pause while recording on devices that can't run both outputs."), icon: "info.circle")
        }
    }
}

private struct CamInfoTab: View {
    @ObservedObject var cam: ManualCameraController

    var body: some View {
        ForEach(cam.infoSections) { section in
            TBPanel(title: section.id, icon: "info.circle", accent: TB.camera) {
                ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                    TBRow(label: row.0, value: row.1.components(separatedBy: " / ").map(LS).joined(separator: " / "))
                }
            }
        }
        TBPanel(title: L("Log"), icon: "text.alignleft", accent: TB.camera) {
            TBConsole(lines: cam.log.isEmpty ? [L("No events yet")] : cam.log, accent: TB.camera, minHeight: 100)
            TBButton(title: L("Refresh capabilities"), icon: "arrow.clockwise", accent: TB.camera) { cam.refreshInfo() }
        }
    }
}


// MARK: - Depth (TrueDepth / LiDAR / dual-camera)

private enum DepthFmt {
    static func m(_ v: Float?) -> String {
        guard let v, v.isFinite, v > 0 else { return "—" }
        return v < 10 ? String(format: "%.2f m", v) : String(format: "%.1f m", v)
    }
}

/// Aspect-fill mapping of a view point into the depth grid (same fit the preview layer uses).
private func depthValue(_ grid: DepthGrid, at p: CGPoint, in size: CGSize) -> Float? {
    guard grid.width > 0, grid.height > 0, size.width > 0, size.height > 0 else { return nil }
    let scale = max(size.width / CGFloat(grid.width), size.height / CGFloat(grid.height))
    let ox = (size.width - CGFloat(grid.width) * scale) / 2, oy = (size.height - CGFloat(grid.height) * scale) / 2
    let nx = (p.x - ox) / (CGFloat(grid.width) * scale), ny = (p.y - oy) / (CGFloat(grid.height) * scale)
    guard (0...1).contains(nx), (0...1).contains(ny) else { return nil }
    return grid.value(atNormalizedX: Double(nx), y: Double(ny))
}

/// Colourised depth map blended over the preview, plus a tap-to-measure probe.
private struct CamDepthOverlay: View {
    let frame: DepthLiveFrame
    let opacity: Double
    let probe: CGPoint?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let img = frame.image {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(.low)
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(opacity)
                }
                if let p = probe {
                    let d = depthValue(frame.grid, at: p, in: geo.size)
                    ZStack {
                        Circle().strokeBorder(.white, lineWidth: 2).frame(width: 22, height: 22)
                        Circle().fill(.white).frame(width: 4, height: 4)
                    }
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .position(p)
                    Text(DepthFmt.m(d))
                        .font(TB.mono(13, .bold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                        .position(x: min(max(p.x, 40), geo.size.width - 40), y: max(p.y - 24, 14))
                }
            }
        }
    }
}

private struct CamDepthLegend: View {
    let frame: DepthLiveFrame
    let style: DepthStyle
    let status: String

    private var gradient: LinearGradient {
        let stops: [Color] = (0...10).map { i in
            let t = 1 - Float(i) / 10                       // left = near
            switch style {
            case .gray: return Color(white: Double(t))
            default:
                let c = DepthColor.turbo(0.05 + 0.9 * t)
                return Color(red: Double(c.0), green: Double(c.1), blue: Double(c.2))
            }
        }
        return LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
    }

    var body: some View {
        let center = frame.center
        VStack(alignment: .trailing, spacing: 3) {
            Text(L("Center \(DepthFmt.m(center))"))
                .font(TB.mono(11, .bold)).foregroundStyle(.white)
            RoundedRectangle(cornerRadius: 3).fill(gradient).frame(width: 110, height: 8)
            HStack {
                Text(DepthFmt.m(frame.near)); Spacer(minLength: 8); Text(DepthFmt.m(frame.far))
            }
            .font(TB.mono(9)).foregroundStyle(.white.opacity(0.9)).frame(width: 110)
            Text("\(LS(frame.grid.source)) · \(LS(frame.grid.accuracy))")
                .font(TB.mono(9)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(8)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Depth legend. Center \(DepthFmt.m(center)). Range \(DepthFmt.m(frame.near)) to \(DepthFmt.m(frame.far)). \(LS(frame.grid.source)), \(LS(frame.grid.accuracy)) accuracy."))
        .accessibilityIdentifier("camera.depth.legend")
    }
}

private struct CamDepthTab: View {
    @ObservedObject var cam: ManualCameraController

    private static let depthTypes: Set<String> = ["LiDAR Depth", "TrueDepth", "Dual (virtual)", "Dual Wide (virtual)", "Triple (virtual)"]

    var body: some View {
        let depthDevices = cam.devices.filter { Self.depthTypes.contains($0.typeName) }
        let streamOn = cam.options.depthStream

        TBPanel(title: L("Depth camera"), icon: "cube.transparent", accent: TB.camera) {
            TBRow(label: L("Status"), value: cam.depthStatus)
            if depthDevices.isEmpty && !cam.depthDemoActive {
                TBLimitNote(text: L("No LiDAR, TrueDepth or dual-camera depth source was found. LiDAR is on iPhone / iPad Pro models that include it, TrueDepth on devices with Face ID."), icon: "camera.metering.unknown")
            }
            ForEach(depthDevices) { d in
                Button { cam.selectDevice(d.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LS(d.typeName)).font(.subheadline.weight(.bold))
                            Text("\(LS(d.position)) · \(d.name)").font(.caption).foregroundStyle(TB.dim)
                        }
                        Spacer()
                        if d.id == cam.selectedDeviceID { TBPill(text: L("Active"), color: TB.camera) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            TBLimitNote(text: L("LiDAR and TrueDepth are separate camera devices — pick one, then turn on the overlay. Dual-camera disparity is usually relative (ordering only); the legend and export JSON state each frame’s accuracy."), icon: "info.circle")
        }

        TBPanel(title: L("Live depth"), icon: "eye", accent: TB.camera) {
            CamToggle(title: L("Show depth overlay"), isOn: streamOn, enabled: !cam.depthFormats.isEmpty,
                      note: cam.depthFormats.isEmpty ? L("The active camera has no depth sensor") : L("Streams the depth map next to the video (off = capture graph unchanged)")) {
                cam.options.depthStream = $0
                if !$0 { cam.depthLive = nil }
            }
            .accessibilityIdentifier("camera.depth.toggle")
            Text(L("Colour map")).font(.footnote).foregroundStyle(TB.dim)
            CamChips(items: DepthStyle.allCases, selected: cam.depthStyle, label: { LS($0.rawValue) }) { cam.depthStyle = $0 }
            CamSlider(title: L("Overlay opacity"), value: cam.depthOpacity, range: 0.1...1, display: { "\(Int($0 * 100))%" }) { cam.depthOpacity = $0 }
            CamToggle(title: L("Auto range"), isOn: cam.depthAutoRange, enabled: true,
                      note: L("Colours span the 2nd–98th percentile of what the sensor sees")) { cam.depthAutoRange = $0 }
            if !cam.depthAutoRange {
                CamSlider(title: L("Near"), value: Double(cam.depthNear), range: 0...8, display: { String(format: "%.1f m", $0) }) { cam.depthNear = Float($0) }
                CamSlider(title: L("Far"), value: Double(cam.depthFar), range: 0.5...20, display: { String(format: "%.1f m", $0) }) { cam.depthFar = Float($0) }
            }
            CamToggle(title: L("Filtered (hole-filled)"), isOn: cam.options.depthFiltered, enabled: true,
                      note: L("Off keeps holes as “no measurement” — best for computer vision and point clouds")) { cam.options.depthFiltered = $0 }
            if streamOn {
                Text(L("Tap the preview to measure the distance at that point.")).font(.caption).foregroundStyle(TB.dim)
            }
        }

        if let live = cam.depthLive {
            let g = live.grid, st = live.stats
            TBPanel(title: L("Depth readout"), icon: "ruler", accent: TB.camera) {
                TBRow(label: L("Center", meaning: "middle"), value: DepthFmt.m(live.center))
                TBRow(label: L("Nearest"), value: DepthFmt.m(st.minM))
                TBRow(label: L("Farthest"), value: DepthFmt.m(st.maxM))
                TBRow(label: L("Valid pixels"), value: String(format: "%.0f%%", st.validFraction * 100))
                TBRow(label: L("Map size"), value: "\(g.width)×\(g.height)")
                TBRow(label: L("Source"), value: g.source)
                TBRow(label: L("Map type"), value: g.sourceType + (g.wasDisparity ? L(" → converted to meters") : ""))
                TBRow(label: L("Accuracy"), value: g.accuracy == "absolute" ? L("absolute (metric)") : L("relative (ordering only)"))
                TBRow(label: L("Filtered"), value: g.filtered ? L("yes (holes filled)") : L("no (holes = 0)"))
                if let q = g.qualityHigh { TBRow(label: L("Quality"), value: q ? L("high") : L("low")) }
                if let k = g.intrinsics {
                    TBRow(label: L("Focal length (px)"), value: String(format: "%.1f × %.1f", k.fx, k.fy))
                } else {
                    TBRow(label: L("Calibration"), value: L("not provided"))
                }
            }
        }

        if !cam.depthFormats.isEmpty {
            TBPanel(title: L("Depth map format"), icon: "square.grid.3x3", accent: TB.camera) {
                CamChips(items: cam.depthFormats.map(\.id), selected: cam.depthFormats.first(where: \.active)?.id,
                         label: { id in cam.depthFormats.first { $0.id == id }?.title ?? "#\(id)" }) { cam.selectDepthFormat($0) }
                if let a = cam.depthFormats.first(where: \.active) { TBRow(label: L("Active"), value: a.detail) }
                TBLimitNote(text: L("Available maps depend on the active video format. Disparity maps are converted to meters on export."), icon: "info.circle")
            }
        }

        TBPanel(title: L("Photo depth"), icon: "photo", accent: TB.camera) {
            CamToggle(title: L("Capture depth with photos"), isOn: cam.options.depth, enabled: cam.limits.depth,
                      note: cam.limits.depth ? L("Embedded in the HEIC/JPEG saved to Photos, and exportable below") : L("Needs a LiDAR / TrueDepth / dual camera")) { cam.options.depth = $0 }
            if let c = cam.lastDepthCapture {
                TBRow(label: L("Last photo depth"), value: "\(c.grid.width)×\(c.grid.height) · \(LS(c.grid.source))")
            } else {
                TBRow(label: L("Last photo depth"), value: L("none yet"))
            }
            TBLimitNote(text: L("Depth isn’t delivered with RAW, exposure-bracketed or deferred photos — the status line says so after a shot."), icon: "exclamationmark.triangle")
        }

        TBPanel(title: L("Export depth"), icon: "square.and.arrow.up", accent: TB.camera) {
            TBButton(title: L("Export last photo’s depth"), icon: "photo.on.rectangle", accent: TB.camera, busy: cam.depthExporting) {
                cam.exportDepth(photo: true)
            }
            .accessibilityIdentifier("camera.depth.exportPhoto")
            TBButton(title: L("Export current depth frame"), icon: "cube.transparent", accent: TB.camera, busy: cam.depthExporting) {
                cam.exportDepth(photo: false)
            }
            .accessibilityIdentifier("camera.depth.exportFrame")
            if let e = cam.depthExportError {
                Text(LS(e)).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("camera.depth.error")
            }
            if let r = cam.depthExport {
                Text(r.summary).font(TB.mono(11, .bold)).foregroundStyle(TB.camera)
                    .accessibilityIdentifier("camera.depth.summary")
                ForEach(r.files, id: \.self) { f in
                    Text(f.lastPathComponent).font(TB.mono(10)).foregroundStyle(.white.opacity(0.8)).textSelection(.enabled)
                }
                ShareLink(items: r.files) {
                    Label(L("Share \(r.files.count) files…"), systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .tint(TB.camera)
                .accessibilityIdentifier("camera.depth.share")
            }
            TBLimitNote(text: L("Each export writes: a 16-bit PNG in millimeters (0 = no measurement), a float32 .bin in meters, a colour PNG, a PLY point cloud (when the camera provides calibration), a JSON file with units, accuracy, intrinsics and orientation — and, for photos, the photo with its embedded depth. Maps are rotated to match the upright image."), icon: "doc.text")
            TBLimitNote(text: L("Recorded video has no depth track. Use the overlay while filming, and export single frames."), icon: "video")
        }
    }
}

private extension String {
    var ifEmptyDash: String { isEmpty ? "—" : self }
}
