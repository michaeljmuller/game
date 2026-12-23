import Foundation
import simd

/// Leafy twigs, modelled in full and photographed once at start. Trees and shrubs are then dressed with the pictures,
/// so every leaf has a real outline at little cost.
enum Twigs {
    static let kinds: [Mat] = [.sprig, .sprigSlim, .sprigLobed, .sprigFlower, .leafOne]

    /// One curved leaf with a fold and a pale midrib. Shape gives the half width at each point along it.
    private static func leaf(_ m: inout Mesh, _ o: V3, _ a: Float, _ L: Float, _ s: Float, _ r: inout RNG, flat: Bool = false, _ shape: (Float) -> Float) {
        let d = normalize(V3(cosf(a), sinf(a), flat ? 0 : r.range(-0.15, 0.35))), roll = flat ? 0 : r.range(-0.5, 0.5), w0 = normalize(cross(V3(0, 0, 1), d)), n0 = cross(d, w0), w = w0 * cosf(roll) + n0 * sinf(roll), n = n0 * cosf(roll) - w0 * sinf(roll), sag = r.range(0.10, 0.28), bend = flat ? 0 : r.range(-0.12, 0.12)
        func at(_ g: Float, _ t: Float) -> V3 { let h = shape(t); return o + d * (L * t) + w * (L * (h * g + bend * t * t)) + n * (L * (0.30 * h * abs(g) - sag * t * t + 0.016 * sinf(t * 34) * abs(g))) }
        m.surface(8, 26, .leaf, s) { u, v in at(u * 2 - 1, v) }
        let k = m.v.count; m.surface(1, 12, .leaf, min(1, s + 0.45)) { u, v in at((u * 2 - 1) * 0.045, v * 0.96) + V3(0, 0, 0.006) }; _ = k
    }
    static func mesh(_ kind: Mat) -> Mesh {
        var m = Mesh(), r = RNG(900 + kind.rawValue)
        func oval(_ t: Float) -> Float { 0.23 * powf(max(0, sinf(.pi * powf(t, 0.85))), 0.8) }
        func slim(_ t: Float) -> Float { 0.095 * powf(max(0, sinf(.pi * powf(t, 0.75))), 0.75) }
        func lobed(_ t: Float) -> Float { 0.30 * powf(max(0, sinf(.pi * powf(t, 0.95))), 0.6) * (0.80 + 0.20 * cosf(t * 27)) }
        func heart(_ t: Float) -> Float { 0.43 * powf(max(0, sinf(.pi * powf(min(1, t * 0.97 + 0.03), 0.60))), 0.75) }
        if kind == .leafOne { leaf(&m, V3(0, -0.97, 0), .pi / 2, 1.9, 0.5, &r, flat: true, heart); return m }
        let shape = kind == .sprigSlim ? slim : kind == .sprigLobed ? lobed : oval, L: Float = kind == .sprigSlim ? 0.40 : kind == .sprigLobed ? 0.34 : 0.29
        func stem(_ a: V3, _ ang: Float, _ len: Float, _ n: Int) {
            let bow = r.range(-0.15, 0.15); func at(_ t: Float) -> V3 { a + V3(cosf(ang + bow * t), sinf(ang + bow * t), 0) * (len * t) }
            m.tube((0...8).map { at(Float($0) / 8) }, (0...8).map { 0.017 * (1.1 - 0.7 * Float($0) / 8) }, 6, .bark, 0.6)
            for k in 0..<n {
                let t = 0.22 + 0.78 * Float(k) / Float(n), side: Float = k % 2 == 0 ? 1 : -1, last = k == n - 1
                let z = r.range(-0.16, 0.16)        // leaves at the back are darker, so each one stands out
                leaf(&m, at(t) + V3(0, 0, z), ang + bow + (last ? 0 : side * r.range(0.55, 1.05)), L * r.range(0.75, 1.08) * (1 - 0.2 * t), min(1, max(0, 0.45 + z * 3.0 + r.range(-0.12, 0.12))), &r, shape)
            }
        }
        let many = kind == .sprigSlim
        stem(V3(0, -1, 0), .pi / 2, 1.42, many ? 19 : 13)
        for (y, a, l) in [(-0.70, 0.55, 0.74), (-0.60, 2.60, 0.74), (-0.30, 0.70, 0.66), (-0.20, 2.45, 0.66), (0.08, 0.90, 0.46), (0.14, 2.25, 0.46)] as [(Float, Float, Float)] { stem(V3(0, y, 0), a, l, many ? 11 : 8) }
        if kind == .sprigFlower {
            for _ in 0..<9 {
                let c = V3(r.range(-0.55, 0.55), r.range(-0.35, 0.65), 0.30), R = r.range(0.08, 0.13), q = r.next() * 6.28, s = r.next()
                for j in 0..<5 { let g = q + Float(j) * 1.2566, e = V3(cosf(g), sinf(g), 0), w = V3(-e.y, e.x, 0)
                    m.surface(6, 8, .flower, s) { u, v in c + e * (R * v) + w * (R * 0.42 * sinf(.pi * powf(v, 0.7) * 0.93) * (u * 2 - 1)) + V3(0, 0, R * (0.5 * v * (1 - v) + 0.2 * abs(u * 2 - 1))) } }
                m.surface(8, 5, .shell, 0.9) { u, v in c + V3(cosf(u * 6.283) * sinf(v * .pi), sinf(u * 6.283) * sinf(v * .pi), cosf(v * .pi)) * (R * 0.16) + V3(0, 0, R * 0.1) }
            }
        }
        // Keep everything inside the picture.
        let far = m.v.reduce(Float(0)) { max($0, abs($1.px), abs($1.py + 1) - 1) }; let k = 0.97 / max(far, 0.97)
        for i in m.v.indices { m.v[i].px *= k; m.v[i].py = (m.v[i].py + 1) * k - 1 }
        return m
    }
}

extension Mesh {
    /// A picture of a twig. The length of each normal carries its place in the picture: 1 plus column plus 3 times row.
    mutating func picture(from o: V3, along d: V3, across w: V3, size S: Float, normal: V3, _ mat: Mat, _ s: Float, curved: Bool) {
        let n = cross(w, d), first = UInt32(v.count), steps = curved ? [0, 1, 2] : [0, 2]
        for iv in steps { for iu in steps {
            let g = Float(iu) - 1, t = Float(iv) / 2, p = o + d * (S * t) + w * (S * 0.5 * g) + n * (S * (-0.16 * t * t - 0.10 * g * g + (curved ? 0.05 : 0.08)))        // the flat version keeps the same slant, so the crown keeps its outline
            v.append(Vertex(p, normalize(normal + w * (g * 0.25)) * Float(1 + iu + 3 * iv), mat, s))
        } }
        let k = UInt32(steps.count)
        for y in 0..<(k - 1) { for x in 0..<(k - 1) { let a = first + y * k + x; i += [a, a + 1, a + k, a + 1, a + k + 1, a + k] } }
    }
}
