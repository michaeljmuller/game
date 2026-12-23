import simd

enum Mat: Int { case terrain = 0, water, needle, bark, snow, rock, wood, lamp, metal }

struct Vertex {
    var px, py, pz, nx, ny, nz: Float
    /// Material number plus a 0...1 shade in the fraction.
    var aux: Float
    init(_ p: V3, _ n: V3, _ m: Mat, _ shade: Float = 0.5) {
        (px, py, pz) = (p.x, p.y, p.z); (nx, ny, nz) = (n.x, n.y, n.z)
        aux = Float(m.rawValue) + min(max(shade, 0), 1) * 0.98
    }
    var p: V3 { V3(px, py, pz) }
}

struct Mesh {
    var v: [Vertex] = []
    var i: [UInt32] = []

    mutating func tri(_ a: V3, _ b: V3, _ c: V3, _ m: Mat, _ s: Float = 0.5) {
        let k = UInt32(v.count), x = cross(b - a, c - a)
        let n = length(x) > 1e-12 ? normalize(x) : V3(0, 1, 0)
        v += [Vertex(a, n, m, s), Vertex(b, n, m, s), Vertex(c, n, m, s)]
        i += [k, k + 1, k + 2]
    }
    mutating func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ m: Mat, _ s: Float = 0.5) {
        tri(a, b, c, m, s); tri(a, c, d, m, s)
    }
    mutating func box(_ c: V3, _ h: V3, _ m: Mat, _ s: Float = 0.5) {
        func q(_ x: Float, _ y: Float, _ z: Float) -> V3 { c + h * V3(x, y, z) }
        quad(q(-1,-1,1), q(1,-1,1), q(1,1,1), q(-1,1,1), m, s)
        quad(q(1,-1,-1), q(-1,-1,-1), q(-1,1,-1), q(1,1,-1), m, s)
        quad(q(1,-1,1), q(1,-1,-1), q(1,1,-1), q(1,1,1), m, s)
        quad(q(-1,-1,-1), q(-1,-1,1), q(-1,1,1), q(-1,1,-1), m, s)
        quad(q(-1,1,1), q(1,1,1), q(1,1,-1), q(-1,1,-1), m, s)
        quad(q(-1,-1,-1), q(1,-1,-1), q(1,-1,1), q(-1,-1,1), m, s)
    }
    /// Tube through points with a radius at each one.
    mutating func tube(_ pts: [V3], _ r: [Float], _ sides: Int, _ m: Mat, _ s: Float = 0.5, caps: Bool = false) {
        let base = UInt32(v.count)
        for k in pts.indices {
            let d = normalize(pts[min(k + 1, pts.count - 1)] - pts[max(k - 1, 0)])
            let ref: V3 = abs(d.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
            let a = normalize(cross(ref, d)), b = cross(d, a)
            for j in 0..<sides {
                let t = Float(j) / Float(sides) * 2 * .pi
                let n = a * cosf(t) + b * sinf(t)
                v.append(Vertex(pts[k] + n * r[k], n, m, s))
            }
        }
        let S = UInt32(sides)
        for k in 0..<UInt32(pts.count - 1) {
            for j in 0..<S {
                let a = base + k * S + j, b = base + k * S + (j + 1) % S
                i += [a, b, a + S, b, b + S, a + S]
            }
        }
        if caps {
            for (k, sgn) in [(0, Float(-1)), (pts.count - 1, Float(1))] {
                let d = normalize(pts[pts.count - 1] - pts[0]) * sgn
                let c = UInt32(v.count)
                v.append(Vertex(pts[k], d, m, 0.9))
                for j in 0..<sides { v.append(Vertex(v[Int(base) + k * sides + j].p, d, m, 0.9)) }
                for j in 0..<S { i += [c, c + 1 + j, c + 1 + (j + 1) % S] }
            }
        }
    }
    /// Grid surface with smooth normals. f takes 0...1 in both directions.
    mutating func surface(_ nu: Int, _ nv: Int, _ m: Mat, _ s: Float = 0.5, _ f: (Float, Float) -> V3) {
        let base = v.count
        var p = [V3](); p.reserveCapacity((nu + 1) * (nv + 1))
        for b in 0...nv { for a in 0...nu { p.append(f(Float(a) / Float(nu), Float(b) / Float(nv))) } }
        let w = nu + 1
        for b in 0...nv { for a in 0...nu {
            let dx = p[b * w + min(a + 1, nu)] - p[b * w + max(a - 1, 0)]
            let dy = p[min(b + 1, nv) * w + a] - p[max(b - 1, 0) * w + a]
            let c = cross(dy, dx)
            v.append(Vertex(p[b * w + a], length(c) > 1e-12 ? normalize(c) : V3(0, 1, 0), m, s))
        } }
        for b in 0..<nv { for a in 0..<nu {
            let k = UInt32(base + b * w + a), W = UInt32(w)
            i += [k, k + 1, k + W, k + 1, k + W + 1, k + W]
        } }
    }
}

// MARK: - Generated props

/// Snow-laden conifer: trunk, whorls of drooping branches, twigs with real needles, snow pads.
func conifer(height H: Float, seed: Int) -> Mesh {
    var r = RNG(seed), m = Mesh()
    let lean = V3(r.range(-0.02, 0.02), 0, r.range(-0.02, 0.02))
    func axis(_ y: Float) -> V3 { V3(lean.x * y * y / H, y, lean.z * y * y / H) }
    let trunk = (0...14).map { axis(H * Float($0) / 14) }
    m.tube(trunk, (0...14).map { H * 0.0125 * (1 - Float($0) / 14.5) }, 10, .bark)

    var y = H * r.range(0.05, 0.09)
    while y < H * 0.985 {
        let u = y / H
        let count = Int(r.range(5, 8.5))
        let a0 = r.next() * 6.28
        for b in 0..<count {
            let ang = a0 + (Float(b) + r.range(-0.3, 0.3)) / Float(count) * 6.283
            let L = max(0.12, powf(1 - u, 0.8) * H * 0.2 * r.range(0.72, 1.15))
            let out = V3(cosf(ang), 0, sinf(ang)), side = V3(-out.z, 0, out.x)
            let rise = mix(-0.22, 0.55, u * u), droop = mix(0.42, 0.12, u)
            let o = axis(y + r.range(-0.08, 0.08))
            func at(_ t: Float) -> V3 { o + out * (L * t) + V3(0, L * (rise * t - droop * t * t + 0.16 * t * t * t), 0) }
            let n = max(4, Int(L / 0.09))
            m.tube((0...4).map { at(Float($0) / 4) }, (0...4).map { L * 0.012 * (1.1 - Float($0) / 4) }, 4, .bark, 0.3)
            for k in 1...n {
                let t = Float(k) / Float(n)
                let p = at(t)
                let tw = L * 0.42 * powf(1 - t, 0.75) * min(1, t * 4) + 0.07
                for sgn: Float in [-1, 1] {
                    let len = tw * r.range(0.7, 1.15)
                    let d = normalize(side * sgn + out * 0.75 + V3(0, r.range(-0.35, 0.02), 0))
                    let needles = max(3, Int(len / 0.024))
                    let up = normalize(cross(d, cross(V3(0, 1, 0), d)))
                    let across = cross(d, up)
                    let shade = r.range(0.2, 0.9)
                    for q in 0..<needles {
                        let s = (Float(q) + r.next()) / Float(needles)
                        let root = p + d * (len * s) - V3(0, len * 0.22 * s * s, 0)
                        let a = r.next() * 6.283
                        let nd = normalize(d * 0.9 + across * cosf(a) + up * sinf(a) * 0.7)
                        let nl = r.range(0.045, 0.075)
                        let w = normalize(cross(nd, V3(r.next() - 0.5, r.next() - 0.5, r.next() - 0.5))) * 0.0035
                        m.tri(root - w, root + w, root + nd * nl, .needle, shade)
                    }
                }
            }
            // Snow resting on the branch: domed, lumpy, thinning at the edges.
            if r.next() < 0.86 && L > 0.25 {
                let off = V3(r.next() * 90, r.next() * 90, r.next() * 90)
                let t0 = r.range(0.1, 0.3), t1 = r.range(0.85, 1.0)
                let thick = min(0.13, 0.03 + L * 0.05) * r.range(0.6, 1.2)
                m.surface(max(8, Int(L * 9)), 8, .snow, 0.5) { a, c in
                    let t = mix(t0, t1, a), v = c * 2 - 1
                    let endFade = min(1, min(a, 1 - a) * 6)
                    let lump = 0.72 + 0.5 * noise(V3(a * L * 4, v * 1.5, 0) + off)
                    let width = (L * 0.29 * powf(1 - t, 0.6) + 0.045) * lump * (0.25 + 0.75 * endFade)
                    let dome = (1 - v * v) * endFade.squareRoot()
                    return at(t) + side * (v * width) + V3(0, thick * dome * lump - abs(v) * width * 0.35 + 0.004, 0)
                }
            }
        }
        y += mix(0.36, 0.17, u) * r.range(0.8, 1.2) * H / 16
    }
    return m
}

func boulder(seed: Int) -> Mesh {
    var m = Mesh(), r = RNG(seed)
    let off = V3(r.next(), r.next(), r.next()) * 80
    // A few cutting planes give angular, broken faces instead of a smooth blob.
    let cuts = (0..<9).map { _ in (normalize(V3(r.range(-1, 1), r.range(-0.6, 1), r.range(-1, 1))), r.range(0.55, 0.85)) }
    m.surface(160, 80, .rock, r.next()) { a, b in
        let th = a * 2 * .pi, ph = b * .pi
        let d = V3(sinf(ph) * cosf(th), cosf(ph), sinf(ph) * sinf(th))
        var rad: Float = 1
        for (n, k) in cuts { let c = dot(d, n); if c > 0.05 { rad = min(rad, k / c) } }
        rad += 0.10 * fbm(d * 2.2 + off, 4) + 0.03 * fbm(d * 9 + off, 3)
        return d * rad * V3(1, 0.68, 0.9)
    }
    return m
}

/// Small weathered log hut with a dock. Nobody is home, but the lamp is lit.
func hut() -> (mesh: Mesh, lamp: V3) {
    var m = Mesh(), r = RNG(77)
    let W: Float = 2.5, D: Float = 2.0, logR: Float = 0.125
    m.box(V3(0, -0.6, 0), V3(W + 0.1, 0.62, D + 0.1), .rock, 0.4)
    for k in 0..<10 {
        let y = Float(k) * 0.235 + 0.14
        func log(_ a: V3, _ b: V3) {
            let j = V3(0, r.range(-0.012, 0.012), 0), s = r.range(0.2, 0.75)
            m.tube([a + j, (a + b) / 2, b - j], [logR * r.range(0.95, 1.08), logR, logR * r.range(0.95, 1.08)], 14, .wood, s, caps: true)
        }
        let e: Float = 0.28
        // The front wall leaves gaps for a window and a door.
        if k >= 3 && k <= 7 {
            log(V3(-W - e, y, D), V3(-1.75, y, D)); log(V3(-0.45, y, D), V3(0.75, y, D)); log(V3(1.65, y, D), V3(W + e, y, D))
        } else if k < 8 {
            log(V3(-W - e, y, D), V3(0.75, y, D)); log(V3(1.65, y, D), V3(W + e, y, D))
        } else { log(V3(-W - e, y, D), V3(W + e, y, D)) }
        log(V3(-W - e, y, -D), V3(W + e, y, -D))
        log(V3(-W, y + 0.117, -D - e), V3(-W, y + 0.117, D + e))
        log(V3(W, y + 0.117, -D - e), V3(W, y + 0.117, D + e))
    }
    // Lit window with frame and bars.
    m.box(V3(-1.1, 1.32, D - 0.06), V3(0.66, 0.6, 0.01), .lamp, 0.6)
    m.box(V3(-1.1, 1.32, D + 0.02), V3(0.025, 0.6, 0.03), .wood, 0.2)
    m.box(V3(-1.1, 1.32, D + 0.02), V3(0.66, 0.025, 0.03), .wood, 0.2)
    for x: Float in [-1.78, -0.42] { m.box(V3(x, 1.32, D + 0.07), V3(0.06, 0.68, 0.1), .wood, 0.35) }
    for yy: Float in [0.69, 1.95] { m.box(V3(-1.1, yy, D + 0.07), V3(0.76, 0.05, 0.12), .wood, 0.35) }
    // Plank door.
    for k in 0..<5 { m.box(V3(0.84 + Float(k) * 0.18, 0.95, D), V3(0.086, 0.93, 0.035), .wood, r.range(0.1, 0.4)) }
    m.box(V3(1.5, 0.95, D + 0.05), V3(0.03, 0.09, 0.03), .metal)
    // Gables, roof boards and a thick rounded blanket of snow.
    let eave: Float = 2.42, ridge: Float = 4.0, ov: Float = 0.65
    for x: Float in [-W, W] {
        for k in 0..<13 {
            let z = mix(-D, D, (Float(k) + 0.5) / 13), top = mix(ridge, eave, abs(z) / D) - 0.05
            m.box(V3(x, (eave + top) / 2 - 0.05, z), V3(0.04, max(0.02, (top - eave) / 2 + 0.05), D / 13 - 0.006), .wood, r.range(0.2, 0.6))
        }
    }
    let slope = (ridge - eave) / D
    for sgn: Float in [-1, 1] {
        for k in 0..<16 {
            let x0 = mix(-W - ov, W + ov, Float(k) / 16) + 0.006, x1 = mix(-W - ov, W + ov, Float(k + 1) / 16) - 0.006
            let zE = (D + ov) * sgn, yE = ridge - slope * (D + ov), s = r.range(0.1, 0.45)
            let a = V3(x0, ridge, 0), b = V3(x1, ridge, 0), c = V3(x1, yE, zE), d = V3(x0, yE, zE), t = V3(0, 0.05, 0)
            m.quad(a + t, b + t, c + t, d + t, .wood, s); m.quad(a, b, c, d, .wood, s)
            m.quad(d, c, c + t, d + t, .wood, s); m.quad(a, d, d + t, a + t, .wood, s); m.quad(b, c, c + t, b + t, .wood, s)
        }
    }
    m.surface(120, 120, .snow) { a, b in
        let x = (a * 2 - 1) * (W + ov + 0.06), v = b * 2 - 1, z = v * (D + ov + 0.1)
        let edge = min(1, min(1 - abs(a * 2 - 1), 1 - abs(v)) * 16)
        let y = ridge - slope * (z * z + 0.09).squareRoot() + 0.12
        let n = fbm(V3(x * 0.7, z * 0.7, 3), 4)
        return V3(x, y + (0.36 + 0.16 * n) * edge.squareRoot() - 0.09, z)
    }
    m.tube([V3(-1.5, 3.0, -0.8), V3(-1.5, 4.75, -0.8)], [0.13, 0.13], 14, .metal, 0.3, caps: true)
    // Porch step and dock towards the water.
    m.box(V3(1.2, -0.02, D + 0.55), V3(0.75, 0.05, 0.5), .wood, 0.4)
    for k in 0..<62 {
        let z = D + 1.25 + Float(k) * 0.215
        m.box(V3(1.2 + r.range(-0.03, 0.03), -0.55 + r.range(-0.008, 0.008), z), V3(0.72, 0.028, 0.098), .wood, r.range(0.15, 0.7))
        if k % 12 == 5 { for x: Float in [0.55, 1.85] {
            m.tube([V3(x, -4, z), V3(x, 0.15 + r.range(-0.1, 0.12), z)], [0.08, 0.075], 10, .wood, 0.3, caps: true)
        } }
    }
    return (m, V3(-1.1, 1.3, D + 0.35))
}
