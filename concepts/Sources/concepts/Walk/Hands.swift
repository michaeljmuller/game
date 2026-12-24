import Foundation
import simd
import IslandRules

/// Your own hand and what it holds: their shapes, and how they move. The rest of your body is not drawn.
/// In the shape of the hand, x points out of the knuckles, y out of the thumb side, and z out of the back of the hand.
struct Hands {
    var tool: Tool = .hands
    private var shown: Tool = .hands, change: Float = 1        // 0 while the hand is below the view, to swap the tool
    private var clock: Float = 9, landed = true, sore: Float = 9
    private var last: (hand: M4, tool: M4, arm: M4)?
    static let beat: [Tool: (hit: Float, all: Float)] = [.hands: (0.22, 0.62), .axe: (0.40, 0.86), .shovel: (0.4, 1)]
    /// How a swing ends: it bites into wood, bounces off something hard, or meets nothing at all.
    enum End { case bite, bounce, miss }
    var end = End.bite
    /// How far ahead the first thing is that the fist can touch, in metres from the eyes
    var room: Float = 9
    /// True while a blow is on its way.
    var reaching: Bool { clock < Self.beat[shown]!.hit }
    /// True in the one frame where the hand starts to move forward.
    private(set) var swings = false
    var length: Float { Self.beat[shown]!.all + (end == .miss && shown == .axe ? 0.26 : end == .bounce ? 0.06 : 0) }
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
    // The way of a punch is in PunchCurve.swift.
    private static let back: [Tool: Pose] = [.axe: (V3(0.36, 0.01, 0.46), V3(0.35, 0.45, 0.75), V3(0.75, 0.62, -0.25)), .shovel: (V3(0.25, -0.235, 0.52), V3(-0.55, -0.1, 0.8), V3(-0.12, 0.93, 0.42))]
    private static let blow: [Tool: Pose] = [.axe: (V3(0.13, -0.17, 0.60), V3(-1, -0.12, 0.10), V3(0.02, 0.16, 1)), .shovel: (V3(0.25, -0.235, 0.52), V3(-0.55, -0.1, 0.8), V3(-0.12, 0.93, 0.42))]
    /// Where a swing ends that meets nothing: far past the target, low on the other side.
    private static let past: [Tool: Pose] = [.axe: (V3(-0.27, -0.33, 0.50), V3(-0.95, -0.12, 0.30), V3(-0.10, -0.42, 0.90)), .shovel: (V3(0.25, -0.235, 0.52), V3(-0.55, -0.1, 0.8), V3(-0.12, 0.93, 0.42))]
    private static func turn(_ p: Pose) -> simd_quatf { let x = normalize(p.knuckles), z0 = cross(V3(x.x, x.y, -x.z), V3(p.thumb.x, p.thumb.y, -p.thumb.z)), z = normalize(z0), X = V3(x.x, x.y, -x.z); return simd_quatf(simd_float3x3(X, cross(z, X), z)) }

    /// The elbow, and the direction from there to the shoulder, for each shape of the hand: the fist, then the grip.
    /// They are measured from the hand, in its own directions. `long` is the length of the upper arm in the shape.
    nonisolated(unsafe) static var elbows = [(at: V3, up: V3, long: Float)](repeating: (V3(-0.33, 0, 0), V3(-1, 0, 0), 0.4), count: 2)
    private static let calm = V3(0.20, -0.24, -0.02)        // the shoulder of an arm at rest, right, up and forward of the eyes
    /// A recorded punch: the hand, how it is turned, and the shoulder. The time is in seconds from the hit.
    private static func punch(_ t: Float) -> (at: V3, turn: simd_quatf, shoulder: V3) {
        let m = PunchCurve.moments, x = max(0, min(Float(m.count - 1) - 0.001, t * 60 + Float(PunchCurve.hit))), n = Int(x), f = x - Float(n)
        func row(_ i: Int, _ k: Int) -> V3 { let r = m[max(0, min(m.count - 1, i))]; return V3(r[k * 3], r[k * 3 + 1], r[k * 3 + 2]) / 1000 }
        func at(_ k: Int) -> V3 { let a = row(n - 1, k), b = row(n, k), c = row(n + 1, k), d = row(n + 2, k); let u = (c - a) * f, v = (a * 2 - b * 5 + c * 4 - d) * (f * f), w = (b * 3 - a - c * 3 + d) * (f * f * f); return b + (u + v + w) * 0.5 }
        // The movement is exactly the recorded one. Only the place of the whole arm is changed, by the same amount at every
        // moment: from the neck to the eyes, and turned a little to the left, so that the fist lands near the middle.
        let c = cosf(0.19), n1 = sinf(0.19); func seen(_ p: V3) -> V3 { V3(p.x * c - p.z * n1, p.y - 0.15, p.z * c + p.x * n1) }
        let e = elbows[0].at, elbow = seen(at(1)), wrist = seen(at(2)), d = normalize(wrist - elbow), go = smooth(-0.13, 0, t) * smooth(0.40, 0.10, t)
        // The fist turns over on its way: the thumb is up first, and on the left at the hit.
        let thumb = V3(-0.45, 0.80, -0.30) * (1 - go) + V3(-0.95, 0.25, -0.20) * go
        func axes(_ a: V3, _ b: V3) -> simd_float3x3 { let y = normalize(b - a * dot(a, b)); return simd_float3x3(a, y, cross(a, y)) }
        let q = simd_quatf(axes(V3(d.x, d.y, -d.z), V3(thumb.x, thumb.y, -thumb.z)) * axes(normalize(-e), V3(0, 1, 0)).transpose)
        return (elbow + d * simd_length(e), q, seen(at(0)))
    }

    /// Where the hand and the tool are in the world, for a view.
    mutating func place(_ c: Camera, _ dt: Float) -> WalkRenderer.Held {
        let b = Self.beat[shown]!, A = Self.still[shown]!, B = Self.back[shown] ?? A, C = Self.blow[shown] ?? A
        let wind = b.hit * 0.62
        var at = A.at, q = Self.turn(A), s = Self.calm
        func blend(_ a: Pose, _ b: Pose, _ t: Float) { at = a.at + (b.at - a.at) * t; q = simd_slerp(Self.turn(a), Self.turn(b), t) }
        if shown == .hands {
            if clock < length {
                // Something hard throws the fist back faster.
                let after = max(0, clock - b.hit), t = clock < b.hit ? clock - b.hit : end == .bounce ? min(after * 1.7, after + 0.06) : after
                let p = Self.punch(t), much = smooth(-b.hit, -b.hit + 0.09, t) * smooth(b.all - b.hit - 0.03, 0.12, t)
                at += (p.at - at) * much; q = simd_slerp(q, p.turn, much); s += (p.shoulder - s) * much
                // The fist stops at the surface of what is in front, and not behind it.
                let full = Self.punch(0).at, stop = max(0.30, room - 0.05)
                if full.z > stop { let less = full * (stop / full.z - 1) * smooth(-0.13, 0, t) * smooth(0.32, 0.08, t); at += less; s += less }
                if end == .bounce { let shock = expf(-after * 13) * sinf(after * 95); q = q * simd_quatf(angle: 0.08 * shock, axis: V3(0, 0, 1)); at.x += 0.006 * shock }
            }
        }
        else if clock < wind { let t = clock / wind; blend(A, B, t * t * (3 - 2 * t)) }
        else if clock < b.hit { let t = (clock - wind) / (b.hit - wind); blend(B, C, t * t) }
        else if end == .miss {
            let P = Self.past[shown]!, t = clock - b.hit, go: Float = 0.20
            if t < go { let u = 1 - t / go; blend(C, P, 1 - u * u) } else if clock < length { let u = min(1, (t - go) / (length - b.hit - go)); blend(P, A, u * u * (3 - 2 * u)); at.y -= 0.10 * sinf(.pi * u) }
        } else if end == .bounce {
            // Thrown back in an instant, and the shock runs through the handle
            let t = clock - b.hit, k: Float = 0.50, go: Float = 0.11
            if t < go { let u = 1 - t / go; blend(C, B, k * (1 - u * u)) } else if clock < length { let u = (t - go) / (length - b.hit - go); blend(C, B, k); let q0 = q, p0 = at, v = u * u * (3 - 2 * u); at = p0 + (A.at - p0) * v; q = simd_slerp(q0, Self.turn(A), v) }
            let shock = expf(-t * 13) * sinf(t * 95); q = q * simd_quatf(angle: 0.10 * shock, axis: V3(0, 0, 1)); at.x += 0.008 * shock
        }
        else if clock < b.hit + 0.07 { blend(C, C, 0) }
        else if clock < b.all { let t = (clock - b.hit - 0.07) / (b.all - b.hit - 0.07); blend(C, A, t * t * (3 - 2 * t)) }
        // Shaking out a sore hand
        if sore < 1.3 && clock > b.hit + 0.1 { let k = sinf(.pi * min(1, sore / 1.3)); at += V3(-0.06, 0.05 + 0.018 * sinf(sore * 41), 0) * k; q = q * simd_quatf(angle: 0.55 * k * sinf(sore * 41), axis: V3(0, 0, 1)) }
        let down = 1 - change; at.y -= 0.42 * down * down; s.y -= 0.42 * down * down
        // From the view to the world
        let F = V3(sinf(c.yaw) * cosf(c.pitch), sinf(c.pitch), -cosf(c.yaw) * cosf(c.pitch)), R = V3(cosf(c.yaw), 0, sinf(c.yaw)), U = cross(R, F), view = simd_float3x3(R, U, -F)
        let turn = view * simd_float3x3(q), p = c.eye + R * at.x + U * at.y + F * at.z
        func m(_ o: V3) -> M4 { M4(SIMD4(turn.columns.0, 0), SIMD4(turn.columns.1, 0), SIMD4(turn.columns.2, 0), SIMD4(p - turn * o, 1)) }
        // The forearm is stiff with the hand. The upper arm turns at the elbow, towards the shoulder.
        let e = Self.elbows[shown == .hands ? 0 : 1], S = c.eye + R * s.x + U * s.y + F * s.z, E = p + turn * e.at
        // Its length changes, so that it ends at the shoulder and never shows its end.
        let short = simd_length(S - E) / e.long - 1, along = simd_float3x3(columns: (e.up * e.up.x, e.up * e.up.y, e.up * e.up.z))
        let bent = simd_float3x3(simd_quatf(from: normalize(turn * e.up), to: normalize(S - E))) * turn * (matrix_identity_float3x3 + along * short)
        let arm = shown == .hands ? M4(SIMD4(bent.columns.0, 0), SIMD4(bent.columns.1, 0), SIMD4(bent.columns.2, 0), SIMD4(E - bent * (Self.rest + e.at), 1)) : m(Self.rest)
        let now = (hand: m(Self.rest), tool: m(.zero), arm: arm), was = last ?? now; last = now
        return WalkRenderer.Held(hand: now.hand, oldHand: was.hand, tool: now.tool, oldTool: was.tool, axe: shown == .axe, arm: now.arm, oldArm: was.arm)
    }

    // MARK: Shapes

    /// The skin is painted by height, as on the man on the beach, so the hand is made at the height of an arm.
    /// `Hand/HandModel.swift` makes the hand itself.
    static let rest = V3(0, 1.2, 0)
    /// An axe from the wreck: a branch for a handle, a piece of painted wing for the head, and vines that tie them together.
    static func axe() -> Mesh {
        var m = Mesh(); let grip = V3(0.0125, 0, -0.0215)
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
