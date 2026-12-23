import Foundation
import Metal
import simd

/// How much distant water flickers: the average change in brightness from one frame to the next,
/// as a share of its brightness, while standing still and while walking.
func measureShimmer(_ r: WalkRenderer, scale: Float) {
    let W = 2560, H = 1080, t = r.target(W, H); r.resize(W, H, scale: scale)
    for walking in [false, true] {
        var cam = Camera(eye: V3(-6, max(r.ground(V2(-6, -4)), -1.1) + 1.7, -4), yaw: -1.2, pitch: -0.05)
        let horizon = Float(H) / 2 * (1 - tanf(0.05) / tanf(cam.fov / 2 * .pi / 180)), y0 = Int(horizon) + 4, rows = H * 9 / 100
        var last: [Float] = [], change = 0.0, total = 0.0, spikes = 0, seen = 0
        r.cut()
        for k in 0..<90 {
            if walking { cam.eye.z -= 0.0004 * Float(k > 0 ? 1 : 0); cam.eye.x += 0.0 }
            r.draw(cam, time: 20 + Float(k) / 60, into: t); if k < 50 { continue }
            var px = [Float16](repeating: 0, count: W * rows * 4); t.getBytes(&px, bytesPerRow: W * 8, from: MTLRegionMake2D(0, y0, W, rows), mipmapLevel: 0)
            let l = (0..<W * rows).map { Float(px[$0 * 4]) * 0.23 + Float(px[$0 * 4 + 1]) * 0.69 + Float(px[$0 * 4 + 2]) * 0.08 }
            if !last.isEmpty { for i in l.indices { let d = abs(l[i] - last[i]); change += Double(d); total += Double(l[i]); if d > 0.15 * l[i] { spikes += 1 }; seen += 1 } }
            last = l
        }
        print(String(format: "  distant water, %@: %.2f%% average change per frame, %.3f%% of pixels jump by more than 15%%", walking ? "drifting" : "still", 100 * change / total, 100 * Double(spikes) / Double(seen)))
    }
}

/// Size and fullness of each detail level compared with the closest one, seen from the side.
func compareDetail(_ name: String, _ lods: [Mesh]) -> Bool {
    let N = 72; var first: (w: Float, h: Float, a: Float)?, ok = true, text = ""
    var R: Float = 0; for v in lods[0].v { R = max(R, abs(v.px), abs(v.py), abs(v.pz)) }; R *= 1.3
    for m in lods {
        var g = [Bool](repeating: false, count: N * N)
        for k in stride(from: 0, to: m.i.count, by: 3) {
            let a = m.v[Int(m.i[k])].p, b = m.v[Int(m.i[k + 1])].p - a, c = m.v[Int(m.i[k + 2])].p - a, n = min(40, Int(max(length(b), length(c)) / (R / Float(N))) + 1)
            for i in 0...n { for j in 0...(n - i) { let q = a + b * (Float(i) / Float(n)) + c * (Float(j) / Float(n)), x = Int((q.x / R + 1) / 2 * Float(N)), y = Int(q.y / R * Float(N)); if x >= 0, y >= 0, x < N, y < N { g[y * N + x] = true } } }
        }
        let on = g.indices.filter { g[$0] }, xs = on.map { $0 % N }, ys = on.map { $0 / N }
        let sx = xs.sorted(), sy = ys.sorted(), c = on.count - 1        // ignoring the outermost 1%, so one stray leaf does not count as size
        let s = (w: Float(sx[c * 99 / 100] - sx[c / 100] + 1), h: Float(sy[c * 99 / 100] + 1), a: Float(on.count))
        guard let f = first else { first = s; continue }
        let q = (s.w / f.w, s.h / f.h, s.a / f.a); text += String(format: "  width %.2f height %.2f area %.2f", q.0, q.1, q.2)
        for e in [q.0, q.1, q.2] where abs(e - 1) > 0.09 { ok = false }
    }
    print("  \(ok ? "ok  " : "FAIL") \(name) detail levels vs. closest:\(text)"); return ok
}

let walkLogHeader = "seconds,fps,worst frame ms,gpu ms,worst gpu ms,x,y,z,yaw,pitch,width,height,sharpness"

/// Reads the newest play log, lists the slowest places and draws each again with every stage timed.
func replayLog(_ r: WalkRenderer) {
    let dir = out.appendingPathComponent("logs"), files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".csv") }.sorted()
    guard let name = files.last, let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) else { fail("No play logs yet. Run: concepts walk") }
    let rows = text.split(separator: "\n").dropFirst().map { $0.split(separator: ",").compactMap { Double($0) } }.filter { $0.count == 13 && $0[10] > 64 }
    guard !rows.isEmpty else { fail("\(name) is empty") }
    let fps = rows.map { $0[1] }.sorted(); print(String(format: "  %@: %d seconds, median %.0f frames a second, slowest second %.0f", name, rows.count, fps[fps.count / 2], fps[0]))
    var shown: [V2] = []
    for q in rows.sorted(by: { $0[3] > $1[3] }) where shown.count < 5 {
        let p = V2(Float(q[5]), Float(q[7])); if shown.contains(where: { length($0 - p) < 12 }) { continue }; shown.append(p)
        let W = Int(q[10]), H = Int(q[11]), t = r.target(W, H), cam = Camera(eye: V3(p.x, Float(q[6]), p.y), yaw: Float(q[8]), pitch: Float(q[9])); r.resize(W, H, scale: Float(q[12])); r.cut(); r.profile = true
        for k in 0..<30 { r.draw(cam, time: Float(q[0]) + Float(k) / 60, into: t) }
        r.save(t, out.appendingPathComponent("replay-\(shown.count).png")); print(String(format: "  %d. at %.0f, %.0f: played at %.0f fps, GPU %.1f ms; now %.1f ms", shown.count, p.x, p.y, q[1], q[3], r.timings.suffix(10).reduce(0, +) / 10))
    }
}

/// Redraws the last view in the newest play log, to see what the player is looking at now.
func redrawLatest(_ r: WalkRenderer) {
    let dir = out.appendingPathComponent("logs"), files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".csv") }.sorted()
    guard let name = files.last, let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8), let q = text.split(separator: "\n").dropFirst().map({ $0.split(separator: ",").compactMap { Double($0) } }).last(where: { $0.count == 13 && $0[10] > 64 }) else { fail("No play logs yet. Run: concepts walk") }
    let W = Int(q[10]), H = Int(q[11]), t = r.target(W, H), cam = Camera(eye: V3(Float(q[5]), Float(q[6]), Float(q[7])), yaw: Float(q[8]), pitch: Float(q[9])); r.resize(W, H, scale: Float(q[12])); r.cut()
    for k in 0..<60 { r.life?.update(1 / 60, player: cam.eye); r.draw(cam, time: Float(q[0]) + Float(k) / 60, into: t) }
    r.save(t, out.appendingPathComponent("walk-here.png")); print(String(format: "  %@ at %.0f s: %.1f, %.1f facing %.2f, looking up %.2f", name, q[0], q[5], q[7], q[8], q[9]))
}

/// Takes a close portrait of one animal of each sort.
func portraits(_ r: WalkRenderer) {
    let W = 1000, H = 422, t = r.target(W, H); r.resize(W, H, scale: 1); let away = V3(0, 400, 0); guard let life = r.life else { return }
    for _ in 0..<900 { life.update(1 / 60, player: away) }
    for s in Life.Sort.allCases {
        guard let i = life.all.firstIndex(where: { a in a.sort == s && (s != .crab || Jungle.open(V2(a.pos.x, a.pos.z)) > 3) && a.hidden < 0.1 }) else { continue }
        r.cut()
        for k in 0..<24 {
            life.update(1 / 60, player: away); let a = life.all[i], span: Float = s == .fish ? 7 : s == .crab ? 5.5 : 4.5
            let from = a.pos + normalize(V3(cosf(a.yaw + 1.0), s == .fish ? 1.5 : s == .gull || s == .parrot ? -0.25 : 0.45, -sinf(a.yaw + 1.0))) * a.size * span, d = normalize(a.pos + V3(0, a.size * 0.3, 0) - from)
            r.draw(Camera(eye: from, yaw: atan2f(d.x, -d.z), pitch: asinf(d.y), fov: 32), time: Float(k) / 60, into: t)
        }
        r.save(t, out.appendingPathComponent("animal-\(s).png"))
    }
}
