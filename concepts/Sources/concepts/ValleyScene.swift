import Foundation
import simd

/// Landform for the valley: a green floor with a stream, cliffs on both sides, and a gorge
/// at the far end that opens onto red desert. Several functions are repeated in scene.metal.
enum Valley {
    static func center(_ t: Float) -> Float { 10 * sinf(t / 70) + 14 * sinf(t / 190 + 1) }
    static func floorY(_ t: Float) -> Float { 60 - 0.018 * min(t, 1900) }
    static func half(_ t: Float) -> Float { mix(34, 17, smooth(350, 1400, t)) }
    static func streamX(_ t: Float) -> Float { center(t) - 9 + 4 * sinf(t / 23) }
    static func trailX(_ t: Float) -> Float { center(t) + 7 + 3.5 * sinf(t / 31 + 0.5) }
    static let fall = V2(center(172) - 47, -172)            // foot of the waterfall
    static let into = normalize(V2(-0.80, -0.60))           // from the pool towards the cliff
    static let pool = fall - into * 6.5

    static func stream(_ p: V2) -> Float {
        let t = -p.y
        let main = abs(p.x - streamX(t)) - 2.3 - 0.8 * noise(V3(t / 11, 4, 0))
        // Pool under the waterfall and the short channel that joins the stream.
        let end = V2(streamX(150), -150), d = end - pool, k = min(max(dot(p - pool, d) / dot(d, d), 0), 1)
        let side = length(p - pool - d * k + V2(1.6 * sinf(k * 9), 0)) - 1.7
        return min(main, min(side, length(p - pool) - 7.5))
    }
    static func trail(_ p: V2) -> Float { abs(p.x - trailX(-p.y)) }

    static func base(_ p: V2) -> Float {
        let t = -p.y, u = abs(p.x - center(t)) - half(t)
        let n = fbm(V3(p.x / 210, 3, p.y / 210), 6), r = ridged(p / 520 + 2.7, 6)
        let k = max(0, u + 34 * n)
        var wall = 0.24 * min(k, 60) + 125 * smooth(28, 105, k) * (0.65 + 0.8 * r) + 210 * smooth(90, 900, k) * (0.3 + r)
        wall *= 1 - 0.93 * smooth(1500, 2150, t)
        return floorY(t) + wall
    }
    static func biome(_ p: V2) -> Float { smooth(950, 1500, -p.y + 150 * noise(V3(p.x / 90, 1, p.y / 90))) }
    static func mesa(_ p: V2) -> Float {
        var best: Float = 0
        for (c, top, rad) in [(V2(-250, -3300), 430, 210), (V2(210, -3900), 560, 260), (V2(40, -3000), 210, 55), (V2(620, -3500), 400, 200)] as [(V2, Float, Float)] {
            var d = length(p - c); if d > rad * 3 { continue }
            d += 70 * fbm(V3(p.x / 200, 5, p.y / 200), 4)
            best = max(best, top * (0.72 * smooth(rad + 24, rad - 8, d) + 0.28 * smooth(rad + 260, rad + 30, d)))
        }
        return best
    }
    /// The cliff that the waterfall runs over.
    static func bluff(_ p: V2) -> Float {
        let q = p - fall, d = dot(q, into), l = abs(q.x * into.y - q.y * into.x)
        let rough = 2.2 * fbm(V3(p.x / 7, 2, p.y / 7), 4)
        return 46 * smooth(0, 5, d + rough * 0.6) * smooth(58, 26, l + 5 * rough)
    }
    static func shore(_ p: V2, _ h: Float) -> Float {
        let t = -p.y, u = abs(p.x - center(t)) - half(t)
        var y = mix(floorY(t) + 0.25 + 0.012 * max(0, u + 30), h, smooth(-10, 16, u))
        y = max(y, floorY(t) + bluff(p))
        if t > 1500 { y = max(y, floorY(t) + mesa(p)) }
        return y - 1.1 * smooth(2.5, -2.5, stream(p)) * smooth(1500, 1200, t)
    }
    static func detailed(_ p: V2, _ b: Float) -> Float {
        let t = -p.y, s = stream(p), f = floorY(t)
        let lumps = fbm(V3(p.x * 0.3, 8, p.y * 0.3), 5) * 0.34 + fbm(V3(p.x * 1.7, 2, p.y * 1.7), 3) * 0.05
        var y = max(b, f + bluff(p)) + lumps * smooth(0.3, 2.2, trail(p)) * smooth(0, 3, s) - 0.07 * smooth(1.2, 0.4, trail(p))
        if s < 3 {
            let bed = f - 0.95 + 0.30 * fbm(V3(p.x * 0.8, 3, p.y * 0.8), 4)
            y = mix(bed, max(y, f + 0.05), smooth(-1.6, 1.5, s))
        }
        return y
    }
}

// MARK: - Rainforest plants. Each can also be built in its burnt form.

/// Tall tree with a flared base, limbs along the upper trunk, many leaf clumps and hanging vines.
func jungleTree(height H: Float, crown: Float, reach: Float, leaves: Int, leaf: Float, clump: Float, vines: Int, seed: Int, burnt: Bool = false) -> Mesh {
    var r = RNG(seed), m = Mesh(), clumps: [(V3, Float)] = [], hang: [V3] = []
    let wood: Mat = burnt ? .char : .bark, wob = r.next() * 9, bend = r.range(-0.05, 0.05) * H
    func axis(_ t: Float) -> V3 { V3(bend * t * t + 0.25 * sinf(t * 7 + wob), H * t, 0.25 * cosf(t * 6 + wob) - 0.25 * cosf(wob)) }
    let ribs = Float(3 + Int(r.next() * 3)), top: Float = burnt ? r.range(0.62, 0.9) : 0.93
    m.surface(40, 70, wood, 0.55) { u, v in
        let a = u * 2 * .pi, t = v * top
        let flare = expf(-t * 15) * (1.5 + 1.3 * max(0, cosf(a * ribs + wob)))
        let rad = H * 0.017 * (1.08 - t) * (1 + flare) * (1 + 0.10 * noise(V3(cosf(a) * 2, t * H * 0.7, sinf(a) * 2)))
        return axis(t) - V3(0, 0.35 * (1 - v), 0) + V3(cosf(a), 0, -sinf(a)) * rad * (v > 0.985 ? 0.1 : 1)
    }
    let limbs = 11
    for k in 0..<limbs {
        let t = mix(crown, 0.92, (Float(k) + r.next() * 0.7) / Float(limbs)), a = Float(k) * 2.4 + r.range(-0.5, 0.5)
        let L = H * reach * r.range(0.6, 1.15) * mix(1.1, 0.55, (t - crown) / (1 - crown)), d = V3(cosf(a), r.range(0.35, 0.8), sinf(a)), o = axis(t)
        if t > top { continue }
        func at(_ s: Float) -> V3 { o + d * (L * s) + V3(0.10 * L * sinf(s * 5 + wob), -0.22 * L * s * s, 0.10 * L * sinf(s * 4 + a)) }
        let cut: Float = burnt ? r.range(0.35, 1) : 1
        m.tube((0...8).map { at(Float($0) / 8 * cut) }, (0...8).map { H * 0.0062 * (1.08 - Float($0) / 8) }, 8, wood, 0.5)
        for j in 0..<4 {
            let s = (0.42 + 0.19 * Float(j)) * cut, b = a + r.range(-1.5, 1.5), L2 = L * r.range(0.25, 0.5), p = at(s)
            let e = p + V3(cosf(b) * L2, r.range(0.1, 0.8) * L2, sinf(b) * L2)
            if burnt && r.next() < 0.45 { continue }
            m.tube([p, (p + e) / 2 + V3(0, 0.08 * L2, 0), e], [H * 0.0030, H * 0.0022, H * 0.0010], 5, wood, 0.5)
            clumps.append((e, clump * r.range(0.6, 1.35)))
            if r.next() < 0.5 { hang.append((p + e) / 2) }
        }
        clumps.append((at(1), clump * r.range(0.8, 1.3)))
    }
    clumps.append((axis(0.97), clump * 1.2))
    if burnt { return m }
    for k in 0..<leaves {
        let (c, cr) = clumps[k % clumps.count], z = r.range(-0.75, 1), a = r.next() * 6.283, q = (1 - z * z).squareRoot()
        let d = V3(q * cosf(a), z, q * sinf(a)), lump = 0.8 + 0.45 * noise(d * 2.3 + c)
        let p = c + d * V3(1.15, 0.72, 1.15) * (cr * lump * powf(r.next(), 0.36))
        let n = normalize(d * 0.7 + V3(r.range(-0.7, 0.7), 0.7, r.range(-0.7, 0.7)))
        let along = normalize(cross(n, V3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1))) - V3(0, 0.35, 0)), w = normalize(cross(n, along))
        let L = leaf * r.range(0.65, 1.3), W = L * 0.25, s = r.next() * 0.6 + 0.4 * max(0, d.y), mid = p + along * (L * 0.45), tip = p + along * L - V3(0, L * 0.12, 0)
        m.tri(p, mid + w * W + n * (L * 0.05), tip, .leaf, s); m.tri(p, tip, mid - w * W + n * (L * 0.05), .leaf, s)
    }
    for k in 0..<min(vines, hang.count) {
        let o = hang[k], L = min(o.y - 1.5, r.range(2.5, 9)), sw = r.range(-0.5, 0.5)
        if L < 1 { continue }
        func at(_ s: Float) -> V3 { o + V3(sw * sinf(s * 3), -L * s, sw * sinf(s * 2.2)) }
        m.tube((0...10).map { at(Float($0) / 10) }, [Float](repeating: 0.012, count: 11), 4, .bark, 0.4)
        for _ in 0..<Int(L * 34) {
            let p = at(r.next()), a = r.next() * 6.28, d = V3(cosf(a), -0.6, sinf(a)), w = V3(-sinf(a), 0, cosf(a)) * 0.035, l = r.range(0.07, 0.15)
            m.tri(p, p + d * (l * 0.5) + w, p + d * l, .leaf, r.next()); m.tri(p, p + d * l, p + d * (l * 0.5) - w, .leaf, r.next())
        }
    }
    return m
}

/// Feathery frond made of many small leaflets.
private func frond(_ m: inout Mesh, _ r: inout RNG, _ at: (Float) -> V3, _ side: V3, _ L: Float, _ width: Float, _ shade: Float) {
    m.tube((0...6).map { at(Float($0) / 6) }, (0...6).map { 0.006 * L * (1.1 - Float($0) / 6) }, 4, .palmLeaf, 0.9)
    let n = max(18, Int(L * 26))
    for k in 2..<n {
        let t = Float(k) / Float(n), p = at(t), f = normalize(at(min(1, t + 0.02)) - p), len = width * L * powf(1 - t, 0.7) * min(1, t * 5)
        for g: Float in [-1, 1] {
            let d = normalize(side * g + f * 0.35 - V3(0, 0.22, 0)), parts = max(3, Int(len / 0.030))
            for j in 0..<parts {
                let s = (Float(j) + 0.5) / Float(parts), q = p + d * (len * s) - V3(0, len * 0.18 * s * s, 0), l = 0.40 * L / Float(n) * 3.2 * (1 - 0.7 * s)
                let w = d * (len / Float(parts) * 0.42)
                m.tri(q - w, q + w, q + f * l, .palmLeaf, shade); m.tri(q + w, q - w, q - f * l * 0.7, .palmLeaf, shade)
            }
        }
    }
}
func lushFern(size: Float, trunk: Float, count: Int, seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    if trunk > 0 { m.tube((0...14).map { V3(0.12 * sinf(Float($0) * 0.4), trunk * Float($0) / 14 - 0.1, 0) }, (0...14).map { 0.10 + 0.012 * Float($0 % 2) + 0.05 * expf(-Float($0)) }, 10, .palmBark) }
    for f in 0..<count {
        let a = Float(f) * 2.4 + r.range(-0.25, 0.25), out = V3(cosf(a), 0, sinf(a)), L = size * r.range(0.75, 1.1), up = r.range(0.7, 1.35)
        frond(&m, &r, { V3(0.12 * sinf(5.6), trunk, 0) * (trunk > 0 ? 1 : 0) + out * (L * $0) + V3(0, L * (up * $0 - (up + 0.05) * $0 * $0 * 0.95), 0) }, V3(-out.z, 0, out.x), L, 0.21, r.range(0.2, 0.9))
    }
    return m
}
/// Clump of paddle-shaped leaves with bright flower spikes.
func paddlePlant(height H: Float, seed: Int, flowers: Bool) -> Mesh {
    var r = RNG(seed), m = Mesh()
    for f in 0..<11 {
        let a = Float(f) * 2.4 + r.range(-0.4, 0.4), out = V3(cosf(a), 0, sinf(a)), side = V3(-out.z, 0, out.x), L = H * r.range(0.7, 1.1), lean = r.range(0.25, 0.7), s = r.range(0.25, 0.9)
        func at(_ t: Float) -> V3 { out * (L * lean * (0.25 * t + 0.75 * t * t)) + V3(0, L * (t - 0.42 * t * t * t * lean), 0) }
        m.tube((0...6).map { at(Float($0) / 6 * 0.95) }, (0...6).map { 0.022 * (1.1 - Float($0) / 6) }, 6, .palmLeaf, 0.9)
        m.surface(10, 26, .palmLeaf, s) { u, v in
            let g = u * 2 - 1, w = 0.17 * H * powf(sinf(.pi * min(1, 0.04 + v * 0.95)), 0.6)
            return at(0.42 + 0.58 * v) + side * (g * w) + V3(0, abs(g) * w * 0.35 + 0.012 * sinf(v * 90), 0)
        }
    }
    if flowers { for _ in 0..<4 {
        let a = r.next() * 6.28, o = V3(cosf(a) * 0.12, 0, sinf(a) * 0.12) * H, h = H * r.range(0.6, 0.85)
        m.tube([V3(0, 0, 0), o * 0.6 + V3(0, h * 0.6, 0), o + V3(0, h, 0)], [0.012, 0.010, 0.008], 5, .palmLeaf, 0.7)
        for k in 0..<7 {
            let y = h - 0.05 * Float(k), g: Float = k % 2 == 0 ? 1 : -1, b = o + V3(0, y, 0), d = V3(cosf(a + 1) * g, 0.55, sinf(a + 1) * g)
            m.tri(b - V3(0, 0.03, 0), b + V3(0, 0.03, 0), b + d * 0.16, .flower, r.next())
        }
    } }
    return m
}
func meadow(seed: Int, flowers: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    for k in 0..<(150 + flowers) {
        let a = r.next() * 6.28, q = r.next().squareRoot() * 0.55, b = r.next() * 6.28, o = V3(cosf(b) * q, -0.03, sinf(b) * q)
        let bloom = k >= 150, h = bloom ? r.range(0.30, 0.55) : r.range(0.14, 0.42), d = V3(cosf(a), 0, sinf(a)), w = V3(-d.z, 0, d.x) * (bloom ? 0.002 : 0.0042), s = r.next() * 0.30
        func at(_ t: Float) -> V3 { o + d * ((bloom ? 0.1 : 0.45) * h * t * t) + V3(0, h * (t - 0.18 * t * t), 0) }
        for j in 0..<4 { let t0 = Float(j) / 4, t1 = Float(j + 1) / 4; m.quad(at(t0) - w * (1.02 - t0), at(t0) + w * (1.02 - t0), at(t1) + w * (1.02 - t1), at(t1) - w * (1.02 - t1), .grass, s) }
        if bloom { let c = at(1), tone = r.next(); for p in 0..<6 {
            let g = Float(p) * 1.047, e = V3(cosf(g), 0.35, sinf(g)) * 0.032, f = V3(-sinf(g), 0, cosf(g)) * 0.013
            m.tri(c, c + e * 0.6 + f, c + e, .flower, tone); m.tri(c, c + e, c + e * 0.6 - f, .flower, tone)
        } }
    }
    return m
}
func flame(seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    for k in 0..<6 {
        let a = Float(k) * .pi / 6 + r.range(-0.1, 0.1), d = V3(cosf(a), 0, sinf(a)), n = V3(-d.z, 0, d.x), j = r.range(-0.1, 0.1)
        for y in 0..<8 { let v = Float(y) / 8, v1 = Float(y + 1) / 8
            func p(_ x: Float, _ v: Float) -> V3 { d * (x * 0.62) + n * (j + 0.10 * sinf(v * 5 + Float(k))) + V3(0, v * 2, 0) }
            m.quad(p(-1, v), p(1, v), p(1, v1), p(-1, v1), .flame, v)
        }
    }
    return m
}
func charredLog(seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    let L = r.range(5, 11), off = r.next() * 50
    m.surface(28, 90, .char, 0.5) { u, v in
        let a = u * 2 * .pi, rad = (0.30 - 0.12 * v) * (1 + 0.35 * noise(V3(cosf(a) * 2, v * L, sinf(a) * 2) + off)) * min(1, min(v, 1 - v) * 60 + 0.05)
        return V3((v - 0.5) * L, 0.18 + rad * sinf(a), rad * cosf(a) + 0.3 * sinf(v * 4 + off))
    }
    return m
}

// MARK: - Scene

func valleyScene() {
    mark("terrain")
    let land = Terrain(cache: out.appendingPathComponent("cache/valley-v1.bin"), kind: .valley)
    let ground = land.meshes()
    for (k, healed) in [false, true].enumerated() where only == 0 || only == k + 1 {
        mark("objects, \(healed ? "healed" : "burning")")
        var meshes = ground, place = [Placement(mesh: 0, pos: .zero), Placement(mesh: 1, pos: .zero)]
        func add(_ m: [Mesh]) -> Int { meshes += m; return meshes.count - m.count }
        let shapes: [(Float, Float, Float, Int, Float, Float, Int)] = [(24, 0.52, 0.27, 72_000, 0.27, 1.75, 7), (17, 0.38, 0.30, 64_000, 0.21, 1.45, 6), (29, 0.62, 0.25, 72_000, 0.30, 2.0, 9), (13, 0.30, 0.31, 56_000, 0.17, 1.15, 4), (20, 0.33, 0.20, 70_000, 0.19, 1.5, 5), (9, 0.25, 0.34, 44_000, 0.24, 0.95, 0)]
        func tree(_ i: Int, _ burnt: Bool) -> Mesh { let s = shapes[i]; return jungleTree(height: s.0, crown: s.1, reach: s.2, leaves: s.3, leaf: s.4, clump: s.5, vines: s.6, seed: 200 + i, burnt: burnt) }
        let green = add(shapes.indices.map { tree($0, false) }), black = add(shapes.indices.map { tree($0, true) })
        let ferns = add([lushFern(size: 0.9, trunk: 0, count: 17, seed: 1), lushFern(size: 1.3, trunk: 0, count: 19, seed: 2), lushFern(size: 0.6, trunk: 0, count: 13, seed: 3)])
        let treeFerns = add([lushFern(size: 2.4, trunk: 3.4, count: 22, seed: 4), lushFern(size: 2.0, trunk: 2.1, count: 20, seed: 5)])
        let paddles = add([paddlePlant(height: 2.4, seed: 6, flowers: true), paddlePlant(height: 1.6, seed: 7, flowers: true), paddlePlant(height: 3.1, seed: 8, flowers: false)])
        let shrubs = add((0..<3).map { broadleaf(height: 2.2, spread: 0.9, leaves: 12_000, leafSize: 0.13, seed: 300 + $0, flowers: $0 == 0 ? 0.05 : 0) })
        let meadows = add([meadow(seed: 9, flowers: 0), meadow(seed: 10, flowers: 7), meadow(seed: 11, flowers: 0), meadow(seed: 12, flowers: 16)])
        let rocks = add((0..<4).map { boulder(seed: 30 + $0) }), stones = add([stonePost(height: 3.0, seed: 5), stonePost(height: 2.2, seed: 6), stonePost(height: 0.42, seed: 8)])
        let logs = add((0..<3).map { charredLog(seed: 20 + $0) }), flames = add((0..<4).map { flame(seed: 60 + $0) })

        var rng = RNG(4242)
        func put(_ mesh: Int, _ p: V2, _ a: Float, _ s: Float = 1, sink: Float = 0.04, mask: UInt32 = 1) {
            place.append(Placement(mesh: mesh, pos: V3(p.x, land.ground(p) - sink, p.y), angle: a, scale: s, shade: rng.next(), mask: mask))
        }
        let eyeXZ = V2(Valley.trailX(0) - 2.2, 0)
        /// Room for the view down the valley, so the red rock stays in sight.
        func clear(_ p: V2) -> Bool {
            let t = -p.y
            // A second opening looks left to the waterfall.
            let v = Valley.pool - eyeXZ, k = min(max(dot(p - eyeXZ, v) / dot(v, v), 0), 1)
            if length(p - eyeXZ - v * k) < 6 + 12 * k { return true }
            return length(p - eyeXZ) < 13 || (t > 0 && t < 900 && abs(p.x - mix(eyeXZ.x - 4, Valley.center(1400), t / 1400)) < 7.5 + 0.018 * t)
        }
        var count = 0
        for _ in 0..<150_000 {
            let near = rng.next() < 0.30
            let p = near ? V2(rng.range(-110, 130), rng.range(-330, 40)) : V2(rng.range(-800, 800), rng.range(-1750, 60))
            let a = rng.next() * 6.28, s = rng.range(0.6, 1.2), pick = Int(rng.next() * 5.99), chance = rng.next(), t = -p.y
            guard Valley.stream(p) > 2.0, Valley.trail(p) > 2.6 || t < -5, !clear(p), length(p - Valley.pool) > 13, Valley.biome(p) < 0.55 * rng.next() + 0.25 else { continue }
            guard land.slopeUp(p) > 0.60, chance < smooth(-0.45, 0.15, noise(V3(p.x / 26, 5, p.y / 26))) else { continue }
            // The valley floor is open meadow with a few big trees. The forest starts at its sides.
            let u = abs(p.x - Valley.center(t)) - Valley.half(t) + 5 * noise(V3(p.x / 13, 8, p.y / 13))
            if u < -7 && rng.next() > 0.035 { continue }
            if u < 40 && rng.next() > 0.55 { continue }
            // The fire has stayed below the ridge tops.
            let above = land.height(p) - Valley.floorY(t) + 30 * noise(V3(p.x / 60, 9, p.y / 60))
            let burnt = !healed && above < 175 && t < 1300
            if burnt && rng.next() < 0.25 { continue }
            put((burnt ? black : green) + pick, p, a, s, sink: 0.3); count += 1
        }
        for (dx, t, i, a) in [(17, 21, 0, 0.6), (21, 30, 4, 2.0), (-27, 30, 1, 1.0)] as [(Float, Float, Int, Float)] {
            put((healed ? green : black) + i, V2(eyeXZ.x + dx, -t), a, 1, sink: 0.3)
        }
        let mossy: [(V2, Int, Float)] = [(V2(Valley.trailX(34) - 2.6, -34), 0, 0.4), (V2(Valley.trailX(35) + 2.7, -35), 1, 1.0)]
        for (p, i, a) in mossy { put(stones + i, p, a, sink: 0.2) }
        for i in 0..<8 {   // stepping stones across the stream towards the waterfall
            let u = Float(i) / 7, p = V2(mix(Valley.streamX(47) - 3.6, Valley.streamX(47) + 3.6, u), -47 - 0.8 * sinf(u * 5))
            place.append(Placement(mesh: stones + 2, pos: V3(p.x, Valley.floorY(47) - 0.52, p.y), angle: u * 4, scale: 1.25, shade: 0.4))
        }
        for _ in 0..<4200 {
            let p = V2(rng.range(-75, 90), rng.range(-225, 12)), s0 = Valley.stream(p), x = rng.next()
            guard length(p - eyeXZ) > 2.5, s0 < 2.2, s0 > -3.5, x < 0.32 else { continue }
            put(rocks + Int(rng.next() * 3.99), p, rng.next() * 6.28, 0.10 + 0.95 * powf(rng.next(), 4), sink: 0.06)
        }
        if healed {
            for _ in 0..<150_000 {
                let p = V2(rng.range(-95, 115), rng.range(-240, 14)), st = Valley.stream(p), tr = Valley.trail(p), d = length(p - eyeXZ), x = rng.next(), a = rng.next() * 6.28
                guard st > 0.4, tr > 0.9 || p.y > 6, d > 1.6, land.slopeUp(p) > 0.62 else { continue }
                let patch = noise(V3(p.x / 9, 7, p.y / 9)), side = smooth(4, 16, min(abs(p.x - Valley.center(-p.y)), 40))
                if x < 0.62 { if d < 130 { put(meadows + (patch > 0.15 ? (x < 0.25 ? 3 : 1) : (x < 0.4 ? 0 : 2)), p, a, rng.range(0.75, 1.35)) } }
                else if x < 0.62 + 0.10 * (0.35 + side) && tr > 1.3 { put(ferns + Int(rng.next() * 2.99), p, a, rng.range(0.7, 1.2)) }
                else if d > 7, !clear(p) || d > 45, tr > 2 {
                    if x > 0.985 { put(treeFerns + Int(rng.next() * 1.99), p, a, rng.range(0.7, 1.3)) }
                    else if x > 0.965 { put(paddles + Int(rng.next() * 2.99), p, a, rng.range(0.7, 1.25)) }
                    else if x > 0.945 { put(shrubs + Int(rng.next() * 2.99), p, a, rng.range(0.4, 1.2)) }
                }
            }
            for (dx, t, m, s) in [(9.0, 10.5, treeFerns, 0.95), (11.5, 15, treeFerns + 1, 1.2), (-6.0, 9.5, paddles + 1, 0.9), (7.4, 6.4, paddles, 0.8), (-8.5, 13, treeFerns + 1, 1.0), (-3.7, 4.6, ferns + 1, 0.8)] as [(Float, Float, Int, Float)] { put(m, V2(eyeXZ.x + dx, -t), dx, s) }
            // Water lies a little below the banks, so the ground hides it everywhere else.
            var water = Mesh()
            water.surface(4, 400, .water) { u, v in let t = mix(-60, 1350, v); return V3(Valley.center(t) + (u * 2 - 1) * (t < 230 ? 62 : 26), Valley.floorY(t) - 0.38, -t) }
            place.append(Placement(mesh: add([water]), pos: .zero, mask: 2))
            var falls = Mesh()
            let side = V2(-Valley.into.y, Valley.into.x)
            for layer in 0..<3 {
                falls.surface(50, 160, .falls, Float(layer) * 0.3) { u, v in
                    let l = (u * 2 - 1) * mix(1.7, 2.9, v) * (1 - 0.12 * Float(layer)), throwOut = 2.6 * powf(v, 0.6) + 0.35 * Float(layer) + 0.35 * noise(V3(l * 1.2, v * 7, Float(layer)))
                    let q = Valley.fall + side * l + Valley.into * (3.6 - throwOut)
                    return V3(q.x, Valley.floorY(172) - 0.4 + 46.4 * (1 - v), q.y)
                }
            }
            place.append(Placement(mesh: add([falls]), pos: .zero, mask: 2))
        } else {
            for _ in 0..<420 {
                let p = V2(rng.range(-85, 105), rng.range(-230, 10)), tr = Valley.trail(p)
                guard tr > 5.5, length(p - eyeXZ) > 9 else { continue }
                let a = rng.next() * 6.28; if rng.next() < 0.5 { put(logs + Int(rng.next() * 2.99), p, a, rng.range(0.6, 1.2), sink: 0.1) }
                if noise(V3(p.x / 24, 3, p.y / 24)) > 0.16 { for _ in 0..<4 { put(flames + Int(rng.next() * 3.99), p + V2(rng.range(-1.6, 1.6), rng.range(-1.6, 1.6)), rng.next() * 6.28, 0.25 + 1.1 * powf(rng.next(), 2), sink: 0.1, mask: 2) } }
            }
            for _ in 0..<420 {   // the fire front on the slopes
                let p = V2(rng.range(-420, 420), rng.range(-1000, -90)), t = -p.y, h = land.height(p) - Valley.floorY(t)
                guard abs(h - 70 - 45 * noise(V3(p.x / 80, 2, p.y / 80))) < 17, h > 12 else { continue }
                for _ in 0..<4 { put(flames + Int(rng.next() * 3.99), p + V2(rng.range(-9, 9), rng.range(-9, 9)), rng.next() * 6.28, rng.range(2, 6), sink: 0.3, mask: 2) }
            }
            var sparks = Mesh()
            for _ in 0..<700 {
                let p = V3(eyeXZ.x + rng.range(-30, 30), 60 + powf(rng.next(), 1.6) * 16, -rng.range(4, 60)), s = 0.0045 + 0.0002 * -p.z
                sparks.tri(p, p + V3(s, s * 0.4, 0), p + V3(0, s * 1.6, s), .lamp, 1)
            }
            place.append(Placement(mesh: add([sparks]), pos: .zero, mask: 2))
            // One green shoot beside the trail.
            put(ferns + 2, V2(eyeXZ.x - 1.3, -4.4), 0.5, 0.62)
        }
        mark("sending to GPU, \(count) trees")
        let gpu = Renderer()
        gpu.load(meshes: meshes, placements: place)

        var u = Uniforms()
        let eye = V3(eyeXZ.x, land.ground(eyeXZ) + 1.75, 0), fwd = normalize(V3(-0.05, 0.075, -1)), right = normalize(cross(fwd, V3(0, 1, 0)))
        u.eye = v4(eye); u.fwd = v4(fwd, tanf(47 / 2 * .pi / 180)); u.right = v4(right); u.up = v4(cross(right, fwd))
        u.day = 1; u.valley = 1; u.burn = healed ? 0 : 1; u.groundTint = SIMD4(1, 1, 1, 0)
        if healed {
            u.keyDir = v4(normalize(V3(-0.10, 0.88, 0.50))); u.keyColor = SIMD4(2.75, 2.42, 1.90, 0)
            u.zenith = SIMD4(0.026, 0.150, 0.66, 0); u.horizon = SIMD4(0.36, 0.66, 1.0, 0)
            u.exposure = 1.0; u.contrast = 0.19; u.bloom = 0.06
        } else {
            u.keyDir = v4(normalize(V3(-0.24, 0.40, -1))); u.keyColor = SIMD4(2.30, 0.86, 0.26, 0)
            u.zenith = SIMD4(0.27, 0.125, 0.085, 0); u.horizon = SIMD4(0.80, 0.31, 0.095, 0)
            u.lampColor = SIMD4(1.0, 0.36, 0.05, 9); u.exposure = 1.0; u.contrast = 0.18; u.bloom = 0.10
        }
        let name = healed ? "healed" : "burning"
        mark("rendering \(name)")
        let s = gpu.render(u, w: width, h: height, spp: spp, to: out.appendingPathComponent("valley-\(k + 1)-\(name)"))
        print(String(format: "  %d x %d, %d samples: %.1f seconds", width, height, spp, s))
    }
}
