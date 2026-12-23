import Foundation
import simd
import IslandRules

/// Your own hand and what it holds: their shapes, and how they move. The rest of your body is not drawn.
/// In the shape of the hand, x points out of the knuckles, y out of the thumb side, and z out of the back of the hand.
struct Hands {
    var tool: Tool = .hands
    private var shown: Tool = .hands, change: Float = 1        // 0 while the hand is below the view, to swap the tool
    private var clock: Float = 9, landed = true, sore: Float = 9
    private var last: (hand: M4, tool: M4)?
    static let beat: [Tool: (hit: Float, all: Float)] = [.hands: (0.20, 0.52), .axe: (0.40, 0.86), .shovel: (0.4, 1)]
    /// How a swing ends: it bites into wood, bounces off something hard, or meets nothing at all.
    enum End { case bite, bounce, miss }
    var end = End.bite
    /// True in the one frame where the hand starts to move forward.
    private(set) var swings = false
    var length: Float { Self.beat[shown]!.all + (end == .miss ? 0.26 : end == .bounce ? 0.06 : 0) }
    var busy: Bool { clock < length || sore < 1.3 || shown != tool || change < 1 }
    mutating func start() { if !busy { clock = 0; landed = false; end = .bite } }
    mutating func hurt() { sore = 0 }

    /// Moves the hand. True at the moment that a blow lands.
    mutating func update(_ dt: Float) -> Bool {
        let turn = Self.beat[shown]!.hit * 0.62; swings = !landed && clock < turn && clock + dt >= turn; clock += dt; sore += dt
        if shown != tool { change -= dt * 7; if change <= 0 { change = 0; shown = tool } } else { change = min(1, change + dt * 5) }
        if !landed && clock >= Self.beat[shown]!.hit { landed = true; return true }
        return false
    }
    private typealias Pose = (at: V3, knuckles: V3, thumb: V3)      // right, up and forward
    private static let still: [Tool: Pose] = [.hands: (V3(0.235, -0.185, 0.47), V3(-0.22, 0.22, 1), V3(-0.25, 1, -0.1)), .axe: (V3(0.27, -0.33, 0.56), V3(-0.50, 0.06, 0.8), V3(-0.20, 0.80, 0.62)), .shovel: (V3(0.27, -0.33, 0.56), V3(-0.50, 0.06, 0.8), V3(-0.20, 0.80, 0.62))]
    private static let back: [Tool: Pose] = [.hands: (V3(0.27, -0.17, 0.36), V3(-0.12, 0.16, 1), V3(-0.45, 1, 0)), .axe: (V3(0.36, 0.01, 0.46), V3(0.35, 0.45, 0.75), V3(0.75, 0.62, -0.25)), .shovel: (V3(0.25, -0.235, 0.52), V3(-0.55, -0.1, 0.8), V3(-0.12, 0.93, 0.42))]
    private static let blow: [Tool: Pose] = [.hands: (V3(0.05, -0.065, 0.82), V3(-0.30, 0.46, 1), V3(-0.9, 0.35, -0.3)), .axe: (V3(0.13, -0.17, 0.60), V3(-1, -0.12, 0.10), V3(0.02, 0.16, 1)), .shovel: (V3(0.25, -0.235, 0.52), V3(-0.55, -0.1, 0.8), V3(-0.12, 0.93, 0.42))]
    /// Where a swing ends that meets nothing: far past the target, low on the other side.
    private static let past: [Tool: Pose] = [.hands: (V3(-0.09, -0.13, 0.86), V3(-0.52, 0.36, 1), V3(-1, 0.10, -0.4)), .axe: (V3(-0.27, -0.33, 0.50), V3(-0.95, -0.12, 0.30), V3(-0.10, -0.42, 0.90)), .shovel: (V3(0.25, -0.235, 0.52), V3(-0.55, -0.1, 0.8), V3(-0.12, 0.93, 0.42))]
    private static func turn(_ p: Pose) -> simd_quatf { let x = normalize(p.knuckles), z0 = cross(V3(x.x, x.y, -x.z), V3(p.thumb.x, p.thumb.y, -p.thumb.z)), z = normalize(z0), X = V3(x.x, x.y, -x.z); return simd_quatf(simd_float3x3(X, cross(z, X), z)) }

    /// Where the hand and the tool are in the world, for a view.
    mutating func place(_ c: Camera, _ dt: Float) -> WalkRenderer.Held {
        let b = Self.beat[shown]!, A = Self.still[shown]!, B = Self.back[shown]!, C = Self.blow[shown]!
        let wind = b.hit * 0.62
        var at = A.at, q = Self.turn(A)
        func blend(_ a: Pose, _ b: Pose, _ t: Float) { at = a.at + (b.at - a.at) * t; q = simd_slerp(Self.turn(a), Self.turn(b), t) }
        if clock < wind { let t = clock / wind; blend(A, B, t * t * (3 - 2 * t)) }
        else if clock < b.hit { let t = (clock - wind) / (b.hit - wind); blend(B, C, t * t) }
        else if end == .miss {
            let P = Self.past[shown]!, t = clock - b.hit, go: Float = 0.20
            if t < go { let u = 1 - t / go; blend(C, P, 1 - u * u) } else if clock < length { let u = min(1, (t - go) / (length - b.hit - go)); blend(P, A, u * u * (3 - 2 * u)); at.y -= 0.10 * sinf(.pi * u) }
        } else if end == .bounce {
            // Thrown back in an instant, and the shock runs through the handle
            let t = clock - b.hit, k: Float = shown == .axe ? 0.50 : 0.42, go: Float = 0.11
            if t < go { let u = 1 - t / go; blend(C, B, k * (1 - u * u)) } else if clock < length { let u = (t - go) / (length - b.hit - go); blend(C, B, k); let q0 = q, p0 = at, s = u * u * (3 - 2 * u); at = p0 + (A.at - p0) * s; q = simd_slerp(q0, Self.turn(A), s) }
            let shock = expf(-t * 13) * sinf(t * 95); q = q * simd_quatf(angle: 0.10 * shock, axis: V3(0, 0, 1)); at.x += 0.008 * shock
        }
        else if clock < b.hit + 0.07 { blend(C, C, 0) }
        else if clock < b.all { let t = (clock - b.hit - 0.07) / (b.all - b.hit - 0.07); blend(C, A, t * t * (3 - 2 * t)) }
        // Shaking out a sore hand
        if sore < 1.3 && clock > b.hit + 0.1 { let k = sinf(.pi * min(1, sore / 1.3)); at += V3(-0.06, 0.05 + 0.018 * sinf(sore * 41), 0) * k; q = q * simd_quatf(angle: 0.55 * k * sinf(sore * 41), axis: V3(0, 0, 1)) }
        let down = 1 - change; at.y -= 0.42 * down * down
        // From the view to the world
        let F = V3(sinf(c.yaw) * cosf(c.pitch), sinf(c.pitch), -cosf(c.yaw) * cosf(c.pitch)), R = V3(cosf(c.yaw), 0, sinf(c.yaw)), U = cross(R, F), view = simd_float3x3(R, U, -F)
        let turn = view * simd_float3x3(q), p = c.eye + R * at.x + U * at.y + F * at.z
        func m(_ o: V3) -> M4 { M4(SIMD4(turn.columns.0, 0), SIMD4(turn.columns.1, 0), SIMD4(turn.columns.2, 0), SIMD4(p - turn * o, 1)) }
        let now = (hand: m(Self.rest), tool: m(.zero)), was = last ?? now; last = now
        return WalkRenderer.Held(hand: now.hand, oldHand: was.hand, tool: now.tool, oldTool: was.tool, axe: shown == .axe)
    }

    // MARK: Shapes

    /// The skin is painted by height, as on the man on the beach, so the hand is made at the height of an arm.
    private static let rest = V3(0, 1.2, 0)
    /// Distance from the hand, then half the width and half the thickness of the arm there
    private static let arm: [V3] = [V3(0, 0.034, 0.0215), V3(0.055, 0.0315, 0.0215), V3(0.090, 0.0300, 0.0215), V3(0.130, 0.0302, 0.0230), V3(0.170, 0.0314, 0.0256), V3(0.210, 0.0328, 0.0284), V3(0.250, 0.0334, 0.0300), V3(0.300, 0.0338, 0.0314), V3(0.380, 0.0338, 0.0322), V3(0.980, 0.0380, 0.0380)]
    static func fist(clenched: Bool) -> PersonShape.Shape {
        typealias S = PersonShape
        func solid(_ P: V3) -> Float {
            let p = P - rest
            // The arm is flat and narrow at the wrist, and gets thick and round towards the elbow.
            let t = max(0, -p.x), n = Self.arm.lastIndex { $0.x <= t } ?? 0, a = Self.arm[n], b = Self.arm[min(n + 1, Self.arm.count - 1)], f = b.x > a.x ? min(1, (t - a.x) / (b.x - a.x)) : 0, g = a + (b - a) * f
            let e = V2(p.y - 0.001 + 0.048 * t, p.z - 0.009 + 0.012 * min(t, 0.5)), k0 = simd_length(e / V2(g.y, g.z)), k1 = simd_length(e / V2(g.y * g.y, g.z * g.z))
            var d = max(k1 > 1e-6 ? k0 * (k0 - 1) / k1 : -g.z, p.x + 0.040)
            d = S.melt(d, S.ball(p, V3(-0.088, -0.024, 0.016), V3(0.011, 0.008, 0.009)), 0.012)                          // the small bone at the wrist
            d = S.melt(d, S.limb(p, V3(-0.070, 0.012, 0.000), V3(-0.040, 0.022, -0.008), 0.0140, 0.0140), 0.020)          // heel of the hand, on both sides
            d = S.melt(d, S.limb(p, V3(-0.070, -0.012, -0.001), V3(-0.026, -0.026, -0.008), 0.0140, 0.0150), 0.022)
            d = S.melt(d, S.ball(p, V3(-0.024, 0.002, 0.012), V3(0.052, 0.046, 0.021)), 0.030)                           // back of the hand
            d = S.melt(d, S.ball(p, V3(-0.038, 0.020, -0.009), V3(0.027, 0.014, 0.015)), 0.018)                          // ball of the thumb
            for (k, y) in [Float(0.031), 0.0105, -0.0100, -0.0290].enumerated() {
                let r: Float = [0.0108, 0.0112, 0.0106, 0.0094][k], x: Float = [0.034, 0.038, 0.035, 0.028][k], a = V3(x, y, 0.020), b = V3(x + 0.004, y * 0.94, -0.019), c = V3(x - 0.028, y * 0.92, -0.034), e = V3(x - 0.036, y * 0.90, -0.017)
                var f = S.limb(p, V3(-0.020, y * 0.80, 0.017), a, 0.0095, r + 0.0008); f = S.melt(f, S.limb(p, a, b, r, r * 0.97), 0.004); f = S.melt(f, S.limb(p, b, c, r * 0.97, r * 0.90), 0.004); f = S.melt(f, S.limb(p, c, e, r * 0.90, r * 0.82), 0.004)
                d = S.melt(d, f, k == 0 ? 0.0045 : 0.0030)
            }
            // The palm behind the grip, the web of the thumb, and the inside of the fist. A handle hides the last one.
            d = S.melt(d, S.limb(p, V3(-0.021, -0.024, -0.004), V3(-0.022, 0.024, -0.004), 0.0125, 0.0130), 0.008)
            d = S.melt(d, S.ball(p, V3(-0.027, 0.029, -0.008), V3(0.015, 0.0115, 0.014)), 0.010)
            d = S.melt(d, S.limb(p, V3(0.006, -0.026, -0.006), V3(0.006, clenched ? 0.019 : 0.020, -0.006), clenched ? 0.021 : 0.0120, clenched ? 0.021 : 0.0125), 0.003)
            d = S.melt(d, S.limb(p, V3(-0.030, 0.012, -0.016), V3(-0.017, 0.022, -0.027), 0.0110, 0.0095), 0.006)
            // The thumb folds across the front of the curled fingers. Only its root is part of the palm.
            d = S.melt(d, S.limb(p, V3(-0.050, 0.022, -0.010), V3(-0.027, 0.0375, -0.026), 0.0125, 0.0108), 0.010)
            var u = S.limb(p, V3(-0.027, 0.0375, -0.026), V3(0.000, 0.0330, -0.0500), 0.0106, 0.0098)
            u = S.melt(u, S.ball(p, V3(0.001, 0.0325, -0.0510), V3(0.0108, 0.0108, 0.0104)), 0.004)
            u = S.melt(u, S.limb(p, V3(0.000, 0.0330, -0.0500), V3(0.0165, 0.0090, -0.0555), 0.0096, 0.0082), 0.0035)
            return S.melt(d, u, 0.0016)
        }
        var s = PersonShape.skin(rest + V3(-1.02, -0.10, -0.072), rest + V3(0.065, 0.075, 0.065), 0.0015, .skin, solid)
        for k in s.v.indices { s.v[k].bones = (0, 0); s.v[k].weight = 1 }
        return s
    }
    /// An axe from the wreck: a branch for a handle, a piece of painted wing for the head, and vines that tie them together.
    static func axe() -> Mesh {
        var m = Mesh(); let grip = V3(0.004, 0, -0.006)
        func shaft(_ t: Float) -> V3 { let y = mix(-0.17, 0.545, t); return grip + V3(0.012 * sinf(t * 5.2), y, 0.005 * sinf(t * 7 + 1)) }
        m.surface(14, 40, .wood, 0) { u, v in let a = u * 2 * .pi, r = 0.0138 * (1 + 0.10 * noise(V3(cosf(a), sinf(a), v * 9)) + 0.25 * smooth(0.06, 0, v)); return shaft(v) + V3(cosf(a) * r * 1.22, 0, sinf(a) * r) }
        for t in [Float(0), 1] { let c = shaft(t); m.surface(14, 2, .wood, 0.5) { u, v in c + V3(cosf(u * 6.2832) * 0.0165 * v, (t - 0.5) * 0.004 * (1 - v), sinf(u * 6.2832) * 0.0138 * v) } }
        // The head, seen from the side: narrow at the shaft and wide at the edge
        let hub = shaft(0.90)
        func half(_ x: Float) -> Float { 0.030 + 0.034 * smooth(0.02, 0.17, x) }
        func thick(_ x: Float) -> Float { x < -0.03 ? 0.0085 : 0.0095 * powf(max(0, 1 - (x + 0.03) / 0.205), 0.8) + 0.0004 }
        for side: Float in [-1, 1] { for (x0, x1, mat, shade) in [(Float(-0.060), Float(0.140), Mat.stripe, Float(0.5)), (0.140, 0.175, .metal, 1)] {
            m.surface(16, 8, mat, shade) { u, v in let x = mix(x0, x1, u), y = (v * 2 - 1) * half(x), bow = x + 0.012 * (1 - (v * 2 - 1) * (v * 2 - 1)) * smooth(0.10, 0.17, x); return hub + V3(bow, y + 0.10 * x * x, side * thick(x)) }
        } }
        for e: Float in [-1, 1] { m.surface(16, 1, .metal, 1) { u, v in let x = mix(-0.060, 0.175, u); return hub + V3(x, e * half(x) + 0.10 * x * x, (v * 2 - 1) * thick(x)) } }
        m.surface(1, 6, .metal, 1) { u, v in hub + V3(-0.060, (v * 2 - 1) * half(-0.06), (u * 2 - 1) * thick(-0.06)) }
        // Lashing
        for k in 0..<9 {
            let slant: Float = k < 5 ? 0.030 : -0.030, y = Float(k % 5) * 0.0085 - 0.018, n = 18
            m.tube((0...n).map { let a = Float($0) / Float(n) * 2 * .pi; return hub + V3(cosf(a) * 0.0225, y + slant * sinf(a), sinf(a) * 0.0205) }, (0...n).map { _ in 0.0034 }, 6, .weed, 0.7)
        }
        for k in 0..<4 { let y = -0.045 - Float(k) * 0.007, n = 16; m.tube((0...n).map { let a = Float($0) / Float(n) * 2 * .pi; return hub + V3(cosf(a) * 0.0192, y + 0.003 * sinf(a), sinf(a) * 0.0165) }, (0...n).map { _ in 0.0034 }, 6, .weed, 0.6) }
        return m
    }
}
