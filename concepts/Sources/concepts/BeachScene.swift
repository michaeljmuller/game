import Foundation
import simd

/// Landform for the crash beach: a crescent bay, green hills, red mesas and a snowy peak.
enum Beach {
    /// Distance inland from the waterline. Negative is out to sea.
    static func inland(_ p: V2) -> Float {
        let t = max(-p.y, -60)
        let q = -4 + 0.10 * t - 0.0011 * t * t
        let far = 1500 * smooth(1100, 3300, t)   // the coast swings left behind the bay
        let s = max(q, -260) - far + 14 * noise(V3(t / 130, 3, 0)) * smooth(40, 200, t)
        let ds: Float = q > -260 ? 0.10 - 0.0022 * t : 0
        return (p.x - s) / (1 + ds * ds).squareRoot()
    }
    static let clearing = V2(38, -128), clearingRadius: Float = 23
    /// Distance from the centre of the old trail, which runs into the jungle and bends out of sight.
    static func trail(_ p: V2) -> Float {
        let t = -p.y
        if t < 16 || t > 190 { return 1000 }
        let x = 0.300 * t + 1.5 * sinf(t * 0.055) + 0.010 * powf(max(0, t - 132), 2) - 7 * expf(-powf((t - 16) / 22, 2))
        return abs(p.x - x) / (1 + powf(0.3 + 0.02 * max(0, t - 132), 2)).squareRoot()
    }
    /// How far a point is from open ground kept clear for walking and for views.
    static func open(_ p: V2) -> Float { min(trail(p), length(p - clearing) - clearingRadius + 3) }

    static func base(_ p: V2) -> Float {
        let q = p / 1000
        let warp = V2(fbm(V3(q.x * 0.9, 1, q.y * 0.9), 4), fbm(V3(q.x * 0.9, 9, q.y * 0.9), 4)) * 0.4
        let w = q + warp
        func peak(_ c: V2, _ h: Float, _ r: Float, _ s: Float) -> Float {
            let d = (length_squared((q + warp * 0.5) - c) / (r * r) + 0.008).squareRoot()
            return h * powf(max(0, 1 - d), s)
        }
        let r = ridged(w * 0.95 + 8.4, 7)
        var m = peak(V2(0.12, -6.7), 2500, 3.4, 1.35)
        m = max(m, peak(V2(1.3, -7.0), 1800, 2.6, 1.3))
        m = max(m, peak(V2(-1.2, -7.6), 1500, 2.4, 1.3))
        let foot = 330 * smooth(-0.5, -2.8, q.y) * smooth(-1.4, 0.4, q.x + 0.25)
        return 18 + 80 * r * smooth(-0.1, -0.7, q.y) + foot * (0.25 + 0.95 * ridged(w * 1.7, 6)) + m * (0.62 + 0.45 * r)
    }
    /// Flat-topped red rock, added after erosion so the edges stay crisp.
    static func mesa(_ p: V2) -> (height: Float, mask: Float) {
        var best: (Float, Float) = (0, 0)
        for (c, top, rad) in [(V2(-1060, -3900), 560, 260), (V2(-560, -4350), 640, 300), (V2(-790, -3650), 430, 75), (V2(-1330, -4350), 420, 90)] as [(V2, Float, Float)] {
            var d = length((p - c) * V2(1, 1.25))
            if d > rad * 3 { continue }
            d += 95 * fbm(V3(p.x / 260, 5, p.y / 260), 4) + 26 * noise(V3(p.x / 42, 2, p.y / 42))
            let cliff = smooth(rad + 26, rad - 8, d) * 0.60 + smooth(rad + 95, rad + 62, d) * 0.16
            let talus = 0.24 * smooth(rad + 330, rad + 40, d)
            let h = top * (cliff + talus) + 10 * noise(V3(p.x / 90, 1, p.y / 90)) * cliff
            if h > best.0 { best = (h, smooth(0.10, 0.22, cliff + talus)) }
        }
        return best
    }
    static func shore(_ p: V2, _ hIn: Float) -> Float {
        let d = inland(p)
        if d > 0 {
            let sand = 0.085 * min(d, 24) + 0.5 * smooth(16, 26, d)
            let land = max(hIn, 3) * smooth(24, 330, d) + 7 * smooth(26, 90, d)
            return max(sand + land, mesa(p).height)
        }
        let o = -d
        // Shallow shelf, patchy reef, then deep water.
        let shelf = -0.055 * min(o, 45) - 1.2 * smooth(35, 110, o) - 16 * smooth(230, 420, o)
        let reef = 3.6 * exp(-powf((o - 205) / 13, 2)) * smooth(-0.15, 0.25, noise(V3(p.x / 60, 7, p.y / 60)))
        return shelf + reef
    }
    static func detailed(_ p: V2, _ b: Float) -> Float {
        let dry = smooth(0.35, 1.3, b)
        let ripple = noise(V3(p.x * 2.2 + noise(V3(p.x * 0.5, 3, p.y * 0.5)) * 1.5, 5, p.y * 5.5)) * 0.016
        let lumps = fbm(V3(p.x * 0.45, 8, p.y * 0.45), 5) * 0.20
        let scuff = max(0, noise(V3(p.x * 3.1, 2, p.y * 3.1)) - 0.15) * -0.07
        let bed = noise(V3(p.x * 0.8, 1, p.y * 2.6)) * 0.035 * smooth(0.0, -0.5, b)
        let cusp = 0.06 * noise(V3(p.x * 0.16, 4, p.y * 0.16)) * smooth(-0.6, 0, b) * smooth(0.7, 0.2, b)
        return b + (ripple + lumps + scuff) * dry + bed + cusp
    }
}

// MARK: - Plants and wreck

func palm(height H: Float, lean: Float, seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    func trunk(_ t: Float) -> V3 { V3(lean * powf(t, 1.7), H * (t - 0.05 * abs(lean) / H * t * t), 0.25 * sinf(t * 3)) }
    let n = 90
    m.tube((0...n).map { trunk(Float($0) / Float(n)) }, (0...n).map { k in
        let t = Float(k) / Float(n)
        return 0.135 + 0.16 * expf(-t * 13) - 0.035 * t + 0.010 * Float(k % 2)
    }, 16, .palmBark)
    let top = trunk(1), fronds = Int(r.range(19, 25))
    for f in 0..<fronds {
        let a = Float(f) * 2.39996 + r.range(-0.2, 0.2), age = Float(f) / Float(fronds)
        let out = V3(cosf(a), 0, sinf(a)), side = V3(-out.z, 0, out.x)
        let L = r.range(3.3, 4.3) * mix(1, 0.85, age), rise = mix(0.10, 1.15, age) + r.range(-0.1, 0.1), sag = r.range(0.85, 1.25)
        let twist = r.range(-0.35, 0.35)
        func at(_ t: Float) -> V3 { top + out * (L * (t - 0.16 * t * t * t)) + V3(0, L * (rise * t - sag * t * t * 0.92), 0) + side * (twist * t * t) }
        m.tube((0...12).map { at(Float($0) / 12) }, (0...12).map { 0.028 * (1.08 - Float($0) / 12) }, 5, .palmLeaf, 0.95)
        let brown = age < 0.12
        for k in 4..<92 {
            let t = Float(k) / 92, p = at(t), along = normalize(at(t + 0.01) - p)
            let up = normalize(cross(side, along)) * (cross(side, along).y < 0 ? -1 : 1)
            let len = 0.78 * powf(sinf(.pi * min(1, 0.10 + t * 0.88)), 0.55) * r.range(0.85, 1.1)
            for sgn: Float in [-1, 1] {
                let d = normalize(side * sgn + along * 0.62 + up * r.range(0.02, 0.32))
                let tip = p + d * len - V3(0, len * r.range(0.22, 0.5), 0), mid = p + d * (len * 0.5) + up * 0.012
                let w = along * 0.021, s = brown ? 1 : r.range(0.15, 0.75)
                let mt: Mat = brown ? .grass : .palmLeaf
                m.tri(p - w * 0.5, p + w * 0.5, mid + w, mt, s); m.tri(p - w * 0.5, mid + w, mid - w, mt, s); m.tri(mid - w, mid + w, tip, mt, s)
            }
        }
    }
    for _ in 0..<7 {
        let a = r.next() * 6.28, c = top + V3(cosf(a) * 0.24, -0.22 - r.next() * 0.14, sinf(a) * 0.24)
        m.surface(14, 8, .bark, 0.4) { u, v in c + V3(sinf(v * .pi) * cosf(u * 6.2832) * 0.12, cosf(v * .pi) * 0.145, sinf(v * .pi) * sinf(u * 6.2832) * 0.12) }
    }
    return m
}

/// Rainforest tree or shrub: branching limbs carrying clumps of curved leaves.
func broadleaf(height H: Float, spread: Float, leaves: Int, leafSize: Float, seed: Int, flowers: Float = 0, shaped: Bool = false, soft: Bool = false) -> Mesh {
    var r = RNG(seed), m = Mesh(), clumps: [(V3, Float)] = []
    func limb(_ a: V3, _ d: V3, _ len: Float, _ rad: Float, _ depth: Int) {
        let bend = V3(r.range(-0.25, 0.25), r.range(0, 0.25), r.range(-0.25, 0.25))
        let b = a + d * (len * 0.5) + bend * len * 0.2, c = a + normalize(d + bend) * len
        m.tube([a, b, c], [rad, rad * 0.8, rad * 0.6], 8, .bark, 0.6)
        if depth == 0 { clumps.append((c, H * 0.115 * r.range(0.75, 1.3))); return }
        let n = depth > 1 ? 4 : 3, a0 = r.next() * 6.28
        for k in 0..<n {
            let q = a0 + Float(k) / Float(n) * 6.28 + r.range(-0.4, 0.4)
            limb(c, normalize(V3(cosf(q) * spread, r.range(0.35, 0.95), sinf(q) * spread)), len * r.range(0.5, 0.72), rad * 0.55, depth - 1)
        }
    }
    limb(V3(0, -0.2, 0), V3(0, 1, 0), H * 0.42, H * 0.018, 3)
    for k in 0..<leaves {
        let (c, cr) = clumps[k % clumps.count]
        let z = r.range(-1, 1), a = r.next() * 6.283, q = (1 - z * z).squareRoot()
        let d = V3(q * cosf(a), z, q * sinf(a))
        let p = c + d * V3(1.25, 0.8, 1.25) * (cr * powf(r.next(), 0.30))
        let n = normalize(d + V3(r.range(-0.6, 0.6), 0.7 + r.range(-0.4, 0.4), r.range(-0.6, 0.6)))
        let along = normalize(cross(n, V3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1)))), w = cross(n, along)
        let L = leafSize * r.range(0.7, 1.3), W = L * 0.27
        let isFlower = r.next() < flowers
        let mt: Mat = isFlower ? .flower : .leaf, s = r.next() * 0.55 + 0.45 * max(0, d.y)
        let m0 = p + along * (L * 0.5) - n * (L * 0.05), tip = p + along * L - n * (L * 0.2)
        let first = m.v.count
        if shaped {
            // A curved leaf: widest a third of the way along, folded at the middle, drooping to a point.
            let m1 = p + along * (L * 0.34) + n * (L * 0.02), m2 = p + along * (L * 0.70) - n * (L * 0.05), lift = n * (L * 0.045)
            for q in [w, -w] {
                let a = m1 + q * (W * 0.92) + lift, b = m2 + q * (W * 0.66) + lift * 0.6
                m.tri(p, a, m1, mt, s); m.tri(m1, a, b, mt, s); m.tri(m1, b, m2, mt, s); m.tri(m2, b, tip, mt, s)
            }
        } else { m.tri(p, m0 + w * W + n * (L * 0.05), tip, mt, s); m.tri(p, tip, m0 - w * W + n * (L * 0.05), mt, s) }
        if soft {
            // Light the crown as one rounded mass instead of many flat chips.
            for k in first..<m.v.count {
                var q = V3(m.v[k].nx, m.v[k].ny, m.v[k].nz); if dot(q, n) < 0 { q = -q }
                q = normalize(q * 0.7 + d * 0.65); (m.v[k].nx, m.v[k].ny, m.v[k].nz) = (q.x, q.y, q.z)
            }
        }
    }
    return m
}

func grassTuft(seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    for _ in 0..<110 {
        let a = r.next() * 6.28, o = V3(r.range(-0.16, 0.16), -0.04, r.range(-0.16, 0.16)), h = r.range(0.35, 0.95), b = r.range(0.15, 0.55)
        let d = V3(cosf(a), 0, sinf(a)), w = V3(-d.z, 0, d.x) * 0.0045, s = r.next()
        func at(_ t: Float) -> V3 { o + d * (b * h * t * t) + V3(0, h * (t - 0.3 * b * t * t * t), 0) }
        for k in 0..<5 {
            let t0 = Float(k) / 5, t1 = Float(k + 1) / 5, w0 = w * (1 - t0), w1 = w * (1 - t1)
            m.quad(at(t0) - w0, at(t0) + w0, at(t1) + w1, at(t1) - w1, .grass, s)
        }
    }
    return m
}

/// Small high-wing floatplane of our own design, down by the nose with one float torn off.
/// Built level with the nose towards +x, then tilted.
func seaplane() -> (plane: Mesh, looseFloat: Mesh) {
    var m = Mesh(), lost = Mesh()
    func loft(_ into: inout Mesh, _ mat: Mat, _ rings: [(x: Float, y: Float, h: Float, w: Float)], _ power: Float = 2.6, z: Float = 0) {
        into.surface(40, (rings.count - 1) * 8, mat) { u, v in
            let g = v * Float(rings.count - 1), i = min(Int(g), rings.count - 2), f = g - Float(i), t = f * f * (3 - 2 * f)
            let a = rings[i], b = rings[i + 1], an = u * 2 * .pi, c = cosf(an), s = sinf(an)
            let cw = copysignf(powf(abs(c), 2 / power), c), sh = copysignf(powf(abs(s), 2 / power), s)
            return V3(mix(a.x, b.x, f), mix(a.y, b.y, t) + sh * mix(a.h, b.h, t), z + cw * mix(a.w, b.w, t))
        }
    }
    loft(&m, .paint, [(3.05, 0.02, 0.50, 0.50), (2.5, 0.05, 0.62, 0.60), (1.7, 0.12, 0.72, 0.66), (0.9, 0.28, 0.92, 0.70), (-0.7, 0.28, 0.92, 0.70), (-1.9, 0.26, 0.66, 0.54), (-3.4, 0.34, 0.38, 0.30), (-5.2, 0.46, 0.14, 0.09)])
    // Coral band along the side, cowling ring and engine face.
    for z: Float in [-1, 1] {
        m.surface(60, 2, .stripe) { u, v in
            let x = mix(2.95, -4.7, u), w = x > 0.9 ? mix(0.70, 0.565, (x - 0.9) / 2.05) : x > -0.7 ? 0.70 : mix(0.70, 0.13, powf((-0.7 - x) / 4.0, 0.92))
            return V3(x, 0.10 + 0.10 * u + (v - 0.5) * mix(0.34, 0.12, u), z * (w + 0.022))
        }
    }
    loft(&m, .stripe, [(3.10, 0.02, 0.44, 0.44), (3.12, 0.02, 0.53, 0.53), (2.72, 0.03, 0.63, 0.61), (2.70, 0.03, 0.55, 0.55)], 2.0)
    loft(&m, .metal, [(3.02, 0.02, 0.45, 0.45), (3.04, 0.02, 0.01, 0.01)], 2.0)
    loft(&m, .stripe, [(3.02, 0.02, 0.17, 0.17), (3.30, 0.02, 0.13, 0.13), (3.45, 0.02, 0.01, 0.01)], 2.0)
    for k in 0..<3 {     // bent propeller
        let a = Float(k) * 2.094 + 0.5, d = V3(0, cosf(a), sinf(a)), e = V3(0, -sinf(a), cosf(a)), bend: Float = k == 1 ? 0.12 : 0.55
        m.surface(3, 14, .metal, 0.3) { u, v in V3(3.24 - bend * v * v * v, 0.02, 0) + d * (0.12 + 1.05 * v) + (e * 0.09 + V3(0.05, 0, 0)) * ((u - 0.5) * 2 * (1 - 0.5 * v * v)) }
    }
    // Windscreen and cabin windows.
    m.surface(24, 8, .glass) { u, v in
        let a = (u - 0.5) * 2.5
        return V3(mix(1.58, 0.86, v) * 1.0 - 0.32 * abs(a) * 0.55, mix(0.80, 1.17, v), sinf(a) * mix(0.60, 0.62, v))
    }
    for z: Float in [-1, 1] { for (x, w) in [(0.42, 0.34), (-0.36, 0.30), (-0.98, 0.22)] as [(Float, Float)] {
        let g = z * 0.712 * (x < -0.8 ? 0.965 : 1)
        m.box(V3(x, 0.70, g), V3(w, 0.22, 0.008), .glass)
        m.box(V3(x, 0.935, g), V3(w + 0.03, 0.02, 0.014), .stripe); m.box(V3(x, 0.465, g), V3(w + 0.03, 0.02, 0.014), .stripe)
    } }
    // Wing with a real airfoil shape. The left tip is crumpled.
    func wing(_ x0: Float, _ chord: Float, _ y: Float, _ z0: Float, _ z1: Float, _ thick: Float, _ mat: Mat, bend: Float = 0, taper: Float = 0.8) {
        m.surface(48, 40, mat) { u, v in
            let a = u * 2 * .pi, c = (1 - cosf(a)) / 2, z = mix(z0, z1, v)
            let round = min(1, (1 - v) * 9).squareRoot() * mix(1, taper, v)
            let t = thick * (1.48 * c.squareRoot() - 0.63 * c - 1.76 * c * c + 1.42 * c * c * c - 0.51 * c * c * c * c) * (a < .pi ? 1 : -0.45)
            let crumple = bend * powf(v, 5)
            return V3(x0 - chord * (c - 0.3) * round, y + t * chord * round + 0.035 * abs(z) + crumple + 0.05 * bend * noise(V3(z * 3, c * 5, 1)) * v * v, z)
        }
    }
    wing(0.35, 1.62, 1.16, 0, 6.3, 0.9 * 0.16, .paint); wing(0.35, 1.62, 1.16, 0, -6.3, 0.9 * 0.16, .paint, bend: -1.1)
    wing(0.36, 1.66, 1.158, 4.7, 5.5, 0.9 * 0.165, .stripe, taper: 0.93)
    wing(-4.55, 0.95, 0.52, 0, 1.95, 0.10, .paint); wing(-4.55, 0.95, 0.52, 0, -1.95, 0.10, .paint)
    m.surface(40, 24, .stripe) { u, v in   // fin and rudder
        let a = u * 2 * .pi, c = (1 - cosf(a)) / 2, ch = mix(1.35, 0.62, v)
        return V3(-4.15 - 0.55 * v - ch * c, 0.50 + 1.55 * v, 0.055 * sinf(a) * (1 - 0.5 * v))
    }
    func float(_ into: inout Mesh, _ z: Float) {
        loft(&into, .paint, [(2.95, -1.42, 0.03, 0.04), (2.4, -1.52, 0.22, 0.25), (1.2, -1.60, 0.31, 0.35), (-0.3, -1.58, 0.31, 0.34), (-1.6, -1.48, 0.21, 0.25), (-2.9, -1.36, 0.06, 0.08)], 3.2, z: z)
        for x: Float in [0.9, 0.0] { into.box(V3(x, -1.26, z), V3(0.13, 0.02, 0.08), .metal) }
    }
    float(&m, 1.12); float(&lost, 0)
    for (a, b) in [(V3(1.35, -0.42, 0.45), V3(1.35, -1.32, 1.12)), (V3(-0.65, -0.52, 0.5), V3(-0.9, -1.30, 1.12)), (V3(1.35, -0.42, 0.45), V3(-0.9, -1.30, 1.12)),
                   (V3(1.35, -0.42, -0.45), V3(1.5, -1.0, -0.95)), (V3(0.45, -0.45, 0.62), V3(0.25, 1.28, 3.3)), (V3(0.45, -0.45, -0.62), V3(0.25, 1.22, -3.3)), (V3(-0.25, -0.45, 0.62), V3(-0.2, 1.28, 3.3)), (V3(-0.25, -0.45, -0.62), V3(-0.2, 1.22, -3.3))] {
        m.tube([a, b], [0.035, 0.035], 10, .metal, 0.5, caps: true)
    }
    func turn(_ k: inout Mesh, roll: Float, pitch: Float) {
        let q = simd_quatf(angle: pitch, axis: V3(0, 0, 1)) * simd_quatf(angle: roll, axis: V3(1, 0, 0))
        for i in k.v.indices {
            let p = q.act(k.v[i].p), n = q.act(V3(k.v[i].nx, k.v[i].ny, k.v[i].nz))
            (k.v[i].px, k.v[i].py, k.v[i].pz, k.v[i].nx, k.v[i].ny, k.v[i].nz) = (p.x, p.y, p.z, n.x, n.y, n.z)
        }
    }
    turn(&m, roll: -0.17, pitch: -0.10)
    for i in lost.v.indices { lost.v[i].py += 1.5 }
    turn(&lost, roll: 0.9, pitch: 0.05)
    return (m, lost)
}

func fern(seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    for f in 0..<15 {
        let a = Float(f) * 2.4 + r.range(-0.3, 0.3), out = V3(cosf(a), 0, sinf(a)), side = V3(-out.z, 0, out.x), L = r.range(0.6, 1.0), s = r.next()
        func at(_ t: Float) -> V3 { out * (L * t) + V3(0, L * (1.25 * t - 1.15 * t * t), 0) }
        for k in 2..<44 {
            let t = Float(k) / 44, p = at(t), w = normalize(at(t + 0.01) - p) * 0.011, len = 0.24 * L * powf(1 - t, 0.75) * min(1, t * 6)
            for g: Float in [-1, 1] {
                let tip = p + side * (g * len) + w * 5 - V3(0, len * 0.3, 0), mid = p + side * (g * len * 0.5) + w * 2
                m.tri(p - w, p + w, mid + w, .palmLeaf, s); m.tri(p - w, mid + w, mid - w, .palmLeaf, s); m.tri(mid - w, mid + w, tip, .palmLeaf, s)
            }
        }
    }
    return m
}
private func weathered(_ p: V3, _ off: Float) -> Float { 0.09 * fbm(p * 1.4 + off, 4) + 0.03 * fbm(p * 6 + off, 3) }
func stonePost(height H: Float, seed: Int) -> Mesh {
    var m = Mesh()
    let off = Float(seed) * 13
    m.surface(96, 96, .rock, 0.6) { u, v in
        let a = u * 2 * .pi, c = cosf(a), s = sinf(a), k = 0.31 / powf(powf(abs(c), 6) + powf(abs(s), 6), 1 / 6)
        let y = H * min(1, v * 1.12), closing = v > 0.893 ? max(0, 1 - (v - 0.893) / 0.107) : 1
        let groove: Float = abs(y - H * 0.80) < 0.05 || abs(y - H * 0.70) < 0.03 ? 0.86 : 1
        let q = V3(c * k, y, -s * k), rad = (1 + weathered(q, off) * 2) * groove * closing
        return V3(q.x * rad + 0.07 * y, y + 0.12 * noise(V3(q.x * 4, off, q.z * 4)) * v, q.z * rad)
    }
    return m
}
/// A ring of stone blocks with a few missing.
func stoneArch(seed: Int) -> Mesh {
    var m = Mesh(), r = RNG(seed)
    for k in 0..<17 where k != 11 && k != 12 {
        let a0 = Float(k) / 17 * .pi * 1.16 - 0.08 * .pi, a = a0 + .pi * 1.16 / 34, off = r.next() * 60
        let radial = V3(cosf(a), sinf(a), 0), along = V3(-sinf(a), cosf(a), 0), c = radial * 2.6 + V3(0, 1.1, r.range(-0.05, 0.05))
        m.surface(40, 30, .rock, r.next()) { u, v in
            let th = u * 2 * .pi, ph = v * .pi, d = V3(sinf(ph) * cosf(th), cosf(ph), sinf(ph) * sinf(th))
            let k = 1 / powf(powf(abs(d.x), 7) + powf(abs(d.y), 7) + powf(abs(d.z), 7), 1 / 7), b = d * k
            return c + (radial * (b.x * 0.36) + along * (b.y * 0.27) + V3(0, 0, b.z * 0.40)) * (1 + 1.6 * weathered(b * 0.5 + c, off))
        }
    }
    return m
}

// MARK: - Scene

/// Everything on the beach, ready for either the still renderer or the real-time one.
struct BeachWorld { var land: Terrain, meshes: [Mesh], place: [Placement], groups: [String: Range<Int>] }

/// The real-time version draws ground and sea its own way, so it leaves those meshes empty.
func beachWorld(groundMeshes: Bool) -> BeachWorld {
    mark("terrain")
    let land = Terrain(cache: out.appendingPathComponent("cache/beach-v2.bin"), kind: .beach)
    mark("objects")
    var meshes = groundMeshes ? land.meshes() : [Mesh(), Mesh()], groups: [String: Range<Int>] = [:]
    var place = [Placement(mesh: 0, pos: .zero), Placement(mesh: 1, pos: .zero)]
    var sea = Mesh()
    sea.quad(V3(-60000, 0, 2000), V3(60000, 0, 2000), V3(60000, 0, -60000), V3(-60000, 0, -60000), .water)
    meshes.append(sea); place.append(Placement(mesh: 2, pos: .zero, mask: 2))
    func add(_ name: String, _ m: [Mesh]) -> Int { meshes += m; groups[name] = (meshes.count - m.count)..<meshes.count; return meshes.count - m.count }
    let palms = add("palms", [palm(height: 9.5, lean: -3.4, seed: 1), palm(height: 11.5, lean: -1.8, seed: 2), palm(height: 7.5, lean: -3.0, seed: 3), palm(height: 12.5, lean: 0.9, seed: 4)])
    let trees = add("trees", (0..<5).map { broadleaf(height: [15, 18, 13, 20, 16][$0], spread: [1.1, 0.9, 1.4, 0.9, 1.2][$0], leaves: 42_000, leafSize: 0.42, seed: 60 + $0) })
    let shrubs = add("shrubs", (0..<4).map { broadleaf(height: 2.6, spread: 1.5, leaves: 9_000, leafSize: 0.19, seed: 90 + $0, flowers: $0 == 1 ? 0.05 : $0 == 3 ? 0.02 : 0) })
    let grass = add("grass", (0..<4).map { grassTuft(seed: 120 + $0) })
    let ferns = add("ferns", (0..<3).map { fern(seed: 140 + $0) })
    let rocks = add("rocks", (0..<4).map { boulder(seed: 30 + $0) })
    let wreck = seaplane()
    let plane = add("plane", [wreck.plane, wreck.looseFloat])

    var rng = RNG(777), count = 0
    func put(_ mesh: Int, _ x: Float, _ z: Float, _ angle: Float, _ s: Float = 1, sink: Float = 0.05) {
        place.append(Placement(mesh: mesh, pos: V3(x, land.ground(V2(x, z)) - sink, z), angle: angle, scale: s, shade: rng.next()))
    }
    // The wreck sits on the sand in shallow water. Its loose float has drifted ashore.
    place.append(Placement(mesh: plane, pos: V3(-12.5, 1.22, -29), angle: -0.80))
    put(plane + 1, 1.8, -15.5, 1.1, sink: -0.12)
    // Palms framing the right, leaning out towards the light.
    for (x, z, k, a, s) in [(10.5, -13, 0, 0.1, 1.0), (14.5, -16.5, 1, -0.2, 1.0), (13.5, -26, 2, 0.35, 1.05), (19, -24, 3, 0.6, 1.0), (17, -37, 0, -0.1, 1.0), (22, -45, 1, 0.3, 1.05), (11.5, -57, 2, 0.2, 1.0)] as [(Float, Float, Int, Float, Float)] { put(palms + k, x, z, a, s) }
    for _ in 0..<5200 {
        let p = V2(rng.range(-420, 120), rng.range(-900, 40)), d = Beach.inland(p)
        if d < 15 || d > 48 || length(p) < 14 || Beach.open(p) < 4 || rng.next() > 0.32 { continue }
        put(palms + Int(rng.next() * 3.99), p.x, p.y, rng.range(-0.9, 0.9), rng.range(0.75, 1.15))
    }
    for _ in 0..<330_000 {
        let near = rng.next() < 0.35
        let p = near ? V2(rng.range(-420, 500), rng.range(-1000, 60)) : V2(rng.range(-3000, 3600), rng.range(-5600, -500))
        let d = Beach.inland(p)
        guard d > 30 + 9 * noise(V3(p.x / 14, 3, p.y / 14)), length(p) > 20, land.biome(p) < 0.4, Beach.open(p) > 5.8, length(p - V2(25, -84)) > 9 else { continue }
        let y = land.ground(p)
        guard y > 2.4, y < 980 + 200 * fbm(V3(p.x / 300, 1, p.y / 300), 3), land.slopeUp(p) > 0.66 else { continue }
        place.append(Placement(mesh: trees + Int(rng.next() * 4.99), pos: V3(p.x, y - 0.3, p.y), angle: rng.next() * 6.28, scale: rng.range(0.5, 1.25), shade: rng.next()))
        count += 1
    }
    for _ in 0..<26_000 {
        let p = V2(rng.range(-160, 150), rng.range(-330, 25)), d = Beach.inland(p)
        guard length(p) > 5, Beach.open(p) > 2.6 + 0.8 * noise(V3(p.x / 3, 1, p.y / 3)), length(p - V2(24, -79)) > 7.5 else { continue }
        if d > 19 && d < 60 && rng.next() < smooth(17, 32, d) * smooth(-0.35, 0.2, noise(V3(p.x / 7, 6, p.y / 7))) { put(shrubs + Int(rng.next() * 3.99), p.x, p.y, rng.next() * 6.28, rng.range(0.35, 1.7)) }
        else if d > 11 && d < 30 && noise(V3(p.x / 5, 2, p.y / 5)) > 0.05 { put(grass + Int(rng.next() * 3.99), p.x, p.y, rng.next() * 6.28, rng.range(0.6, 1.1)) }
    }
    // Two old posts mark where the trail begins, and a broken arch waits in the clearing.
    let stones = add("stones", [stonePost(height: 3.3, seed: 5), stonePost(height: 2.5, seed: 6), stoneArch(seed: 7)])
    put(stones, 20.6, -80, 0.3, 1.45, sink: 0.3); put(stones + 1, 27.8, -79, 0.9, 1.45, sink: 0.3)
    put(stones + 2, 41.5, -139, -0.28, 1.75, sink: 0.5)
    // Undergrowth crowding the edges of the trail.
    for _ in 0..<9_000 {
        let p = V2(rng.range(8, 110), rng.range(-190, -84)), o = Beach.open(p)
        guard o > 2.0, o < 7, Beach.inland(p) > 22, rng.next() < 0.33 else { continue }
        if rng.next() < 0.5 { put(shrubs + Int(rng.next() * 3.99), p.x, p.y, rng.next() * 6.28, rng.range(0.2, 0.6)) }
        else { put(ferns + Int(rng.next() * 2.99), p.x, p.y, rng.next() * 6.28, rng.range(0.7, 1.5)) }
    }
    for _ in 0..<900 {
        let p = V2(rng.range(-120, 60), rng.range(-330, 10)), d = Beach.inland(p)
        guard d > -26, d < 12, length(p) > 6, length(p - V2(-13, -31)) > 8, noise(V3(p.x / 22, 9, p.y / 22)) > 0.30 else { continue }
        let s = 0.12 + 1.3 * powf(rng.next(), 4)
        put(rocks + Int(rng.next() * 3.99), p.x, p.y, rng.next() * 6.28, s, sink: s * 0.2)
    }
    if !groundMeshes {
        // Low plants beside the trail and in the clearing, which you now walk through.
        for _ in 0..<26_000 {
            let p = V2(rng.range(5, 75), rng.range(-165, -60)), t = Beach.trail(p), n = noise(V3(p.x / 5, 7, p.y / 5)), x = rng.next()
            guard land.ground(p) > 3.4, t > 1.5 + 0.5 * n, Beach.open(p) < 5, x < 0.45 + 0.8 * n else { continue }
            put(rng.next() < 0.13 ? ferns + Int(rng.next() * 2.99) : grass + Int(rng.next() * 3.99), p.x, p.y, rng.next() * 6.28, rng.range(0.3, 0.75))
        }
    }
    mark("\(count) trees placed")
    return BeachWorld(land: land, meshes: meshes, place: place, groups: groups)
}

func beachScene() {
    let world = beachWorld(groundMeshes: true), land = world.land
    let gpu = Renderer()
    gpu.load(meshes: world.meshes, placements: world.place)

    var u = Uniforms()
    let eye = V3(0, land.ground(V2(0, 0)) + 1.75, 0)
    let fwd = normalize(V3(-0.06, 0.055, -1)), right = normalize(cross(fwd, V3(0, 1, 0)))
    u.eye = v4(eye); u.fwd = v4(fwd, tanf(47 / 2 * .pi / 180)); u.right = v4(right); u.up = v4(cross(right, fwd))
    u.day = 1; u.groundTint = SIMD4(1, 1, 1, 0); u.bloom = 0.05
    struct Look { var name: String, sun, light, zenith, horizon: V3, exposure, contrast: Float }
    let looks = [
        Look(name: "morning", sun: V3(-0.72, 0.62, 0.42), light: V3(2.55, 2.28, 1.86), zenith: V3(0.035, 0.150, 0.60), horizon: V3(0.40, 0.68, 0.98), exposure: 0.66, contrast: 0.22),
        Look(name: "golden", sun: V3(-0.86, 0.36, 0.22), light: V3(2.75, 2.02, 1.22), zenith: V3(0.045, 0.150, 0.54), horizon: V3(0.62, 0.70, 0.82), exposure: 0.70, contrast: 0.24),
    ]
    for (k, look) in looks.enumerated() where only == 0 || only == k + 1 {
        mark("rendering \(look.name)")
        u.keyDir = v4(normalize(look.sun)); u.keyColor = v4(look.light)
        u.zenith = v4(look.zenith); u.horizon = v4(look.horizon); u.exposure = look.exposure; u.contrast = look.contrast
        let s = gpu.render(u, w: width, h: height, spp: spp, to: out.appendingPathComponent("beach-\(k + 1)-\(look.name)"))
        print(String(format: "  %d x %d, %d samples: %.1f seconds", width, height, spp, s))
    }
}
