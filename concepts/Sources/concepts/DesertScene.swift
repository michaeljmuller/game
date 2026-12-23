import Foundation
import simd

/// Landform for the desert: a pool among red buttes, a slot canyon on the right and the
/// snowy peak far away. The pool surface is at height 0.
enum Desert {
    static let pool = V2(-7, -27)
    static func poolEdge(_ p: V2) -> Float {     // negative inside the water
        let q = (p - pool) / V2(20, 18.5)
        return (length(q) - 1 + 0.16 * noise(V3(p.x / 8, 1, p.y / 8)) + 0.05 * noise(V3(p.x / 2.3, 4, p.y / 2.3))) * 19
    }
    /// Stepped cliff outline: steep bands of hard rock with sloping ledges between them. s is metres inward.
    static func steps(_ s: Float) -> Float {
        (17 * smooth(0, 1.5, s) + 4 * smooth(1.5, 6, s) + 22 * smooth(6, 7.8, s) + 5 * smooth(7.8, 15, s) + 11 * smooth(15, 16.6, s)) / 59
    }
    static func ragged(_ p: V2, _ size: Float) -> Float {
        fbm(V3(p.x / size, 5, p.y / size), 5) * size * 0.42 + 1.5 * noise(V3(p.x / 5.5, 2, p.y / 5.5)) + 0.5 * noise(V3(p.x / 1.7, 8, p.y / 1.7))
    }
    static let buttes: [(c: V2, r: Float, h: Float)] = [
        (V2(-105, -640), 50, 165), (V2(42, -800), 78, 215), (V2(-28, -560), 10, 96), (V2(-330, -760), 90, 140), (V2(-255, -470), 26, 70),
        (V2(620, -1900), 300, 330), (V2(-820, -2100), 360, 330), (V2(-150, -2900), 330, 420), (V2(1500, -3000), 600, 420), (V2(-1900, -3100), 500, 400), (V2(420, -3900), 420, 480)]

    /// The canyon's centre line leads away from the pool, then bends out of view.
    static func slot(_ p: V2) -> (d: Float, along: Float) {
        let o = V2(35, -84), dir = normalize(V2(0.42, -0.91)), q = p - o
        let along = dot(q, dir), across = q.x * -dir.y + q.y * dir.x
        return (abs(across - 3.2 * sinf(along * 0.10) - 0.012 * powf(max(0, along - 22), 2)), along)
    }
    static func base(_ p: V2) -> Float {
        let w = p + V2(fbm(V3(p.x / 260, 1, p.y / 260), 3), fbm(V3(p.x / 260, 9, p.y / 260), 3)) * 60
        var y = 3.2 + 2.6 * fbm(V3(w.x / 90, 3, w.y / 170), 4) + 16 * smooth(300, 1500, -p.y) * (0.5 + noise(V3(w.x / 420, 6, w.y / 420)))
        // Snowy peak on the horizon.
        let q = p / 1000, d = (length_squared(q - V2(-3.0, -7.6)) / 9 + 0.006).squareRoot()
        y += 2650 * powf(max(0, 1 - d), 1.5) * (0.6 + 0.5 * ridged(q * 0.95 + 8.4, 7))
        return y
    }
    static func shape(_ p: V2, _ b: Float) -> Float {
        var y = b
        for u in buttes {
            let d = length(p - u.c)
            if d > u.r * 3 + 60 { continue }
            // Each butte is stretched and broken differently.
            let q = p - u.c, turn = u.c.x * 0.013, e = abs(q.x * cosf(turn) + q.y * sinf(turn))
            let s = u.r - d + 0.42 * (d - e) - 0.10 * u.r + ragged(p + u.c * 0.37, max(12, u.r * 1.15)) * 0.85, k = 59 / u.h * (u.h > 250 ? 0.55 : 1)
            y = max(y, b + u.h * (0.80 * steps(s * k) + 0.20 * powf(smooth(-u.r * 1.1 - 12, 1, s), 1.6)))
        }
        // Canyon wall along the right side.
        let t = -p.y, s = min(p.x - 27 - 0.05 * t, min(t - 42, 420 - t) * 0.8) + ragged(p, 22) * 0.8
        if s > -14 {
            let wall = b + 56 * (0.93 * steps(s * 0.85) + 0.07 * smooth(-12, 0, s)) + 3 * noise(V3(p.x / 30, 1, p.y / 30)) * smooth(10, 25, s)
            let c = slot(p), wide = 1.5 + 0.9 * noise(V3(c.along / 6, 2, 0)) + 9 * smooth(9, -4, c.along)
            y = max(y, c.along > 75 ? wall : mix(1.9 + 0.05 * max(0, c.along), wall, smooth(wide, wide + 1.5 + 1.2 * noise(V3(p.x / 4, 3, p.y / 4)), c.d)))
        }
        return y
    }
    static func detailed(_ p: V2, _ b: Float) -> Float {
        let e = poolEdge(p), y = shape(p, b)
        let sand = 0.16 * fbm(V3(p.x * 0.35, 8, p.y * 0.35), 5)
        let bank = 0.02 + 2.3 * smooth(0, 17, e) + sand * smooth(0, 5, e)
        let bed = -0.08 - 2.4 * smooth(0, 11, -e)
        if e < 0 { return bed }
        return mix(min(y, bank + max(0, y - b)), y + sand, smooth(8, 26, e))
    }
}

/// Rounded desert bush: many thin stems from the ground, with small leaves all over.
func desertBush(height H: Float, seed: Int, flowers: Float) -> Mesh {
    var r = RNG(seed), m = Mesh()
    for _ in 0..<70 {
        let a = r.next() * 6.28, lean = r.range(0.05, 1.0), L = H * r.range(0.65, 1.1) * (1.1 - 0.25 * lean), d = V3(cosf(a) * lean, 1 - 0.35 * lean, sinf(a) * lean), sw = r.range(-0.15, 0.15)
        func at(_ t: Float) -> V3 { d * (L * t) + V3(sw * t * t, -0.12 * L * t * t * lean, sw * t) }
        m.tube([at(0), at(0.35), at(0.7), at(1)], [0.014, 0.010, 0.006, 0.002].map { $0 * H }, 4, .bark, 0.8)
        for _ in 0..<150 {
            let t = 0.25 + 0.78 * r.next().squareRoot(), q = V3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1))
            let p = at(t) + q * (0.10 * H), al = normalize(q + V3(0, 0.6, 0)), w = normalize(cross(al, V3(r.next(), 0.3, r.next()))), l = 0.055 * H * r.range(0.6, 1.3)
            let mt: Mat = t > 0.8 && r.next() < flowers ? .flower : .leaf, s = 0.25 + 0.6 * r.next()
            m.tri(p, p + al * (l * 0.5) + w * (l * 0.24), p + al * l, mt, s); m.tri(p, p + al * l, p + al * (l * 0.5) - w * (l * 0.24), mt, s)
        }
    }
    return m
}
func yucca(seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    for _ in 0..<95 {
        let a = r.next() * 6.28, up = r.range(0.05, 1.5), d = normalize(V3(cosf(a), up, sinf(a))), L = r.range(0.45, 0.72), side = normalize(cross(d, V3(0, 1, 0.01))) * 0.017, s = r.next()
        let mid = d * (L * 0.5), tip = d * L - V3(0, 0.05, 0)
        m.tri(-side, side, mid + side, .leaf, s); m.tri(-side, mid + side, mid - side, .leaf, s); m.tri(mid - side, mid + side, tip, .leaf, s)
    }
    if r.next() < 0.6 {
        let H = r.range(1.4, 2.1)
        m.tube([V3(0, 0, 0), V3(0.03, H, 0.02)], [0.018, 0.010], 6, .grass, 0.6)
        for _ in 0..<70 { let a = r.next() * 6.28, y = H * r.range(0.55, 1), o = V3(0.03 * y / H, y, 0), d = V3(cosf(a), -0.35, sinf(a)) * 0.075, w = V3(-sinf(a), 0, cosf(a)) * 0.024
            m.tri(o, o + d * 0.7 + w, o + d, .paint, 0.5); m.tri(o, o + d, o + d * 0.7 - w, .paint, 0.5) }
    }
    return m
}
/// Natural arch of layered rock, about 34 metres high.
func rockArch() -> Mesh {
    var m = Mesh()
    m.surface(150, 420, .redRock) { u, v in
        let a = u * 2 * .pi, h = v * .pi, c = V3(-29 * cosf(h), 31 * powf(sinf(h), 0.72) - 4, 3 * sinf(h * 2))
        let t = normalize(V3(29 * sinf(h), 26 * cosf(h), 0)), n = V3(-t.y, t.x, 0)
        let thick = mix(8.5, 4.4, powf(sinf(h), 0.7)) * (1 + 0.22 * noise(V3(v * 9, 1, 0)))
        let q = c + n * (cosf(a) * thick) + V3(0, 0, sinf(a) * thick * 0.95)
        let layer = 0.55 * noise(V3(0, q.y * 0.9, 3)) + 0.9 * fbm(q * 0.22, 5) + 0.25 * noise(q * 1.3)
        return q + (n * cosf(a) + V3(0, 0, sinf(a))) * layer
    }
    return m
}
func lantern() -> Mesh {
    var m = Mesh()
    m.tube([V3(0, -0.3, 0), V3(0.03, 1.9, 0)], [0.04, 0.032], 8, .wood, 0.3, caps: true)
    m.tube([V3(0.03, 1.8, 0), V3(-0.32, 1.86, 0)], [0.02, 0.018], 6, .wood, 0.3, caps: true)
    m.box(V3(-0.3, 1.58, 0), V3(0.055, 0.09, 0.055), .lamp, 0.8)
    for y: Float in [1.47, 1.69] { m.box(V3(-0.3, y, 0), V3(0.085, 0.018, 0.085), .metal) }
    for x: Float in [-1, 1] { for z: Float in [-1, 1] { m.box(V3(-0.3 + 0.07 * x, 1.58, 0.07 * z), V3(0.006, 0.1, 0.006), .metal) } }
    return m
}

func desertScene() {
    mark("terrain")
    let land = Terrain(cache: out.appendingPathComponent("cache/desert-v2.bin"), kind: .desert)
    mark("objects")
    var meshes = land.meshes(), place = [Placement(mesh: 0, pos: .zero), Placement(mesh: 1, pos: .zero)]
    func add(_ m: [Mesh]) -> Int { meshes += m; return meshes.count - m.count }
    var water = Mesh()
    water.quad(V3(-45, 0, 6), V3(30, 0, 6), V3(30, 0, -62), V3(-45, 0, -62), .water)
    place.append(Placement(mesh: add([water]), pos: .zero, mask: 2))
    let palms = add([palm(height: 9.5, lean: -2.2, seed: 1), palm(height: 11.5, lean: 1.4, seed: 2), palm(height: 7.0, lean: -1.4, seed: 3), palm(height: 12.5, lean: 0.8, seed: 4)])
    let shrubs = add((0..<3).map { desertBush(height: [1.3, 0.9, 1.6][$0], seed: 400 + $0, flowers: $0 == 0 ? 0.3 : 0.03) })
    let reeds = add((0..<3).map { grassTuft(seed: 420 + $0) }), lush = add([meadow(seed: 430, flowers: 0), meadow(seed: 431, flowers: 9)])
    let yuccas = add((0..<4).map { yucca(seed: 440 + $0) }), rocks = add((0..<4).map { boulder(seed: 30 + $0) })
    let special = add([rockArch(), lantern()])

    var rng = RNG(909)
    func put(_ mesh: Int, _ p: V2, _ a: Float, _ s: Float = 1, sink: Float = 0.05) {
        place.append(Placement(mesh: mesh, pos: V3(p.x, land.ground(p) - sink, p.y), angle: a, scale: s, shade: rng.next()))
    }
    put(special, V2(-168, -372), 0.35, 1, sink: 1)
    for (x, z, k, a, s) in [(-26, -38, 1, 2.8, 1.0), (-29.5, -34, 0, 0.2, 0.95), (-23, -45, 3, 1.0, 0.9), (-31, -42, 2, 0.5, 1.0), (15.5, -41, 2, 3.0, 0.95), (18, -37, 1, 0.3, 0.8), (-27.5, -27, 2, 0.4, 0.85)] as [(Float, Float, Int, Float, Float)] { put(palms + k, V2(x, z), a, s, sink: 0.1) }
    let eyeXZ = V2(0, 0)
    for _ in 0..<60_000 {
        let p = V2(rng.range(-60, 45), rng.range(-75, 8)), e = Desert.poolEdge(p), x = rng.next(), a = rng.next() * 6.28, n = noise(V3(p.x / 5, 3, p.y / 5))
        guard e > -0.6, e < 13, length(p - eyeXZ) > 2.2, land.slopeUp(p) > 0.8 else { continue }
        // The near bank stays low so the reflection is in view.
        let front = p.y > -13 && abs(p.x) < 16
        if e < 1.6 && n > (front ? 0.30 : -0.05) && x < 0.5 { put(reeds + Int(rng.next() * 2.99), p, a, rng.range(0.7, front ? 0.9 : 1.7)) }
        else if e > 0.1 && x < 0.55 * smooth(7, 0.5, e) { put(lush + (n > 0.1 ? 1 : 0), p, a, rng.range(0.6, 1.1)) }
        else if e > 1.5 && !front && x > 0.985 { put(shrubs + Int(rng.next() * 2.99), p, a, rng.range(0.5, 1.4)) }
    }
    for _ in 0..<30_000 {
        let r = 340 * rng.next(), b = rng.range(-1.1, 1.1), p = V2(sinf(b) * r, -cosf(b) * r + 5), x = rng.next(), a = rng.next() * 6.28
        guard Desert.poolEdge(p) > 6, length(p - eyeXZ) > 3.5, land.slopeUp(p) > 0.87, Desert.slot(p).d > 2.0 || Desert.slot(p).along < -14 else { continue }
        let n = noise(V3(p.x / 14, 5, p.y / 14))
        if x < 0.030 && length(p) > 16 { put(yuccas + Int(rng.next() * 3.99), p, a, rng.range(0.6, 1.4)) }
        else if x < 0.040 { put(shrubs + 1 + Int(rng.next() * 1.99), p, a, rng.range(0.25, 0.7)) }
        else if x < 0.13 && n > 0.05 { put(reeds + Int(rng.next() * 2.99), p, a, rng.range(0.4, 0.8)) }
        else if x > 0.965 { let s = 0.08 + 1.6 * powf(rng.next(), 5); put(rocks + Int(rng.next() * 3.99), p, a, s, sink: s * 0.25) }
    }
    let lampAt = V2(38.2, -87.5)
    put(special + 1, lampAt, 0.4, 1.25)
    mark("sending to GPU")
    let gpu = Renderer()
    gpu.load(meshes: meshes, placements: place)

    var u = Uniforms()
    let eye = V3(0, land.ground(eyeXZ) + 1.75, 0), fwd = normalize(V3(0.03, 0.085, -1)), right = normalize(cross(fwd, V3(0, 1, 0)))
    u.eye = v4(eye); u.fwd = v4(fwd, tanf(47 / 2 * .pi / 180)); u.right = v4(right); u.up = v4(cross(right, fwd))
    u.desert = 1; u.groundTint = SIMD4(1, 1, 1, 0)
    for (k, name) in ["afternoon", "milkyway"].enumerated() where only == 0 || only == k + 1 {
        if k == 0 {
            u.day = 1; u.milky = 0
            // Stands in for sunlight bouncing down between the canyon walls.
            u.lampPos = SIMD4(35 + 0.42 * 15 + 1.2, 11, -84 - 0.91 * 15, 60); u.lampColor = SIMD4(1.0, 0.50, 0.20, 0.4)
            u.keyDir = v4(normalize(V3(-0.80, 0.42, 0.40))); u.keyColor = SIMD4(2.95, 2.12, 1.28, 0)
            u.zenith = SIMD4(0.024, 0.125, 0.58, 0); u.horizon = SIMD4(0.52, 0.66, 0.86, 0)
            u.exposure = 0.74; u.contrast = 0.22; u.bloom = 0.05
        } else {
            u.day = 0; u.milky = 1; u.aurora = 0
            u.keyDir = v4(normalize(V3(-0.70, 0.50, 0.45))); u.keyColor = SIMD4(0.018, 0.034, 0.080, 0)
            u.zenith = SIMD4(0.0030, 0.0075, 0.027, 0); u.horizon = SIMD4(0.012, 0.028, 0.064, 0)
            let l = land.ground(lampAt), ca = cosf(Float(0.4)), sa = sinf(Float(0.4))
            u.lampPos = SIMD4(lampAt.x - 0.375 * ca, l + 1.93, lampAt.y + 0.375 * sa, 1.3); u.lampColor = SIMD4(1.0, 0.44, 0.10, 6)
            u.groundTint = SIMD4(0.75, 1.30, 2.5, 0); u.exposure = 2.6; u.contrast = 0.30; u.bloom = 0.07
        }
        mark("rendering \(name)")
        let s = gpu.render(u, w: width, h: height, spp: spp, to: out.appendingPathComponent("desert-\(k + 1)-\(name)"))
        print(String(format: "  %d x %d, %d samples: %.1f seconds", width, height, spp, s))
    }
}
