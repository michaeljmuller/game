import ImageIO
import UniformTypeIdentifiers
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

/// Prints how the body moves through two steps: forward speed and height of the hips, and the angles of the right leg and arm.
func printGait(_ r: WalkRenderer) {
    let q = r.people[0], away = V3(-90, 0, 0); for _ in 0..<600 { q.update(1 / 60, player: away) }
    func at(_ b: Bone, _ j: Bone) -> V3 { let v = q.bones[b.rawValue] * SIMD4(PersonShape.joint(j), 1); return V3(v.x, v.y, v.z) }
    print("  ms  hips m/s  hips mm  knee  thigh  right ankle m/s  left ankle m/s  arm  forearm"); var lastH = at(.hips, .hips), lastR = at(.footR, .footR), lastL = at(.footL, .footL)
    for k in 0..<66 {
        q.update(1 / 60, player: away); let f = Person.front(q.yaw), F = V3(f.x, 0, f.y), h = at(.hips, .hips), a = at(.thighR, .thighR), b = at(.shinR, .shinR), c = at(.footR, .footR), l = at(.footL, .footL), s = at(.armR, .armR), e = at(.foreR, .foreR), w = at(.handR, .handR)
        func lean(_ u: V3) -> Float { atan2f(dot(u, F), -u.y) * 57.3 }
        if k % 2 == 1 { print(String(format: "%5d %7.2f %8.0f %7.0f %6.0f %10.2f %14.2f %8.0f %6.0f", k * 1000 / 60, dot(h - lastH, F) * 30, (h.y - r.ground(q.pos)) * 1000, lean(b - a) - lean(c - b), lean(b - a), dot(c - lastR, F) * 30, dot(l - lastL, F) * 30, lean(e - s), lean(w - e))); lastH = h; lastR = c; lastL = l }
    }
}

/// Films the man who walks, from beside and a little ahead of him, and saves a moving picture that plays in any browser.
func walkingGif(_ r: WalkRenderer) {
    let W = 480, H = 640, frames = 125, t = r.target(W, H), q = r.people[0], away = V3(-90, 0, 0), url = out.appendingPathComponent("person-walking.gif"), still = out.appendingPathComponent("person-frame.png")
    guard let life = r.life, let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil) else { fail("Cannot write \(url.path)") }
    CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary); r.resize(W, H, scale: 1); r.cut()
    for _ in 0..<240 { for a in r.people { a.update(1 / 60, player: away) } }
    var middle = q.pos, high = r.ground(q.pos)
    for k in -10..<frames {
        for j in 0..<2 {      // 50 steps a second, and every second one is kept
            for a in r.people { a.update(1 / 50, player: away) }; life.update(1 / 50, player: away)
            middle += Person.front(q.yaw) * q.speed / 50; middle += (q.pos - middle) * 0.05; high += (r.ground(q.pos) - high) * 0.04
            let F = Person.front(q.yaw + 0.85 - 0.25 * Float(k) / Float(frames)), eye = V3(middle.x + F.x * 4.6, high + 1.45, middle.y + F.y * 4.6), d = normalize(V3(middle.x, high + 0.96, middle.y) - eye)
            r.draw(Camera(eye: eye, yaw: atan2f(d.x, -d.z), pitch: asinf(d.y), fov: 29), time: 20 + (Float(k) * 2 + Float(j)) / 50, into: t)
        }
        if k < 0 { continue }
        r.save(t, still); guard let s = CGImageSourceCreateWithURL(still as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { fail("Cannot read a frame") }
        CGImageDestinationAddImage(gif, i, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 0.04, kCGImagePropertyGIFDelayTime: 0.04]] as CFDictionary)
    }
    if !CGImageDestinationFinalize(gif) { fail("Cannot write \(url.path)") }; try? FileManager.default.removeItem(at: still); print("  \(url.path)")
}

/// Lets a man turn around several times. His feet must follow his body, and his legs must not cross.
func checkTurning() -> Bool {
    let p = Person(.stroll(from: -6, to: 6, inland: 0), at: .zero, yaw: .pi / 2, seed: 4, gait: Gait(), ground: { _ in 0 }), away = V3(-900, 0, 9000)
    var twist: Float = 0, apart: Float = 9, cross: Float = 9, busy = 0
    for k in 0..<90 * 60 { p.update(1 / 60, player: away); if k < 120 { continue }
        let f = p.figure, X = f.hip[0] - f.hip[1], side = normalize(V3(X.x, 0, X.z)), front = V3(side.z, 0, -side.x); if abs(p.spin) > 0.3 { busy += 1 }
        for i in 0..<2 { let c = p.bones[(i == 0 ? Bone.footR : .footL).rawValue].columns.2, t = V3(c.x, 0, c.z); twist = max(twist, abs(atan2f(dot(t, front), dot(t, side))) * 57.3) }
        apart = min(apart, length(f.ankle[0] - f.ankle[1])); cross = min(cross, dot(f.ankle[0] - f.ankle[1], side)) }
    let ok = twist < 50 && apart > 0.07 && cross > -0.06 && p.turned > 5
    print(String(format: "  %@ turning around: %d turns of %.1f s, a foot points at most %.0f degrees away from the hips, ankles at least %.0f mm apart, legs cross by %.0f mm", ok ? "ok  " : "FAIL", p.turned, Float(busy) / 60 / Float(max(1, p.turned)), twist, apart * 1000, max(0, -cross * 1000))); return ok
}

/// Lets a man walk over each sort of ground, and measures how much his steps differ from each other.
func checkFooting() -> Bool {
    var last: Float = -1, ok = true, text = ""
    for (name, rough) in [("pavement", Footing.pavement), ("beach", Footing.beach), ("forest", Footing.forest), ("loose rock", Footing.rocks)] {
        let p = Person(.stroll(from: -9000, to: 9000, inland: 0), at: .zero, yaw: .pi / 2, seed: 3, gait: Gait(), footing: { _ in rough }, ground: { Footing.bumps($0, rough) }), away = V3(-900, 0, 9000)
        var steps: [Float] = [], old = p.planted, spot: V2?, stretch: Float = 0
        for k in 0..<120 * 60 { p.update(1 / 60, player: away); let now = p.planted
            for i in 0..<2 { if old[i] == nil, let q = now[i] { if let s = spot, k > 300 { steps.append(length(q - s)) }; spot = q } }; old = now
            let f = p.figure; for i in 0..<2 { stretch = max(stretch, abs(length(f.knee[i] - f.ankle[i]) - length(PersonShape.knee - PersonShape.ankle))) } }
        let mid = steps.reduce(0, +) / Float(steps.count), off = (steps.reduce(0) { $0 + ($1 - mid) * ($1 - mid) } / Float(steps.count)).squareRoot() * 1000
        if off <= last || stretch > 0.001 || !off.isFinite { ok = false }; last = off; text += String(format: "%@ %.2f m +- %.0f mm at %.2f m/s, ", name, mid, off, p.speed)
    }
    print("  \(ok ? "ok  " : "FAIL") steps on each ground: " + text.dropLast(2)); return ok
}

/// Lets the people walk for three minutes, and makes sure that planted feet stay still and on the sand, that legs
/// do not stretch, and that nothing is in the way.
func checkPeople(_ r: WalkRenderer, _ world: BeachWorld) -> Bool {
    r.addModel(); let away = V3(-90, 0, 0), all = r.people, w = Walker(world: world, ground: r.ground); var hits: [String: Int] = [:], slide: Float = 0, gap: Float = 0, deep: Float = 0, stretch: Float = 0, hit = 0, low: Float = 9, last = all.map(\.planted), rest: Float = 9, ankles = [V3.zero, .zero]
    for _ in 0..<180 * 60 { for (k, p) in all.enumerated() {
        p.update(1 / 60, player: away); let now = p.planted
        for i in 0..<2 { if let a = now[i], let b = last[k][i] { slide = max(slide, length(a - b)) } }
        let s = p.soles(); for i in 0..<2 where now[i] != nil { gap = max(gap, s[i]) }; deep = max(deep, -s.min()!)
        for (t, h, f) in [(Bone.thighR, Bone.shinR, Bone.footR), (.thighL, .shinL, .footL)] { func at(_ b: Bone, _ j: Bone) -> V3 { let q = p.bones[b.rawValue] * SIMD4(PersonShape.joint(j), 1); return V3(q.x, q.y, q.z) }; stretch = max(stretch, length(at(t, h) - at(h, h)), length(at(h, f) - at(f, f))) }
        // While he walks, some part of the legs must always be on the move, or he seems to stop at each step.
        if k == 0 { let a = [Bone.footR, .footL].map { b -> V3 in let v = p.bones[b.rawValue] * SIMD4(PersonShape.joint(b), 1); return V3(v.x, v.y, v.z) }; if p.speed > 0.97 * p.pace { rest = min(rest, (length(a[0] - ankles[0]) + length(a[1] - ankles[1])) * 60) }; ankles = a }
        last[k] = now; if w.blocked(p.pos) { hit += 1 }
        // No hand, foot, knee or hip may go into anything, not even into something low
        if k == 0 { for b in [Bone.footR, .footL, .shinR, .shinL, .thighR, .thighL, .handR, .handL] { let q = p.bones[b.rawValue] * SIMD4(PersonShape.joint(b), 1); if r.obstacles.contains(V2(q.x, q.z)) { hit += 1; hits[String(format: "%.0f %.0f", q.x, q.z), default: 0] += 1 } } }
        low = min(low, r.ground(p.pos))
    } }
    if !hits.isEmpty { print("       touched at \(hits)") }
    let ok = slide < 0.001 && gap < 0.03 && deep < 0.05 && stretch < 0.01 && hit == 0 && low > 0.02 && all[0].turned > 2 && rest > 0.65
    print(String(format: "  %@ people: planted feet slide %.1f mm, are at most %.0f mm above and %.0f mm in the sand, legs stretch %.1f mm, %d turns, %d moments in the way of something, lowest sand %.2f m, feet never slower than %.2f m/s together", ok ? "ok  " : "FAIL", slide * 1000, gap * 1000, deep * 1000, stretch * 1000, all[0].turned, hit, low, rest)); return ok
}

/// Takes pictures of the person who stands on the beach, and of a whole step of the one who walks.
func peoplePortraits(_ r: WalkRenderer) {
    r.addModel(); let only = Set(args.dropFirst(2)), p = r.people[1], away = V3(-60, 0, 0); guard let life = r.life else { return }
    func shot(_ name: String, _ W: Int, _ H: Int, of q: Person, angle: Float, far: Float, from high: Float, at y: Float, side: Float = 0, fov: Float, move: Bool = false) {
        if !only.isEmpty && !only.contains(name) { return }
        let t = r.target(W, H); r.resize(W, H, scale: 1); r.cut()
        for k in 0..<20 {
            let g = r.ground(q.pos), F = Person.front(q.yaw + angle), S = Person.side(q.yaw), eye = V3(q.pos.x + F.x * far, g + high, q.pos.y + F.y * far), aim = V3(q.pos.x + S.x * side, g + y, q.pos.y + S.y * side), d = normalize(aim - eye)
            for a in r.people { if move { a.update(1 / 60, player: away) } else { a.update(1 / 60, player: eye) } }; life.update(1 / 60, player: away)
            r.draw(Camera(eye: eye, yaw: atan2f(d.x, -d.z), pitch: asinf(d.y), fov: fov), time: 20 + Float(k) / 60, into: t)
        }
        r.save(t, out.appendingPathComponent("person-\(name).png"))
    }
    for _ in 0..<240 { for a in r.people { a.update(1 / 60, player: away) } }
    shot("front", 900, 1500, of: p, angle: 0.25, far: 4, from: 1.5, at: 0.95, fov: 31); shot("back", 900, 1500, of: p, angle: 2.75, far: 4, from: 1.5, at: 0.95, fov: 31); shot("side", 900, 1500, of: p, angle: 1.45, far: 4, from: 1.3, at: 0.95, fov: 31)
    shot("face", 1200, 1200, of: p, angle: 0.30, far: 1.1, from: 1.66, at: 1.68, fov: 21); shot("profile", 1200, 1200, of: p, angle: 1.3, far: 1.1, from: 1.66, at: 1.68, fov: 21)
    shot("nose", 900, 900, of: p, angle: 0.55, far: 1.1, from: 1.62, at: 1.67, fov: 13); shot("nose-low", 900, 900, of: p, angle: -0.15, far: 1.1, from: 1.50, at: 1.66, fov: 13); shot("collar", 900, 900, of: p, angle: 0.3, far: 1.6, from: 1.62, at: 1.47, fov: 13)
    shot("chin", 1000, 1000, of: p, angle: 0.0, far: 1.8, from: 1.5, at: 1.60, fov: 14); shot("chin-side", 1000, 1000, of: p, angle: 0.8, far: 1.8, from: 1.5, at: 1.60, fov: 14)
    shot("hand", 900, 900, of: p, angle: -0.9, far: 1.1, from: 1.15, at: 0.86, side: 0.25, fov: 24); shot("feet", 1200, 800, of: p, angle: 0.5, far: 1.3, from: 0.9, at: 0.06, fov: 24)
    for (n, far) in [(0, Float(6.5)), (1, 7.5), (2, 21), (3, 23)] { shot("far\(n)", 500, 900, of: p, angle: 2.75, far: far, from: 1.6, at: 0.9, fov: 13.5 * 7 / far); shot("far-front\(n)", 500, 900, of: p, angle: 0.3, far: far, from: 1.6, at: 0.9, fov: 13.5 * 7 / far) }
    shot("sleeve", 900, 900, of: p, angle: 0.9, far: 1.6, from: 1.5, at: 1.33, side: 0.12, fov: 22); shot("sleeve-back", 900, 900, of: p, angle: 2.4, far: 1.6, from: 1.5, at: 1.33, side: 0.12, fov: 22)
    shot("pocket", 900, 900, of: p, angle: 0.9, far: 1.6, from: 1.0, at: 0.70, side: 0.1, fov: 20); shot("calves", 900, 900, of: p, angle: 2.5, far: 1.8, from: 0.6, at: 0.32, fov: 22)
    shot("lap", 900, 900, of: p, angle: 0, far: 2.2, from: 1.0, at: 0.78, fov: 20); shot("lap-side", 900, 900, of: p, angle: 0.6, far: 2.2, from: 1.0, at: 0.78, fov: 20); shot("shins", 900, 900, of: p, angle: 1.4, far: 1.8, from: 0.6, at: 0.32, fov: 22)
    shot("seat", 900, 900, of: p, angle: 3.14, far: 2.2, from: 1.0, at: 0.78, fov: 20); shot("seat-side", 900, 900, of: p, angle: 2.2, far: 2.2, from: 1.0, at: 0.78, fov: 20)
    // A punch at his face, from as near as the player can stand
    if only.contains("punch") { for (n, stops) in [false, true].enumerated() {
        let g = r.ground(p.pos), F = Person.front(p.yaw), e = V2(p.pos.x + F.x * 0.58, p.pos.y + F.y * 0.58), c = Camera(eye: V3(e.x, g + 1.7, e.y), yaw: atan2f(-F.x, F.y), pitch: -0.02); var h = Hands()
        for _ in 0..<60 { _ = h.update(1 / 60) }; if stops { h.room = Woods(r, beachWorld(groundMeshes: false)).room(c, people: r.people.map(\.pos)); print("  room \(h.room) m") }
        h.start(); while !h.update(1 / 240) {}; let t = r.target(1600, 1000); r.resize(1600, 1000, scale: 1); r.cut(); for k in 0..<20 { for a in r.people { a.update(1 / 60, player: c.eye) }; r.held = h.place(c, 0); r.draw(c, time: 20 + Float(k) / 60, into: t) }; r.held = nil; r.save(t, out.appendingPathComponent("person-punch\(n).png"))
    } }
    let q = r.people[0]; for k in 0..<6 { shot("step\(k)", 600, 1100, of: q, angle: 1.5, far: 4.5, from: 1.2, at: 0.95, fov: 28, move: true) }
    for k in 0..<2 { shot("seat-walk\(k)", 900, 900, of: q, angle: 2.8, far: 2.4, from: 1.0, at: 0.78, fov: 20, move: true) }
    if only.isEmpty || only.contains(where: { $0.hasPrefix("turn") }) { let n = q.turned; for _ in 0..<7200 where q.turned == n { for a in r.people { a.update(1 / 60, player: away) } }; for k in 0..<10 { shot("turn\(k)", 500, 900, of: q, angle: 1.5 - q.yaw, far: 5, from: 1.4, at: 0.9, fov: 26, move: true) } }
    if only.isEmpty || only.contains("past0") { for _ in 0..<9000 where !(q.pos.y > -16.5 && q.pos.y < -15 && q.turned % 2 == 1) { for a in r.people { a.update(1 / 60, player: away) } }; for k in 0..<4 { shot("past\(k)", 900, 900, of: q, angle: 0.5, far: 6, from: 2.2, at: 0.7, fov: 34, move: true); for _ in 0..<25 { for a in r.people { a.update(1 / 60, player: away) } } } }
    shot("walk", 1600, 1000, of: q, angle: 0.4, far: 7, from: 1.7, at: 1.0, fov: 30, move: true)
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

/// Films the stream from straight above at several places, and measures which way its pattern moves.
/// Whatever stays the same over the whole film, such as pebbles, is taken out first.
func measureCreek(_ r: WalkRenderer) -> Bool {
    let N = 480, t = r.target(N, N), R = 28; r.resize(N, N, scale: 1); var ok = true, places = 0, last: Float = 1e9
    func shot(_ c: Camera, _ T: Float) -> [Float] {
        r.cut(); for k in 0..<12 { r.draw(c, time: T + Float(k - 11) / 2000, into: t) }
        var px = [Float16](repeating: 0, count: N * N * 4); t.getBytes(&px, bytesPerRow: N * 8, from: MTLRegionMake2D(0, 0, N, N), mipmapLevel: 0); return (0..<N * N).map { Float(px[$0 * 4 + 1]) }
    }
    for metres in stride(from: Float(20), to: 170, by: 15) {
        // Find the middle of the stream this far down.
        var best = V2(0, 0), miss: Float = 1e9
        for x in stride(from: Float(-34), to: 132, by: 0.5) { for z in stride(from: Float(-200), to: -140, by: 0.5) { let c = Jungle.course(V2(x, z)), m = abs(c.along - metres) + abs(c.across) * 2; if Jungle.stream(V2(x, z)).d < 0.8, m < miss { miss = m; best = V2(x, z) } } }
        guard miss < 1.5 else { continue }
        let e: Float = 0.5, d = normalize(V2(Jungle.course(best + V2(e, 0)).along - Jungle.course(best - V2(e, 0)).along, Jungle.course(best + V2(0, e)).along - Jungle.course(best - V2(0, e)).along)), y = r.ground(best), side = V2(-d.y, d.x) * 0.7
        let level = abs(r.ground(best + side) - r.ground(best - side)), sag = max(r.ground(best + side), r.ground(best - side)) - y, drop = last - y; last = y
        let cam = Camera(eye: V3(best.x, y + 1.3, best.y), yaw: atan2f(d.x, -d.y), pitch: -1.5), step: Float = 0.05, film = (0..<5).flatMap { [shot(cam, 30 + Float($0) * 1.7), shot(cam, 30 + Float($0) * 1.7 + step)] }, M = 90
        let still = (0..<N * N).map { i in film.reduce(Float(0)) { $0 + $1[i] } / Float(film.count) }, moving = film.map { f in zip(f, still).map { $0 - $1 } }
        var top: (Float, Int, Int) = (-1e9, 0, 0)       // the picture's top is downstream
        for dy in -R...R { for dx in -R...R {
            var sa: Float = 0, sb: Float = 0, ab: Float = 0, aa: Float = 0, bb: Float = 0, n: Float = 0
            for s in 0..<5 { let a = moving[s * 2], b = moving[s * 2 + 1]; for v in stride(from: N / 2 - M, to: N / 2 + M, by: 4) { for u in stride(from: N / 2 - M, to: N / 2 + M, by: 4) { let p = a[v * N + u], q = b[(v + dy) * N + u + dx]; sa += p; sb += q; ab += p * q; aa += p * p; bb += q * q; n += 1 } } }
            let k = (ab - sa * sb / n) / max(1e-9, ((aa - sa * sa / n) * (bb - sb * sb / n)).squareRoot()); if k > top.0 { top = (k, dx, dy) }
        } }
        let scale = 2 * 1.3 * tanf(cam.fov / 2 * .pi / 180) / Float(N) / step, down = Float(-top.2) * scale, across = Float(top.1) * scale, good = down > 0.3 && abs(across) < down * 0.5 && drop > 0 && max(level, abs(sag)) < 0.05
        print(String(format: "  %@ %3.0f m: pattern moves %.2f m/s downstream, %.2f sideways (match %.2f); water drops %.2f m, tilt %.3f, sag %.3f", good ? "ok  " : "FAIL", metres, down, across, top.0, drop > 1e6 ? 0 : drop, level, sag)); ok = ok && good; places += 1
    }
    return ok && places > 5
}

/// Nothing heavy may float. Every stone, log and rock must reach the ground on all sides of its middle, and each
/// separate piece must touch the ground or rest against a piece that does.
func checkStanding(_ world: BeachWorld, ground: (V2) -> Float) {
    for name in ["stones", "logs", "rocks"] {
        var bad = 0, worst: Float = -9, where_ = V2(0, 0), total = 0
        for mesh in world.groups[name]! {
            let m = world.meshes[mesh]; var parent = Array(m.v.indices)
            func root(_ k: Int) -> Int { var k = k; while parent[k] != k { parent[k] = parent[parent[k]]; k = parent[k] }; return k }
            for t in stride(from: 0, to: m.i.count, by: 3) { let a = root(Int(m.i[t])); parent[root(Int(m.i[t + 1]))] = a; parent[root(Int(m.i[t + 2]))] = a }
            var pieces: [Int: [V3]] = [:]; for k in m.v.indices { pieces[root(k), default: []].append(m.v[k].p) }
            // Small extras such as sprouts and fungus are not what holds an object up.
            let big = pieces.values.filter { $0.count > 600 }.map { $0.sorted { $0.y < $1.y } }, box = big.map { q in (q.reduce(q[0]) { simd_min($0, $1) }, q.reduce(q[0]) { simd_max($0, $1) }) }, all = big.flatMap { $0 }.sorted { $0.y < $1.y }
            for p in world.place where p.mesh == mesh {
                let c = cosf(p.angle), s = sinf(p.angle); func gap(_ v: V3) -> Float { let w = V3(v.x * c + v.z * s, v.y, -v.x * s + v.z * c) * p.scale + p.pos; return w.y - ground(V2(w.x, w.z)) }
                var held = big.map { $0.contains { gap($0) < 0 } }, grew = true
                while grew { grew = false; for a in big.indices where !held[a] { if big.indices.contains(where: { held[$0] && all3(box[a].0 .<= box[$0].1) && all3(box[$0].0 .<= box[a].1) }) { held[a] = true; grew = true } } }
                var g: Float = -9; for (sx, sz) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] as [(Float, Float)] { var low: Float = 9; for v in all where v.x * sx > 0 && v.z * sz > 0 { low = min(low, gap(v)); if low < 0 { break } }; g = max(g, low) }
                total += 1; if held.contains(false) || g > 0.03 { bad += 1 }; if g > worst { worst = g; where_ = V2(p.pos.x, p.pos.z) }
            }
        }
        print(String(format: "  %@ standing: %d of %d %@ float; largest gap under one side %.2f m, at %.0f, %.0f", bad == 0 ? "ok  " : "FAIL", bad, total, name, max(0, worst), where_.x, where_.y))
    }
}
private func all3(_ m: SIMDMask<SIMD3<Int32>>) -> Bool { all(m) }

/// How much the picture changes when detail changes. Each view is drawn twice, the second time with every change of
/// detail happening 4% closer, which is about one step at 20 metres. The average color of small blocks is compared.
func measureApproach(_ r: WalkRenderer, views: [(String, Camera)]) {
    let W = 1920, H = 816, B = 12, t = r.target(W, H); r.resize(W, H, scale: 1); var sums = (0.0, 0.0, 0.0)
    for (name, cam) in views {
        func look(_ s: Float) -> [V3] {
            r.detailScale = s; r.cut(); for k in 0..<40 { r.draw(cam, time: 20 + Float(k) / 2000, into: t) }
            var px = [Float16](repeating: 0, count: W * H * 4); t.getBytes(&px, bytesPerRow: W * 8, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0); var o = [V3]()
            for y in 0..<H / B { for x in 0..<W / B { var c = V3.zero; for j in 0..<B { for i in 0..<B { let k = ((y * B + j) * W + x * B + i) * 4; c += V3(Float(px[k]), Float(px[k + 1]), Float(px[k + 2])) } }; o.append(c / Float(B * B)) } }
            do { r.save(t, out.appendingPathComponent("approach-\(name)-\(s == 1 ? "near" : "far").png")) }
            return o
        }
        let a = look(1), b = look(1.04), noise = look(1.04); r.detailScale = 1; var light = 0.0, hue = 0.0, jump = 0, quiet = 0.0
        for k in a.indices {
            let l = max(a[k].sum(), 0.02), m = max(b[k].sum(), 0.02), d = abs(m - l) / l, c = a[k] / l - b[k] / m, h = abs(c.x) + abs(c.y) + abs(c.z)
            light += Double(d); hue += Double(h); if d > 0.06 || h > 0.03 { jump += 1 }; quiet += Double(abs(noise[k].sum() - b[k].sum()) / m)
        }
        let n = Double(a.count) / 100; print(String(format: "  %@: brightness %.2f%%, color %.2f%%, blocks that jump %.2f%% (unchanged picture %.2f%%)", name, light / n, hue / n, Double(jump) / n, quiet / n)); sums.0 += light / n; sums.1 += hue / n; sums.2 += Double(jump) / n
    }
    let n = Double(views.count); print(String(format: "  average: brightness %.2f%%, color %.2f%%, blocks that jump %.2f%%", sums.0 / n, sums.1 / n, sums.2 / n))
}

/// Looks at the same trees from the same direction at growing distance, zoomed so that they fill the picture.
/// Their brightness must stay the same all the way on the sunny side. The shady side may change by a third from 32 m on,
/// because far shadows have less detail. Closer than that, the camera is inside the shade of the tree itself.
func measureTrees(_ r: WalkRenderer, _ world: BeachWorld) -> Bool {
    let sunny = measureTrees(r, world, "sunny side", from: normalize(V3(-0.9, 0.38, 0.35)), start: 0, step: 0.08, all: 0.15), shady = measureTrees(r, world, "shady side", from: normalize(V3(0.75, 0.38, -0.45)), start: 2, step: 0.33, all: 0.35)
    return sunny && shady
}
private func measureTrees(_ r: WalkRenderer, _ world: BeachWorld, _ name: String, from dir: V3, start: Int, step: Float, all: Float) -> Bool {
    let N = 400, t = r.target(N, N), range = world.groups["trees"]!, distances: [Float] = [14, 22, 32, 45, 65, 90, 120, 160, 230, 320, 420]; r.resize(N, N, scale: 1); r.steadyEye = true; defer { r.steadyEye = false }
    var picks: [Placement] = []; for k in range { picks += world.place.filter { $0.mesh == k && length(V2($0.pos.x, $0.pos.z) - V2(35, -110)) < 90 }.sorted { length($0.pos - V3(35, 0, -110)) < length($1.pos - V3(35, 0, -110)) }.prefix(2) }
    var sum = [(l: Float, warm: Float)](repeating: (0, 0), count: distances.count)
    for p in picks {
        let ys = world.meshes[p.mesh].v.map(\.py), H = ys.max()! * p.scale, c = p.pos + V3(0, H * 0.80, 0); var first: (Float, Float)?
        for (i, d) in distances.enumerated() {
            let e = c + dir * d, v = -dir; r.cut()
            for k in 0..<14 { r.draw(Camera(eye: e, yaw: atan2f(v.x, -v.z), pitch: asinf(v.y), fov: 2 * atanf(0.20 * H / d) * 180 / .pi), time: 20 + Float(k) / 2000, into: t) }
            var px = [Float16](repeating: 0, count: N * N * 4); t.getBytes(&px, bytesPerRow: N * 8, from: MTLRegionMake2D(0, 0, N, N), mipmapLevel: 0); var q = V3.zero
            for y in N / 4..<N * 3 / 4 { for x in N / 4..<N * 3 / 4 { let k = (y * N + x) * 4; q += V3(Float(px[k]), Float(px[k + 1]), Float(px[k + 2])) } }
            let l = q.x * 0.23 + q.y * 0.69 + q.z * 0.08, w = q.x / max(q.y, 1e-6); if first == nil { first = (l, w) }; sum[i].l += l / first!.0; sum[i].warm += w / first!.1
        }
    }
    var ok = true, last = sum[start].l / Float(picks.count); let base = last
    for (i, d) in distances.enumerated() where i >= start { let n = Float(picks.count), l = sum[i].l / n, good = abs(l / last - 1) < step && abs(l / base - 1) < all; ok = ok && good; last = l; print(String(format: "  %@ %@, %3.0f m: brightness %.2f, red to green %.2f of the closest view", good ? "ok  " : "FAIL", name, d, l / base, sum[i].warm / n)) }
    return ok
}

/// Measures what each part of the picture costs. At every spot along the walk, all variants are drawn in turn, and the
/// fastest of several frames counts. Work by other programs only ever slows a frame down, so this hides most of it.
func measureCost(_ r: WalkRenderer, _ world: BeachWorld, _ views: [Camera], only: Bool, into t: MTLTexture) {
    let parts = only ? [""] : ["", "shadows", "leaves", "cards", "solid", "fading", "ground", "sea", "corners", "sharpening", "glow", "world"]; var sum = [Double](repeating: 0, count: parts.count)
    for (n, c) in views.enumerated() {
        r.off = []; r.cut(); for k in 0..<6 { r.draw(c, time: Float(n) + Float(k) / 60, into: t) }
        var best = [Double](repeating: 1e9, count: parts.count)
        for round in 0..<5 { for (i, p) in parts.enumerated() {
            r.off = p.isEmpty ? [] : p == "world" ? ["shadows", "leaves", "cards", "solid", "ground", "sea"] : [p]; r.finish(); r.draw(c, time: Float(n) + 0.1 + Float(round) / 60, into: t); r.finish(); best[i] = min(best[i], r.timings.last!)
        } }
        for i in parts.indices { sum[i] += best[i] / Double(views.count) }
    }
    if !only { for n in [4, 10, 15] where n < views.count { r.off = []; r.cut(); r.draw(views[n], time: 1, into: t); r.finish(); print("  spot \(n + 1)"); for l in r.heaviest(world, 8) { print("    " + l) } } }
    r.off = []; print(String(format: "  everything: %.1f ms", sum[0]))
    for (i, p) in parts.enumerated().dropFirst() { print(String(format: "  without %@: %.1f ms (%+.1f)", p, sum[i], sum[i] - sum[0])) }
}
