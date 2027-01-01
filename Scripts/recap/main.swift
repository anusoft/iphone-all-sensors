// Renders the recap on this Mac with sample data, from the app's own files.
// Built and run by render.sh. Usage is in docs/yearly-recap.md.
import AppKit
import SwiftUI

func appLog(_ message: @autoclosure () -> String) { FileHandle.standardError.write(Data((message() + "\n").utf8)) }

var options: [String: String] = [:]
var rest = Array(CommandLine.arguments.dropFirst())
while let key = rest.first, key.hasPrefix("--") {
    rest.removeFirst()
    options[String(key.dropFirst(2))] = rest.first.map { $0.hasPrefix("--") } ?? true ? "yes" : rest.removeFirst()
}
func list(_ key: String) -> [String]? { options[key]?.split(separator: ",").map(String.init) }

let out = URL(fileURLWithPath: options["out"] ?? "recap-preview", isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let styleFolder = URL(fileURLWithPath: options["styles"] ?? "iPhoneSensors/iPhoneSensors/RecapStyles", isDirectory: true)
let styles: [RecapStyle] = try FileManager.default.contentsOfDirectory(at: styleFolder, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    .map { try JSONDecoder().decode(RecapStyle.self, from: Data(contentsOf: $0)) }
let calendar = RecapCalendar.make()
var years = [RecapYear.sample(2026, calendar: calendar), .sample(2025, level: 0.86, calendar: calendar)]
if options["phone"] != nil { years = years.map { $0.phoneOnly() } }
let story = RecapStory(years[0], previous: years[1], calendar: calendar)

@MainActor func film(_ look: RecapStyle, _ palette: RecapStyle.Palette, _ language: AppLanguage, _ shape: RecapShape) -> RecapFilm {
    var settings = RecapSettings()
    settings.language = language.rawValue
    settings.shape = shape
    settings.hidesNumbers = options["hide"] != nil
    let pages = story.pages(settings, metric: true, isSample: true)
    let wanted = RecapFont.with(options["font"] ?? look.font)
    return RecapFilm(pages: pages, timeline: RecapTimeline(pages, tempo: look.tempo), look: look, palette: palette,
                     font: wanted.covers(RecapText.sample(language)) ? wanted : RecapFont.with("system"), language: language, size: shape.size)
}

/// One sheet per film: each page once its motion has settled.
@MainActor func sheet(_ film: RecapFilm, _ name: String) throws {
    let columns = film.size.width > film.size.height ? 4 : 7, scale = film.size.width > film.size.height ? 0.25 : 0.27
    let cell = CGSize(width: film.size.width * scale, height: film.size.height * scale), rows = (film.pages.count + columns - 1) / columns
    let size = CGSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows))
    guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
    for index in film.pages.indices {
        let settled = film.timeline.starts[index] + film.timeline.lengths[index] - film.timeline.overlap - 0.05
        guard let image = RecapVideo.image(film.frame(at: settled)) else { continue }
        context.draw(image, in: CGRect(x: CGFloat(index % columns) * cell.width, y: size.height - CGFloat(index / columns + 1) * cell.height, width: cell.width, height: cell.height))
    }
    let picture = NSBitmapImageRep(cgImage: context.makeImage()!)
    try picture.representation(using: .jpeg, properties: [.compressionFactor: 0.85])!.write(to: out.appendingPathComponent(name + ".jpg"))
}

let languages = list("lang")?.compactMap(AppLanguage.init(rawValue:)) ?? [.english]
let shapes = list("shape")?.compactMap(RecapShape.init(rawValue:)) ?? [.portrait]
for look in styles where list("style")?.contains(look.id) ?? true {
    for palette in look.palettes where options["palette"] == nil ? palette == look.palettes[0] : options["palette"] == "all" || options["palette"] == palette.id {
        for (language, shape) in languages.flatMap({ l in shapes.map { (l, $0) } }) {
            let film = await film(look, palette, language, shape)
            let name = [look.id, palette.id, language.rawValue, shape.rawValue].joined(separator: "-")
            if options["video"] != nil {
                let url = try await RecapVideo.write(size: film.size, duration: min(film.timeline.duration, options["seconds"].flatMap(Double.init) ?? .infinity), name: name, frame: { film.frame(at: $0) }, progress: { _ in })
                let target = out.appendingPathComponent(name + ".mp4")
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: url, to: target)
            } else if let scene = options["still"].flatMap(RecapScene.init(rawValue:)) {
                // One finished scene at full size, for store pictures.
                guard let index = film.pages.firstIndex(where: { $0.scene == scene }),
                      let image = await RecapVideo.image(film.frame(at: film.timeline.starts[index] + film.timeline.lengths[index] - film.timeline.overlap - 0.05)) else { continue }
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
            } else { try await sheet(film, name) }
            print(name, String(format: "%.1f s", film.timeline.duration), film.font.title)
        }
    }
}
