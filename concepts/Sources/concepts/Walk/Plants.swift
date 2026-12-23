import Foundation
import simd

/// One sort of object: its detail levels, how far each is used, and how it behaves.
struct ObjectKind {
    var lods: [Mesh], ends: [Float]
    var card = false            // a flat picture stands in beyond the last mesh
    var trunk: Float = 0        // radius that stops you, in metres at scale 1
    var solid = false           // stops you wherever its surface is
    var spare = 0               // how many more can appear while the game runs
    var canopy: Float = 0       // radius of the shade it casts on the forest floor
}

/// A branching plant whose detail levels share one skeleton and one set of leaves, so they keep the same outline.
struct Species {
    var height: Float, trunk: Float = 0.018, bare: Float = 0.42, spread: Float = 1.1, rise: ClosedRange<Float> = 0.35...0.95, forks = 4, depth = 3
    var leaves = 30_000, leaf: Float = 0.36, slim: Float = 0.27, clump: Float = 0.115, flowers: Float = 0, pale: Float = 0
    var stems = 1, lean: Float = 0, buttress: Float = 0, vines = 0, seed: Int

    /// share: 1 for every leaf, 0.4 for four in ten, each made larger to cover the same area.
    func mesh(share: Float, shaped: Bool, sides: Int, twigs: Bool = true, vinesOnly: Bool = false) -> Mesh {
        var r = RNG(seed), m = Mesh(), clumps: [(V3, Float)] = []
        let H = height
        func limb(_ a: V3, _ d: V3, _ len: Float, _ rad: Float, _ left: Int) {
            let bend = V3(r.range(-0.25, 0.25), r.range(0, 0.25), r.range(-0.25, 0.25)), b = a + d * (len * 0.5) + bend * len * 0.2, c = a + normalize(d + bend) * len
            if left > 0 || twigs { m.tube([a, b, c], [rad * (left == depth ? 1.25 : 1), rad * 0.8, rad * 0.6], left == 0 ? max(3, sides - 3) : sides, .bark, 0.6) }
            if left == 0 { clumps.append((c, H * clump * r.range(0.65, 1.35))); return }
            if left <= (H < 4 ? 2 : 1) && r.next() < 0.75 { clumps.append((c, H * clump * r.range(0.7, 1.1))) }       // fill the inside of the crown
            let n = left > 1 ? forks : 3, a0 = r.next() * 6.28
            for k in 0..<n {
                let q = a0 + Float(k) / Float(n) * 6.28 + r.range(-0.5, 0.5)
                limb(c, normalize(V3(cosf(q) * spread, r.range(rise.lowerBound, rise.upperBound), sinf(q) * spread)), len * r.range(0.45, 0.76), rad * 0.55, left - 1)
            }
        }
        for s in 0..<stems {
            let a = Float(s) * 2.4 + 0.7, out = V3(cosf(a), 0, sinf(a)) * (stems > 1 ? 0.45 : 0)
            limb(V3(0, -0.3, 0) + out * 0.4, normalize(V3(lean, 1, lean * 0.4) + out), H * bare * r.range(0.9, 1.1), H * trunk, depth)
        }
        if vinesOnly { return climbers(m, clumps, full: shaped) }
        if buttress > 0 {
            // Tall thin roots that brace the trunk of a very large tree.
            for k in 0..<7 {
                let a = Float(k) * 0.898 + r.range(-0.2, 0.2), d = V3(cosf(a), 0, sinf(a)), w = V3(-d.z, 0, d.x), L = buttress * r.range(0.75, 1.3), top = L * r.range(1.0, 1.6), R = H * trunk
                m.surface(shaped ? 14 : 6, 3, .bark, 0.6) { u, v in
                    let t = u * 2 - 1, side: Float = t < 0 ? -1 : 1, e = 1 - abs(t), x = L * e + R * 0.5, y = top * powf(1 - e, 2.2) + 0.05
                    return d * x + w * (side * 0.13 * (1 - v * 0.4) * (0.3 + 1 - e) + 0.25 * sinf(e * 3 + a) * e) + V3(0, y * v - 0.4 * (1 - v), 0)
                }
            }
        }
        for _ in 0..<(twigs || H > 25 ? vines : 0) {
            let (c, _) = clumps[Int(r.next() * Float(clumps.count - 1))], len = c.y * r.range(0.45, 0.93), sway = V3(r.range(-0.5, 0.5), 0, r.range(-0.5, 0.5)), n = shaped ? 9 : 4
            m.tube((0...n).map { let t = Float($0) / Float(n); return c + sway * sinf(t * 3) - V3(0, len * t, 0) }, (0...n).map { _ in 0.022 }, 3, .bark, 0.4)
            var q = RNG(seed &* 7_001 &+ Int(len * 1000))       // leaves have their own dice, so every level puts them in the same places
            do { for k in 0..<Int(len * 5) { let t = q.next(), a = q.next() * 6.28; if !shaped && k % 2 == 1 { continue }; let o = c + sway * sinf(t * 3) - V3(0, len * t, 0), d = normalize(V3(cosf(a), -0.7, sinf(a))), w = V3(-sinf(a), 0, cosf(a)), s = 0.3 + 0.1 * Float(k % 5)
                m.picture(from: o, along: d, across: w, size: shaped ? 0.17 : 0.24, normal: V3(cosf(a) * 0.5, 0.8, sinf(a) * 0.5), .leafOne, s, curved: false) } }
        }
        // Dress the crown with pictures of leafy twigs. Fewer and larger ones cover the same area from farther away.
        let grow = share >= 1 ? 1 : powf(share, share < 0.5 ? -0.26 : -0.5) * 1.02, twig: Mat = slim < 0.22 ? .sprigSlim : seed % 3 == 0 ? .sprigLobed : .sprig
        for k in 0..<leaves / 8 {
            var q = RNG(seed &* 1_000_003 &+ k)                       // each twig keeps its own place at every level
            if q.next() >= share { continue }
            let (c, cr) = clumps[k % clumps.count], z = q.range(-1, 1), a = q.next() * 6.283, e = (1 - z * z).squareRoot(), d = V3(e * cosf(a), z, e * sinf(a))
            let S0 = leaf * 2.7 * q.range(0.75, 1.25), S = S0 * grow, along = normalize(d + V3(q.range(-0.7, 0.7), q.range(-0.65, 0.35), q.range(-0.7, 0.7))), face = V3(q.range(-0.7, 0.7), 0.9, q.range(-0.7, 0.7)) + d * 0.5
            let w = normalize(cross(along, face)), mid = c + d * V3(1.12, 0.72, 1.12) * (cr * powf(q.next(), 0.30)) - d * ((S - S0) * 0.12)
            let mt: Mat = q.next() < flowers * 2 ? .sprigFlower : twig, s = min(1, 0.275 + (q.next() - 0.5) * 0.55 * share.squareRoot() + 0.45 * max(0, d.y) + pale)       // larger twigs differ less, so the crown keeps its contrast
            m.picture(from: mid - along * (S * 0.5), along: along, across: w, size: S, normal: normalize(d * 0.8 + V3(0, 0.45, 0) + face * 0.15), mt, s, curved: shaped)
        }
        return m
    }
    /// Vines for one tree: some climb the trunk, some hang from the branches, and woody ones loop between limbs.
    /// They are separate objects from the tree, so they can be gathered on their own.
    private func climbers(_ tree: Mesh, _ clumps: [(V3, Float)], full: Bool) -> Mesh {
        var r = RNG(seed + 5000), m = Mesh()
        let H = height
        // Leaves have their own dice, and the far version keeps every third one, larger, in the same place.
        var q = RNG(seed + 9000)
        func leaf(_ o: V3, _ a: Float, _ size: Float, _ s: Float, _ k: Int) {
            let droop = q.range(-0.9, -0.2); if !full && k % 3 != 0 { return }
            let d = normalize(V3(cosf(a), droop, sinf(a))), w = V3(-sinf(a), 0, cosf(a)), L = size * (full ? 1 : 1.7), n = V3(cosf(a) * 0.5, 0.8, sinf(a) * 0.5)
            m.picture(from: o, along: d, across: w, size: L, normal: n, .leafOne, s, curved: false)
        }
        // The first tube of the tree is its trunk: three rings of points.
        let sides = 9, rings = (0..<3).map { k -> (V3, Float) in let p = (0..<sides).map { tree.v[k * sides + $0].p }, c = p.reduce(V3.zero, +) / Float(sides); return (c, length(p[0] - c)) }
        func trunkAt(_ t: Float) -> (V3, Float) { let g = t * 2, i = min(1, Int(g)), f = g - Float(i); return (rings[i].0 + (rings[i + 1].0 - rings[i].0) * f, mix(rings[i].1, rings[i + 1].1, f)) }
        for k in 0..<4 {
            let a0 = Float(k) * 1.6 + r.next(), turns = r.range(0.5, 2.2) * (k % 2 == 0 ? 1 : -1), top = r.range(0.55, 1), n = full ? 26 : 9, thick = r.range(0.012, 0.030)
            func at(_ t: Float) -> V3 { let (c, R) = trunkAt(t * top), a = a0 + turns * t * 5 + 0.4 * sinf(t * 11); return c + V3(cosf(a), 0, sinf(a)) * (R + thick * 0.6) }
            m.tube((0...n).map { at(Float($0) / Float(n)) }, (0...n).map { _ in thick }, full ? 5 : 3, .bark, 0.5)
            for j in 0..<95 { let t = q.next(), p = at(t), c = trunkAt(t * top).0; leaf(p, atan2f(p.z - c.z, p.x - c.x) + q.range(-1.2, 1.2), q.range(0.09, 0.20) * min(1, 18 / H), q.range(0.1, 0.8), j) }
        }
        for k in 0..<13 {
            let c = clumps[Int(r.next() * Float(clumps.count - 1))].0, end = r.range(0.3, 2.6), len = c.y - end; if len < 1 { continue }
            let sway = V3(r.range(-0.35, 0.35), 0, r.range(-0.35, 0.35)), n = full ? 10 : 4, leafy = k % 3 != 0, ph = r.next() * 6
            func at(_ t: Float) -> V3 { c + sway * sinf(t * 3 + ph) * t - V3(0, len * t, 0) }
            m.tube((0...n).map { at(Float($0) / Float(n)) }, (0...n).map { (leafy ? 0.011 : 0.022) * (1.1 - 0.5 * Float($0) / Float(n)) }, full ? 4 : 3, .bark, 0.4)
            if leafy { for j in 0..<Int(len * 13) { leaf(at(powf(q.next(), 0.8)), q.next() * 6.28, q.range(0.08, 0.18), q.range(0.15, 0.95), j) } }
        }
        for _ in 0..<5 {
            // Thick woody loops slung from limb to limb.
            let a = clumps[Int(r.next() * Float(clumps.count - 1))].0, b = clumps[Int(r.next() * Float(clumps.count - 1))].0, sag = min(min(a.y, b.y) - 1.9, r.range(1.2, 5)); if length(a - b) < 1.5 || sag < 0.6 { continue }
            let n = full ? 18 : 7, R = r.range(0.020, 0.045)
            m.tube((0...n).map { let t = Float($0) / Float(n); return a + (b - a) * t - V3(0, sag * 4 * t * (1 - t), 0) + V3(0.10 * sinf(t * 13), 0, 0.10 * cosf(t * 11)) }, (0...n).map { _ in R }, full ? 6 : 3, .bark, 0.5)
        }
        return m
    }
    func vineKind() -> ObjectKind { ObjectKind(lods: [mesh(share: 1, shaped: true, sides: 9, vinesOnly: true), mesh(share: 1, shaped: false, sides: 9, vinesOnly: true)], ends: [20, 92]) }
    func kind(_ ends: [Float], card: Bool, solid: Bool = true) -> ObjectKind {
        ObjectKind(lods: [mesh(share: 1, shaped: true, sides: 9), mesh(share: height < 6 ? 0.85 : 0.80, shaped: false, sides: 6), mesh(share: height < 6 ? 0.68 : 0.56, shaped: false, sides: 4, twigs: height > 25)] + (height < 6 ? [mesh(share: 0.42, shaped: false, sides: 3)] : []), ends: ends, card: card, trunk: solid ? height * trunk * 1.25 + 0.03 : 0, canopy: card ? height * 0.42 : 0)
    }
}
