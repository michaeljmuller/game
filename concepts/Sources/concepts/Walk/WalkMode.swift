import Foundation
import simd

/// concepts walk            opens the game window
/// concepts walk shots      saves pictures from fixed places, with no window
/// concepts walk movie      records a walk with sound, with no window
/// concepts walk check      tests walking and collisions, with no window
/// concepts walk bench      times a walk along the beach and into the jungle, with no window
func walkMode() {
    if args.count < 2 && args.first == "walk" { print("Loading the island...") }
    let world = beachWorld(groundMeshes: false)
    mark("real-time renderer")
    let r = WalkRenderer(world: world)
    mark("ready")
    let scale = Float(resolution) / 100     // 67 looks close to full resolution and is much faster
    func stand(_ x: Float, _ z: Float, _ yaw: Float, _ pitch: Float) -> Camera { Camera(eye: V3(x, max(r.ground(V2(x, z)), -1.1) + 1.7, z), yaw: yaw, pitch: pitch) }
    switch args.dropFirst().first {
    case "shots":
        r.resize(width, height, scale: scale)
        let t = r.target(width, height)
        let places: [(String, Camera)] = [("start", stand(0, 0, -0.06, 0.055)), ("wreck", stand(-4.5, -20, -0.75, -0.03)), ("trail", stand(15, -62, 0.28, 0.03)), ("arch", stand(33, -112, 0.25, 0.10)), ("sea", stand(-6, -4, -1.2, -0.05))]
        for (name, cam) in places {
            r.profile = true; r.cut(); for k in 0..<40 { r.draw(cam, time: 20 + Float(k) / 60, into: t) }
            let a = r.stageMs; for k in 0..<20 { r.draw(cam, time: 21 + Float(k) / 60, into: t) }
            print("  " + r.stageMs.map { ($0.key, ($0.value - (a[$0.key] ?? 0)) / 20) }.sorted { $0.0 < $1.0 }.map { String(format: "%@ %.1f", $0.0, $0.1) }.joined(separator: ", ") + "  k triangles \(r.triangles())")
            r.save(t, out.appendingPathComponent("walk-\(name).png")); print(String(format: "  %@: %.1f ms", name, r.timings.suffix(10).reduce(0, +) / 10))
        }
    case "bench":
        r.resize(width, height, scale: scale)
        let t = r.target(width, height), path: [V2] = [V2(0, 0), V2(-1, -25), V2(8, -48), V2(18, -70), V2(27, -90), V2(36, -118)]
        r.cut(); r.timings = []
        let n = 480
        for k in 0..<n {
            let s = Float(k) / Float(n) * Float(path.count - 1), i = min(Int(s), path.count - 2), p = path[i] + (path[i + 1] - path[i]) * (s - Float(i))
            r.draw(stand(p.x, p.y, 0.28 + 0.5 * sinf(s * 1.3), 0.02), time: Float(k) / 60, into: t)
        }
        let ms = r.timings.dropFirst(20).sorted()
        print(String(format: "  %d x %d at %d%%: average %.1f ms, slowest 1 in 20 %.1f ms, worst %.1f ms (60 fps needs 16.7)", width, height, resolution, ms.reduce(0, +) / Double(ms.count), ms[ms.count * 95 / 100], ms.last!))
    case "check":
        // Walks without a window, and pushes against everything solid.
        let w = Walker(world: world, ground: r.ground); var t: Float = 0, worst: Float = 0, low: Float = 9
        while w.leg < 5 && t < 90 { w.autopilot(1 / 60); let y = w.pos.y; w.update(1 / 60); worst = max(worst, abs(w.pos.y - y)); low = min(low, w.pos.y - r.ground(V2(w.pos.x, w.pos.z))); t += 1 / 60 }
        print(String(format: "  %@ trail: leg %d of 5 in %.0f s, largest height change in a frame %.2f m, lowest foot %.3f m", w.leg == 5 ? "ok  " : "FAIL", w.leg, t, worst, low))
        func push(_ name: String, _ target: V2, from: V2, expect: Bool) {
            let w = Walker(world: world, ground: r.ground); w.pos = V3(from.x, r.ground(from), from.y); let d = normalize(target - from); w.yaw = atan2f(d.x, -d.y); w.forward = 1
            var nearest: Float = 99; for _ in 0..<600 { w.update(1 / 60); nearest = min(nearest, length(V2(w.pos.x, w.pos.z) - target)) }
            print(String(format: "  %@ %@: got within %.2f m of its middle", (nearest > 0.35) == expect ? "ok  " : "FAIL", name, nearest))
        }
        for (name, n) in [("palm", "palms"), ("stone post", "stones")] { let p = world.place.first { world.groups[n]!.contains($0.mesh) }!; let c = V2(p.pos.x, p.pos.z); push(name, c, from: c + V2(-3, 2), expect: true) }
        let plane = world.place.first { world.groups["plane"]!.contains($0.mesh) }!; push("seaplane", V2(plane.pos.x, plane.pos.z), from: V2(plane.pos.x + 9, plane.pos.z + 6), expect: true)
        push("open sand", V2(3, -6), from: V2(0, 0), expect: false)
        let j = Walker(world: world, ground: r.ground), y0 = j.pos.y; j.jump = true; var top: Float = 0; for _ in 0..<120 { j.update(1 / 60); top = max(top, j.pos.y - y0) }
        print(String(format: "  %@ jump: %.2f m high, landed %@", top > 0.5 && top < 1.2 && j.onGround ? "ok  " : "FAIL", top, j.onGround ? "yes" : "no"))
    case "movie": walkMovie(r, world: world, scale: 1, to: out.appendingPathComponent("walk.mp4"))
    case "sound":
        let s = Ambience(); s.shore = 0.8; s.forest = 0.7; s.step(wet: false)
        let n = 48_000 * 12; var l = [Float](repeating: 0, count: n), rr = l
        l.withUnsafeMutableBufferPointer { a in rr.withUnsafeMutableBufferPointer { b in s.fill(a.baseAddress!, b.baseAddress!, n) } }
        let peak = max(l.map(abs).max()!, rr.map(abs).max()!), rms = (l.reduce(0) { $0 + $1 * $1 } / Float(n)).squareRoot()
        print(String(format: "  12 seconds of sound: peak %.2f, average level %.3f, bad values %d", peak, rms, l.filter { !$0.isFinite }.count))
    case let other?: fail("Unknown: walk \(other). Use shots, bench, check, movie or sound, or nothing to play.")
    case nil: MainActor.assumeIsolated { runWalkWindow(r, world: world, scale: scale) }
    }
}
