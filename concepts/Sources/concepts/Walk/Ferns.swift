import simd

/// A fern of arching fronds. Every frond has a stem, leaflets on both sides of it, and small rounded lobes along each
/// leaflet, all attached to each other. The detail levels share their fronds: 0 has every lobe, 1 has whole leaflets,
/// 2 has half as many leaflets, each twice as wide, and 3 draws each frond as one strip.
func arcFern(size: Float, trunk: Float = 0, count: Int, seed: Int, level: Int) -> Mesh {
    var m = Mesh()
    let top = V3(trunk > 0 ? 0.12 * sinf(5.6) : 0, trunk, 0)
    if trunk > 0 { m.tube((0...14).map { V3(0.12 * sinf(Float($0) * 0.4), trunk * Float($0) / 14 - 0.1, 0) }, (0...14).map { 0.10 + 0.012 * Float($0 % 2) + 0.05 * expf(-Float($0)) }, level == 0 ? 10 : 6, .palmBark) }
    func face(_ p: [V3], _ n: [V3], _ s: Float) { let k = UInt32(m.v.count); for (q, a) in zip(p, n) { m.v.append(Vertex(q, a, .fern, s)) }; for j in 1..<UInt32(p.count - 1) { m.i += [k, k + j, k + j + 1] } }
    for f in 0..<count {
        var r = RNG(seed * 1000 + f)        // one generator for each frond, so that every level draws the same fronds
        // Young fronds stand up in the middle, and old ones lie low on the outside.
        let age = (Float(f) + r.next()) / Float(count), a = Float(f) * 2.4 + r.range(-0.35, 0.35), out = V3(cosf(a), 0, sinf(a)), flat = V3(-out.z, 0, out.x)
        let L = size * r.range(0.72, 1.12) * (1.05 - 0.25 * abs(age - 0.55)), rise = mix(1.45, 0.62, age) * r.range(0.9, 1.1), curl = r.range(-0.22, 0.22), roll = r.range(-0.28, 0.28)
        let dry = age > 0.86 && r.next() < 0.4, shade: Float = dry ? 0.02 : min(0.88, max(0.08, 0.85 - 0.62 * age + r.range(-0.12, 0.12)))
        let from = top + out * (0.03 * size)
        func at(_ t: Float) -> V3 { from + out * (L * (t - 0.16 * t * t * rise)) + flat * (L * curl * t * t) + V3(0, L * (rise * t - (rise * 0.95 + 0.12) * t * t), 0) }
        let steps = level == 0 ? 12 : level == 1 ? 7 : 4
        if level < 3 { m.tube((0...steps).map { at(Float($0) / Float(steps)) }, (0...steps).map { 0.0065 * L * (1.08 - Float($0) / Float(steps)) }, level == 0 ? 5 : 3, .fern, dry ? 0.02 : 0.97) }
        let pairs = 24 + Int(L * 6), gap = L * 0.90 / Float(pairs)
        if level == 3 {
            // As wide as the leaflets reach, less the light that shows between them.
            let k = UInt32(m.v.count), cuts: [Float] = [0.10, 0.22, 0.42, 0.68, 0.90]
            for t in cuts { let w = 0.245 * L * min(1, 0.45 + 2.0 * (t - 0.10)) * powf(1 - t, 0.72) * 1.04, up = normalize(V3(0, 1, 0) + out * 0.3)
                for g: Float in [-1, 0, 1] { m.v.append(Vertex(at(t) + flat * (w * g) - V3(0, abs(g) * w * 0.30, 0), normalize(up + flat * (g * 0.3)), .fern, shade)) } }
            m.v.append(Vertex(at(1), V3(0, 1, 0), .fern, shade))
            for q in 0..<UInt32(cuts.count - 1) { for h: UInt32 in [0, 1] { let a = k + q * 3 + h; m.i += [a, a + 1, a + 4, a, a + 4, a + 3] } }
            let e = k + UInt32(cuts.count - 1) * 3; m.i += [e, e + 1, e + 3, e + 1, e + 2, e + 3]; continue
        }
        for k in 0..<pairs { for g: Float in [-1, 1] {
            let j1 = r.next(), j2 = r.next(), j3 = r.next(), t = 0.10 + 0.90 * (Float(k) + (g > 0 ? 0.5 : 0) + 0.25 * (j1 - 0.5)) / Float(pairs)
            if t > 0.995 || (level == 2 && k % 2 == 1) { continue }
            let p = at(t), ahead = normalize(at(t + 0.01) - at(t - 0.01)), side = normalize(flat - ahead * dot(flat, ahead)), lift = normalize(cross(side, ahead) * (cross(side, ahead).y < 0 ? -1 : 1) + side * roll)
            // Widest a third of the way up, with a long taper to the tip.
            let reach = 0.245 * L * min(1, 0.45 + 2.0 * (t - 0.10)) * powf(max(0, 1 - t), 0.72) * (0.90 + 0.22 * j2) + 0.006 * L
            let d = normalize(side * g + ahead * (0.28 + 0.55 * t + 0.20 * (j3 - 0.5)) - lift * (0.12 + 0.16 * j1)), fall = 0.16 + 0.16 * j2
            func along(_ s: Float) -> V3 { p + d * (reach * s) + ahead * (reach * 0.14 * s * s) - V3(0, reach * fall * s * s, 0) }
            let w = normalize(ahead - d * dot(ahead, d)), wide = min(gap * 0.60, reach * 0.35), tone = dry ? 0.02 : min(0.90, max(0.06, shade + 0.10 * (j3 - 0.5) + 0.10 * t))
            func half(_ s: Float) -> Float { wide * min(1, 0.72 + 2 * s) * powf(max(0, 1 - s), 0.55) }
            let n1 = normalize(lift - w * 0.30 + d * 0.12), n0 = normalize(lift + w * 0.30 + d * 0.12)
            if level == 0 {
                let lobes = min(12, max(4, Int(reach / (gap * 0.50)))), b = 0.5 / Float(lobes)
                for q in 0..<lobes {
                    let s = (Float(q) + 0.5) / Float(lobes), c0 = along(s - b), c1 = along(s + b), axis = c1 - c0
                    for h: Float in [-1, 1] {
                        let e = w * (h * half(s) * (0.92 + 0.22 * r.next())), n = h > 0 ? n0 : n1, dip = lift * (-0.16 * half(s))
                        face([c0, c1, c1 + e * 0.62 + axis * 0.22, (c0 + c1) / 2 + e + axis * 0.42 + dip, c0 + e * 0.66 + axis * 0.10], [lift, lift, n, normalize(n + d * 0.3), n], tone)
                    }
                }
                let s = along(1); face([along(1 - b), s + d * (reach * 0.03), along(1 - b) + w * half(1 - 2 * b) * 0.5], [lift, lift, lift], tone)
            } else {
                let cuts: [Float] = level == 1 ? [0, 0.35, 0.72, 1] : [0, 0.5, 1], full: Float = level == 1 ? 0.82 : 1.65
                for h: Float in [-1, 1] { for q in 0..<cuts.count - 1 {
                    let c0 = along(cuts[q]), c1 = along(cuts[q + 1]), e0 = w * (h * full * half(cuts[q])), e1 = w * (h * full * half(cuts[q + 1])), n = h > 0 ? n0 : n1
                    if q == cuts.count - 2 { face([c0, c1, c0 + e0], [lift, lift, n], tone) } else { face([c0, c1, c1 + e1, c0 + e0], [lift, lift, n, n], tone) }
                } }
            }
        } }
    }
    // New fronds start as tight spirals.
    var r = RNG(seed * 1000 + 999)
    do { for _ in 0..<(1 + Int(r.next() * 2.99)) {
        let a = r.next() * 6.283, out = V3(cosf(a), 0, sinf(a)), H = size * r.range(0.22, 0.42), R = H * 0.13, foot = top + out * (0.04 * size), n = level == 0 ? 26 : level == 1 ? 12 : 7
        let stem = (0...4).map { foot + V3(0, H * Float($0) / 4, 0) + out * (0.05 * H * powf(Float($0) / 4, 2)) }, hub = stem[4] + out * R
        let coil = (1...n).map { k -> V3 in let u = Float(k) / Float(n), g = .pi - u * 9.5, q = R * (1 - 0.85 * u); return hub + out * (q * cosf(g)) + V3(0, q * sinf(g), 0) }
        let line = stem + coil; m.tube(line, line.indices.map { 0.0075 * size * (1.15 - 0.70 * Float($0) / Float(line.count)) }, level == 0 ? 6 : 3, .fern, 0.42)
    } }
    return m
}
func fernKind(size: Float, trunk: Float = 0, count: Int, seed: Int) -> ObjectKind {
    let near = 3.5 + 3 * size, mid = 15 + 12 * size
    return ObjectKind(lods: (0..<4).map { arcFern(size: size, trunk: trunk, count: count, seed: seed, level: $0) }, ends: [near, mid, trunk > 0 ? 62 : 26 + 14 * size, trunk > 0 ? 130 : 120], trunk: trunk > 0 ? 0.12 : 0)
}

/// A low tuft of soft, broad grass that hides the join between the forest floor and whatever stands on it.
func softTuft(blades: Int, height: Float, spread: Float, seed: Int, level: Int) -> Mesh {
    var m = Mesh()
    for b in 0..<blades where level == 0 || b % 2 == 0 {
        var r = RNG(seed * 1000 + b)
        let a = r.next() * 6.283, out = V3(cosf(a), 0, sinf(a)), w = V3(-out.z, 0, out.x) * (level == 0 ? 0.0075 : 0.014), H = height * r.range(0.45, 1.1), lean = r.range(0.25, 1.0), s = r.range(0.15, 0.75)
        let foot = V3(cosf(a * 3.1), 0, sinf(a * 3.1)) * (spread * r.next().squareRoot())
        func at(_ t: Float) -> V3 { foot + out * (H * lean * t * t) + V3(0, H * (t - 0.45 * lean * t * t) - 0.02, 0) }
        let k = UInt32(m.v.count), up = normalize(V3(0, 1, 0) + out * 0.3)
        for (t, f) in [(Float(0), Float(0.8)), (0.35, 1), (0.7, 0.7)] { for g: Float in [-1, 1] { m.v.append(Vertex(at(t) + w * (g * f), normalize(up + w * (g * 60)), .fern, s * (0.35 + 0.65 * min(1, t * 1.6)) + 0.05)) } }
        m.v.append(Vertex(at(1), up, .fern, s + 0.05)); m.i += [k, k + 1, k + 2, k + 1, k + 3, k + 2, k + 2, k + 3, k + 4, k + 3, k + 5, k + 4, k + 4, k + 5, k + 6]
    }
    return m
}
