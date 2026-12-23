import Foundation
import simd

/// The shape of a person: rounded solids that melt into each other, turned into triangles. No Apple-only code.
/// The body stands with its arms down, facing +x, with +z on its right. The ground is at 0. Lengths are in metres.
enum Bone: Int, CaseIterable { case hips = 0, chest, head, armR, foreR, handR, armL, foreL, handL, thighR, shinR, footR, toesR, thighL, shinL, footL, toesL }

enum PersonShape {
    /// What each part is made of. The shader has the same numbers.
    enum Stuff: Int { case skin = 0, shirt, shorts, leather, sole, straw, band, hair, eye, button }
    struct Vert { var p: V3, n: V3, aux: Float, bones: (UInt8, UInt8) = (0, 0), weight: Float = 1, open: Float = 1 }      // weight of the first bone; how much light reaches the point
    struct Shape { var v: [Vert] = [], i: [UInt32] = [] }

    // Joints of the right side. The left side is their mirror image. The hat and sandals bring 1.80 m to about 1.90 m.
    static let sole: Float = 0.020
    static let shoulder = V3(-0.008, 1.450, 0.178), elbow = V3(-0.022, 1.150, 0.232), wrist = V3(0.022, 0.895, 0.250)
    static let hip = V3(0, 0.930, 0.092), knee = V3(0.012, 0.505, 0.098), ankle = V3(-0.022, 0.085, 0.100), ball = V3(0.120, 0.012, 0.106)
    static let waist = V3(-0.005, 1.060, 0), neck = V3(-0.012, 1.530, 0), face = V3(0.016, 1.686, 0)
    static func joint(_ b: Bone) -> V3 {
        let m = V3(1, 1, -1)
        switch b {
        case .hips: return V3(0, 0.96, 0); case .chest: return waist; case .head: return neck
        case .armR: return shoulder; case .foreR: return elbow; case .handR: return wrist; case .armL: return shoulder * m; case .foreL: return elbow * m; case .handL: return wrist * m
        case .thighR: return hip; case .shinR: return knee; case .footR: return ankle; case .toesR: return ball
        case .thighL: return hip * m; case .shinL: return knee * m; case .footL: return ankle * m; case .toesL: return ball * m
        }
    }

    // MARK: Solids. Each function says how far a point is outside.

    typealias Solid = (V3) -> Float
    @inline(__always) static func melt(_ a: Float, _ b: Float, _ k: Float) -> Float { let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k * 0.25 }
    /// Where two solids overlap, with a slightly rounded edge.
    @inline(__always) static func both(_ a: Float, _ b: Float, _ k: Float = 0.003) -> Float { -melt(-a, -b, k) }
    @inline(__always) static func carve(_ a: Float, _ b: Float, _ k: Float) -> Float { -melt(-a, b, k) }
    @inline(__always) static func ball(_ p: V3, _ c: V3, _ r: V3) -> Float { let q = (p - c) / r, k = length(q), g = length(q / r); return g < 1e-6 ? -min(r.x, min(r.y, r.z)) : k * (k - 1) / g }
    /// A limb from a to b, with a different thickness at each end.
    @inline(__always) static func limb(_ p: V3, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float) -> Float { let d = b - a, t = max(0, min(1, dot(p - a, d) / dot(d, d))); return length(p - a - d * t) - mix(ra, rb, t) }
    @inline(__always) static func box(_ p: V3, _ c: V3, _ h: V3, _ r: Float) -> Float { let q = simd_abs(p - c) - h + r; return length(simd_max(q, .zero)) + min(max(q.x, max(q.y, q.z)), 0) - r }
    /// A stack of rounded rings: height, center, half depth, half width.
    struct Stack {
        let k: [(y: Float, x: Float, d: Float, w: Float)]
        func at(_ y: Float) -> (x: Float, d: Float, w: Float) {
            if y <= k[0].y { return (k[0].x, k[0].d, k[0].w) }; if y >= k.last!.y { let e = k.last!; return (e.x, e.d, e.w) }
            var i = 0; while y > k[i + 1].y { i += 1 }
            let a = k[max(i - 1, 0)], b = k[i], c = k[i + 1], e = k[min(i + 2, k.count - 1)], t = (y - b.y) / (c.y - b.y)
            func s(_ p: Float, _ q: Float, _ r: Float, _ u: Float) -> Float { let m0 = (r - p) * 0.5, m1 = (u - q) * 0.5, t2 = t * t, t3 = t2 * t; return q * (2 * t3 - 3 * t2 + 1) + m0 * (t3 - 2 * t2 + t) + r * (3 * t2 - 2 * t3) + m1 * (t3 - t2) }
            return (s(a.x, b.x, c.x, e.x), s(a.d, b.d, c.d, e.d), s(a.w, b.w, c.w, e.w))
        }
        func far(_ p: V3, _ round: Float = 2.3) -> Float {
            let c = at(p.y), q = powf(powf(abs(p.x - c.x) / c.d, round) + powf(abs(p.z) / c.w, round), 1 / round)
            return max((q - 1) * min(c.d, c.w), max(k[0].y - p.y, p.y - k.last!.y))
        }
    }

    // MARK: The body

    /// The right arm and hand, relaxed, with the palm toward the leg.
    static func arm(_ p: V3) -> Float {
        let a = shoulder, e = elbow, w = wrist, along = normalize(w - e)
        var d = limb(p, mix3(a, e, 0.3), e, 0.042, 0.0345)
        d = melt(d, ball(p, mix3(a, e, 0.62) + V3(0.012, 0, 0), V3(0.036, 0.085, 0.032)), 0.03)
        d = melt(d, limb(p, e, w, 0.0335, 0.0215), 0.02)
        d = melt(d, ball(p, e + along * 0.075 + V3(0.008, 0, 0.006), V3(0.034, 0.085, 0.036)), 0.03)
        d = melt(d, ball(p, e + V3(-0.024, 0.004, 0), V3(0.016, 0.022, 0.016)), 0.018)           // the point of the elbow
        d = melt(d, ball(p, w + V3(-0.014, 0.018, 0.012), V3(0.010, 0.012, 0.010)), 0.012)       // the wrist bone
        // Hand: down along y, thumb forward.
        let q = p - w
        var h = melt(box(q, V3(0.004, -0.052, 0.003), V3(0.037, 0.044, 0.0135), 0.013), limb(q, V3(0, 0.01, 0), V3(0.002, -0.03, 0.001), 0.0235, 0.024), 0.02)
        h = melt(h, ball(q, V3(0.026, -0.038, -0.010), V3(0.018, 0.030, 0.015)), 0.016)
        let fingers: [(x: Float, y: Float, l: Float, r: Float, curl: Float)] = [(0.031, -0.090, 0.076, 0.0088, 0.22), (0.011, -0.095, 0.084, 0.0090, 0.30), (-0.009, -0.092, 0.078, 0.0086, 0.38), (-0.027, -0.084, 0.062, 0.0077, 0.46)]
        var g: Float = 9
        for f in fingers {
            var at = V3(f.x, f.y + 0.006, 0.003), bend = f.curl * 0.5; var one: Float = 9
            for (n, part) in [Float(0.46), 0.30, 0.24].enumerated() {
                let to = at + V3(f.x * 0.06, -cosf(bend), -sinf(bend)) * (f.l * part), r0 = f.r * (1 - 0.07 * Float(n))
                one = melt(one, limb(q, at, to, r0, r0 * 0.93), 0.004); at = to; bend += f.curl
            }
            g = melt(g, one, 0.0025)
        }
        h = melt(h, g, 0.010)
        let t0 = V3(0.030, -0.026, -0.010), t1 = V3(0.050, -0.058, -0.021), t2 = V3(0.054, -0.090, -0.025)
        h = melt(h, melt(limb(q, t0, t1, 0.0135, 0.0105), limb(q, t1, t2, 0.0105, 0.0085), 0.005), 0.012)
        return melt(d, h, 0.016)
    }
    static func foot(_ p: V3) -> Float {
        let c = ankle
        var d = melt(ball(p, V3(-0.052, 0.033, c.z), V3(0.034, 0.036, 0.030)), limb(p, c + V3(0.012, -0.010, 0), V3(0.095, 0.024, c.z + 0.002), 0.034, 0.024), 0.035)
        d = melt(d, box(p, V3(0.045, 0.022, c.z + 0.004), V3(0.085, 0.020, 0.034), 0.018), 0.030)
        d = melt(d, box(p, V3(0.115, 0.017, c.z + 0.004), V3(0.030, 0.016, 0.044), 0.015), 0.025)
        var toes: Float = 9
        for (z, x, r) in [(-0.032, 0.188, 0.0140), (-0.008, 0.186, 0.0100), (0.0105, 0.177, 0.0094), (0.0275, 0.166, 0.0088), (0.0425, 0.151, 0.0082)] as [(Float, Float, Float)] {
            toes = melt(toes, melt(limb(p, V3(0.120, 0.018, c.z + z * 0.92), V3(x - 0.012, r + 0.003, c.z + z), r * 0.95, r * 0.92), ball(p, V3(x - 0.006, r + 0.001, c.z + z), V3(r * 1.1, r, r)), 0.005), 0.0022)
        }
        d = melt(d, toes, 0.010)
        return max(d, -p.y)                                                                        // flat underneath
    }
    static func leg(_ p: V3) -> Float {
        let k = knee, a = ankle
        var d = limb(p, V3(0.002, 0.80, 0.094), k, 0.082, 0.052)
        d = melt(d, limb(p, k, a + V3(0.002, 0.02, 0), 0.048, 0.031), 0.03)
        d = melt(d, ball(p, k + V3(0.030, 0.006, 0), V3(0.026, 0.034, 0.030)), 0.03)              // knee cap
        d = melt(d, ball(p, k + V3(0.034, -0.060, -0.002), V3(0.012, 0.018, 0.013)), 0.03)
        d = melt(d, ball(p, V3(-0.027, 0.378, 0.101), V3(0.042, 0.126, 0.047)), 0.050)            // calf: long and shallow, without an edge
        d = melt(d, limb(p, V3(-0.040, 0.24, 0.100), V3(-0.058, 0.055, 0.100), 0.018, 0.012), 0.03) // heel tendon
        d = melt(d, ball(p, a + V3(0.004, 0.006, 0.029), V3(0.013, 0.015, 0.009)), 0.012); d = melt(d, ball(p, a + V3(0.010, 0.012, -0.028), V3(0.013, 0.015, 0.009)), 0.012)
        return melt(d, foot(p), 0.030)
    }

    /// Points are measured from between the eyes, and the left half mirrors the right.
    static func headSolid(_ P: V3) -> Float {
        let p = P - face, z = abs(p.z), q = V3(p.x, p.y, z)
        var d = ball(p, V3(-0.016, 0.030, 0), V3(0.098, 0.086, 0.076))                             // skull
        d = melt(d, ball(p, V3(-0.045, 0.004, 0), V3(0.064, 0.066, 0.066)), 0.03)
        d = melt(d, ball(p, V3(0.022, -0.036, 0), V3(0.056, 0.082, 0.056)), 0.035)                 // face
        d = melt(d, ball(p, V3(0.044, 0.038, 0), V3(0.038, 0.036, 0.052)), 0.03)                   // forehead
        d = melt(d, limb(q, V3(-0.020, -0.052, 0.050), V3(0.054, -0.103, 0.016), 0.0125, 0.0140), 0.026)    // jaw
        d = melt(d, limb(q, V3(-0.020, -0.052, 0.052), V3(-0.018, -0.010, 0.060), 0.012, 0.010), 0.030)
        d = melt(d, ball(p, V3(0.068, -0.107, 0), V3(0.0155, 0.0140, 0.018)), 0.022)               // chin
        d = melt(d, ball(q, V3(0.044, -0.024, 0.040), V3(0.020, 0.014, 0.014)), 0.036)             // cheekbone
        d = melt(d, ball(q, V3(0.036, -0.060, 0.034), V3(0.028, 0.030, 0.019)), 0.036)             // cheek
        d = melt(d, limb(q, V3(0.080, 0.021, 0.010), V3(0.064, 0.022, 0.043), 0.0072, 0.0068), 0.018)      // brow
        d = carve(d, ball(q, V3(0.092, 0.000, 0.031), V3(0.0190, 0.0125, 0.0185)), 0.013)          // eye socket
        d = melt(d, ball(p, V3(0.064, -0.066, 0), V3(0.0255, 0.026, 0.031)), 0.024)                // around the mouth
        // Nose: one wedge that gets wider downward, with sides that slope into the cheeks. The nostrils' wings grow out of it.
        var n = limb(p, V3(0.0790, 0.012, 0), V3(0.0995, -0.029, 0), 0.0066, 0.0080)
        n = melt(n, limb(q, V3(0.0700, 0.004, 0.0050), V3(0.0830, -0.0320, 0.0095), 0.0060, 0.0085), 0.012)
        n = melt(n, ball(p, V3(0.1000, -0.0330, 0), V3(0.0100, 0.0088, 0.0098)), 0.010)
        n = melt(n, ball(q, V3(0.0890, -0.0378, 0.0122), V3(0.0102, 0.0072, 0.0060)), 0.007)
        d = melt(d, n, mix(0.005, 0.015, smooth(-0.044, -0.032, p.y)))                             // soft at the cheeks, clear at the lip. The shader paints the nostrils.
        // Lips, with the line of the mouth between them
        let c = V3(p.x + 13 * z * z, p.y, z)                                                       // follows the curve of the teeth
        d = melt(d, melt(ball(c, V3(0.0846, -0.0634, 0.0040), V3(0.0054, 0.0036, 0.0200)), ball(c, V3(0.0846, -0.0714, 0), V3(0.0060, 0.0044, 0.0185)), 0.0015), 0.009)
        d = carve(d, limb(c, V3(0.0912, -0.0672, 0), V3(0.0900, -0.0662, 0.0190), 0.0012, 0.0004), 0.004)
        d = carve(d, ball(p, V3(0.0905, -0.0855, 0), V3(0.0060, 0.0050, 0.0140)), 0.010)
        // Eyelids over the eyeball, with an almond-shaped opening
        let e = V3(0.0655, 0.0, 0.0312), lid = length(q - e) - 0.0136, u = (z - 0.0312) / 0.0146
        let gap = abs(p.y + 0.0006 - 0.0010 * u) - 0.0046 * max(0, 1 - u * u) + (abs(u) > 1 ? 0.004 * (abs(u) - 1) : 0)
        d = melt(d, lid, 0.004); d = max(d, -max(gap, 0.060 - p.x))
        // Ears
        let er = V3(-0.012, -0.012, 0.0780), tilt = V3(q.x - er.x + (q.y - er.y) * 0.22, q.y - er.y, q.z - er.z + (q.x - er.x) * 0.42)
        var ear = ball(tilt, .zero, V3(0.0170, 0.0310, 0.0070)); ear = carve(ear, ball(tilt, V3(0.002, 0.003, 0.0075), V3(0.0105, 0.0195, 0.0058)), 0.004); ear = melt(ear, ball(tilt, V3(0.013, -0.004, 0.003), V3(0.004, 0.007, 0.004)), 0.004)
        d = melt(d, ear, 0.006)
        // Neck
        let t = V3(P.x, P.y, abs(P.z))
        d = melt(d, limb(P, V3(-0.018, 1.46, 0), V3(-0.024, 1.630, 0), 0.057, 0.0500), 0.012)
        d = melt(d, limb(t, V3(-0.034, 1.640, 0.054), V3(0.020, 1.480, 0.018), 0.011, 0.010), 0.018)
        d = melt(d, ball(P, V3(0.028, 1.546, 0), V3(0.010, 0.015, 0.010)), 0.024)
        d = melt(d, ball(P, V3(0.004, 1.450, 0), V3(0.064, 0.046, 0.110)), 0.040)                 // top of the chest, in the open collar
        if P.y < 1.50 && P.x > -0.02 {
            // The part of the chest that shows in the open shirt. It lies just behind the cloth.
            var c = trunk.far(P) + 0.0085 + 0.0035 * expf(-P.z * P.z / 0.00018) * smooth(1.44, 1.38, P.y) + 0.05 * powf(max(0, P.y - 1.415) / 0.085, 2)      // sinks away under the neck
            c = both(c, max(t.z - 0.100, 0.005 - P.x)); d = melt(d, c, 0.020)
        }
        d = melt(d, limb(t, V3(0.066, 1.449, 0.016), V3(0.034, 1.455, 0.074), 0.0075, 0.004), 0.022)      // collarbones
        return d
    }
    static func hairSolid(_ P: V3) -> Float {
        let p = P - face, z = abs(p.z)
        var d = min(ball(p, V3(-0.016, 0.030, 0), V3(0.098, 0.086, 0.076)), ball(p, V3(-0.045, 0.004, 0), V3(0.064, 0.066, 0.066))) - 0.0095
        d = melt(d, ball(p, V3(0.036, 0.044, 0), V3(0.046, 0.044, 0.060)) - 0.002, 0.02)
        let line = p.x > 0.03 ? mix(0.012, 0.064, smooth(0.030, 0.060, p.x)) : p.x > 0.004 ? -0.022 : p.x > -0.030 ? 0.018 : mix(0.0, -0.058, smooth(-0.030, -0.062, p.x))
        d = max(d, (line - p.y) * 0.7); d = both(d, -ball(V3(p.x, p.y, z), V3(-0.008, -0.014, 0.084), V3(0.023, 0.034, 0.030)), 0.006)      // clear of the ears
        return d + 0.0014 * noise(V3(p.x * 60, p.y * 190, p.z * 190))
    }

    // MARK: Clothes

    static let trunk = Stack(k: [(0.850, -0.008, 0.140, 0.203), (0.94, -0.007, 0.137, 0.198), (1.05, 0.006, 0.123, 0.179), (1.16, 0.010, 0.116, 0.168), (1.27, 0.004, 0.125, 0.169), (1.36, -0.005, 0.124, 0.170), (1.43, -0.013, 0.106, 0.160), (1.480, -0.012, 0.078, 0.108), (1.502, -0.014, 0.069, 0.080)])
    static let hem: Float = 0.872
    static func sleeve(_ q: V3) -> Float { limb(q, shoulder + V3(-0.004, -0.018, -0.020), shoulder + normalize(elbow - shoulder) * 0.30, 0.051, 0.068) }
    /// The shirt is open above this height, and this wide on each side of the middle. The shader has the same line.
    static let opens: Float = 1.337
    static func gap(_ y: Float) -> Float { 0.36 * max(0, y - opens) }
    /// Far away the grid is coarser than cloth is thick, and a thin hem would break into teeth. So `solid` clothes are not hollow.
    static func shirt(_ p: V3, solid: Bool = false) -> Float {
        let q = V3(p.x, p.y, abs(p.z)), way = normalize(elbow - shoulder), end: Float = 0.225
        var d = trunk.far(p)
        let t = dot(q - shoulder, way)
        var s = Self.sleeve(q)
        // Folds: cloth hangs from the shoulders and chest, and gathers under the arm.
        let low = smooth(1.30, 0.95, p.y), arm = smooth(0.02, 0.16, t) * smooth(0.10, 0.17, q.z)
        d += 0.0042 * low * sinf(atan2f(p.z, p.x) * 7 + 2.2 * noise(p * 5) + 1.3) + 0.0045 * noise(V3(p.x * 9, p.y * 5, p.z * 9)) * (0.4 + low)
        s += 0.0022 * arm * sinf(t * 55 + q.x * 38 + 3 * noise(p * 7))
        let under = q.z - 0.10, tuck = 0.0014 * smooth(0.12, 0.03, length(V3(q.x, q.y - 1.33, under - 0.06))) * sinf((q.y + q.x * 0.6 + under) * 95)
        // Open ends: the sleeve, the hem and the neck are hollow
        d += tuck; s += tuck; let body = d, sleeve = s
        // Over the shoulder the sleeve and the shirt are one surface. Below the armpit they only touch.
        d = melt(both(body, hem - p.y), both(sleeve, t - end), mix(0.004, 0.045, smooth(1.345, 1.430, q.y)))
        // The seam around the arm: a shallow groove, with the sleeve slightly higher than the shirt
        let off = q.z - armhole(q.y), sewn = smooth(1.335, 1.365, q.y)
        d += sewn * (0.0016 * expf(-off * off / 0.000016) - 0.0014 * smooth(0, 0.008, off) * smooth(0.060, 0.020, off))
        if !solid { d = both(d, -max(sleeve + 0.0075, end - 0.045 - t, 0.004 - body)); d = both(d, -max(body + 0.0075, p.y - hem - 0.045)) }
        d = both(d, -max(length(V2(p.x + 0.014, p.z)) - 0.0625, 1.470 - p.y))
        d = both(d, p.y - 1.487)                  // the collar covers this edge
        // The top button is undone. The edges of the cloth lift a little and fall open.
        let gap = Self.gap(p.y), edge = q.z - gap
        if p.x > 0.02 && p.y > opens { d -= 0.0035 * smooth(0.030, 0, edge) * smooth(0, 0.05, p.y - opens) * smooth(1.46, 1.43, p.y) }
        return both(d, -max(edge, opens - p.y, 0.02 - p.x, -0.022 - trunk.far(p) - (p.y > 1.43 ? 1 : 0)), 0.007)
    }
    /// How far from the middle the sleeve is sewn on, at a height. The shader has the same line.
    static func armhole(_ y: Float) -> Float { 0.158 - 0.014 * sinf(.pi * max(0, min(1, (y - 1.335) / 0.150))) }
    static func collar(_ P: V3, thick: Float = 1) -> Float {
        // A low band around the neck. The collar folds over it, lies on the shoulders and chest, and falls open in front.
        let x = P.x + 0.014, z = abs(P.z), R = (x * x + z * z).squareRoot(), a = atan2f(z, x)       // 0 in front, pi behind
        let top = 1.500 + 0.036 * smooth(0.5, 2.5, a), drop = 0.044 + 0.022 * smooth(1.15, 0.55, a) + 0.021 * smooth(1.3, 2.3, a)
        let flare: Float = 0.013                 // the top edge leans away from the neck
        func out(_ y: Float) -> Float {
            let c = trunk.at(y), r: Float = 2.3, under = powf(powf(abs(cosf(a)) / c.d, r) + powf(sinf(a) / c.w, r), -1 / r) + 0.0065       // on the shirt
            let free = 0.0655 + flare + 0.034 * powf(max(0, (top - y) / drop), 0.75); return mix(both(free, under, 0.010), free, smooth(1.482, 1.506, y))
        }
        let slope = out(P.y), steep = (out(P.y - 0.002) - out(P.y + 0.002)) / 0.004
        var d = both(abs(R - slope) / (1 + steep * steep).squareRoot() - 0.0028 * thick, both(P.y - top, top - drop - P.y)); d = both(d, 0.043 + 0.46 * max(0, top - P.y) - z - (x < 0 ? 1 : 0))
        return melt(d, max(abs(R - 0.0625 - flare * smooth(1.470, top, P.y)) - 0.0025 * thick, max(P.y - top + 0.002, 1.47 - P.y, 0.054 - z - (x < 0 ? 1 : 0))), 0.004)
    }
    static let seat = Stack(k: [(0.700, -0.004, 0.104, 0.176), (0.800, -0.004, 0.112, 0.176), (0.88, -0.006, 0.118, 0.168), (0.96, -0.004, 0.108, 0.154), (1.045, 0, 0.096, 0.146)])
    static func shorts(_ p: V3, solid: Bool = false) -> Float {
        let q = V3(p.x, p.y, abs(p.z)), hem: Float = 0.535, top = V3(-0.002, 0.88, 0.088), low = V3(0.008, 0.50, 0.102)
        var d = both(seat.far(p), 0.790 - p.y, 0.080)
        d = melt(d, melt(ball(q, V3(-0.044, 0.890, 0.072), V3(0.076, 0.080, 0.076)), ball(p, V3(0.02, 0.86, 0), V3(0.085, 0.06, 0.07)), 0.03), 0.04)
        // The cloth hangs straight down from the fullest part of the seat. It does not follow the body back in.
        var l = melt(limb(q, top, low, 0.085, 0.091), limb(q, V3(-0.026, 0.885, 0.082), V3(0.000, 0.560, 0.103), 0.097, 0.088), 0.02)
        l = melt(l, limb(q, V3(0.018, 0.870, 0.084), V3(0.010, 0.560, 0.103), 0.091, 0.088), 0.02)
        d = melt(d, ball(p, V3(-0.004, 0.815, 0), V3(0.082, 0.060, 0.050)), 0.035)               // the cloth between the legs
        l += 0.0035 * sinf(atan2f(q.z - 0.10, q.x) * 5 + 2 * noise(p * 6)) * smooth(0.80, 0.56, p.y) + 0.005 * noise(V3(p.x * 8, p.y * 6, p.z * 8))
        d = both(melt(d, l, 0.070), hem - p.y); let cloth = l + 0.0075
        // A few soft folds hang down the front of each leg. They stay apart, because folds that meet in one point look like a drain.
        d += 0.0018 * smooth(0.02, 0.07, p.x) * smooth(0.90, 0.80, p.y) * smooth(0.60, 0.72, p.y) * sinf(q.z * 62 + (p.y - 0.8) * 9 + 2.5 * noise(V3(p.x * 4, p.y * 5, p.z * 7)))
        d = both(d, trunk.far(V3(p.x, max(p.y, 0.872), p.z)) + mix(-0.012, 0.007, smooth(0.80, 0.868, p.y)), 0.010)      // under the shirt, never through it
        let apart = mix(-0.030, 0.012, smooth(0.790, 0.735, p.y)) - q.z; d = both(d, apart, 0.010)                             // the legs never join below the seam
        // Cargo pocket: a layer of the same cloth that follows the leg around, fuller at the bottom, under a flap
        let u = atan2f(q.x - 0.003, q.z - 0.095) * 0.088, v = q.y - 0.688
        func patch(_ w: Float, _ h: Float, _ at: Float, _ edge: Float) -> Float { let a = V2(abs(u) - w + 0.010, abs(v - at) - h + 0.010); return smooth(0.0005, -edge, length(simd_max(a, .zero)) + min(max(a.x, a.y), 0) - 0.010) }
        let full = 0.0042 + 0.0050 * smooth(0.05, -0.045, v) * smooth(0.066, 0.02, abs(u)) + 0.0016 * noise(V3(u * 28, v * 22, 5))
        d -= max(full * patch(0.064, 0.076, 0, 0.0070), (0.0082 + 0.0012 * noise(V3(u * 30, v * 30, 9))) * patch(0.067, 0.0235, 0.0570 + 1.5 * u * u, 0.0075))
        return solid ? d : both(d, -max(cloth, apart + 0.0075, p.y - hem - 0.05))
    }
    static func soles(_ p: V3) -> Float {
        let c = ankle.z, x = p.x, q = V3(x, 0, p.z), wide = limb(q, V3(-0.048, 0, c), V3(0.118, 0, c + 0.005), 0.038, 0.053), tip = limb(q, V3(0.118, 0, c + 0.005), V3(0.160, 0, c - 0.006), 0.053, 0.044)
        return both(melt(wide, tip, 0.01), both(p.y - 0.004 - 0.004 * smooth(0.03, -0.07, x), -sole - p.y, 0.002), 0.004)
    }
    static func straps(_ p: V3) -> Float {
        let skin = min(foot(p), melt(leg(p), 1, 0.01)), z = p.z - ankle.z
        let front = abs(p.x - 0.098 + 0.10 * z) - 0.017, mid = abs(p.x - 0.030 - 0.35 * (p.y - 0.05)) - 0.013, heel = abs(p.y - 0.062 - 0.25 * p.x) - 0.009
        let around = min(max(front, 0.006 - p.y), min(max(mid, 0.006 - p.y), max(heel, p.x - 0.030)))
        let buckle = box(p, V3(0.036, 0.062, ankle.z + 0.041), V3(0.010, 0.009, 0.005), 0.002)
        return min(both(abs(skin - 0.0024) - 0.0021, around, 0.002), buckle)
    }

    // MARK: Solids to triangles

    /// Finds the surface of a solid inside a box. Each square cell on the surface gets one point.
    static func skin(_ lo: V3, _ hi: V3, _ cell: Float, _ stuff: Stuff, _ f: Solid) -> Shape {
        let n = SIMD3<Int>(Int(((hi.x - lo.x) / cell).rounded(.up)) + 1, Int(((hi.y - lo.y) / cell).rounded(.up)) + 1, Int(((hi.z - lo.z) / cell).rounded(.up)) + 1), sx = n.x, sxz = n.x * n.z
        var val = [Float](repeating: 0, count: sxz * n.y); var out = Shape()
        val.withUnsafeMutableBufferPointer { b in let b = b; nonisolated(unsafe) let g = f, w = b; DispatchQueue.concurrentPerform(iterations: n.y) { y in 
            // One sample tells whether a block of 8 cells can hold any surface. Most cannot.
            if y % 8 != 0 { return }; let reach = cell * 8 * 0.87 * 2.6
            for bz in Swift.stride(from: 0, to: n.z, by: 8) { for bx in Swift.stride(from: 0, to: n.x, by: 8) {
                let mid = g(lo + (V3(Float(bx), Float(y), Float(bz)) + 3.5) * cell), all = abs(mid) > reach
                for yy in y..<min(n.y, y + 8) { for z in bz..<min(n.z, bz + 8) { for x in bx..<min(n.x, bx + 8) { w[yy * sxz + z * sx + x] = all ? mid : g(lo + V3(Float(x), Float(yy), Float(z)) * cell) } } }
            } }
        } }
        var id = [Int32](repeating: -1, count: val.count), pts: [V3] = []
        for y in 0..<n.y - 1 { for z in 0..<n.z - 1 { for x in 0..<n.x - 1 {
            let k = y * sxz + z * sx + x; var mask = 0, c: (Float, Float, Float, Float, Float, Float, Float, Float) = (val[k], val[k + 1], val[k + sx], val[k + sx + 1], val[k + sxz], val[k + sxz + 1], val[k + sxz + sx], val[k + sxz + sx + 1])
            withUnsafeBytes(of: &c) { r in let v = r.bindMemory(to: Float.self); for j in 0..<8 where v[j] < 0 { mask |= 1 << j }
                if mask == 0 || mask == 255 { return }
                var s = V3.zero, m: Float = 0
                for n in 0..<12 { let a = Int(0x32105410_6420 as UInt64 >> UInt64(n * 4)) & 15, e = a + (n < 4 ? 1 : n < 8 ? 2 : 4), p = v[a], q = v[e]; if (p < 0) == (q < 0) { continue }
                    let t = p / (p - q); func at(_ j: Int) -> V3 { V3(Float(j & 1), Float(j >> 2 & 1), Float(j >> 1 & 1)) }; s += at(a) + (at(e) - at(a)) * t; m += 1 }
                id[k] = Int32(pts.count); pts.append(lo + (V3(Float(x), Float(y), Float(z)) + s / m) * cell)
            }
        } } }
        out.v = [Vert](repeating: Vert(p: .zero, n: V3(0, 1, 0), aux: Float(stuff.rawValue) + 0.5), count: pts.count)
        out.v.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let w = b, g = f; let P = pts; DispatchQueue.concurrentPerform(iterations: (P.count + 255) / 256) { j in for i in j * 256..<min(P.count, j * 256 + 256) {
            var p = P[i]; let e = min(cell * 0.4, 0.0009)
            func slope(_ p: V3) -> V3 { V3(g(p + V3(e, 0, 0)) - g(p - V3(e, 0, 0)), g(p + V3(0, e, 0)) - g(p - V3(0, e, 0)), g(p + V3(0, 0, e)) - g(p - V3(0, 0, e))) / (2 * e) }
            let s = slope(p), l = length(s); if l > 0.2 { let move = g(p) / l; p -= s / l * max(-cell * 0.5, min(cell * 0.5, move)) }
            let m = slope(p), h = length(m); w[i].p = p; let n = h > 1e-4 ? m / h : V3(0, 1, 0); w[i].n = n
            // Creases are darker: look along the normal, and see how soon something else comes near.
            var shut: Float = 0; for (d, k) in [(0.005, 0.30), (0.012, 0.28), (0.026, 0.26), (0.050, 0.26)] as [(Float, Float)] { shut += k * max(0, min(1, 1 - g(p + n * d) / d)) }
            w[i].open = max(0.12, 1 - 1.15 * shut)
        } } }
        func quad(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32, _ flip: Bool) { if a < 0 || b < 0 || c < 0 || d < 0 { return }; let q = (UInt32(a), UInt32(flip ? d : b), UInt32(c), UInt32(flip ? b : d)); out.i.append(q.0); out.i.append(q.1); out.i.append(q.2); out.i.append(q.0); out.i.append(q.2); out.i.append(q.3) }
        for y in 1..<n.y - 1 { for z in 1..<n.z - 1 { for x in 1..<n.x - 1 {
            let k = y * sxz + z * sx + x, a = val[k] < 0
            if a != (val[k + 1] < 0) { quad(id[k], id[k - sx], id[k - sx - sxz], id[k - sxz], !a) }
            if a != (val[k + sx] < 0) { quad(id[k], id[k - sxz], id[k - 1 - sxz], id[k - 1], !a) }
            if a != (val[k + sxz] < 0) { quad(id[k], id[k - 1], id[k - 1 - sx], id[k - sx], !a) }
        } } }
        return out
    }
    static func mirror(_ s: Shape) -> Shape {
        var m = s; let swap: [UInt8] = [0, 1, 2, 6, 7, 8, 3, 4, 5, 13, 14, 15, 16, 9, 10, 11, 12]
        for k in m.v.indices { m.v[k].p.z *= -1; m.v[k].n.z *= -1; m.v[k].bones = (swap[Int(m.v[k].bones.0)], swap[Int(m.v[k].bones.1)]) }
        for k in Swift.stride(from: 0, to: m.i.count, by: 3) { m.i.swapAt(k + 1, k + 2) }
        return m
    }
    /// Which bones move a point. Around a joint, two bones share it.
    private static func bind(_ s: Shape, _ f: (V3) -> (Bone, Bone, Float)) -> Shape { var s = s; for k in s.v.indices { let b = f(s.v[k].p); s.v[k].bones = (UInt8(b.0.rawValue), UInt8(b.1.rawValue)); s.v[k].weight = max(0, min(1, b.2)) }; return s }

    /// The whole person. A rough one, for a distance, has larger cells.
    static func make(rough: Float = 1) -> Shape {
        var all = Shape(); func add(_ s: Shape) { let b = UInt32(all.v.count); all.v += s.v; all.i += s.i.map { $0 + b } }
        func pair(_ s: Shape) { add(s); add(mirror(s)) }
        let armway = normalize(elbow - shoulder)
        func armBones(_ p: V3) -> (Bone, Bone, Float) {
            let e = dot(p - elbow, normalize(wrist - elbow)), w = p.y - wrist.y
            return w < 0.035 ? (.foreR, .handR, smooth(-0.020, 0.030, w)) : (.armR, .foreR, smooth(0.040, -0.040, e))
        }
        func footBones(_ p: V3) -> (Bone, Bone, Float) { p.x > 0.06 ? (.footR, .toesR, smooth(0.145, 0.095, p.x)) : (.shinR, .footR, p.y < 0.03 ? 0 : smooth(0.050, 0.120, p.y)) }
        pair(bind(skin(V3(-0.09, 0.665, 0.15), V3(0.10, 1.34, 0.32), 0.0027 * rough, .skin, { max(arm($0), dot($0 - shoulder, armway) - 9, $0.y - 1.268) }), armBones))
        pair(bind(skin(V3(-0.13, -0.008, 0.01), V3(0.21, 0.66, 0.20), 0.0034 * rough, .skin, { max(leg($0), $0.y - 0.65) }), { p in p.y < 0.20 ? footBones(p) : (.thighR, .shinR, smooth(0.450, 0.560, p.y)) }))
        add(bind(skin(V3(-0.13, 1.20, -0.15), V3(0.14, 1.815, 0.15), 0.0021 * rough, .skin, { max(headSolid($0), ($0.x > 0.01 ? 1.225 : 1.43) - $0.y) }), { p in (.head, .chest, smooth(1.485, 1.590, p.y + 0.25 * max(0, p.x))) }))
        add(bind(skin(V3(-0.14, 1.60, -0.10), V3(0.10, 1.83, 0.10), 0.0026 * rough, .hair, hairSolid), { _ in (.head, .head, 1) }))
        func shirtBones(_ p: V3) -> (Bone, Bone, Float) {
            let z = abs(p.z), t = dot(V3(p.x, p.y, z) - shoulder, armway), w = smooth(-0.045, 0.085, t) * smooth(-0.014, 0.014, trunk.far(p) - sleeve(V3(p.x, p.y, z))) * smooth(0.250, 0.230, t)       // the side of the shirt does not follow the arm
            return w > 0.001 ? (p.z > 0 ? .armR : .armL, .chest, w) : (.chest, .hips, smooth(1.00, 1.22, p.y))
        }
        add(bind(skin(V3(-0.17, 0.855, -0.36), V3(0.17, 1.545, 0.36), 0.0044 * rough, .shirt, { shirt($0, solid: rough > 1) }), shirtBones))
        add(bind(skin(V3(-0.14, 1.42, -0.16), V3(0.13, 1.55, 0.16), 0.0019 * rough, .shirt, { collar($0, thick: max(1, 0.75 * rough)) }), { _ in (.chest, .chest, 1) }))
        add(bind(skin(V3(-0.17, 0.525, -0.235), V3(0.15, 1.055, 0.235), 0.0042 * rough, .shorts, { shorts($0, solid: rough > 1) }), { p in let side = smooth(0.875, 0.72, p.y) * max(smooth(0.76, 0.72, p.y), smooth(0, 0.06, abs(p.z))); return (p.z > 0 ? .thighR : .thighL, .hips, side) }))
        pair(bind(skin(V3(-0.10, -0.028, 0.03), V3(0.225, 0.016, 0.17), 0.0028 * rough, .sole, soles), footBones))
        pair(bind(skin(V3(-0.11, -0.004, 0.03), V3(0.15, 0.115, 0.17), 0.0020 * min(rough, 1.6), .leather, straps), footBones))
        // Eyes, buttons and the hat are simple round shapes.
        var m = Mesh(); func part(_ s: Stuff) -> Mat { Mat(rawValue: s.rawValue)! }
        func round(_ nu: Int, _ nv: Int, _ s: Stuff, _ f: (Float, Float) -> V3, _ b: Bone, _ shade: Float = 0.5) {
            m = Mesh(); m.surface(max(8, Int(Float(nu) / rough)), max(4, Int(Float(nv) / rough)), part(s), shade) { u, v in f(u * 2 * .pi, v) }
            add(Shape(v: m.v.map { Vert(p: $0.p, n: V3($0.nx, $0.ny, $0.nz), aux: $0.aux, bones: (UInt8(b.rawValue), UInt8(b.rawValue)), weight: 1) }, i: m.i))
        }
        for s: Float in [1, -1] { round(28, 16, .eye, { u, v in face + V3(0.0655, 0, 0.0312 * s) + 0.0118 * V3(cosf(v * .pi), sinf(v * .pi) * cosf(u), sinf(v * .pi) * sinf(u)) }, .head, s > 0 ? 0.8 : 0.2) }
        for k in 0..<6 { let y = 1.405 - 0.088 * Float(k), c = trunk.at(y), z = y > opens ? gap(y) + 0.0085 : 0, x = c.x + c.d * powf(1 - powf(z / c.w, 2.3), 1 / 2.3) + (z > 0 ? 0.0032 : 0); round(12, 5, .button, { u, v in V3(x + 0.0022 + 0.0022 * cosf(v * 1.5), y + 0.0056 * sinf(v * 1.57) * cosf(u), z + 0.0056 * sinf(v * 1.57) * sinf(u)) }, y > 1.08 ? .chest : .hips) }
        let hat = face + V3(-0.014, 0.052, 0), lean: Float = 0.10
        let line: [V2] = [V2(-0.004, 0.030), V2(-0.002, -0.002), V2(0.030, -0.006), V2(0.062, -0.013), V2(0.084, -0.019), V2(0.0855, -0.0165), V2(0.062, -0.0095), V2(0.030, -0.002), V2(0.004, 0.003), V2(0.001, 0.010), V2(-0.001, 0.036), V2(-0.004, 0.066), V2(-0.014, 0.088), V2(-0.036, 0.100), V2(-0.062, 0.098), V2(-0.094, 0.094)]
        func hatPoint(_ u: Float, _ v: Float) -> V3 {
            let t = v * Float(line.count - 1), i = min(line.count - 2, Int(t)), f = t - Float(i)
            let a = line[max(i - 1, 0)], b = line[i], c = line[i + 1], e = line[min(i + 2, line.count - 1)]
            var q = b + (c - b) * f
            if i >= 9 {      // a smooth curve through the points of the crown
                let m0 = (c - a) * 0.5, m1 = (e - b) * 0.5, f2 = f * f, f3 = f2 * f
                q = b * (2 * f3 - 3 * f2 + 1); q += m0 * (f3 - 2 * f2 + f); q += c * (3 * f2 - 2 * f3); q += m1 * (f3 - f2)
            }
            let cu = cosf(u), su = sinf(u)
            if q.x > 0.02 { q.x *= 1 + 0.035 * noise(V3(3 * cu, 3 * su, 4)) + 0.022 * noise(V3(14 * cu, 14 * su, 9)) }      // an uneven edge
            // The brim was bent in three places, and is wavy everywhere
            func near(_ at: Float, _ w: Float) -> Float { var d = u - at; d -= (d / (2 * .pi)).rounded() * 2 * .pi; return expf(-d * d / (w * w)) }
            var wave: Float = 0.13 * sinf(u * 2 + 0.6); wave += 0.10 * sinf(u * 3 + 2); wave += 0.12 * cosf(u * 2); wave += 0.05 * sinf(u * 7 + 1)
            wave += 0.42 * near(1.9, 0.45); wave -= 0.30 * near(5.0, 0.35); wave -= 0.22 * near(0.35, 0.3)
            let deepR = max(0.108 + q.x, 0), wideR = max(0.0885 + q.x * (q.x < 0 ? 0.885 : 1), 0)
            var p = V3(deepR * cu, q.y + max(0, q.x) * wave, wideR * su)
            if q.y > 0.034 {      // dents, and a crease along the top
                let dents: [(V3, Float, Float)] = [(V3(0.085, 0.080, 0.045), 0.040, 0.017), (V3(-0.050, 0.070, -0.075), 0.045, 0.015), (V3(0.030, 0.062, -0.085), 0.028, 0.009)]
                for (c, r, deep) in dents { let o = p - c, k: Float = expf(-dot(o, o) / (r * r)), way = normalize(V3(c.x, 0.03, c.z)); p -= way * (deep * k) }
                let z = p.z - 0.008, fold: Float = expf(-z * z / 0.0007) * smooth(0.075, 0.095, q.y); p.y -= 0.016 * fold * smooth(-0.10, 0.02, p.x)
            }
            return hat + V3(p.x * cosf(lean) + p.y * sinf(lean), p.y * cosf(lean) - p.x * sinf(lean), p.z)
        }
        round(96, 60, .straw, { u, v in hatPoint(u, v) }, .head)
        round(72, 6, .band, { u, v in let p = hatPoint(u, (9.1 + 1.0 * v) / 15), o = V3(cosf(u), 0, sinf(u)); return p + o * 0.0022 }, .head)
        return all
    }
    private static func mix3(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
}
