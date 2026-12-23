import Foundation
import simd

/// Shape settings for one kind of evergreen.
struct Conifer {
    var height: Float
    var reach: Float = 0.2          // longest branch, as a share of height
    var crownStart: Float = 0.06    // where branches begin
    var taper: Float = 0.85         // lower values keep the crown wide for longer
    var spacing: Float = 0.30       // metres between rings of branches
    var perRing: ClosedRange<Float> = 5...8
    var rise: (low: Float, high: Float) = (-0.2, 0.55)
    var droop: Float = 0.42
    var needle: Float = 0.032       // metres
    var tufted = false              // needles in bunches at twig ends, like a pine
    var foliage: Float = 1          // 0 is a dead tree
    var snow: Float = 1
    var gaps: Float = 0.05          // chance that a branch is missing
    var tone: Float = 0.5
    var trunk: Float = 0.0125

    static let kinds: [Conifer] = [
        // Narrow spruces, tightly layered.
        Conifer(height: 18, reach: 0.145, spacing: 0.27, perRing: 6...9, rise: (-0.38, 0.45), droop: 0.38, tone: 0.35),
        Conifer(height: 21, reach: 0.125, spacing: 0.30, perRing: 6...8, rise: (-0.48, 0.4), droop: 0.34, snow: 0.75, gaps: 0.12, tone: 0.3),
        // Broad firs with level, fan-like branches.
        Conifer(height: 15, reach: 0.235, taper: 0.75, spacing: 0.36, perRing: 6...8, rise: (0.02, 0.6), droop: 0.26, needle: 0.028, tone: 0.6),
        Conifer(height: 17, reach: 0.21, crownStart: 0.13, taper: 0.7, spacing: 0.40, perRing: 5...8, rise: (-0.04, 0.6), droop: 0.32, snow: 1.25, gaps: 0.08, tone: 0.5),
        // Pines: bare lower trunk, open crown, long needles in tufts.
        Conifer(height: 17, reach: 0.22, crownStart: 0.42, taper: 0.5, spacing: 0.40, perRing: 4...6, rise: (0.12, 0.85), droop: 0.12, needle: 0.11, tufted: true, snow: 0.6, gaps: 0.2, tone: 0.8, trunk: 0.015),
        Conifer(height: 13, reach: 0.27, crownStart: 0.30, taper: 0.45, spacing: 0.38, perRing: 4...6, rise: (0.1, 0.9), droop: 0.1, needle: 0.12, tufted: true, snow: 0.7, gaps: 0.25, tone: 0.9, trunk: 0.017),
        // Saplings.
        Conifer(height: 4.5, reach: 0.24, crownStart: 0.03, spacing: 0.15, perRing: 5...7, rise: (0.1, 0.7), droop: 0.3, tone: 0.75),
        Conifer(height: 2.4, reach: 0.30, crownStart: 0.02, spacing: 0.10, perRing: 5...7, rise: (0.15, 0.75), droop: 0.35, snow: 1.3, tone: 0.8),
        // Dead standing tree.
        Conifer(height: 13, reach: 0.12, crownStart: 0.2, spacing: 0.5, perRing: 2...5, rise: (-0.1, 0.3), droop: 0.25, foliage: 0, snow: 0.35, gaps: 0.3, trunk: 0.015),
    ]

    func mesh(seed: Int) -> Mesh {
        var r = RNG(seed), m = Mesh()
        let H = height, lean = V3(r.range(-0.03, 0.03), 0, r.range(-0.03, 0.03)), wob = r.next() * 9
        func axis(_ y: Float) -> V3 { V3(lean.x * y * y / H + 0.05 * sinf(y * 0.5 + wob), y, lean.z * y * y / H + 0.05 * cosf(y * 0.43 + wob)) }
        let rings = 60, sides = 20, tr = H * trunk
        m.surface(sides, rings, .bark, foliage == 0 ? 0.9 : 0.5) { u, v in
            let y = H * (foliage == 0 ? 0.9 : 1) * v - 0.3, a = u * 2 * .pi
            let bark = 1 + 0.10 * noise(V3(cosf(a) * 3, y * 1.2, sinf(a) * 3)) + 0.5 * expf(-max(y, 0) * 3)
            return axis(y) + V3(cosf(a), 0, -sinf(a)) * (tr * (1.02 - v) * bark)
        }
        /// A lumpy cap of snow lying along a twig.
        func cap(_ p: (Float) -> V3, _ side: V3, _ width: Float, _ thick: Float, _ nu: Int, _ off: V3) {
            m.surface(nu, 5, .snow) { a, c in
                let v = c * 2 - 1, end = min(1, min(a * 5, (1 - a) * 3.5)).squareRoot()
                let lump = 0.75 + 0.65 * noise(V3(a * 3.1, v * 0.7, 0) + off)
                return p(a) + side * (v * width * lump * end) + V3(0, thick * (1 - v * v) * lump * end - 0.10 * abs(v) * width + 0.003, 0)
            }
        }
        func needles(_ p: (Float) -> V3, _ len: Float, _ shade: Float) {
            let n = tufted ? max(16, Int(len * 230)) : max(6, Int(len / 0.0085))
            for q in 0..<n {
                var s = (Float(q) + r.next()) / Float(n)
                if tufted { s = 0.45 + 0.55 * s.squareRoot() }
                let root = p(s), d = normalize(p(min(1, s + 0.03)) - p(s - 0.03))
                let ref: V3 = abs(d.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
                let across = normalize(cross(d, ref)), up = cross(across, d), a = r.next() * 6.283
                let nd = normalize(d * (tufted ? 0.8 : 0.62) + across * cosf(a) + up * (sinf(a) * (tufted ? 1 : 0.65) + 0.15))
                let l = needle * r.range(0.75, 1.2), w = normalize(cross(nd, V3(r.next() - 0.5, r.next() - 0.5, r.next() - 0.5))) * (tufted ? 0.0021 : 0.0018)
                m.tri(root - w, root + w, root + nd * l, .needle, shade)
            }
        }
        var y = H * crownStart
        while y < H * 0.985 {
            let u = y / H, k = (u - crownStart) / (1 - crownStart)
            let count = Int(r.range(perRing.lowerBound, perRing.upperBound + 0.99)), a0 = r.next() * 6.28
            for b in 0..<count where r.next() > gaps {
                let ang = a0 + (Float(b) + r.range(-0.35, 0.35)) / Float(count) * 6.283
                // Crowns fill out just above their base instead of starting at full width.
                let fill = min(1, 0.6 + k * 4)
                let L = max(0.10, powf(1 - k, taper) * H * reach * fill * r.range(0.62, 1.18)) * (foliage == 0 ? r.range(0.15, 1) : 1)
                let out = V3(cosf(ang), 0, sinf(ang)), side = V3(-out.z, 0, out.x)
                let up = mix(rise.low, rise.high, k) + r.range(-0.08, 0.08), sag = mix(droop, droop * 0.3, k), sway = r.range(-0.15, 0.15)
                let o = axis(y + r.range(-0.5, 0.5) * spacing)
                func at(_ t: Float) -> V3 { o + out * (L * t) + side * (L * sway * t * t) + V3(0, L * (up * t - sag * t * t + 0.42 * sag * t * t * t), 0) }
                m.tube((0...8).map { at(Float($0) / 8) }, (0...8).map { (0.006 + L * 0.010) * (1.1 - Float($0) / 8) }, 6, .bark, foliage == 0 ? 0.9 : 0.4)
                let laden = r.next() < 0.93 * min(1, snow), load = snow * r.range(0.55, 1.25)
                let off = V3(r.next(), r.next(), r.next()) * 90
                if laden && L > 0.2 { cap({ at(mix(0.12, 0.98, $0)) }, side, 0.035 + L * 0.022, (0.022 + L * 0.018) * load, max(8, Int(L * 12)), off) }
                if foliage == 0 { continue }
                let shade = min(1, max(0, tone + r.range(-0.3, 0.3)))
                needles({ at(mix(tufted ? 0.6 : 0.1, 1, $0)) }, L * 0.9, shade)
                let twigs = max(3, Int(L / (tufted ? 0.10 : 0.085)))
                for q in 1...twigs {
                    let t = (Float(q) + r.range(-0.3, 0.3)) / Float(twigs)
                    if tufted && t < 0.22 { continue }
                    let len = (L * 0.40 * powf(max(0, 1 - t), 0.7) * min(1, t * 3.5) + 0.06) * r.range(0.7, 1.2)
                    for sgn: Float in [-1, 1] {
                        let p = at(min(1, t)), d = normalize(side * sgn + out * r.range(0.6, 1.0) + V3(0, r.range(-0.30, 0.10) + (tufted ? 0.35 : 0), 0))
                        let hang = tufted ? -0.1 : r.range(0.15, 0.38)
                        func tw(_ s: Float) -> V3 { p + d * (len * s) - V3(0, len * hang * s * s, 0) }
                        m.tube([tw(0), tw(0.5), tw(1)], [0.004, 0.003, 0.0015], 3, .bark, 0.4)
                        needles(tw, len, shade)
                        // Side shoots on the longer twigs.
                        if len > 0.22 && !tufted {
                            for j in 1...min(5, Int(len / 0.10)) {
                                let s = Float(j) / Float(min(5, Int(len / 0.10)) + 1), l2 = len * 0.42 * (1 - s) + 0.04
                                for g: Float in [-1, 1] {
                                    let dd = normalize(d + normalize(cross(d, V3(0, 1, 0))) * (g * 0.9) + V3(0, -0.1, 0)), p2 = tw(s)
                                    needles({ p2 + dd * (l2 * $0) - V3(0, l2 * 0.15 * $0 * $0, 0) }, l2, shade)
                                }
                            }
                        }
                        if laden && r.next() < 0.80 {
                            let wide = normalize(cross(V3(0, 1, 0), d))
                            cap({ tw(mix(0.08, 0.92, $0)) }, wide, min(0.075, 0.018 + len * 0.13), (0.012 + len * 0.045) * load, max(5, Int(len * 16)), off + V3(Float(q), sgn * 5, 0))
                        }
                    }
                }
            }
            y += spacing * mix(1.1, 0.6, k) * r.range(0.75, 1.25)
        }
        return m
    }

    /// Builds every kind at once, using all processor cores.
    static func all(seed: Int) -> [Mesh] {
        var result = [Mesh](repeating: Mesh(), count: kinds.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: kinds.count) { k in
            let m = kinds[k].mesh(seed: seed + k)
            lock.lock(); result[k] = m; lock.unlock()
        }
        return result
    }
    /// Picks a kind for a place: groves share a species, with strays mixed in.
    static func pick(_ p: V2, height y: Float, _ r: inout RNG) -> Int {
        let x = r.next()
        if x < 0.035 { return 8 }
        if x < 0.16 { return 6 + Int(r.next() * 1.99) }
        let grove = noise(V3(p.x / 170, 21, p.y / 170)) + r.range(-0.35, 0.35) - smooth(150, 450, y) * 0.3
        return (grove < -0.08 ? 0 : grove < 0.25 ? 2 : 4) + Int(r.next() * 1.99)
    }
}
