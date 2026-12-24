import AppKit
import simd
import IslandRules

/// Someone who stands in front of a tree, for tests and pictures.
private func facing(_ t: Tree, _ r: WalkRenderer, from side: Float, gap: Float = 1.0) -> Camera {
    let d = V2(cosf(side), sinf(side)), p = t.at + d * (t.radius + gap); return Camera(eye: V3(p.x, r.ground(p) + 1.7, p.y), yaw: atan2f(-d.x, d.y), pitch: -0.06)
}
/// The nearest tree of a sort to a place, and a side of it with open ground.
private func find(_ woods: Woods, _ world: BeachWorld, _ group: String, near p: V2, tall: ClosedRange<Float> = 0...99) -> Tree {
    let all = world.place.filter { world.groups[group]!.contains($0.mesh) }.compactMap { woods.world.tree(Spot(V2($0.pos.x, $0.pos.z))) }.filter { tall.contains($0.height) }
    return all.min { length($0.at - p) < length($1.at - p) }!
}

/// A tree with open ground around it, and the direction to stand in, so that no other trunk blocks a picture.
private func open(_ woods: Woods, _ world: BeachWorld, near p: V2, tall: ClosedRange<Float>) -> (Tree, Float) {
    let near = world.place.filter { world.timber[$0.mesh] != nil && length(V2($0.pos.x, $0.pos.z) - p) < 110 }.compactMap { woods.world.tree(Spot(V2($0.pos.x, $0.pos.z))) }
    let sorts = Set(world.place.filter { world.groups["trees"]!.contains($0.mesh) }.map { Spot(V2($0.pos.x, $0.pos.z)) })
    var best: (Tree, Float)?, most: Float = -99
    for t in near where sorts.contains(t.spot) && tall.contains(t.height) && length(t.at - p) < 80 {
        let others = near.filter { $0.spot != t.spot && length($0.at - t.at) < 26 }
        for k in 0..<12 {
            let a = Float(k) * .pi / 6, d = V2(cosf(a), sinf(a)), away = -d, side = V2(-away.y, away.x), c = t.at + d * (t.radius + 1), e = t.at + side * 17 + away * 5; var room: Float = 9
            for o in others {
                room = min(room, (length(o.at - c) - o.radius) * 2.5)
                for goal in [t.at, t.at + away * 6, t.at + away * 11] { let l = goal - e, u = max(0, min(0.92, dot(o.at - e, l) / dot(l, l))); room = min(room, length(o.at - e - l * u) - o.radius) }
            }
            if room > most { most = room; best = (t, a) }
        }
    }
    return best!
}

/// Cuts down one tree of each sort, takes the logs, saves, loads, and lets the trees grow back.
func checkWoods(_ r: WalkRenderer, _ world: BeachWorld) -> Bool {
    let woods = Woods(r, world); var ok = true, notes: [String] = [], blows = 0, logs = 0, dt: Float = 1 / 60
    func need(_ good: Bool, _ s: String) { if !good { ok = false; notes.append(s) } }
    var cut: [Tree] = []
    for (group, p) in [("trees", V2(20, -80)), ("palms", V2(10, -13)), ("beach trees", V2(0, -40)), ("fan palms", V2(0, -40))] {
        let t = find(woods, world, group, near: p); cut.append(t); let c = facing(t, r, from: 0.8); need(woods.tree(c) != nil, "cannot reach \(group)"); woods.update(dt, eye: c.eye)
        var felled = false; for _ in 0..<40 where !felled { let e = woods.act(.strike(t.spot, .axe, from: V2(c.eye.x, c.eye.z))); blows += 1; felled = e.contains { if case .felled = $0 { return true }; return false }; for _ in 0..<20 { woods.update(dt, eye: c.eye) } }
        need(felled, "\(group) does not fall")
    }
    for _ in 0..<60 * 12 { woods.update(dt, eye: .zero) }
    logs = woods.world.items.count; need(logs == cut.reduce(0) { $0 + $1.logs }, "wrong number of logs"); need(cut.allSatisfy { woods.world.fall($0.spot)?.broken == true }, "a tree did not break into logs")
    // Every log must be within reach of somebody who looks at it.
    for (id, i) in woods.world.items { let q = i.at + i.toward * (i.length / 2), e = q + V2(1.2, 0), g = V3(e.x, r.ground(e) + 1.7, e.y), d = normalize(V3(q.x, r.ground(q) + i.radius, q.y) - g); need(woods.item(Camera(eye: g, yaw: atan2f(d.x, -d.z), pitch: asinf(d.y))) != nil, "log \(id) cannot be picked up") }
    let some = woods.world.items.keys.sorted().prefix(3); for id in some { let i = woods.world.items[id]!; _ = woods.act(.pickUp(id, from: i.at)) }; need(woods.world.count(.log) == 3, "the pack is wrong")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("island-check-\(ProcessInfo.processInfo.processIdentifier).json"); woods.save(to: file)
    let size = (try? Data(contentsOf: file).count) ?? 0
    // Give everything back, so that the second copy starts with an untouched island.
    dt = 1; for _ in 0..<Int(World.stumpSeconds + World.growSeconds) + 10 { woods.update(dt, eye: .zero) }
    need(woods.world.changedTrees.isEmpty, "trees did not grow back"); let again = Woods(r, world); need(again.load(from: file), "cannot load"); need(again.world.count(.log) == 3 && again.world.items.count == logs - 3 && again.world.changedTrees.count == 4, "the saved game is different")
    try? FileManager.default.removeItem(at: file)
    for _ in 0..<Int(World.stumpSeconds + World.growSeconds) + 10 { again.update(dt, eye: .zero) }
    print(String(format: "  %@ wood: %d trees to cut, 4 cut with %d blows, %d logs, saved in %d bytes, all grown back", ok ? "ok  " : "FAIL", woods.standing, blows, logs, size) + (notes.isEmpty ? "" : ": " + notes.joined(separator: ", "))); return ok
}

/// Someone who looks at the nearest hard surface of an object from close by. Nil if every side is blocked.
private func at(_ p: Placement, _ woods: Woods, _ r: WalkRenderer, want: Hard.Stuff) -> Camera? {
    for gap in stride(from: Float(0.6), to: 9, by: 0.4) { for k in 0..<16 {
        let a = Float(k) * .pi / 8, e = V2(p.pos.x + cosf(a) * gap, p.pos.z + sinf(a) * gap), eye = V3(e.x, r.ground(e) + 1.7, e.y); if r.ground(e) < 0 { continue }
        for pitch: Float in [-0.1, -0.35, -0.6, -0.85] { let c = Camera(eye: eye, yaw: atan2f(-cosf(a), sinf(a)), pitch: pitch); if let h = woods.hard(c), h.stuff == want, h.away > 0.9, woods.tree(c) == nil { return c } }
    } }
    return nil
}
/// Swings at things that cannot be cut, and at nothing.
func checkSwings(_ r: WalkRenderer, _ world: BeachWorld) -> Bool {
    let woods = Woods(r, world); var notes: [String] = [], done: [String] = []
    for (group, want) in [("plane", Hard.Stuff.metal), ("rocks", .stone), ("stones", .stone), ("logs", .wood), ("driftwood", .wood)] {
        guard let c = world.place.lazy.filter({ world.groups[group]!.contains($0.mesh) && $0.pos.y > 0.3 && $0.scale > 0.3 }).prefix(60).compactMap({ at($0, woods, r, want: want) }).first else { notes.append("cannot hit \(group)"); continue }
        let s = woods.swing(c, .axe); if s.end != .bounce || !s.events.isEmpty { notes.append("\(group) does not bounce") } else { done.append(group) }
    }
    let beach = Camera(eye: V3(0, r.ground(V2(0, 6)) + 1.7, 6), yaw: 3.1, pitch: 0), down = Camera(eye: beach.eye, yaw: 3.1, pitch: -1.3)
    if woods.swing(beach, .axe).end != .miss { notes.append("the air is hard") }; if woods.hard(down)?.stuff != .sand { notes.append("the ground is not hard") }
    let t = find(woods, world, "palms", near: V2(10, -13)), c = facing(t, r, from: 0.8); if woods.swing(c, .axe).end != .bite { notes.append("a tree is not cut") }
    while woods.world.fall(t.spot) == nil { _ = woods.act(.strike(t.spot, .axe, from: V2(c.eye.x, c.eye.z))) }; for _ in 0..<600 { woods.update(1 / 60, eye: c.eye) }
    var low = c; low.pitch = -0.75; if woods.hard(low)?.stuff != .wood || woods.swing(low, .axe).end != .bounce { notes.append("the stump does not bounce") }
    let from = Date(); for k in 0..<200 { var q = c; q.yaw = Float(k) * 0.03; _ = woods.hard(q) }; let ms = Date().timeIntervalSince(from) * 5
    for _ in 0..<Int(World.stumpSeconds + World.growSeconds) + 10 { woods.update(1, eye: .zero) }
    print(String(format: "  %@ swings: bounce off %@, stump and sand, miss in the air, %.2f ms each", notes.isEmpty ? "ok  " : "FAIL", done.joined(separator: ", "), ms) + (notes.isEmpty ? "" : ": " + notes.joined(separator: ", "))); return notes.isEmpty
}

/// Pictures of cutting trees: the hand and the axe, a tree that falls, and what stays behind.
func woodPortraits(_ r: WalkRenderer, _ world: BeachWorld) {
    let woods = Woods(r, world), only = Set(args.dropFirst(2)), dt: Float = 1 / 60; var T: Float = 20, hands = Hands()
    func shot(_ name: String, _ c: Camera, hand: Bool = false, _ W: Int = 1280, _ H: Int = 800) {
        if !only.isEmpty && !only.contains(name) { return }
        let t = r.target(W, H); r.resize(W, H, scale: 1); r.cut(); for _ in 0..<14 { r.held = hand ? hands.place(c, 0) : nil; r.draw(c, time: T, into: t) }; r.held = nil; r.save(t, out.appendingPathComponent("wood-\(name).png"))
    }
    func run(_ s: Float, _ c: Camera) { for _ in 0..<Int(s * 60) { T += dt; woods.update(dt, eye: c.eye) } }
    MainActor.assumeIsolated {
        let bar = ToolBar(frame: NSRect(origin: .zero, size: ToolBar.size)); bar.tool = .axe; bar.logs = 3; bar.wantsLayer = true; bar.layer?.backgroundColor = NSColor(red: 0.35, green: 0.45, blue: 0.3, alpha: 1).cgColor
        if let b = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) { bar.cacheDisplay(in: bar.bounds, to: b); try? b.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("wood-bar.png")) }
    }
    let (t, a) = open(woods, world, near: V2(20, -90), tall: 9...17), c = facing(t, r, from: a)
    for tool in [Tool.hands, .axe] {
        hands = Hands(); hands.tool = tool; for _ in 0..<60 { _ = hands.update(dt) }; shot("\(tool)-still", c, hand: true)
        hands.start(); let b = Hands.beat[tool]!; for _ in 0..<Int(b.hit * 0.6 * 60) { _ = hands.update(dt) }; shot("\(tool)-back", c, hand: true)
        while !hands.update(dt) {}; _ = woods.strike(c, tool); run(0.08, c); shot("\(tool)-hit", c, hand: true)
    }
    // The hand up close, against the open beach
    let open = Camera(eye: V3(0, r.ground(V2(0, 6)) + 1.7, 6), yaw: 3.1, pitch: 0)
    for tool in [Tool.hands, .axe] { hands = Hands(); hands.tool = tool; for _ in 0..<60 { _ = hands.update(dt) }; shot("close-\(tool)", open, hand: true, 2400, 1600); hands.start(); while !hands.update(dt) {}; shot("closehit-\(tool)", open, hand: true, 2400, 1600) }
    // A whole punch in twelve steps, on a wide display
    if only.contains("punch") { hands = Hands(); for _ in 0..<60 { _ = hands.update(dt) }; hands.start(); for k in 0..<12 { let t = r.target(2560, 1080); r.resize(2560, 1080, scale: 1); r.cut(); for _ in 0..<14 { r.held = hands.place(open, 0); r.draw(open, time: T, into: t) }; r.held = nil; r.save(t, out.appendingPathComponent("wood-punch\(k).png")); for _ in 0..<13 { _ = hands.update(1 / 240) } } }
    // The hand by itself, from six sides
    for axe in [false, true] { for (k, (a, b)) in [(0.0, 0.0), (4.2, 0.5), (3.14, 0.0), (-1.57, 0.0), (0.6, 0.9), (2.6, 0.7)].enumerated() as EnumeratedSequence<[(Double, Double)]> {
        let name = "turn\(axe ? "axe" : "fist")\(k)"; if !only.contains(name) { continue }; var v = open; v.fov = 34; v.pitch = -0.35
        let F = V3(sinf(v.yaw) * cosf(v.pitch), sinf(v.pitch), -cosf(v.yaw) * cosf(v.pitch)), R = V3(cosf(v.yaw), 0, sinf(v.yaw)), U = cross(R, F)
        // Turned about the fingers first, then tipped towards the viewer
        let spin = simd_float3x3(simd_quatf(angle: Float(b), axis: V3(1, 0, 0)) * simd_quatf(angle: Float(a), axis: V3(0, 1, 0))), turn = simd_float3x3(R, U, -F) * spin, p = v.eye + F * 0.36
        func m(_ o: V3) -> M4 { M4(SIMD4(turn.columns.0, 0), SIMD4(turn.columns.1, 0), SIMD4(turn.columns.2, 0), SIMD4(p - turn * o, 1)) }
        let h = m(Hands.rest), t = m(.zero), q = r.target(700, 700); r.resize(700, 700, scale: 1); r.cut(); for _ in 0..<14 { r.held = WalkRenderer.Held(hand: h, oldHand: h, tool: t, oldTool: t, axe: axe); r.draw(v, time: T, into: q) }; r.held = nil; r.save(q, out.appendingPathComponent("wood-\(name).png"))
    } }
    // A bounce off the plane and a miss, in small steps
    let plane = world.place.filter { world.groups["plane"]!.contains($0.mesh) }.compactMap { at($0, woods, r, want: .metal) }.first ?? c, air = Camera(eye: V3(0, r.ground(V2(0, 6)) + 1.7, 6), yaw: 3.1, pitch: 0)
    for (name, tool, v) in [("bounce", Tool.axe, plane), ("miss", .axe, air), ("punchmiss", .hands, air)] {
        hands = Hands(); hands.tool = tool; for _ in 0..<60 { _ = hands.update(dt) }; hands.start(); while !hands.update(dt) {}; hands.end = woods.swing(v, tool).end; run(dt, v)
        for k in 0..<5 { shot("\(name)\(k)", v, hand: true, 800, 560); for _ in 0..<(k < 3 ? 4 : 10) { _ = hands.update(dt); run(dt, v) } }
    }
    // From the side, far enough to see all of it
    let away = normalize(t.at - V2(c.eye.x, c.eye.z)), side = V2(-away.y, away.x), e = t.at + side * 17 + away * 5, look = t.at + away * 6 - e, wide = Camera(eye: V3(e.x, r.ground(e) + 3.2, e.y), yaw: atan2f(look.x, -look.y), pitch: 0.10, fov: 62)
    shot("before", wide); while woods.world.fall(t.spot) == nil { _ = woods.act(.strike(t.spot, .axe, from: V2(c.eye.x, c.eye.z))) }
    let all = t.fallSeconds - 1.6; for (k, part) in [Float(0.62), 0.12, 0.10].enumerated() { run(all * part, wide); shot("fall\(k)", wide) }
    run(all * 0.16 + 0.35, wide); shot("down", wide); run(2.4, wide); shot("logs", wide)
    let s = t.at - away * 1.7 + side * 0.5, q = t.at + away * 1.4 - s; shot("stump", Camera(eye: V3(s.x, r.ground(s) + 1.7, s.y), yaw: atan2f(q.x, -q.y), pitch: -0.55))
    print("  tree \(t.height) m high, radius \(t.radius), at \(t.at), \(t.logs) logs, falls in \(t.fallSeconds) s")
    for (name, group, p) in [("palm", "palms", V2(10, -13)), ("beach", "beach trees", V2(0, -40)), ("fan", "fan palms", V2(0, -40))] {
        let t = find(woods, world, group, near: p), c = facing(t, r, from: 2.2, gap: 1.2); while woods.world.fall(t.spot) == nil { _ = woods.act(.strike(t.spot, .axe, from: V2(c.eye.x, c.eye.z))) }
        run(t.fallSeconds + 1.2, c); var v = c; v.pitch = -0.5; shot(name, v)
    }
}
