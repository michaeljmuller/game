import Foundation
import QuartzCore
import simd

/// Records what the game did during every slow frame, so the reason can be found later with: concepts walk slow
/// It runs only while a window is open. Start the game with --no-record to leave it out completely.
/// The game calls it in WalkWindow.tick and WalkRenderer.draw, always through an optional that is nil when it is off.
final class FrameRecorder {
    /// The work of one frame on the processor, in order. The waits are for the graphics chip and the display.
    enum Part: Int, CaseIterable { case move = 0, animals, sound, notes, drawable, queue, encode }
    static let stages = ["choose", "shadow 0", "shadow 1", "shadow 2", "shadow 3", "world", "sea", "finish"]
    struct Frame {
        var number = 0, seconds: Float = 0
        var gap = 0.0                   // ms until the next frame started
        var late = 0.0                  // ms between the display's signal and the start of this frame
        var parts = [Double](repeating: 0, count: Part.allCases.count)
        var gpu = 0.0, delay = 0.0      // ms of drawing, and ms between the request and its start
        var stages = [Double](repeating: 0, count: FrameRecorder.stages.count)
        var seen = 0, shadowed = 0      // thousands of triangles
        var eye = V3.zero, yaw: Float = 0, pitch: Float = 0, width = 0, height = 0, sharpness: Float = 0, heat = 0
        var kind = "typical"

        static let header = (["kind", "number", "seconds", "gap", "late"] + Part.allCases.map { "\($0)" } + ["gpu", "delay"] + FrameRecorder.stages + ["k triangles seen", "k triangles in shadows", "x", "y", "z", "yaw", "pitch", "width", "height", "sharpness", "heat"]).joined(separator: ",")
        var row: String {
            func f(_ v: Double) -> String { String(format: "%.2f", v) }
            return ([kind, "\(number)", f(Double(seconds)), f(gap), f(late)] + parts.map(f) + [f(gpu), f(delay)] + stages.map(f) + ["\(seen)", "\(shadowed)", f(Double(eye.x)), f(Double(eye.y)), f(Double(eye.z)), String(format: "%.3f", yaw), String(format: "%.3f", pitch), "\(width)", "\(height)", f(Double(sharpness)), "\(heat)"]).joined(separator: ",")
        }
        init() {}
        init?(row: Substring) {
            let q = row.split(separator: ",", omittingEmptySubsequences: false), P = Part.allCases.count, S = FrameRecorder.stages.count; guard q.count == 18 + P + S else { return nil }
            let v = q.dropFirst().map { Double($0) ?? 0 }
            kind = String(q[0]); number = Int(v[0]); seconds = Float(v[1]); gap = v[2]; late = v[3]; parts = Array(v[4..<4 + P]); gpu = v[4 + P]; delay = v[5 + P]; stages = Array(v[6 + P..<6 + P + S])
            let e = 6 + P + S; seen = Int(v[e]); shadowed = Int(v[e + 1]); eye = V3(Float(v[e + 2]), Float(v[e + 3]), Float(v[e + 4])); yaw = Float(v[e + 5]); pitch = Float(v[e + 6]); width = Int(v[e + 7]); height = Int(v[e + 8]); sharpness = Float(v[e + 9]); heat = Int(v[e + 10])
        }
    }
    /// At 60 frames a second, a frame lasts 16.7 ms. A longer one than this missed at least one turn of the display.
    static let slow = 20.0

    private var now = Frame(), began = 0.0, last = 0.0, open = false, waiting: [Frame] = [], drawn: [Int: Bool] = [:], recent: [Frame] = [], written = -1, lastTypical: Float = -9
    private let file: FileHandle?, disk = DispatchQueue(label: "slow frames", qos: .utility)
    init() {
        let dir = out.appendingPathComponent("logs"), f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"; try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("slow-\(f.string(from: Date())).csv"); FileManager.default.createFile(atPath: url.path, contents: Data((Frame.header + "\n").utf8)); file = try? FileHandle(forWritingTo: url); _ = try? file?.seekToEnd()
    }

    // MARK: Called by the game, on the main thread

    func begin(_ signal: Double, _ seconds: Float) {
        let t = CACurrentMediaTime()
        if open { now.gap = (t - began) * 1000; waiting.append(now) }
        now = Frame(number: now.number + 1); now.seconds = seconds; now.late = (t - signal) * 1000; began = t; last = t; open = true; settle()
    }
    /// Adds the time since the last mark to one part of the work.
    func mark(_ p: Part) { let t = CACurrentMediaTime(); now.parts[p.rawValue] += (t - last) * 1000; last = t }
    func view(_ c: Camera, _ size: CGSize, _ sharpness: Float) { now.eye = c.eye; now.yaw = c.yaw; now.pitch = c.pitch; now.width = Int(size.width); now.height = Int(size.height); now.sharpness = sharpness; now.heat = ProcessInfo.processInfo.thermalState.rawValue }
    /// The window is hidden, so this frame says nothing about speed.
    func skip() { open = false; now.parts = now.parts.map { _ in 0 } }
    var number: Int { drawn[now.number] = false; return now.number }
    func finished(_ n: Int, gpu: Double, delay: Double, stages: [String: Double], seen: Int, shadowed: Int) {
        func fill(_ f: inout Frame) { f.gpu = gpu; f.delay = delay; f.stages = Self.stages.map { stages[$0] ?? 0 }; f.seen = seen; f.shadowed = shadowed }
        if now.number == n { fill(&now) } else if let i = waiting.firstIndex(where: { $0.number == n }) { fill(&waiting[i]) }
        drawn[n] = nil; settle()
    }
    /// Keeps the slow frames, the three frames before each one, and one ordinary frame a second to compare with.
    private func settle() {
        var text = ""
        while let f = waiting.first, drawn[f.number] == nil {
            waiting.removeFirst(); var f = f
            if f.gap > Self.slow {
                for var b in recent.suffix(3) where b.number > written { b.kind = "before"; text += b.row + "\n" }
                f.kind = "slow"; text += f.row + "\n"; written = f.number
            } else if f.seconds - lastTypical >= 1 { lastTypical = f.seconds; text += f.row + "\n"; written = f.number }
            recent.append(f); if recent.count > 3 { recent.removeFirst() }
        }
        if !text.isEmpty { disk.async { [file] in try? file?.write(contentsOf: Data(text.utf8)) } }
    }
}
extension FrameRecorder.Frame { init(number: Int) { self.init(); self.number = number } }

// MARK: Finding the reason

/// The middle value of every measurement over the ordinary frames.
func typicalFrame(_ all: [FrameRecorder.Frame]) -> FrameRecorder.Frame {
    let ok = all.filter { $0.kind == "typical" }, use = ok.count > 4 ? ok : all; var m = FrameRecorder.Frame(); guard !use.isEmpty else { return m }
    func mid(_ v: (FrameRecorder.Frame) -> Double) -> Double { use.map(v).sorted()[use.count / 2] }
    m.gap = mid { $0.gap }; m.late = mid { $0.late }; m.gpu = mid { $0.gpu }; m.delay = mid { $0.delay }; m.seen = Int(mid { Double($0.seen) }); m.shadowed = Int(mid { Double($0.shadowed) })
    for i in m.parts.indices { m.parts[i] = mid { $0.parts[i] } }; for i in m.stages.indices { m.stages[i] = mid { $0.stages[i] } }
    return m
}
/// What made a frame slow. A slow drawing delays a later frame, so the frames before it count too.
func reason(_ f: FrameRecorder.Frame, before: [FrameRecorder.Frame], typical m: FrameRecorder.Frame) -> (short: String, detail: String) {
    typealias R = FrameRecorder
    let extra = max(f.gap - m.gap, 1), work: [(R.Part, String)] = [(.move, "moving the player"), (.animals, "moving the animals"), (.sound, "sound"), (.notes, "writing the log"), (.encode, "preparing the drawing")]
    let busy = work.map { (name: $0.1, more: f.parts[$0.0.rawValue] - m.parts[$0.0.rawValue], ms: f.parts[$0.0.rawValue]) }.max { $0.more < $1.more }!
    if busy.more > extra * 0.4 { return ("processor: \(busy.name)", String(format: "%.1f ms, usually %.1f", busy.ms, busy.ms - busy.more)) }
    let g = (before + [f]).max { $0.gpu < $1.gpu }!
    if g.gpu > 15.5 || g.gpu > m.gpu * 1.3 && g.gpu - m.gpu > 2 {
        let names = ["choosing what to draw", "nearest shadows", "near shadows", "middle shadows", "far shadows", "plants, trees and ground", "sea", "final colors"], more = zip(g.stages, m.stages).map { $0 - $1 }, k = more.indices.max { more[$0] < more[$1] }!
        let drawing = String(format: "drawing took %.1f ms, usually %.1f; %dk triangles in view, usually %dk", g.gpu, m.gpu, g.seen, m.seen), main = m.stages.indices.filter { m.stages[$0] > 0.5 }
        // Every stage slower with the same amount to draw: the chip was shared or slowed down.
        if main.count > 1, main.allSatisfy({ g.stages[$0] > m.stages[$0] * 1.15 }), Double(g.seen) < Double(m.seen) * 1.1, Double(g.shadowed) < Double(m.shadowed) * 1.1 + 50 { return ("graphics chip: everything slower at once, probably shared with another program", drawing) }
        if more[k] < 1 { return ("graphics chip: other steps, such as sharpening and glow", drawing) }
        return ("graphics chip: \(names[k])", String(format: "%.1f ms, usually %.1f; ", g.stages[k], m.stages[k]) + drawing)
    }
    if f.delay - m.delay > extra * 0.4 { return ("graphics chip busy with something else, probably another program", String(format: "drawing started %.1f ms late", f.delay)) }
    return ("nothing in the game took long: macOS or another program delayed the picture", String(format: "drawing took %.1f ms, waiting for the display %.1f ms", g.gpu, f.parts[R.Part.drawable.rawValue] + f.parts[R.Part.queue.rawValue]))
}

/// Reads the newest recording, counts the reasons, lists the worst frames and draws the worst places.
func reportSlow(_ r: WalkRenderer) {
    let dir = out.appendingPathComponent("logs"), files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("slow-") }.sorted()
    guard let name = files.last, let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) else { fail("No recording yet. Play first with: concepts walk") }
    let all = text.split(separator: "\n").dropFirst().compactMap { FrameRecorder.Frame(row: $0) }, m = typicalFrame(all)
    guard let end = all.last else { fail("\(name) is empty") }
    var bad: [(f: FrameRecorder.Frame, short: String, detail: String)] = []
    for (i, f) in all.enumerated() where f.kind == "slow" { let w = reason(f, before: all[max(0, i - 3)..<i].filter { f.number - $0.number <= 3 }, typical: m); bad.append((f, w.short, w.detail)) }
    print(String(format: "  %@: %d frames in %.0f seconds. %d were slower than %.0f ms (%.2f%%). An ordinary frame: %.1f ms, of which the graphics chip draws for %.1f ms", name, end.number, end.seconds, bad.count, FrameRecorder.slow, 100 * Double(bad.count) / Double(max(end.number, 1)), m.gap, m.gpu))
    if bad.isEmpty { return }
    print("  Reasons:"); for (s, l) in Dictionary(grouping: bad, by: { $0.short }).sorted(by: { $0.value.count > $1.value.count }) { print(String(format: "    %5d frames, worst %.0f ms: %@", l.count, l.map { $0.f.gap }.max()!, s)) }
    print("  Worst frames:"); var shown: [V2] = []
    for (i, b) in bad.sorted(by: { $0.f.gap > $1.f.gap }).prefix(10).enumerated() {
        let f = b.f, p = V2(f.eye.x, f.eye.z)
        print(String(format: "    %2d. %.0f ms (%.0f frames a second) at %.1f s, standing at %.0f, %.0f%@\n        %@: %@", i + 1, f.gap, 1000 / f.gap, f.seconds, p.x, p.y, f.heat > 1 ? ", Mac hot" : "", b.short, b.detail))
        if shown.count < 3, f.width > 64, !shown.contains(where: { length($0 - p) < 12 }) {
            shown.append(p); let t = r.target(f.width, f.height); r.resize(f.width, f.height, scale: f.sharpness); r.cut()
            for k in 0..<30 { r.draw(Camera(eye: f.eye, yaw: f.yaw, pitch: f.pitch), time: f.seconds + Float(k) / 60, into: t) }
            r.save(t, out.appendingPathComponent("slow-\(shown.count).png")); print("        picture: concepts/out/slow-\(shown.count).png")
        }
    }
}

/// Makes up slow frames with a known cause and makes sure that each one gets the right reason.
func checkReasons() -> Bool {
    var m = FrameRecorder.Frame(); m.gap = 16.7; m.gpu = 11; m.stages = [0.2, 1, 1, 0, 0, 6, 1, 0.5]; m.parts = [0.1, 0.2, 0.1, 0, 5, 1, 1]; m.seen = 4000; m.shadowed = 2000
    var ok = true
    func test(_ want: String, _ change: (inout FrameRecorder.Frame) -> Void) { var f = m; f.gap = 34; change(&f); let got = reason(f, before: [m], typical: m).short; if !got.contains(want) { ok = false; print("  FAIL reason: wanted \(want), got \(got)") }
        var back = FrameRecorder.Frame(row: Substring(f.row)); back?.kind = f.kind; if back.map({ $0.row }) != f.row { ok = false; print("  FAIL a recorded frame changes when it is read again") } }
    test("moving the animals") { $0.parts[1] = 18 }
    test("plants, trees") { $0.gpu = 24; $0.stages[5] = 18; $0.seen = 7000 }
    test("middle shadows") { $0.gpu = 21; $0.stages[3] = 10 }
    test("shared") { $0.gpu = 22; $0.stages = $0.stages.map { $0 * 2 } }
    test("sharpening") { $0.gpu = 20 }
    test("nothing in the game") { $0.parts[4] = 22 }
    return ok
}
