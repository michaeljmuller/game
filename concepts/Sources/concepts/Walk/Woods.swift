import Foundation
import simd
import IslandRules

/// Shows what the rules decide: trees that shudder, fall, break into logs and grow back.
/// The rules know nothing about pictures, and this class decides nothing about the game.
final class Woods {
    enum Noise { case punch, chop, creak, crash, take, swish, metal, stone, dull, sand }
    private struct Stem { var tree: Tree, index: Int, vines: [(Int, Int)], from: Placement, timber: Timber }
    private struct Fall { var angle: Float, speed: Float, toward: Float, limit: Float, still = false }
    private struct Shudder { var clock: Float = 0, size: Float, toward: Float }
    private struct Piece { var pos: V3, vel: V3, axis: V3, spin: Float, turn: Float, size: Float, long: Float, color: V3, life: Float, leaf: Bool }

    private(set) var world: World
    private let r: WalkRenderer, ground: (V2) -> Float, hard: Hard
    private var stems: [Spot: Stem] = [:], cells: [SIMD2<Int32>: [Spot]] = [:]
    private var falls: [Spot: Fall] = [:], shudders: [Spot: Shudder] = [:], fading: [Spot: Float] = [:], stumps: [Spot: Int] = [:], logs: [Int: Int] = [:], pieces: [Piece] = [], dice = RNG(77)
    /// Sounds that started since the last look, and how far away they are.
    var noises: [(Noise, Float)] = []
    /// True after something changed that is worth saving.
    var changed = false
    /// True until the first tree falls. The window explains how to strike until then.
    var standingUntouched: Bool { world.changedTrees.isEmpty && world.count(.log) == 0 }
    var standing: Int { stems.count - world.changedTrees.count }

    init(_ r: WalkRenderer, _ island: BeachWorld) {
        self.r = r; ground = { [unowned r] in r.ground($0) }
        hard = Hard(island, ground: ground); var vines: [Spot: [(Int, Int)]] = [:], list: [Tree] = []; let creeping = island.groups["vines"]!
        for (k, p) in island.place.enumerated() where creeping.contains(p.mesh) && r.placedAt[k] >= 0 { vines[Spot(V2(p.pos.x, p.pos.z)), default: []].append((r.placedAt[k], p.mesh)) }
        for (k, p) in island.place.enumerated() where r.placedAt[k] >= 0 {
            guard let t = island.timber[p.mesh] else { continue }; let at = V2(p.pos.x, p.pos.z), spot = Spot(at); if stems[spot] != nil { continue }
            let tree = Tree(at: at, radius: island.kinds[p.mesh]!.trunk * p.scale, height: t.height * p.scale, cut: t.cut * p.scale, stem: t.stem * p.scale)
            stems[spot] = Stem(tree: tree, index: r.placedAt[k], vines: vines[spot] ?? [], from: p, timber: t); cells[Self.cell(at), default: []].append(spot); list.append(tree)
        }
        world = World(place: "island", trees: list); shade = island.kinds.mapValues(\.canopy)
    }
    private let shade: [Int: Float]
    private static func cell(_ p: V2) -> SIMD2<Int32> { SIMD2(Int32(floorf(p.x / 8)), Int32(floorf(p.y / 8))) }
    private static func along(_ a: Float) -> V2 { V2(cosf(a), sinf(a)) }

    // MARK: What you look at

    /// The tree in front of you, if it is near enough to strike.
    func tree(_ c: Camera) -> Tree? {
        let p = V2(c.eye.x, c.eye.z), look = V2(sinf(c.yaw), -cosf(c.yaw)), k = Self.cell(p); var best: Tree?, near: Float = 99
        for y in -1...1 { for x in -1...1 { for s in cells[k &+ SIMD2(Int32(x), Int32(y))] ?? [] {
            guard let t = stems[s]?.tree, world.fall(s) == nil else { continue }; let d = t.at - p, ahead = dot(d, look), off = abs(d.x * look.y - d.y * look.x), gap = length(d) - t.radius
            if ahead > 0 && off < t.radius + 0.22 && gap < World.armLength && gap < near { near = gap; best = t }
        } } }
        return best
    }
    /// How far a fist can go before it touches something, in metres from the eyes: a tree, something hard, or a person.
    func room(_ c: Camera, people: [V2]) -> Float {
        let p = V2(c.eye.x, c.eye.z), look = V2(sinf(c.yaw), -cosf(c.yaw)), flat = max(0.3, cosf(c.pitch)); var far = hard(c)?.away ?? 9
        if let t = tree(c) { far = min(far, (length(t.at - p) - t.radius) / flat) }
        for o in people { let d = o - p, ahead = dot(d, look), off = abs(d.x * look.y - d.y * look.x); if ahead > 0 && off < 0.28 { far = min(far, (ahead - 0.12) / flat) } }
        return far
    }
    func nearestTree(to p: V2, tall: ClosedRange<Float>) -> Tree? { stems.values.map(\.tree).filter { tall.contains($0.height) }.min { length($0.at - p) < length($1.at - p) } }
    /// The log in front of you, if it is near enough to pick up.
    func item(_ c: Camera) -> Int? {
        let p = V2(c.eye.x, c.eye.z), F = V3(sinf(c.yaw) * cosf(c.pitch), sinf(c.pitch), -cosf(c.yaw) * cosf(c.pitch)); var best: Int?, most: Float = 0.80
        for (id, i) in world.items where World.distance(p, to: i) < World.reach {
            for t: Float in [0.1, 0.5, 0.9] { let q = i.at + i.toward * (i.length * t), v = dot(normalize(V3(q.x, ground(q) + i.radius, q.y) - c.eye), F); if v > most { most = v; best = id } }
        }
        return best
    }

    // MARK: What you do

    @discardableResult func act(_ a: Act) -> [Event] { let e = world.perform(a); for x in e { show(x) }; return e }
    /// Something in front of you that a swing hits but cannot cut.
    func hard(_ c: Camera) -> Hard.Hit? {
        // A swing is wider than a line, so it also looks a little to the sides and below.
        var best: Hard.Hit?
        for (x, y) in [(0, 0), (-0.09, 0), (0.09, 0), (0, -0.10), (0, 0.08)] as [(Float, Float)] {
            let a = c.yaw + x, b = c.pitch + y, F = V3(sinf(a) * cosf(b), sinf(b), -cosf(a) * cosf(b)); var h = hard.first(c.eye, F)
            // The stumps and logs that players made
            var t: Float = 0.1; let limit = h?.away ?? Hard.reach, near = V2(c.eye.x, c.eye.z), logs = world.items.values.filter { World.distance(near, to: $0) < 3 }, k = Self.cell(near); var cut: [Stem] = []
            for v in -1...1 { for u in -1...1 { for s in cells[k &+ SIMD2(Int32(u), Int32(v))] ?? [] where stumps[s] != nil { cut.append(stems[s]!) } } }
            if !logs.isEmpty || !cut.isEmpty { while t < limit {
                let p = c.eye + F * t, q = V2(p.x, p.z)
                if cut.contains(where: { length($0.tree.at - q) < $0.tree.radius * 0.85 && p.y < $0.from.pos.y + $0.tree.cut }) || logs.contains(where: { World.distance(q, to: $0) < $0.radius && p.y < ground(q) + $0.radius * 2 }) { h = Hard.Hit(at: p, normal: V3(0, 1, 0), stuff: .wood, away: t); break }
                t += 0.03
            } }
            if let h, x == 0 && y == 0 { return h }; if let h, h.stuff != .sand, h.away < best?.away ?? 99 { best = h }
        }
        return best
    }
    /// One blow with whatever is in front of you: a tree, something hard, or only air.
    func swing(_ c: Camera, _ tool: Tool) -> (end: Hands.End, events: [Event]) {
        let h = hard(c), t = tree(c); let gap = t.map { length($0.at - V2(c.eye.x, c.eye.z)) - $0.radius }
        if t != nil, h == nil || h!.stuff == .sand || h!.away * cosf(c.pitch) > gap! - 0.05 { return (.bite, strike(c, tool)) }
        guard let h else { return (.miss, []) }
        ear = c.eye; let axe = tool == .axe; noise(h.stuff == .sand ? .sand : !axe && h.stuff != .metal ? .punch : h.stuff == .metal ? .metal : h.stuff == .stone ? .stone : .dull, V2(h.at.x, h.at.z))
        let color: V3; switch h.stuff { case .metal: color = V3(0.75, 0.74, 0.70); case .stone: color = V3(0.38, 0.36, 0.33); case .wood: color = V3(0.30, 0.21, 0.14); case .sand: color = h.at.y < 2.6 ? V3(0.72, 0.64, 0.50) : V3(0.11, 0.075, 0.05) }
        for _ in 0..<(h.stuff == .sand ? 26 : axe ? (h.stuff == .metal ? 5 : 11) : 3) { piece(h.at + h.normal * 0.02, h.normal * dice.range(0.7, 2.6) + V3(dice.range(-1, 1), dice.range(0, 1.4), dice.range(-1, 1)), size: dice.range(0.005, h.stuff == .sand ? 0.022 : 0.014), long: 1.5, color * dice.range(0.8, 1.2), life: 2.5, leaf: false) }
        return (.bounce, [])
    }
    /// The rush of air, at the start of a swing that will meet nothing.
    func swish(_ c: Camera) { if tree(c) == nil && hard(c) == nil { ear = c.eye; noise(.swish, V2(ear.x, ear.z)) } }
    func strike(_ c: Camera, _ tool: Tool) -> [Event] { tree(c).map { act(.strike($0.spot, tool, from: V2(c.eye.x, c.eye.z))) } ?? [] }
    func take(_ c: Camera) -> [Event] { item(c).map { act(.pickUp($0, from: V2(c.eye.x, c.eye.z))) } ?? [] }
    private var ear = V3.zero
    private func noise(_ n: Noise, _ at: V2) { noises.append((n, length(at - V2(ear.x, ear.z)))) }

    private func show(_ e: Event) {
        switch e {
        case let .hit(s, tool, _):
            guard let t = stems[s] else { return }; let from = normalize(V2(ear.x, ear.z) - t.tree.at + V2(1e-4, 0)), axe = tool == .axe
            shudders[s] = Shudder(size: (axe ? 0.0105 : 0.0060) * min(1.6, 9 / t.tree.height), toward: atan2f(-from.y, -from.x)); noise(axe ? .chop : .punch, t.tree.at)
            let y = min(ear.y - 0.12, t.from.pos.y + t.tree.height * 0.6), spot = V3(t.tree.at.x + from.x * t.tree.radius, y, t.tree.at.y + from.y * t.tree.radius)
            for k in 0..<(axe ? 14 : 7) {
                let out = V3(from.x, 0, from.y) * dice.range(0.5, 2.2) + V3(dice.range(-1.3, 1.3), dice.range(-0.2, 1.9), dice.range(-1.3, 1.3))
                piece(spot, out, size: dice.range(0.010, axe ? 0.034 : 0.022), long: dice.range(1.4, 3), k % 3 != 0 && axe ? V3(0.62, 0.43, 0.25) : V3(0.14, 0.095, 0.065), life: 5, leaf: false)
            }
            shed(t, 9, spread: 0.35, from: 0.45)
        case .sore: break
        case let .felled(s, toward):
            guard let t = stems[s] else { return }; shudders[s] = nil
            falls[s] = Fall(angle: 0.02, speed: 0.05 * rate(t), toward: atan2f(toward.y, toward.x), limit: rest(t, toward)); addStump(s, t); noise(.creak, t.tree.at); changed = true
        case let .broke(s, items):
            guard let t = stems[s] else { return }; for i in items { addLog(i, t) }; fading[s] = 1; changed = true
        case let .picked(i, _): if let k = logs.removeValue(forKey: i) { r.giveBack(k) }; noise(.take, V2(ear.x, ear.z)); r.refreshShadows(); changed = true
        case let .sprouted(s): settle(s); changed = true
        case let .regrown(s): settle(s); if let t = stems[s] { r.changeShade(t.tree.at, radius: (shade[t.from.mesh] ?? 0) * t.from.scale, grows: true) }; r.refreshShadows(); changed = true
        }
    }
    private func rate(_ t: Stem) -> Float { (14.7 / t.tree.height).squareRoot() }
    /// How far a tree can fall before its trunk meets the ground, which may slope.
    private func rest(_ t: Stem, _ toward: V2) -> Float {
        let y = t.from.pos.y + t.tree.cut; var a: Float = 1.75
        for k in 1...12 { let s = t.tree.height * 0.92 * Float(k) / 12; a = min(a, .pi / 2 - atan2f(max(ground(t.tree.at + toward * s), -0.3) + t.tree.radius * 0.6 - y, s)) }
        return a
    }

    // MARK: Drawing

    private func put(_ t: Stem, tilt: Float = 0, was: Float = 0, toward: Float = 0, cut: Bool = false, scale: Float = 1, fade: Float = 1) {
        func thing(_ mesh: Int) -> WalkRenderer.Thing { WalkRenderer.Thing(mesh: mesh, pos: t.from.pos, angle: t.from.angle, scale: t.from.scale * scale, shade: t.from.shade, tilt: tilt, toward: toward, cut: cut ? V2(t.timber.cut, t.timber.butt) : .zero, fade: fade) }
        r.show(t.index, thing(t.from.mesh), was: was); for (i, m) in t.vines { r.show(i, thing(m), was: was) }
    }
    private func hide(_ t: Stem) { r.hide(t.index); for (i, _) in t.vines { r.hide(i) } }
    private func addStump(_ s: Spot, _ t: Stem) {
        guard stumps[s] == nil, let i = r.newPlace() else { return }; stumps[s] = i
        r.show(i, WalkRenderer.Thing(mesh: t.timber.stump, pos: t.from.pos, angle: t.from.angle, scale: t.from.scale, shade: t.from.shade))
    }
    private func addLog(_ id: Int, _ t: Stem?) {
        guard logs[id] == nil, let i = world.items[id], let k = r.newPlace() else { return }; logs[id] = k
        let size = Timber.logSizes.indices.min { abs(Timber.logSizes[$0] - i.radius) < abs(Timber.logSizes[$1] - i.radius) }!, R = Timber.logSizes[size], a = i.at, b = i.at + i.toward * i.length
        // It lies on the ground at both ends, or on a hump between them. In water it floats.
        func y(_ p: V2) -> Float { max(ground(p), -R * 0.4) + R * 0.88 }; var y0 = y(a), y1 = y(b); let hump = max(0, y((a + b) / 2) - (y0 + y1) / 2); y0 += hump; y1 += hump
        let sort = t ?? nearest(a), bark = sort?.timber.logs ?? []; guard size < bark.count else { return }
        r.show(k, WalkRenderer.Thing(mesh: bark[size], pos: V3(a.x, y0, a.y), angle: Float(id) * 2.4, shade: Float(id % 17) / 17, tilt: .pi / 2 - atan2f(y1 - y0, i.length), toward: atan2f(i.toward.y, i.toward.x)))
    }
    private func nearest(_ p: V2) -> Stem? { let k = Self.cell(p); var best: Stem?, d: Float = 99; for y in -3...3 { for x in -3...3 { for s in cells[k &+ SIMD2(Int32(x), Int32(y))] ?? [] where world.fall(s) != nil { let e = length(stems[s]!.tree.at - p); if e < d { d = e; best = stems[s] } } } }; return best }
    /// Puts a tree in the state that the rules give, without any movement.
    private func settle(_ s: Spot) {
        guard let t = stems[s] else { return }; let g = world.growth(s); grown[s] = g
        if world.fall(s) == nil { put(t); if let i = stumps.removeValue(forKey: s) { r.giveBack(i) }; grown[s] = nil; return }
        if g > 0 { put(t, scale: max(0.05, powf(g, 0.8))) } else { hide(t) }
        if g < 0.45 { addStump(s, t) } else if let i = stumps.removeValue(forKey: s) { r.giveBack(i) }
    }
    private var grown: [Spot: Float] = [:]

    func update(_ dt: Float, eye: V3) {
        ear = eye; for e in world.advance(dt) { show(e) }
        for (s, var f) in falls {
            guard let t = stems[s], fading[s] == nil else { continue }; let was = f.angle, k = rate(t)
            if !f.still {
                f.speed += k * k * sinf(f.angle) * dt; f.angle += f.speed * dt
                if f.angle >= f.limit {
                    f.angle = f.limit
                    if f.speed > 0.25 { if was < f.limit - 0.001 && f.speed > 0.5 { land(t, f) }; f.speed *= -0.16 } else { f.still = true }
                }
            }
            falls[s] = f; put(t, tilt: f.angle, was: was, toward: f.toward, cut: true)
            if Int(world.clock * 60) % 4 == 0 { r.refreshShadows() }
        }
        for (s, a) in fading {
            // The crown is gone in a moment, and the logs stay.
            guard let t = stems[s] else { continue }; let f = a - dt / 0.8
            if f <= 0 { fading[s] = nil; falls[s] = nil; hide(t); grown[s] = 0; r.refreshShadows() } else { fading[s] = f; if let q = falls[s] { put(t, tilt: q.angle, was: q.angle, toward: q.toward, cut: true, fade: f) } }
        }
        for (s, var q) in shudders {
            guard let t = stems[s], falls[s] == nil else { shudders[s] = nil; continue }; func lean(_ c: Float) -> Float { q.size * sinf(c * 27) * expf(-c * 5.5) }
            let was = lean(q.clock); q.clock += dt; if q.clock > 1.2 { shudders[s] = nil; put(t) } else { shudders[s] = q; put(t, tilt: lean(q.clock), was: was, toward: q.toward) }
        }
        // Growing is slow, so a small step now and then is enough.
        for (s, g) in grown { let n = world.growth(s); if n - g > 0.004 { settle(s) } }
        movePieces(dt)
    }
    private func land(_ t: Stem, _ f: Fall) {
        noise(.crash, t.tree.at + Self.along(f.toward) * t.tree.height * 0.6); r.changeShade(t.tree.at, radius: (shade[t.from.mesh] ?? 0) * t.from.scale, grows: false); r.refreshShadows()
        let D = Self.along(f.toward), wide = t.tree.height * 0.22
        for _ in 0..<min(260, Int(t.tree.height * 16)) {
            let p = t.tree.at + D * (t.tree.height * dice.range(0.45, 1.05)) + V2(-D.y, D.x) * dice.range(-wide, wide)
            piece(V3(p.x, ground(p) + dice.range(0.1, wide), p.y), V3(dice.range(-1.6, 1.6), dice.range(0.8, 3.6), dice.range(-1.6, 1.6)) + V3(D.x, 0, D.y), size: dice.range(0.06, 0.13), long: 1.5, t.timber.leaf * dice.range(0.7, 1.5), life: 9, leaf: true)
        }
        for _ in 0..<60 { let s = dice.range(0.05, 0.8) * t.tree.height, p = t.tree.at + D * s; piece(V3(p.x, ground(p) + 0.05, p.y), V3(dice.range(-1.2, 1.2), dice.range(0.6, 2.4), dice.range(-1.2, 1.2)), size: dice.range(0.01, 0.035), long: 1.6, ground(p) < 2.6 ? V3(0.72, 0.64, 0.50) : V3(0.11, 0.075, 0.05), life: 3, leaf: false) }
    }
    /// Leaves that a blow shakes loose. They drift down.
    private func shed(_ t: Stem, _ n: Int, spread: Float, from low: Float) {
        for _ in 0..<n { let a = dice.next() * 6.283, R = t.tree.height * spread * dice.next().squareRoot(); piece(V3(t.tree.at.x + cosf(a) * R, t.from.pos.y + t.tree.height * dice.range(low, 0.8), t.tree.at.y + sinf(a) * R), .zero, size: dice.range(0.06, 0.12), long: 1.5, t.timber.leaf * dice.range(0.8, 1.6), life: 16, leaf: true) }
    }
    private func piece(_ p: V3, _ v: V3, size: Float, long: Float, _ c: V3, life: Float, leaf: Bool) {
        if pieces.count >= WalkRenderer.maxBits { return }
        pieces.append(Piece(pos: p, vel: v, axis: normalize(V3(dice.range(-0.7, 0.7), 1, dice.range(-0.7, 0.7))), spin: dice.range(-7, 7), turn: dice.next() * 6, size: size, long: long, color: c, life: life * dice.range(0.7, 1.2), leaf: leaf))
    }
    private func movePieces(_ dt: Float) {
        r.bits.removeAll(keepingCapacity: true); if pieces.isEmpty { return }
        for k in pieces.indices {
            var q = pieces[k]; let old = q.pos, floor = ground(V2(q.pos.x, q.pos.z)) + 0.012; q.life -= dt
            if q.pos.y > floor || q.vel.y > 0 {
                q.vel.y -= 9.8 * dt; if q.leaf { q.vel *= 1 - min(1, dt * 6.5); q.vel += V3(sinf(q.turn * 1.3), 0, cosf(q.turn * 1.1)) * (dt * 2.6) + V3(0.8, 0, 0.6) * (dt * 1.2) } else { q.vel *= 1 - dt * 0.6 }
                q.pos += q.vel * dt; q.turn += q.spin * dt; if q.pos.y < floor { q.pos.y = floor; q.vel = .zero; q.axis = normalize(V3(q.axis.x * 0.2, 1, q.axis.z * 0.2)) }
            }
            pieces[k] = q; let s = q.size * min(1, max(0, q.life) * 1.5)
            r.bits.append(WalkRenderer.Bit(at: SIMD4(q.pos, s), old: SIMD4(old, s), turn: SIMD4(q.axis, q.turn), color: SIMD4(q.color, q.long)))
        }
        pieces.removeAll { $0.life <= 0 }
    }

    // MARK: Saving

    static var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Island game/island.json") }
    func save(to url: URL) {
        do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try world.save().write(to: url, options: .atomic); changed = false }
        catch { print("  The game could not be saved: \(error.localizedDescription)") }
    }
    /// False if there is a saved game that cannot be read. That file is kept under another name.
    @discardableResult func load(from url: URL) -> Bool {
        guard let d = try? Data(contentsOf: url) else { return true }
        do { try world.load(d) } catch {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"; let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(f.string(from: Date())).json"); try? FileManager.default.moveItem(at: url, to: aside); print("  The saved game cannot be read, so a new one starts. The old file is now \(aside.path)"); return false
        }
        for s in world.changedTrees {
            guard let t = stems[s], let f = world.fall(s) else { continue }
            if f.broken { r.changeShade(t.tree.at, radius: (shade[t.from.mesh] ?? 0) * t.from.scale, grows: false); settle(s) }
            else { addStump(s, t); let a = rest(t, f.toward); falls[s] = Fall(angle: a, speed: 0, toward: atan2f(f.toward.y, f.toward.x), limit: a, still: true); r.changeShade(t.tree.at, radius: (shade[t.from.mesh] ?? 0) * t.from.scale, grows: false) }
        }
        for id in world.items.keys { addLog(id, nil) }; r.refreshShadows(); return true
    }
}
