import Foundation
import simd

/// A person on the beach: where they go, and how every bone moves. No Apple-only code; the renderer draws the bones.
final class Person {
    enum Job { case stroll(from: Float, to: Float, inland: Float), stand }
    let job: Job
    private(set) var pos: V2, yaw: Float, speed: Float = 0, bones: [M4], oldBones: [M4]
    /// Where the eyes look, as an angle to the side and up, and how closed the eyelids are.
    private(set) var gaze = V2.zero, blink: Float = 0
    private(set) var turned = 0
    private struct Foot { var at: V2, from: V2, yaw: Float, fromYaw: Float, swinging = false }
    private var feet: [Foot], clock: Float, nextBlink: Float = 2, headTurn = V2.zero, height: Float, ahead = true, r: RNG
    private let ground: (V2) -> Float
    /// The settings of the walk. The movement itself is in WalkCurves.swift.
    var gait: Gait
    private(set) var cycle: Float = 0.3
    /// How fast the body turns, in radians a second. Positive is to the left.
    private(set) var spin: Float = 0
    private var toTurn: Float = 0      // how much of the turn is left
    /// How rough the ground is here, as Footing defines it. Rough ground makes the steps uneven, slower, shorter and higher.
    private(set) var rough: Float = Footing.beach
    /// Places that the middle of the body must stay out of.
    private let blocked: (V2) -> Bool
    /// How far the path bends to the side now, to go around something.
    private var detour: Float = 0, bend: Float = 0
    private let footing: (V2) -> Float; private var stray = [V2.zero, .zero]
    var pace: Float { gait.pace * (1 - 0.28 * Footing.care(rough)) }
    var stride: Float { gait.stride * (1 - 0.16 * Footing.care(rough)) }
    private static let stance: Float = 0.61

    init(_ job: Job, at p: V2, yaw: Float, seed: Int, gait: Gait = .load(), footing: @escaping (V2) -> Float = { _ in Footing.beach }, blocked: @escaping (V2) -> Bool = { _ in false }, ground: @escaping (V2) -> Float) {
        self.blocked = blocked; self.job = job; self.gait = gait; self.footing = footing; rough = footing(p); pos = p; self.yaw = yaw; self.ground = ground; r = RNG(seed); clock = r.next() * 50; height = ground(p)
        bones = [M4](repeating: matrix_identity_float4x4, count: Bone.allCases.count); oldBones = bones
        feet = [Float(1), -1].map { s -> Foot in let q = p + Self.side(yaw) * (s * 0.117) + Self.front(yaw) * (s > 0 ? 0 : 0.065), a = yaw - s * 0.21; return Foot(at: q, from: q, yaw: a, fromYaw: a) }
        pose(player: V3(p.x + 50, 0, p.y)); oldBones = bones
    }
    static func front(_ yaw: Float) -> V2 { V2(cosf(yaw), -sinf(yaw)) }
    static func side(_ yaw: Float) -> V2 { V2(sinf(yaw), cosf(yaw)) }
    static func shoreline(_ z: Float, _ inland: Float) -> V2 { V2(inland - Beach.inland(V2(0, z)), z) }
    /// Heights of the soles above the sand, and how far each planted foot is from its place. For the scripted check.
    func soles() -> [Float] { [Bone.footR, .footL].map { b in let s: Float = b == .footR ? 1 : -1, q = bones[b.rawValue] * SIMD4(-0.05, -PersonShape.sole, 0.1 * s, 1), t = bones[b.rawValue] * SIMD4(0.12, -PersonShape.sole, 0.1 * s, 1); return min(q.y - ground(V2(q.x, q.z)), t.y - ground(V2(t.x, t.z))) } }
    var planted: [V2?] { feet.map { $0.swinging ? nil : $0.at } }

    func update(_ dt: Float, player: V3) {
        clock += dt; oldBones = bones; rough += (footing(pos) - rough) * min(1, dt * 2)
        let you = V2(player.x, player.z) - pos, near = length(you)
        var want: Float = 0
        if case let .stroll(a, b, inland) = job {
            // Walks along the water, turns around at each end, and stops for someone in the way.
            let goal = ahead ? b : a; if abs(pos.y - goal) < 1.5 { ahead.toggle(); turned += 1 }
            let to = Self.shoreline(pos.y + ((ahead ? b : a) > pos.y ? 2.5 : -2.5), inland) - pos, aim = atan2f(-to.y, to.x)
            look(aim); detour += (bend - detour) * min(1, dt * 4); var turn = aim + detour - yaw; turn -= (turn / (2 * .pi)).rounded() * 2 * .pi
            let inWay = near < 1.7 && dot(you, Self.front(yaw)) > 0.2 * near
            want = inWay ? 0 : pace * (1 - 0.45 * min(1, abs(turn) / 1.2))
            toTurn = turn; let turning = speed > 0.2 ? max(-1.25, min(1.25, turn * 1.8)) * min(1, speed / 0.5) : 0; spin += (turning - spin) * min(1, dt * 4); yaw += spin * dt
        }
        speed += (want - speed) * min(1, dt * 2.6); if want == 0 && speed < 0.03 { speed = 0 }
        pos += Self.front(yaw) * speed * dt
        step(dt); pose(player: player)
    }
    /// Finds the smallest bend in the path that leads past everything in the next few steps.
    private func look(_ aim: Float) {
        func room(_ a: Float) -> Float { let d = Self.front(a); var s: Float = 0.1; while s < 2.6 { if blocked(pos + d * s) { return s }; s += 0.1 }; return s }
        var best: Float = 0, score: Float = -9
        for k in -14...14 {
            let a = Float(k) * 0.11, free = room(aim + a)
            // Plenty of room comes first, then a small bend, then the bend that was chosen before, so that he does not hesitate
            let value = free * 2 - abs(a) * 0.9 - abs(a - bend) * 0.5
            if value > score { score = value; best = a }
        }
        bend = best
    }
    /// Moves the feet. A planted foot does not move at all; the other one swings to its next place.
    private func step(_ dt: Float) {
        let going = speed / pace, stand = speed == 0
        func home(_ i: Int) -> V2 { let rest = 1 - min(1, going); return pos + Self.side(yaw) * ((i == 0 ? 1 : -1) * (0.095 * mix(gait.wide, 1, rest) + 0.022 * rest)) + Self.front(yaw) * (i == 0 ? 0 : 0.065 * rest) }
        if stand && feet.indices.allSatisfy({ !feet[$0].swinging && length(feet[$0].at - home($0)) < 0.09 }) { return }
        // Slow steps are shorter as well as slower, and a turn takes many quick, short steps
        let rate = max(pace / stride * max(going, 0).squareRoot() * (1 + 0.38 * min(1, abs(spin))), stand ? 0.75 : 0.55)
        cycle += dt * rate; cycle -= floorf(cycle)
        for i in 0..<2 {
            let t = phase(i), swing = t > Self.stance
            if swing && !feet[i].swinging { feet[i].from = feet[i].at; feet[i].fromYaw = feet[i].yaw; feet[i].swinging = true; stray[i] = V2(r.range(-0.042, 0.042), r.range(-0.018, 0.018)) * Footing.vary(rough) * gait.uneven }      // every step lands a little off
            if feet[i].swinging {
                let left = (swing ? 1 - t : 0) / rate, reach = 0.254 * speed / rate, narrow: Float = (i == 0 ? -0.025 : 0.025) * gait.wide, outer: Float = i == 0 ? 1 : -1
                // The foot is placed for the direction that the body will have in the middle of the next step, so the leg does not twist
                func by(_ time: Float) -> Float { let a = spin * time; return yaw + (a * toTurn > 0 ? max(-abs(toTurn), min(abs(toTurn), a)) : 0) }
                let face = by(left + 0.5 * Self.stance / rate), there = pos + Self.front(by(left * 0.5)) * (speed * left), rest = 1 - min(1, going)
                let beside = outer * (0.095 * mix(gait.wide, 1, rest) + 0.022 * rest + 0.022 * min(1, abs(spin))) + narrow * going + stray[i].y * going
                feet[i].at = there + Self.side(face) * beside + Self.front(by(left + 0.25 * Self.stance / rate)) * (reach + stray[i].x * going + (i == 0 ? 0 : 0.065 * rest * (stand ? 1 : 0)))
                feet[i].yaw = face + (i == 0 ? -1 : 1) * (0.11 + 0.10 * (1 - min(1, going)))
                if !swing { feet[i].swinging = false }
            }
        }
    }
    private func phase(_ i: Int) -> Float { let t = cycle + (i == 0 ? 0 : 0.5); return t - floorf(t) }

    private static let heel: Float = 0.36, peel: Float = 0.23      // how far the toes point up on landing; when the foot hangs lowest, as a part of the swing
    private var push: Float { 0.70 * gait.push }
    /// A smooth curve from a to b that starts and ends at the given speeds.
    private static func curve(_ t: Float, _ a: Float, _ b: Float, _ va: Float, _ vb: Float) -> Float { let t2 = t * t, t3 = t2 * t; return a * (2 * t3 - 3 * t2 + 1) + va * (t3 - 2 * t2 + t) + b * (3 * t2 - 2 * t3) + vb * (t3 - t2) }
    private static func about(_ axis: V3, _ a: Float) -> simd_float3x3 { simd_float3x3(simd_quatf(angle: a, axis: axis)) }
    /// A rotation between two others.
    private func mix3(_ a: simd_float3x3, _ b: simd_float3x3, _ t: Float) -> simd_float3x3 { simd_float3x3(simd_slerp(simd_quatf(a), simd_quatf(b), t)) }
    private static func frame(_ down: V3, _ right: V3) -> simd_float3x3 { let y = -normalize(down), x = normalize(cross(y, right)); return simd_float3x3(x, y, cross(x, y)) }
    private static func place(_ R: simd_float3x3, _ to: V3, _ from: V3) -> M4 { let t = to - R * from; return M4(SIMD4(R.columns.0, 0), SIMD4(R.columns.1, 0), SIMD4(R.columns.2, 0), SIMD4(t, 1)) }

    /// Where the ankle of one foot is now, and how the foot and its toes are turned.
    private func ankle(_ i: Int, _ go: Float) -> (at: V3, R: simd_float3x3, toes: simd_float3x3, turn: Float) {
        typealias S = PersonShape; let s: Float = i == 0 ? 1 : -1, m = V3(1, 1, s), f = feet[i], t = phase(i), Y = V3(0, 1, 0), Z = V3(0, 0, 1)
        var at = f.at, turn = f.yaw, lift: Float = 0, pitch: Float = 0
        if f.swinging {
            let u = max(0, min(1, (t - Self.stance) / (1 - Self.stance)))
            // The foot already moves when it leaves the sand, and still moves when it lands. A stop at either end looks like a machine.
            let e = Self.curve(u, 0, 1, 0.60 * go, 0.30 * go)
            at = f.from + (f.at - f.from) * e + Self.side(yaw) * (s * 0.045 * min(1, abs(spin)) * sinf(.pi * u));      // around the other leg
            turn = f.fromYaw + (f.yaw - f.fromYaw) * e; lift = (0.030 + 0.012 * go) * mix(1, gait.lift, go) * (1 + 1.1 * Footing.care(rough)) * sinf(.pi * u) * (1 - 0.35 * u)
            // The foot goes on peeling off the sand after the toes leave it, hangs, and then swings up to land on the heel
            pitch = (u < Self.peel ? Self.curve(u / Self.peel, -push, -1.55 * push, -0.86 * push, 0) : Self.curve(min(1, (u - Self.peel) / 0.72), -1.55 * push, Self.heel, 0, 0)) * go
        } else { pitch = (Self.heel * powf(max(0, 1 - t / 0.12), 1.3) - push * powf(max(0, min(1, (t - 0.36) / (Self.stance - 0.36))), 2.4)) * go }
        let e: Float = 0.09, F = Self.front(turn), slope = atan2f(ground(at + F * e) - ground(at - F * e), 2 * e) * (f.swinging ? 0.5 : 1)
        // The foot rolls over the heel, then over the ball
        let R = Self.about(Y, turn) * Self.about(Z, slope + pitch), flat = Self.about(Y, turn) * Self.about(Z, slope), pivot = pitch > 0 ? V3(-0.055, -S.sole, S.ankle.z * s) : V3(S.ball.x, -S.sole, S.ankle.z * s)
        let hold = V3(at.x, ground(at) + lift, at.y) + flat * (pivot - V3(0, -S.sole, S.ankle.z * s))
        return (hold + R * (S.ankle * m - pivot), R, pitch < 0 && !f.swinging ? flat : R * Self.about(Z, pitch < 0 ? -pitch * 0.55 : 0), turn)
    }
    private func pose(player: V3) {
        typealias S = PersonShape; let X = V3(1, 0, 0), Y = V3(0, 1, 0), Z = V3(0, 0, 1), go = min(1, speed / pace), still = 1 - go
        let body = Self.about(Y, yaw), breath = sinf(clock * 1.55), lean = tanhf(4 * sinf(clock * 0.21 + 1)) * still          // rests on one leg, then on the other
        // Nobody walks like a clock: each part moves a little more or less from step to step
        let uneven = gait.uneven * Footing.vary(rough), care = Footing.care(rough) * go
        func loose(_ k: Float) -> Float { go * (1 + 0.16 * uneven * noise(V3(clock * 0.45, k * 7.3, 1.7))) }
        func drift(_ k: Float) -> Float { 0.020 * uneven * noise(V3(clock * 0.30, k * 5.1, 9.2)) * go }
        typealias C = WalkCurves; let deg = Float.pi / 180, mm: Float = 0.001
        // The soles rest on the sand under each foot, and the hips follow the lower one.
        let floor = feet.map { ground($0.at) }, base = min(floor[0], floor[1]) * 0.6 + (floor[0] + floor[1]) * 0.2; height += (base - height) * 0.12
        let sway = V3(0, 0, C.sway.at(cycle) * mm * gait.sway * loose(1) + 0.030 * lean), ahead = C.surge.move(cycle) * mm * gait.surge * go + 0.028 * still
        var hipsAt = V3(pos.x, height + S.sole + 0.96 + 0.010 * still - 0.036 * go - 0.022 * care + C.bounce.move(cycle) * mm * gait.bounce * go, pos.y) + body * (sway + V3(ahead, 0, 0))
        let hipsR = body * Self.about(Y, C.hipTurn.at(cycle) * deg * gait.hipTurn * loose(2)) * Self.about(X, -C.hipDrop.at(cycle) * deg * gait.hipDrop * loose(3) - 0.050 * lean) * Self.about(Z, -0.04 * go)
        func set(_ b: Bone, _ R: simd_float3x3, _ at: V3) { bones[b.rawValue] = Self.place(R, at, S.joint(b)) }
        func on(_ b: Bone, _ p: V3) -> V3 { let q = bones[b.rawValue] * SIMD4(p, 1); return V3(q.x, q.y, q.z) }
        // Where the feet are decides how high the hips can be, so the leg that carries the weight is almost straight
        let steps = [ankle(0, go), ankle(1, go)], long = length(S.knee - S.hip) + length(S.ankle - S.knee)
        for (i, s) in [Float(1), -1].enumerated() {
            let o = hipsR * (S.hip * V3(1, 1, s) - S.joint(.hips)), q = steps[i].at - hipsAt - o, far = V2(q.x, q.z), room = (long * 0.9975) * (long * 0.9975) - dot(far, far)
            if room > 0 { let most = steps[i].at.y - o.y + room.squareRoot(); hipsAt.y = min(most, S.melt(hipsAt.y, most, 0.016)) }
        }
        set(.hips, hipsR, hipsAt)
        let chestTurn = C.chestTurn.at(cycle) * deg * gait.chestTurn * loose(4) + drift(1), chestSide = C.chestSide.at(cycle) * deg * gait.chestLean * loose(5) + drift(2), chestLean = C.chestLean.move(cycle) * deg * gait.chestLean * loose(6)
        let chestR = body * Self.about(Y, chestTurn + 0.13 * spin) * Self.about(X, chestSide + 0.040 * lean - 0.045 * spin * speed) * Self.about(Z, -0.035 * go - 0.050 * care - 0.060 * still + 0.006 * breath - chestLean - 0.030 * gait.slouch)
        set(.chest, chestR, on(.hips, S.waist))
        // Looks at someone who is close, and glances around otherwise
        let me = on(.chest, S.neck) + V3(0, 0.15, 0), to = body.transpose * (player - me), d = length(to), side = atan2f(-to.z, to.x)
        let see = d < 7 && abs(side) < 1.75, idle = V2(0.38 * sinf(clock * 0.23) * smooth(0.2, 0.8, abs(sinf(clock * 0.11))), 0.05 * sinf(clock * 0.31) - 0.03), aim = see ? V2(side, atan2f(to.y, length(V2(to.x, to.z)))) : idle * (0.4 + 0.6 * still)
        let head = V2(max(-1.05, min(1.05, aim.x * 0.85 + 0.42 * spin)), max(-0.35, min(0.35, aim.y * 0.8))); headTurn += (head - headTurn) * 0.055
        gaze = simd_clamp(aim - headTurn, V2(-0.45, -0.25), V2(0.45, 0.25))
        nextBlink -= 1.0 / 60; if nextBlink < 0 { nextBlink = r.range(1.8, 5.5) }; blink = smooth(0.16, 0.10, nextBlink) * smooth(0, 0.05, nextBlink)
        set(.head, body * Self.about(Y, headTurn.x - (C.headTurn.at(cycle) * deg * gait.head) * go + drift(3)) * Self.about(X, 0.4 * chestSide + drift(4)) * Self.about(Z, headTurn.y - 0.20 * care - 0.055 * gait.slouch + C.headNod.move(cycle) * deg * gait.head * go), on(.chest, S.neck) + body * V3(0.020, -0.006, 0) * gait.slouch)      // the neck reaches a little ahead
        // Arms swing against the legs
        for (i, s) in [Float(1), -1].enumerated() {
            let m = V3(1, 1, s), t = cycle + (i == 0 ? 0 : 0.5), much = loose(7 + Float(i)) * (i == 0 ? 0.95 : 1.05), set3: [Bone] = i == 0 ? [.armR, .foreR, .handR] : [.armL, .foreL, .handL]
            // The recorded angles are measured from straight down. The arm of the model already leans a little.
            let swing = C.arm.at(t) * deg * gait.arms * much + 0.047 * go, out = C.armOut.move(t) * deg * gait.armsOut * much, bend = C.elbow.move(t) * deg * gait.elbows * much, hand = C.wrist.move(t) * deg * gait.hands * much
            let trunk = mix3(chestR, body, go), up = trunk * Self.about(Y, chestTurn * 0.5) * Self.about(Z, swing + (0.07 + 0.012 * breath) * still) * Self.about(X, s * (0.030 * still - 0.015 * go) - s * (out - 0.09 * care)) * Self.about(Y, s * (0.02 + 0.14 * still))
            set(set3[0], up, on(.chest, S.shoulder * m) + V3(0, 0.002 * breath, 0) + chestR * V3(0.010, -0.009, 0) * gait.slouch)      // relaxed shoulders hang down and forward
            let fore = up * Self.about(Y, s * (0.05 + 0.15 * still)) * Self.about(Z, 0.17 + 0.11 * go + bend); set(set3[1], fore, on(set3[0], S.elbow * m))
            set(set3[2], fore * Self.about(Y, s * 0.15) * Self.about(Z, 0.05 + hand), on(set3[1], S.wrist * m))
        }
        // Legs reach from the hips to wherever the feet are
        for (i, s) in [Float(1), -1].enumerated() {
            let m = V3(1, 1, s), b: [Bone] = i == 0 ? [.thighR, .shinR, .footR, .toesR] : [.thighL, .shinL, .footL, .toesL], f = steps[i], R = f.R
            var ankle = f.at; let H = on(.hips, S.hip * m), l1 = length(S.knee - S.hip), l2 = length(S.ankle - S.knee)
            var way = ankle - H; let far = length(way), most = (l1 + l2) * 0.9985; if far > most { ankle = H + way / far * most; way = ankle - H }
            let D = max(length(way), 0.2), dir = way / D, a = (l1 * l1 - l2 * l2 + D * D) / (2 * D), h = max(0, l1 * l1 - a * a).squareRoot()
            let point = Self.about(Y, mix(yaw, f.turn, 0.6)) * X, bend = normalize(point - dir * dot(point, dir)), knee = H + dir * a + bend * h, right = normalize(cross(bend, -dir))
            set(b[0], Self.frame(knee - H, right) * Self.frame(S.knee * m - S.hip * m, Z).transpose, H)
            set(b[1], Self.frame(ankle - knee, right) * Self.frame(S.ankle * m - S.knee * m, Z).transpose, knee)
            set(b[2], R, ankle); set(b[3], f.toes, on(b[2], S.ball * m))
        }
    }
}
