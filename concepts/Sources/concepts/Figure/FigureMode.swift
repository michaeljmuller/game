import Foundation
import ImageIO
import UniformTypeIdentifiers
import simd

/// concepts figure            opens the window with the stick figures and the sliders
/// concepts figure compare    prints how the man's walk differs from recorded walks. Add curves for every detail
/// concepts figure film       saves a GIF of the man next to a recorded person
/// concepts figure fit        writes WalkCurves.swift from the recordings in the folder average
/// concepts figure punches    writes PunchCurve.swift from the recordings in the folder punches
func figureMode() {
    let assets = URL(fileURLWithPath: "../assets/motion/cmu"), average = Recording.all(in: assets.appendingPathComponent("average")), mode = args.dropFirst().first
    if average.isEmpty { print("  No recordings found in \(assets.path). Run this from the folder concepts.") }
    switch mode {
    case "compare": let folder = args.dropFirst(2).first { $0 != "curves" }; compareWalks(folder.map { Recording.all(in: URL(fileURLWithPath: $0)) } ?? average)
    case "fit": fitCurves(average)
    case "punches": fitPunches(Recording.all(in: assets.appendingPathComponent("punches")))
    case "film": filmFigures(FigureStage(average))
    case let other?: fail("Unknown: figure \(other). Use compare, film, fit or punches, or nothing to open the window.")
    case nil: let stage = FigureStage(average + Recording.all(in: assets.appendingPathComponent("other"))); MainActor.assumeIsolated { runFigureWindow(stage) }
    }
}

/// Films five seconds: from an angle, from the side, and from the front.
func filmFigures(_ stage: FigureStage) {
    let W = 900, H = 640, frames = 150, url = out.appendingPathComponent("figures.gif")
    guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil) else { fail("Cannot write \(url.path)") }
    CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    if let i = stage.recordings.firstIndex(where: { $0.name == "35_01" }) { stage.other = .person(i) }
    for k in 0..<frames {
        stage.step(0.02); stage.step(0.02); stage.turn = k < 50 ? 0.9 : k < 100 ? 0 : .pi / 2
        let g = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.translateBy(x: 0, y: CGFloat(H)); g.scaleBy(x: 1, y: -1); stage.draw(g, CGSize(width: W, height: H))
        CGImageDestinationAddImage(gif, g.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 0.04, kCGImagePropertyGIFDelayTime: 0.04]] as CFDictionary)
    }
    if !CGImageDestinationFinalize(gif) { fail("Cannot write \(url.path)") }; print("  \(url.path)")
}

/// Writes the average movement of the recorded people as code. Both sides of the body get the same movement, half a step apart.
func fitCurves(_ recordings: [Recording]) {
    let real = recordings.compactMap { Walk($0.name, $0.figures, dt: $0.dt) }; guard !real.isEmpty else { fail("No recordings") }
    var text = "// Written by: concepts figure fit. Do not edit.\n// The average walk of \(real.count) people, from the Carnegie Mellon motion capture database. See docs/third-party.md.\n// Angles in degrees and distances in millimetres, as Figure.measure defines them. The right heel lands at phase 0.\n\nenum WalkCurves {\n"
    for p in Figure.Part.allCases {
        let w = p.paired ? Wave.mean(real.flatMap { [$0.waves[p]!, $0.left[p]!.half] }) : Wave.mean(real.map { $0.waves[p]! }).only(alternating: p.alternating)
        func list(_ v: [Float]) -> String { "[" + v.map { String(format: "%.2f", $0) }.joined(separator: ", ") + "]" }
        text += "    static let \(p) = Wave(mid: \(String(format: "%.2f", w.mid)), c: \(list(w.c)), s: \(list(w.s)))\n"
    }
    let file = URL(fileURLWithPath: "Sources/concepts/Figure/WalkCurves.swift"); do { try (text + "}\n").write(to: file, atomically: true, encoding: .utf8) } catch { fail("Could not write \(file.path)") }
    print("  Wrote \(file.relativePath) from \(real.map(\.name).joined(separator: ", "))")
}

/// The man's own walk, on flat ground, facing +x.
func ownWalk() -> [Figure] {
    let p = Person(.stroll(from: -4000, to: 4000, inland: 0), at: V2(0, 0), yaw: .pi / 2, seed: 1, ground: { _ in 0 }), away = V3(-900, 0, 900); var all: [Figure] = []
    for k in 0..<1800 { p.update(1 / 120, player: away); if k > 600 { all.append(p.figure) } }
    let a = all[0].hips, way = all.last!.hips - a, yaw = atan2f(way.z, way.x), c = cosf(yaw), s = sinf(yaw)
    return all.map { $0.map { let q = $0 - a; return V3(q.x * c + q.z * s, $0.y, -q.x * s + q.z * c) } }
}

func compareWalks(_ recordings: [Recording]) {
    guard let own = Walk("ours", ownWalk(), dt: 1 / 120) else { fail("The man's steps were not found") }
    let real = recordings.compactMap { Walk($0.name, $0.figures, dt: $0.dt) }
    for w in [own] + real { print(String(format: "  %@: %.2f m/s, %.0f steps a minute, %.2f m for two steps, a foot rests %.0f%% of the time", w.name.padding(toLength: 8, withPad: " ", startingAt: 0), w.speed, w.steps, w.stride, w.stance * 100) + (w.name == "ours" ? String(format: ", a heel %.0f%%", w.heelDown * 100) : "")) }
    guard !real.isEmpty else { print("  No recordings found"); return }
    // Posture: how far ahead of the hips each part is, for a body with legs as long as the man's
    func posture(_ name: String, _ f: [Figure]) {
        let long = { (q: Figure) -> Float in length(q.hip[0] - q.knee[0]) + length(q.knee[0] - q.ankle[0]) }, n = Float(f.count), size = 0.85 / long(f[0]) * 1000
        func mean(_ g: (Figure) -> Float) -> Float { f.map(g).reduce(0, +) / n }
        print("  \(name.padding(toLength: 8, withPad: " ", startingAt: 0)): ahead of the hips: " + String(format: "waist %.0f mm, shoulders %.0f, neck %.0f, head %.0f, hands %.0f; the head points %.0f degrees up", mean { $0.waist.x - $0.hips.x } * size, mean { ($0.shoulder[0].x + $0.shoulder[1].x) / 2 - $0.hips.x } * size, mean { $0.neck.x - $0.hips.x } * size, mean { $0.head.x - $0.hips.x } * size, mean { ($0.wrist[0].x + $0.wrist[1].x) / 2 - $0.hips.x } * size, mean { $0.measure(.headNod) }))
    }
    print(""); posture("ours", ownWalk()); for r in recordings { posture(r.name, r.figures) }
    print("\n  Movement over two steps: middle, size (highest minus lowest) and when it is highest, as a percentage. The right heel lands at 0.")
    func pad(_ s: String, _ n: Int) -> String { s.padding(toLength: n, withPad: " ", startingAt: 0) }
    print("  " + pad("", 26) + pad("ours", 22) + "recorded, average      smallest to largest size")
    for p in Figure.Part.allCases {
        let o = own.waves[p]!, m = Wave.mean(real.map { w in p.paired ? Wave.mean([w.waves[p]!, w.left[p]!.half]) : w.waves[p]! }), sizes = real.map { let r = $0.waves[p]!.range; return r.high - r.low }
        func show(_ w: Wave) -> String { let r = w.range; return pad(String(format: "%5.0f  %4.1f  at %2.0f", w.mid, r.high - r.low, r.when * 100), 22) }
        print("  " + pad(p.rawValue, 26) + show(o) + show(m) + String(format: " %.1f to %.1f %@", sizes.min()!, sizes.max()!, p.unit))
    }
    guard args.contains("curves") else { return }
    print("\n  The curves, every 5% of two steps, without the middle value")
    for p in Figure.Part.allCases {
        func both(_ w: Walk) -> Wave { p.paired ? Wave.mean([w.waves[p]!, w.left[p]!.half]) : w.waves[p]! }
        var rows: [(String, Wave)] = [("ours", both(own)), ("average", Wave.mean(real.map(both)))]; for n in Set(real.map { $0.name.prefix(2) }).sorted() { rows.append(("person " + n, Wave.mean(real.filter { $0.name.hasPrefix(n) }.map(both)))) }
        print("  \(p.rawValue) (\(p.unit))"); for (n, w) in rows { print("    " + pad(n, 10) + String(format: "%6.0f |", w.mid) + (0..<20).map { String(format: p.unit == "mm" ? "%5.0f" : "%6.1f", w.at(Float($0) / 20) - w.mid) }.joined()) }
    }
}
