import Foundation
import simd

/// Plants and finds of the beach itself: glossy shrub mounds, twisted small trees, young palms, conch shells and old stumps.
enum BeachPlants {
    /// Paddle-shaped leaf, narrow at the stalk and widest near its rounded tip. level 0 is the finest.
    private static func leaf(_ m: inout Mesh, _ o: V3, _ d: V3, _ up: V3, _ L: Float, _ s: Float, _ level: Int) {
        let w = normalize(cross(d, up)), n = normalize(cross(w, d)), first = UInt32(m.v.count)
        let rows: [(Float, Float)] = level == 0 ? [(0, 0.03), (0.35, 0.11), (0.68, 0.215), (0.90, 0.175), (1, 0.05)] : level == 1 ? [(0, 0.03), (0.70, 0.20), (1, 0.06)] : [(0, 0.05), (0.75, 0.23), (1, 0.08)]
        for (t, h) in rows {
            let c = o + d * (L * t) + n * (L * (0.10 * t - 0.26 * t * t))
            for g: Float in level == 0 ? [-1, 0, 1] : [-1, 1] { m.v.append(Vertex(c + w * (g * h * L) + n * (abs(g) * h * L * 0.35), normalize(n - w * (g * 0.38) + d * (0.45 * t - 0.1)), .paddle, s)) }
        }
        let k: UInt32 = level == 0 ? 3 : 2
        for r in 0..<UInt32(rows.count - 1) { for c in 0..<(k - 1) { let a = first + r * k + c; m.i += [a, a + 1, a + k, a + 1, a + k + 1, a + k] } }
    }
    /// A whorl of leaves at the end of a twig.
    private static func rosette(_ m: inout Mesh, _ o: V3, _ axis: V3, _ size: Float, _ tone: Float, _ r: inout RNG, _ level: Int) {
        let a = normalize(cross(axis, abs(axis.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0))), b = cross(axis, a), turn = r.next() * 6.28, all = 11, step = level == 2 ? 2 : 1, bloom = r.next(), bx = r.next() * 6.28
        for k in 0..<all {
            let q = turn + Float(k) * 2.39996 + r.range(-0.15, 0.15), t = Float(k) / Float(all), lean = 0.35 + 1.05 * t + r.range(-0.1, 0.1), L = size * r.range(0.8, 1.1) * (0.65 + 0.4 * t), old = r.next()
            if k % step != 0 && !(t > 0.75 && old < 0.16) { continue }       // yellow leaves stay at every level
            let out = a * cosf(q) + b * sinf(q), d = normalize(axis * cosf(lean) + out * sinf(lean))
            leaf(&m, o + d * 0.01, d, normalize(axis * sinf(lean) - out * cosf(lean) + axis * 0.2), L * (level == 2 ? 1.25 : 1), t > 0.75 && old < 0.16 ? 1 : min(0.9, tone + 0.35 * (1 - t)), level)
        }
        if level < 2 && bloom < 0.10 {     // small white flowers, or berries
            for k in 0..<4 {
                let q = bx + Float(k) * 1.6, c = o + axis * 0.035 + (a * cosf(q) + b * sinf(q)) * 0.03
                if bloom < 0.05 { m.surface(6, 4, .shell, 0.1) { u, v in c + V3(sinf(v * .pi) * cosf(u * 6.283), cosf(v * .pi), sinf(v * .pi) * sinf(u * 6.283)) * 0.009 } }
                else { for j in 0..<5 { let g = Float(j) * 0.7 - 1.4 + q, e = a * cosf(g) + b * sinf(g); m.tri(c, c + (e + axis * 0.5) * 0.022 + cross(axis, e) * 0.005, c + (e + axis * 0.5) * 0.022 - cross(axis, e) * 0.005, .shell, 0.1) } }
            }
        }
    }
    /// Dense rounded mound of rosettes over a dark inside.
    static func mound(radius R: Float, height H: Float, seed: Int, level: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed); let off = Float(seed) * 3.7, N = Int(2 * .pi * R * (0.4 * R + 0.6 * H) / 0.034)
        func at(_ d: V3, _ k: Float) -> V3 { let g = 1 + 0.30 * noise(d * 1.7 + off) + 0.12 * noise(d * 4.6 + off); return d * V3(R, H, R) * (g * k) }
        m.surface(level == 0 ? 40 : 20, level == 0 ? 14 : 8, .weed, 0) { u, v in let y = v * 0.999, e = (1 - y * y).squareRoot(); return at(V3(e * cosf(u * 6.283), y, e * sinf(u * 6.283)), 0.62 + 0.20 * smooth(0, 0.45, y)) - V3(0, 0.12, 0) }
        // Shaded leaves and stems fill the space between the dark middle and the outer leaves.
        for k in 0..<N / 2 where level < 3 {
            let y = powf((Float(k) + 0.5) / Float(N / 2), 1.3), e = (1 - y * y).squareRoot(), a = Float(k) * 2.39996 + 1.1, d = V3(e * cosf(a), y, e * sinf(a)), o = at(d, 0.84) + V3(0, 0.02, 0)
            var q = RNG(seed * 7919 + k); rosette(&m, o, normalize(d / V3(R, H, R) + V3(0, 0.25, 0)), q.range(0.18, 0.24), 0.05, &q, max(1, level))
            if level == 0 && k % 3 == 0 { m.tube([at(d, 0.35) * V3(1, 0.4, 1), at(d, 0.7), o], [0.016, 0.011, 0.006], 5, .drift, 0.1) }
        }
        for k in 0..<N {
            let y = (Float(k) + 0.5) / Float(N), e = (1 - y * y).squareRoot(), a = Float(k) * 2.39996, d = V3(e * cosf(a), y, e * sinf(a)), n = normalize(d / V3(R, H, R)), o = at(d, r.range(0.93, 1.05)) + V3(0, 0.03, 0)
            let face = normalize(n * 0.75 + V3(r.range(-0.3, 0.3), 0.62, r.range(-0.3, 0.3))), size = r.range(0.17, 0.23), shade = r.range(0.15, 0.55) + 0.12 * y
            if level == 3 { if k % 2 == 0 { rosette(&m, o, face, size * 1.36, shade, &r, 2) } } else { rosette(&m, o, face, size, shade, &r, level) }
        }
        return m
    }
    /// The same plant grown old: bare twisted trunks under a flat crown.
    static func smallTree(height H: Float, seed: Int, level: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed), tips: [V3] = []
        func limb(_ a: V3, _ dir: V3, _ L: Float, _ R: Float, _ left: Int) {
            var p = [a], d = dir; let n = 7
            for _ in 0..<n { d = normalize(d + V3(r.range(-0.45, 0.45), r.range(-0.15, 0.32), r.range(-0.45, 0.45))); p.append(p.last! + d * (L / Float(n))) }
            m.tube(p, (0...n).map { R * (1 - 0.40 * Float($0) / Float(n)) * (1 + 0.12 * sinf(Float($0) * 2.3 + a.x * 9)) }, level == 0 ? 9 : 5, .drift, 0.2)
            if left == 0 { tips.append(p.last!); return }
            let q = r.next() * 6.28; for k in 0..<3 { let g = q + Float(k) * 2.1; limb(p.last!, normalize(d * 0.5 + V3(cosf(g), 0.35, sinf(g))), L * r.range(0.45, 0.65), R * 0.58, left - 1) }
        }
        for k in 0..<3 { let a = Float(k) * 2.1 + r.next(); limb(V3(cosf(a) * 0.12, -0.15, sinf(a) * 0.12), normalize(V3(cosf(a) * 0.7, 1, sinf(a) * 0.7)), H * r.range(0.45, 0.6), 0.055 * H / 2.6, 2) }
        for t in tips { for k in 0..<17 {
            let y = 1 - 1.35 * (Float(k) + 0.5) / 17, e = max(0, 1 - y * y).squareRoot(), a = Float(k) * 2.39996, d = V3(e * cosf(a), y, e * sinf(a))
            rosette(&m, t + d * V3(0.30, 0.19, 0.30) * r.range(0.8, 1.1), normalize(d + V3(0, 0.55, 0)), r.range(0.13, 0.18), r.range(0.2, 0.6), &r, level)
        } }
        return m
    }
    static func seedling(seed: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed)
        for _ in 0..<(1 + seed % 3) { let a = r.next() * 6.28, o = V3(cosf(a), 0, sinf(a)) * r.range(0, 0.10), t = o + V3(r.range(-0.03, 0.03), r.range(0.04, 0.14), r.range(-0.03, 0.03)); m.tube([o - V3(0, 0.05, 0), t], [0.006, 0.004], 5, .grass, 0.6); rosette(&m, t, normalize(V3(r.range(-0.2, 0.2), 1, r.range(-0.2, 0.2))), r.range(0.06, 0.10), 0.5, &r, 0) }
        return m
    }
    /// Fan palm with a shaggy trunk of old leaf bases.
    static func fanPalm(height H: Float, seed: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed)
        m.tube((0...12).map { V3(0.05 * sinf(Float($0) * 0.4), H * Float($0) / 12 - 0.1, 0) }, (0...12).map { 0.085 + 0.05 * expf(-Float($0) * 0.9) }, 12, .palmBark)
        for k in 0..<Int(H * 150) {
            let y = r.range(0.05, 1) * H, a = Float(k) * 2.4, d = V3(cosf(a), 0, sinf(a)), w = V3(-d.z, 0, d.x) * r.range(0.022, 0.045), o = d * 0.082 + V3(0, y, 0), q = o + d * r.range(0.025, 0.06) - V3(0, r.range(0.05, 0.09), 0), t = q + d * r.range(-0.02, 0.025) - V3(0, r.range(0.08, 0.20), 0) + w * r.range(-0.8, 0.8), s = r.next()     // old leaf bases hang down in layers
            m.quad(o - w, o + w, q + w, q - w, .palmBark, s); m.quad(q - w, q + w, t + w * 0.25, t - w * 0.25, .palmBark, s)
        }
        for k in 0..<26 {
            let age = Float(k) / 26, a = Float(k) * 2.39996, el = mix(-0.75, 1.35, age), d = V3(cosf(a) * cosf(el), sinf(el), sinf(a) * cosf(el)), side = V3(-sinf(a), 0, cosf(a)), up = cross(side, d) * (cross(side, d).y < 0 ? -1 : 1), hub = V3(0, H - 0.1, 0) + d * r.range(0.45, 0.75)
            m.tube([V3(0, H - 0.15, 0), hub], [0.013, 0.008], 5, .palmLeaf, 0.8)
            for j in 0..<30 {
                let g = (Float(j) / 29 - 0.5) * 4.3, e = d * cosf(g) + side * sinf(g), L = 0.62 * (0.72 + 0.28 * cosf(g * 0.5)) * r.range(0.9, 1.08), w = cross(up, e) * 0.021, mid = hub + e * (L * 0.55) + up * 0.02, tip = hub + e * L - V3(0, L * r.range(0.08, 0.30), 0), s = age < 0.10 ? 1 : r.range(0.2, 0.75), mt: Mat = age < 0.10 ? .grass : .palmLeaf
                m.tri(hub, mid + w, mid - w, mt, s); m.tri(mid - w, mid + w, tip, mt, s)
            }
        }
        return m
    }
    /// Large conch: a pointed spire, a ring of knobs and a wide flared lip.
    static func conch(seed: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed); let S = r.range(0.17, 0.23), tilt = r.range(-0.5, 0.5)
        func skin(_ u: Float, _ v: Float, _ k: Float) -> V3 {
            let b = u * 6.283 - .pi, t = v / 0.40, step = t * 5 - floorf(t * 5)
            let wide: Float = v < 0.40 ? 0.03 + 0.29 * powf(t, 1.25) + 0.030 * step * min(1, t * 3) : 0.32 * powf(max(0, 1 - (v - 0.40) / 0.60), 0.62) + 0.030
            let body = smooth(0.34, 0.50, v) * smooth(1.0, 0.80, v), lip = 0.50 * expf(-powf((u - 0.5) / 0.095, 2)) * body, knob = 0.15 * powf(max(0, cosf(b * 4)), 4) * expf(-powf((v - 0.41) / 0.035, 2))
            let R = (wide + (lip + knob) * k) * S, q = b + 0.45 + tilt * 0.4
            return V3((v - 0.5) * S * 1.55, S * 0.27 + sinf(q) * R * 0.9, cosf(q) * R)
        }
        m.surface(96, 64, .shell, 0.05) { skin($0, $1, 1) }
        return m
    }
    /// Old stump thrown up by the sea: a leaning trunk and a crown of twisted roots.
    static func stump(seed: Int, level: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed); let off = Float(seed) * 5.3, sides = level == 0 ? 72 : 14, rings = level == 0 ? 48 : 16
        func limb(_ pts: [V3], _ R0: Float, _ R1: Float, _ s: Float) {
            func c(_ t: Float) -> V3 { let g = t * Float(pts.count - 1), i = min(Int(g), pts.count - 2), f = g - Float(i), a = pts[max(0, i - 1)], b = pts[i], d = pts[i + 1], e = pts[min(pts.count - 1, i + 2)]; let x = b * 2 + (d - a) * f, y = (a * 2 - b * 5 + d * 4 - e) * (f * f), z = (b * 3 - a - d * 3 + e) * (f * f * f); return (x + y + z) * 0.5 }
            m.surface(sides, rings, .drift, s) { u, v in
                let d = normalize(c(min(1, v + 0.02)) - c(max(0, v - 0.02))), a = normalize(cross(V3(0.13, 0.2, 1), d)), b = cross(d, a), q = u * 6.283 + v * 1.5
                let k = mix(R0, R1, powf(v, 0.7)) * (1 + 0.24 * noise(V3(cosf(q) * 1.5, sinf(q) * 1.5, v * 3 + off)) + 0.09 * cosf(q * 5 + v * 4) + 0.050 * cosf(q * 11 + 3 * noise(V3(q, v * 6, off))) + 0.028 * cosf(q * 23 + 5 * noise(V3(q * 2, v * 9, off)))) * (v > 0.98 ? 0.15 : 1)
                return c(v) + (a * cosf(q) + b * sinf(q)) * k
            }
        }
        limb([V3(-0.2, 0.25, 0), V3(0.35, 0.42, 0.05), V3(0.95, 0.85, 0), V3(1.35, 1.40, 0.12)], 0.30, 0.13, 0.4)
        for k in 0..<9 {
            let a = Float(k) * 0.72 + r.range(-0.2, 0.2), d = V3(-0.35, sinf(a) * 0.8, cosf(a)), L = r.range(0.55, 1.35), o = V3(-0.12, 0.27, 0)
            limb([o, o + d * L * 0.4, o + (d * 0.75 + V3(r.range(-0.5, 0.1), r.range(-0.2, 0.3), 0)) * L * 0.8, o + (d * 0.8 + V3(r.range(-0.8, 0.2), r.range(-0.3, 0.4), r.range(-0.3, 0.3))) * L], r.range(0.10, 0.16), 0.015, r.next())
        }
        return m
    }
}
