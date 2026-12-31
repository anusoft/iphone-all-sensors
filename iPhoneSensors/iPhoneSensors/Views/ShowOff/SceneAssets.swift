import BackgroundAssets
import SceneKit
import SwiftUI
import System
import UIKit

/// This index ships with the app. It names the exact paths produced by ba-package.
/// No request for a remote manifest is required to start playing offline.
struct ScenePack: Decodable, Identifiable {
    let id: String
    let bytes: Int64
    let paths: [String]

    static let catalog: [String: ScenePack] = {
        guard let url = SceneAsset.starter("catalog.json"), let data = try? Data(contentsOf: url),
              let packs = try? JSONDecoder().decode([String: ScenePack].self, from: data) else { return [:] }
        return packs
    }()
}

enum SceneAsset {
    static func starter(_ path: String) -> URL? {
        Bundle.main.url(forResource: path, withExtension: nil, subdirectory: "SceneStarter")
    }

    // Resolve each installed pack once, never while updating the render loop.
    // A purge or interrupted install always falls back to the starter art.
    private static let lock = NSLock()
    private static var resolved = [String: [String: URL]]()
    private static let byPath: [String: ScenePack] = {
        var index = [String: ScenePack]()
        for pack in ScenePack.catalog.values {
            for path in pack.paths { index[path] = pack }
        }
        return index
    }()

    static func invalidate(_ id: String) {
        lock.withLock { resolved[id] = nil }
        SceneSurface.clearCache()
        SimReadyModel.clearCache()
    }

    static func url(_ path: String) -> URL? {
        guard let pack = byPath[path] else { return starter(path) }
        #if DEBUG && targetEnvironment(simulator)
        // Only used by the off-screen renderer tests against extracted Apple archives.
        if let root = ProcessInfo.processInfo.environment["SCENE_FIXTURES"] {
            return URL(fileURLWithPath: root).appendingPathComponent(path)
        }
        #endif
        if #available(iOS 26, *) {
            let local = lock.withLock { () -> URL? in
                if resolved[pack.id] == nil { resolved[pack.id] = installedFiles(pack) }
                return resolved[pack.id]?[path]
            }
            if let local, FileManager.default.isReadableFile(atPath: local.path) { return local }
        }
        return starter(path)
    }

    @available(iOS 26, *)
    static func installedFiles(_ pack: ScenePack) -> [String: URL] {
        var files = [String: URL]()
        for path in pack.paths {
            guard let url = try? AssetPackManager.shared.url(for: FilePath(path)),
                  FileManager.default.isReadableFile(atPath: url.path) else { return [:] }
            files[path] = url
        }
        return files
    }

    static func credit(_ folder: String) -> String? {
        guard let url = starter(folder + "/Credits.txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

@available(iOS 26, *)
@MainActor
private final class SceneTransfers: ObservableObject {
    static let shared = SceneTransfers()

    enum State {
        case available, working(Double?), installed, failed(String, removing: Bool)
    }
    @Published var states = [String: State]()
    private var busy = Set<String>()

    func refresh(_ pack: ScenePack) async {
        guard !busy.contains(pack.id) else { return }
        let installed = await Task.detached { !SceneAsset.installedFiles(pack).isEmpty }.value
        guard !busy.contains(pack.id) else { return }
        SceneAsset.invalidate(pack.id)
        if installed {
            if case .failed(_, true) = states[pack.id] { return }
            states[pack.id] = .installed
        } else if case .failed(_, false) = states[pack.id] {
            return
        } else {
            states[pack.id] = .available
        }
    }

    func change(_ pack: ScenePack, remove: Bool) {
        let id = pack.id
        guard busy.insert(id).inserted else { return }
        states[id] = .working(nil)
        Task {
            defer { busy.remove(id) }
            let manager = AssetPackManager.shared
            do {
                if remove {
                    try await manager.remove(assetPackWithID: id)
                } else {
                    let remote = try await manager.assetPack(withID: id)
                    let monitor = Task {
                        for await event in manager.statusUpdates(forAssetPackWithID: id) {
                            guard !Task.isCancelled else { return }
                            if case let .downloading(_, progress) = event {
                                states[id] = .working(progress.fractionCompleted)
                            }
                        }
                    }
                    defer { monitor.cancel() }
                    try await manager.ensureLocalAvailability(of: remote)
                    guard !SceneAsset.installedFiles(pack).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                }
                SceneAsset.invalidate(id)
                states[id] = remove ? .available : .installed
            } catch {
                states[id] = .failed(remove ? L("Couldn’t remove this pack. Try again.") :
                    L("Download unavailable. Check your connection and try again. The standard scenes still work offline."), removing: remove)
            }
        }
    }
}

/// Shared by the picker, controller options and Settings. Opening this screen never starts a download.
struct SceneDownloadsView: View {
    var body: some View {
        Group {
            if #available(iOS 26, *) {
                ScenePackList()
            } else {
                ContentUnavailableView(L("Standard graphics included"), systemImage: "cube",
                    description: Text(L("High-detail downloads require iOS or iPadOS 26. You can play every ride offline.")))
            }
        }
        .navigationTitle(L("3D Downloads"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

@available(iOS 26, *)
private struct ScenePackList: View {
    @ObservedObject private var transfers = SceneTransfers.shared
    @Environment(\.scenePhase) private var phase
    @State private var removing: ScenePack?

    private let entries = [
        ("vehicles", "Road vehicles", "Steering wheels, dashboards, mirrors and roadside models", "steeringwheel"),
        ("solar", "Solar Flight", "Planet surfaces, terrain, night lights, rings and stars", "globe.americas.fill"),
        ("landscape", "Land & water", "Roads, trails, rock, snow, grass and waves", "mountain.2.fill"),
        ("interiors", "Cockpits & characters", "Fur, suits, leather, carbon fiber and hull finishes", "hand.raised.fill")
    ]

    var body: some View {
        List {
            Section {
                Label(L("Standard graphics included"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.mint).font(.headline)
                Text(L("Every ride works offline. Choose extra detail below, then reopen your ride to see the change."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section(L("Optional packs")) {
                ForEach(entries, id: \.0) { entry in
                    if let pack = ScenePack.catalog[entry.0] {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(LS(entry.1), systemImage: entry.3).font(.headline)
                            Text(LS(entry.2)).font(.subheadline).foregroundStyle(.secondary)
                            HStack {
                                Text(L("\(ByteCountFormatter.string(fromByteCount: pack.bytes, countStyle: .file)) on disk"))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Spacer()
                                action(pack)
                            }
                            if case .failed(let reason, _) = transfers.states[pack.id] {
                                Text(reason).foregroundStyle(.orange).font(.caption)
                            }
                        }
                        .padding(.vertical, 6)
                        .task(id: phase) { if phase == .active { await transfers.refresh(pack) } }
                    }
                }
            }
        }
        .alert(L("Remove downloaded detail?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { pack in
            Button(L("Remove"), role: .destructive) { transfers.change(pack, remove: true) }
            Button(L("Cancel"), role: .cancel) {}
        } message: { _ in Text(L("Standard graphics will still be available.")) }
    }

    @ViewBuilder private func action(_ pack: ScenePack) -> some View {
        switch transfers.states[pack.id] {
        case .installed, .failed(_, true):
            Button(L("Remove"), role: .destructive) { removing = pack }.buttonStyle(.bordered)
        case .working(let fraction):
            if let fraction {
                ProgressView(value: fraction).frame(maxWidth: 105)
                Text(fraction, format: .percent.precision(.fractionLength(0))).font(.caption.monospacedDigit())
            } else {
                ProgressView().accessibilityLabel(L("Updating"))
            }
        case .available, .failed(_, false):
            Button { transfers.change(pack, remove: false) } label: {
                Label(L("Download"), systemImage: "arrow.down.circle")
            }
            .buttonStyle(.bordered).accessibilityIdentifier("scenes." + pack.id)
        case nil:
            ProgressView().accessibilityLabel(L("Checking storage"))
        }
    }
}

struct SceneCreditsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(["Solar", "Models", "Surfaces"], id: \.self) { folder in
                    if let credit = SceneAsset.credit(folder) {
                        Text(verbatim: credit)
                            .font(.callout)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding()
        }
        .navigationTitle(L("3D Art Credits"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum SceneSurface: String, CaseIterable {
    case asphalt, sand, soil, grass, rock, water, snow, wood, metal, leather, rubber, fabric, carbon, hull, concrete, fur

    // Cache image identities so SceneKit can reuse textures across materials and tiles.
    static func clearCache() { cache.removeAllObjects() }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 36 * 1024 * 1024
        return cache
    }()

    func map(_ channel: String) -> UIImage? {
        let key = rawValue + "-" + channel
        if let image = Self.cache.object(forKey: key as NSString) { return image }
        guard let url = SceneAsset.url("Surfaces/" + key + ".png"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        Self.cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height) * 4)
        return image
    }

    /// Keep the chosen paint/albedo. The neutral color tile supplies local variations.
    static func apply(_ material: SCNMaterial, _ kind: Self, tiles: SIMD2<Float> = [1,1]) {
        material.lightingModel = .physicallyBased
        material.name = kind.rawValue
        material.metalness.contents = kind == .metal ? 0.86 : kind == .hull ? 0.48 : kind == .carbon ? 0.18 : 0.0
        let scale = SCNMatrix4MakeScale(tiles.x, tiles.y, 1)
        func bind(_ property: SCNMaterialProperty, _ channel: String) {
            guard let image = kind.map(channel) else { return }
            property.contents = image
            property.wrapS = .repeat
            property.wrapT = .repeat
            property.mipFilter = .linear
            property.maxAnisotropy = 4
            property.contentsTransform = scale
        }
        bind(material.multiply, "color")
        bind(material.normal, "normal")
        bind(material.roughness, "roughness")
        material.normal.intensity = kind == .water ? 0.72 : kind == .metal ? 0.26 : 0.55
        material.roughness.intensity = 1
    }
}

/// Meter-scale visual meshes converted by Scripts/SimReady/bake.py. The original
/// USD assemblies stay offline. Each named submesh represents a material region.
enum SimReadyModel: String, CaseIterable {
    case touring, sport, utility, yoke, bicycle, scooter, cluster, console
    case rearview, mirror, hood, tire, rim, wiper, cone, post, barricade

    static func clearCache() { cache.removeAllObjects() }

    private static let cache: NSCache<NSString, SCNNode> = {
        let cache = NSCache<NSString, SCNNode>()
        cache.countLimit = 18
        return cache
    }()

    private func prototype() -> SCNNode? {
        if let asset = Self.cache.object(forKey: rawValue as NSString) { return asset }
        guard let url = SceneAsset.url("Models/" + rawValue + ".usdz"),
              let scene = try? SCNScene(url: url, options: [.checkConsistency: true]) else { return nil }
        let asset = scene.rootNode.clone()
        asset.name = "simready." + rawValue
        var count = 0
        asset.enumerateChildNodes { node, _ in
            guard let shape = node.geometry else { return }
            let (tint, surface): (Int, SceneSurface?)
            switch node.name {
            case "alloy": (tint,surface) = (0xc8d2dc,.metal)
            case "leather": (tint,surface) = (0x413832,.leather)
            case "rubber": (tint,surface) = (0x282b32,.rubber)
            case "carbon": (tint,surface) = (0x434953,.carbon)
            case "paint": (tint,surface) = (self == .bicycle ? 0x23b390 : 0xe9edef,nil)
            case "fabric": (tint,surface) = (0x5e606a,.fabric)
            case "mirror": (tint,surface) = (0xb3d2e5,nil)
            case "slate": (tint,surface) = (0x475064,.leather)
            case "orange": (tint,surface) = (0xff5412,nil)
            case "ivory": (tint,surface) = (0xf7f4eb,nil)
            case "teal": (tint,surface) = (0x00cba8,nil)
            case "amber": (tint,surface) = (0xfaba28,nil)
            case "red": (tint,surface) = (0xed3530,nil)
            case "gray": (tint,surface) = (0x808994,nil)
            case "blue": (tint,surface) = (0x3eb9f9,nil)
            default: (tint,surface) = (0x252b34,self == .console ? .leather : nil)
            }
            let material = SCNMaterial()
            RideLook.paint(material, tint)
            if let surface {
                SceneSurface.apply(material, surface)
            } else if node.name == "mirror" || node.name == "paint" {
                material.metalness.contents = node.name == "mirror" ? 0.95 : 0.36
                material.roughness.contents = node.name == "mirror" ? 0.06 : 0.24
            } else {
                material.roughness.contents = 0.44
            }
            shape.materials = [material]
            count += 1
        }
        guard count > 0 else { return nil }
        Self.cache.setObject(asset, forKey: rawValue as NSString)
        return asset
    }

    /// Nodes share immutable meshes. A custom paint job copies just the affected
    /// geometry and material, so picking another vehicle cannot recolor this one.
    func node(paint: UIColor? = nil) -> SCNNode? {
        guard let instance = prototype()?.clone() else { return nil }
        if let paint {
            instance.enumerateChildNodes { child, _ in
                guard child.name == "paint", let mesh = child.geometry?.copy() as? SCNGeometry,
                      let material = mesh.firstMaterial?.copy() as? SCNMaterial else { return }
                material.diffuse.contents = paint
                mesh.materials = [material]
                child.geometry = mesh
            }
        }
        return instance
    }
}
