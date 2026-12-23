import Foundation
import simd

/// Animals. Positions and behaviour only, with no Apple-only code; the renderer draws whatever is in `all`.
final class Life {
    enum Sort: Int, CaseIterable { case fish = 0, gull, parrot, wader, butterfly, dragonfly, crab }
    struct Animal {
        var sort: Sort, pos: V3, vel = V3.zero, yaw: Float = 0, pitch: Float = 0, roll: Float = 0
        var phase: Float = 0, active: Float = 1, size: Float, shade: Float
        var home = V3.zero, group = 0, clock: Float = 0, state = 0, hidden: Float = 0
        var oldPos = V3.zero, oldRot = V3.zero, oldPhase: Float = 0
    }
    private struct School { var pos: V2, goal: V2, fright: Float = 0, speed: Float = 0.5 }
    private(set) var all: [Animal] = []
    private var schools: [School] = [], r = RNG(31337), time: Float = 0
    private let ground: (V2) -> Float
    /// Counts for the scripted check.
    private(set) var startled = 0

    init(ground: @escaping (V2) -> Float) {
        self.ground = ground
        for k in 0..<9 {
            let p = seaPoint(); schools.append(School(pos: p, goal: seaPoint())); let big = k % 3 == 2
            for _ in 0..<(big ? 14 : 38) { all.append(Animal(sort: .fish, pos: V3(p.x + r.range(-1, 1), -0.3, p.y + r.range(-1, 1)), phase: r.next() * 6, size: big ? r.range(0.26, 0.42) : r.range(0.10, 0.17), shade: (Float(k % 3) + 0.2 + 0.6 * r.next()) / 3, home: V3(r.range(-1, 1), r.next(), r.range(-1, 1)), group: k)) }
        }
        for k in 0..<15 { let c = V3(r.range(-90, 5), r.range(9, 30), r.range(-190, 20)); all.append(Animal(sort: .gull, pos: c, phase: r.next() * 6, size: r.range(0.55, 0.7), shade: r.next(), home: c, group: k, clock: r.next() * 100)) }
        for k in 0..<12 { let c = V3(r.range(30, 110), r.range(22, 32), r.range(-170, -30)); all.append(Animal(sort: .parrot, pos: c, phase: r.next() * 6, size: r.range(0.42, 0.52), shade: Float(k / 2 % 3) / 3 + 0.1, home: c, group: k / 2, clock: r.next() * 0.6 + Float(k / 2) * 17)) }
        for k in 0..<16 { let p = shorePoint(1.2...3.0); all.append(Animal(sort: .wader, pos: V3(p.x, ground(p), p.y), yaw: r.next() * 6, size: r.range(0.13, 0.17), shade: r.next(), home: V3(p.x, 0, p.y), group: k / 4, clock: r.next() * 3)) }
        for _ in 0..<44 { let p = shorePoint(1.0...9.0); all.append(Animal(sort: .crab, pos: V3(p.x, ground(p), p.y), yaw: r.next() * 6, size: r.range(0.05, 0.12), shade: r.next(), home: V3(p.x, 0, p.y), clock: r.next() * 5)) }
        for _ in 0..<110 { let p = meadowPoint(), y = ground(p); all.append(Animal(sort: .butterfly, pos: V3(p.x, y + 1, p.y), phase: r.next() * 6, size: r.range(0.045, 0.085), shade: r.next(), home: V3(p.x, y, p.y), clock: r.next() * 9)) }
        for _ in 0..<26 { let p = streamPoint(), y = ground(p); all.append(Animal(sort: .dragonfly, pos: V3(p.x, y + 0.6, p.y), phase: r.next() * 6, size: r.range(0.055, 0.08), shade: r.next(), home: V3(p.x, y, p.y), clock: r.next() * 4)) }
        all.sort { $0.sort.rawValue < $1.sort.rawValue }
    }
    private func seaPoint() -> V2 { for _ in 0..<400 { let p = V2(r.range(-75, 5), r.range(-190, 40)), d = Beach.inland(p); if d < -7 && d > -34 && ground(p) < -0.42 { return p } }; return V2(-25, -30) }
    private func shorePoint(_ d: ClosedRange<Float>) -> V2 { for _ in 0..<2000 { let p = V2(r.range(-60, 25), r.range(-190, 50)); if d.contains(Beach.inland(p)) && length(p) > 3 { return p } }; return V2(4, -10) }
    private func meadowPoint() -> V2 { for _ in 0..<2000 { let p = V2(r.range(10, 125), r.range(-185, -40)); if Beach.inland(p) > 22 && Jungle.open(p) < 3 && Beach.trail(p) > 0.8 { return p } }; return V2(38, -128) }
    private func streamPoint() -> V2 { for _ in 0..<2000 { let p = V2(r.range(-5, 130), r.range(-200, -140)); if Jungle.stream(p).d < 2.2 && Beach.inland(p) > 12 { return p } }; return V2(52, -178) }

    func update(_ dt: Float, player: V3) {
        time += dt; let you = V2(player.x, player.z)
        for k in schools.indices {
            var s = schools[k]; let away = s.pos - you, d = length(away)
            if d < 4.5 { if s.fright < 0.1 { startled += 1 }; s.fright = 1; let g = s.pos + away / max(d, 0.1) * 9; if ground(g) < -0.45 { s.goal = g } else { s.goal = seaPoint() } }
            s.fright = max(0, s.fright - dt * 0.45); s.speed += ((0.45 + 3.2 * s.fright) - s.speed) * min(1, dt * 5)
            let to = s.goal - s.pos; if length(to) < 1.5 { s.goal = seaPoint() } else { let n = s.pos + to / length(to) * s.speed * dt; if ground(n) < -0.36 { s.pos = n } else { s.goal = seaPoint() } }
            schools[k] = s
        }
        for i in all.indices {
            var a = all[i]; a.oldPos = a.pos; a.oldRot = V3(a.yaw, a.pitch, a.roll); a.oldPhase = a.phase
            let flat = V2(a.pos.x, a.pos.z), from = flat - you, d = length(from)
            func face(_ v: V3, _ quick: Float) { var t = atan2f(-v.z, v.x) - a.yaw; t -= (t / (2 * .pi)).rounded() * 2 * .pi; a.yaw += t * min(1, dt * quick) }
            func random(_ lo: Float, _ hi: Float) -> Float { r.range(lo, hi) }
            switch a.sort {
            case .fish:
                let s = schools[a.group], spread: Float = (a.size > 0.2 ? 1.8 : 1.1) * (1 + 1.3 * s.fright), w = time * 0.5 + a.home.y * 20
                let slot = s.pos + V2(a.home.x + 0.35 * sinf(w), a.home.z + 0.35 * cosf(w * 0.8 + a.home.x * 5)) * spread, floor = ground(flat)
                let want = V3(slot.x, min(-0.07, max(floor + 0.08, mix(floor, 0, 0.35 + 0.4 * a.home.y))), slot.y) - a.pos
                a.vel += (want * (1.6 + 3 * s.fright) - a.vel) * min(1, dt * 4)
                if length(a.vel) > 0.05 { face(a.vel, 9) }; a.phase += dt * (5 + 9 * length(a.vel))
            case .gull, .parrot:
                // Long lazy loops: flap, then glide.
                a.clock += dt; let p = a.sort == .parrot, T = a.clock * (p ? 0.16 : 0.10), R: Float = p ? 42 : 34, k = Float(a.group) * 1.7
                func at(_ t: Float) -> V3 { a.home * V3(1, 1, 1) + V3(R * sinf(t + k), 3.5 * sinf(t * 1.7 + k), R * 0.8 * sinf(t * 0.83 + k * 2) + 14 * cosf(t * 1.9)) }
                a.pos = at(T); let v = (at(T + 0.02) - at(T)) / 0.02, u = (at(T + 0.06) - at(T + 0.04)) / 0.02
                a.yaw = atan2f(-v.z, v.x); a.pitch = atan2f(v.y, length(V2(v.x, v.z))); a.roll = max(-0.7, min(0.7, (u.x * v.z - u.z * v.x) / max(dot(v, v), 1) * 9))
                let flap: Float = p ? 1 : smooth(-0.1, 0.5, sinf(a.clock * 0.55 + k)); a.active += (flap - a.active) * min(1, dt * 2); a.phase += dt * (p ? 19 : 9 + 3 * a.active)
            case .wader:
                a.clock -= dt; let near = d < 5.5 && a.state != 2
                if near { a.state = 2; a.clock = random(3.2, 4.6); startled += 1; let p = shorePoint(1.0...3.0), q = V2(a.pos.x, a.pos.z); a.home = V3(p.x, 0, p.y); if length(p - q) > 45 || length(p - you) < 9 { let g = q + from / max(d, 0.1) * 16; a.home = V3(g.x, 0, g.y) } }
                if a.state == 2 {
                    let to = V2(a.home.x, a.home.z) - flat, l = length(to), f = ground(flat), high = max(f, 0) + min(2.6, l * 0.35) * 0.9 + 0.02
                    a.vel += (V3(to.x / max(l, 0.1) * min(8, 1 + l * 1.2), (high - a.pos.y) * 2.5, to.y / max(l, 0.1) * min(8, 1 + l * 1.2)) - a.vel) * min(1, dt * 3.5); a.pos += a.vel * dt; a.active = 1; a.phase += dt * 32; face(a.vel, 8)
                    if l < 0.6 || a.clock < -9 { a.state = 0; a.clock = 1; a.vel = .zero }
                } else {
                    // Runs along the edge of the waves, stopping to feed.
                    if a.clock < 0 { a.state = 1 - a.state; a.clock = a.state == 1 ? random(0.6, 2.2) : random(0.8, 3.5); let b = random(0, 6.28), x = Beach.inland(flat); a.vel = V3(cosf(b) + (x > 3 ? -0.8 : x < 0.8 ? 0.9 : 0), 0, sinf(b)) * 1.3 }
                    if a.state == 1 { a.pos += a.vel * dt; face(a.vel, 10); a.phase += dt * 26 }
                    a.pitch = a.state == 0 ? -0.35 * max(0, sinf(time * 7 + a.shade * 20)) : 0; a.active = 0; a.pos.y = max(ground(V2(a.pos.x, a.pos.z)), -0.03)
                }
            case .crab:
                a.clock -= dt; let scared = d < 4.2 && a.hidden < 0.5
                if scared && a.state != 2 { a.state = 2; a.clock = random(0.9, 1.9); startled += 1; let b = atan2f(from.y, from.x) + random(-0.7, 0.7); a.vel = V3(cosf(b), 0, sinf(b)) * random(1.3, 2.1) }
                if a.clock < 0 {
                    switch a.state {
                    case 2: if d < 5 { a.state = 3; a.clock = random(6, 13) } else { a.state = 0; a.clock = random(1, 4) }      // dig in
                    case 3: if d > 4.5 { a.state = 0; a.clock = random(1, 3) } else { a.clock = 2 }
                    case 0: a.state = 1; a.clock = random(0.3, 1.5); let b = random(0, 6.28), back = V3(a.home.x - a.pos.x, 0, a.home.z - a.pos.z) * 0.12; a.vel = V3(cosf(b), 0, sinf(b)) * random(0.2, 0.6) + back
                    default: a.state = 0; a.clock = random(0.8, 5)
                    }
                }
                let moving = a.state == 1 || a.state == 2; a.active = moving ? 1 : 0.06
                if moving { let n = flat + V2(a.vel.x, a.vel.z) * dt, x = Beach.inland(n); if x > 0.3 && x < 13 { a.pos.x = n.x; a.pos.z = n.y }; face(V3(-a.vel.z, 0, a.vel.x), 9); a.phase += dt * (8 + 20 * length(a.vel)) } else { a.phase += dt * 2 }    // sideways, of course
                a.hidden += ((a.state == 3 ? 1 : 0) - a.hidden) * min(1, dt * 5); a.pos.y = ground(V2(a.pos.x, a.pos.z)) - a.hidden * a.size * 1.5
            case .butterfly:
                a.clock += dt; let t = a.clock + a.shade * 50, shy = max(0, 1 - d / 1.6)
                let goal = a.home + V3(2.6 * sinf(t * 0.31) + 0.7 * sinf(t * 1.9), 0.75 + 0.5 * sinf(t * 0.47) + 0.22 * sinf(t * 4.3) + shy, 2.6 * cosf(t * 0.23) + 0.7 * cosf(t * 1.6)) + V3(from.x, 0, from.y) / max(d, 0.1) * shy * 2
                a.vel += ((goal - a.pos) * 1.4 - a.vel) * min(1, dt * 3); a.pos += a.vel * dt; a.pos.y = max(a.pos.y, ground(flat) + 0.15); a.phase += dt * (17 + 7 * sinf(t * 0.9)); if length(a.vel) > 0.05 { face(a.vel, 5) }
            case .dragonfly:
                // Hangs still, then darts.
                a.clock -= dt; if a.clock < 0 || d < 1.4 { a.clock = random(0.7, 3.2); let b = random(0, 6.28), R = random(0.5, 3.2); a.vel = a.home + V3(cosf(b) * R, random(0.35, 1.3), sinf(b) * R) }
                let step = (a.vel - a.pos) * min(1, dt * 5); a.pos += step + V3(0, 0.0015 * sinf(time * 5 + a.shade * 9), 0); a.pos.y = max(a.pos.y, ground(flat) + 0.2); if length(step) > 0.004 { face(step, 12) }; a.phase += dt * 90
            }
            if a.sort == .fish { a.pos += a.vel * dt }
            all[i] = a
        }
    }

    // MARK: Shapes. Forward is +x. The part number tells the shader what moves.

    private enum Part: Int { case body = 0, wing, dark, leg }
    static func mesh(_ s: Sort) -> Mesh {
        var m = Mesh(); func mat(_ p: Part) -> Mat { Mat(rawValue: p.rawValue)! }
        func body(_ L: Float, _ H: Float, _ W: Float, at: V3 = .zero, blunt: Float = 0.6, _ nu: Int = 14, _ nv: Int = 14) {
            m.surface(nu, nv, mat(.body)) { u, v in let k = powf(max(0, sinf(.pi * min(1, 0.02 + powf(v, blunt) * 0.97))), 0.8), b = u * 6.283; return at + V3(L * (0.5 - v), cosf(b) * H * k, sinf(b) * W * k) }
        }
        func both(_ p: Part, _ s: Float, _ a: V3, _ b: V3, _ c: V3) { m.tri(a, b, c, mat(p), s); let f = V3(1, 1, -1); m.tri(a * f, c * f, b * f, mat(p), s) }
        func eye(_ p: V3, _ R: Float) { for z: Float in [-1, 1] { m.surface(6, 4, mat(.dark), 0.1) { u, v in p * V3(1, 1, z) + V3(cosf(u * 6.283) * sinf(v * .pi), cosf(v * .pi), sinf(u * 6.283) * sinf(v * .pi)) * R } } }
        func wing(_ root: Float, _ tip: Float, _ chord: Float, _ sweep: Float) {
            for z: Float in [-1, 1] { m.surface(6, 12, mat(.wing)) { u, v in let c = chord * (1 - 0.72 * powf(v, 1.6)), x = 0.10 - sweep * v * v + 0.12 * sinf(v * 3.1) - c * u; return V3(x, 0.05 + 0.03 * sinf(u * 3.1), z * mix(root, tip, v)) } }
        }
        switch s {
        case .fish:
            body(1, 0.21, 0.085, blunt: 0.62); eye(V3(0.36, 0.05, 0.055), 0.026)
            m.tri(V3(-0.44, 0, 0), V3(-0.70, 0.24, 0), V3(-0.60, 0, 0), mat(.wing)); m.tri(V3(-0.44, 0, 0), V3(-0.60, 0, 0), V3(-0.70, -0.24, 0), mat(.wing))
            m.quad(V3(0.18, 0.18, 0), V3(-0.02, 0.33, 0), V3(-0.28, 0.20, 0), V3(-0.30, 0.08, 0), mat(.wing)); m.tri(V3(0.0, -0.17, 0), V3(-0.22, -0.30, 0), V3(-0.28, -0.10, 0), mat(.wing))
            both(.wing, 0.5, V3(0.16, -0.05, 0.08), V3(0.02, -0.12, 0.20), V3(0.02, -0.02, 0.10))
        case .gull, .parrot, .wader:
            let p = s == .parrot, w = s == .wader
            body(0.92, 0.12, 0.115, blunt: 0.7); body(0.27, 0.085, 0.080, at: V3(w ? 0.43 : 0.45, w ? 0.13 : 0.06, 0), blunt: 0.8, 10, 8); eye(V3(w ? 0.49 : 0.50, w ? 0.155 : 0.085, 0.062), 0.016)
            let b0 = V3(w ? 0.55 : 0.56, w ? 0.12 : 0.05, 0), len: Float = w ? 0.30 : 0.13, drop: Float = p ? 0.09 : 0.02
            for a in 0..<4 { let x = Float(a) * 1.571, y = x + 1.571, R: Float = w ? 0.012 : 0.032; m.tri(b0 + V3(0, cosf(x), sinf(x)) * R, b0 + V3(0, cosf(y), sinf(y)) * R, b0 + V3(len, -drop, 0), mat(.dark), 0.9) }
            let tail: Float = p ? 1.25 : 0.62; m.quad(V3(-0.32, 0.02, -0.06), V3(-0.32, 0.02, 0.06), V3(-tail, 0.0, p ? 0.04 : 0.13), V3(-tail, 0.0, p ? -0.04 : -0.13), mat(.body), 0.2)
            wing(0.05, p ? 0.95 : w ? 0.85 : 1.15, p ? 0.36 : 0.27, p ? 0.32 : 0.36)
            if w { for z: Float in [-1, 1] { m.tube([V3(0.0, -0.06, z * 0.05), V3(-0.05, -0.27, z * 0.055), V3(0.02, -0.50, z * 0.055), V3(0.12, -0.50, z * 0.055)], [0.016, 0.011, 0.010, 0.007], 4, mat(.leg)) } }
        case .butterfly:
            body(0.62, 0.045, 0.045, blunt: 0.8, 6, 8)
            for z: Float in [-1, 1] { for (cx, R, k) in [(0.20, 0.62, 1.0), (-0.24, 0.48, -1.0)] as [(Float, Float, Float)] {
                m.surface(12, 4, mat(.wing), k > 0 ? 0.8 : 0.2) { u, v in let a = mix(-0.75, 1.25, u) * k, e = R * (1 + 0.16 * cosf(a * 2 - 0.8 * k) + (k < 0 ? 0.05 * cosf(u * 30) : 0)); return V3(cx * 0.45 + sinf(a) * e * v * 1.05, 0.01, z * (0.03 + max(0.0, cosf(a * 0.82)) * e * v * 1.25)) } } }
        case .dragonfly:
            m.tube([V3(0.42, 0, 0), V3(0.30, 0.01, 0), V3(0.05, 0.01, 0), V3(-0.10, 0, 0), V3(-0.95, -0.02, 0)], [0.05, 0.075, 0.075, 0.032, 0.020], 7, mat(.body), 0.5, caps: true); eye(V3(0.42, 0.02, 0.045), 0.05)
            for x: Float in [0.20, 0.02] { both(.wing, 0.5, V3(x + 0.03, 0.05, 0.03), V3(x + 0.06, 0.05, 0.82), V3(x - 0.02, 0.05, 0.92)); both(.wing, 0.5, V3(x + 0.03, 0.05, 0.03), V3(x - 0.02, 0.05, 0.92), V3(x - 0.10, 0.05, 0.62)); both(.wing, 0.5, V3(x + 0.03, 0.05, 0.03), V3(x - 0.10, 0.05, 0.62), V3(x - 0.05, 0.05, 0.05)) }
        case .crab:
            m.surface(20, 10, mat(.body)) { u, v in let b = u * 6.283, k = powf(sinf(.pi * v), 0.6); return V3(cosf(b) * 0.40 * k, 0.36 + 0.17 * cosf(v * .pi), sinf(b) * 0.55 * k) }
            for z: Float in [-1, 1] {
                for k in 0..<4 { let x = 0.22 - 0.17 * Float(k), f = (Float(k) - 1.5) * -0.12; m.tube([V3(x, 0.34, z * 0.45), V3(x + f, 0.56, z * 0.80), V3(x + f * 1.8, 0.30, z * 1.05), V3(x + f * 2.2, 0.0, z * 1.14)], [0.055, 0.050, 0.036, 0.012], 5, mat(.leg), 0.1 + 0.25 * Float(k)) }
                m.tube([V3(0.28, 0.34, z * 0.38), V3(0.55, 0.42, z * 0.58), V3(0.72, 0.36, z * 0.40)], [0.05, 0.055, 0.05], 6, mat(.body))
                let big: Float = z > 0 ? 1 : 0.7; m.surface(9, 7, mat(.body), 0.9) { u, v in let b = u * 6.283, k = sinf(.pi * min(1, 0.05 + v * 0.93)); return V3(0.70 + 0.36 * big * v, 0.36 + cosf(b) * 0.10 * k * big, z * (0.40 - 0.18 * v) + sinf(b) * 0.09 * k * big) }
                m.tube([V3(0.34, 0.42, z * 0.14), V3(0.38, 0.60, z * 0.16)], [0.018, 0.016], 5, mat(.leg), 0); m.surface(6, 4, mat(.dark), 0.1) { u, v in V3(0.38, 0.62, z * 0.16) + V3(cosf(u * 6.283) * sinf(v * .pi), cosf(v * .pi), sinf(u * 6.283) * sinf(v * .pi)) * 0.042 }
            }
        }
        return m
    }
}
