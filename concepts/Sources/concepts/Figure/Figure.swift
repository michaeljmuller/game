import Foundation
import simd

/// A stick figure: where the joints are at one moment. The man in the game and a recorded person both become one,
/// so they can be drawn and measured in the same way. Forward is +x, up is +y, right is +z. No Apple-only code.
struct Figure {
    var hips = V3.zero, waist = V3.zero, neck = V3.zero, head = V3.zero, nose = V3.zero                  // the nose is a point in front of the head
    /// Right first, then left.
    var hip = [V3.zero, .zero], knee = [V3.zero, .zero], ankle = [V3.zero, .zero], ball = [V3.zero, .zero], toe = [V3.zero, .zero], heel = [V3.zero, .zero]
    var shoulder = [V3.zero, .zero], elbow = [V3.zero, .zero], wrist = [V3.zero, .zero], hand = [V3.zero, .zero]

    /// Applies the same change to every joint.
    func map(_ f: (V3) -> V3) -> Figure {
        var q = self; q.hips = f(hips); q.waist = f(waist); q.neck = f(neck); q.head = f(head); q.nose = f(nose)
        q.hip = hip.map(f); q.knee = knee.map(f); q.ankle = ankle.map(f); q.ball = ball.map(f); q.toe = toe.map(f); q.heel = heel.map(f)
        q.shoulder = shoulder.map(f); q.elbow = elbow.map(f); q.wrist = wrist.map(f); q.hand = hand.map(f); return q
    }
    /// The lines to draw. The number says which side: 0 right, 1 left, 2 middle.
    var lines: [(V3, V3, Int)] {
        var l: [(V3, V3, Int)] = [(hips, waist, 2), (waist, neck, 2), (neck, head, 2), (head, nose, 2), (hip[0], hip[1], 2), (shoulder[0], shoulder[1], 2)]
        for i in 0..<2 { l += [(hip[i], knee[i], i), (knee[i], ankle[i], i), (ankle[i], ball[i], i), (ankle[i], heel[i], i), (heel[i], ball[i], i), (ball[i], toe[i], i), (shoulder[i], elbow[i], i), (elbow[i], wrist[i], i), (wrist[i], hand[i], i)] }
        return l
    }

    /// The angles that describe a walk, in degrees, and distances in millimetres. The figure must face +x.
    enum Part: String, CaseIterable {
        case sway = "hips to the side", bounce = "hips up", surge = "hips ahead", hipTurn = "hips turn", hipDrop = "hips drop"
        case chestTurn = "chest turn", chestDrop = "chest drop", chestSide = "chest leans to the side", chestLean = "chest leans ahead"
        case headTurn = "head turn", headNod = "head nod", headRoll = "head ahead of the neck"
        case arm = "arm swing", armOut = "arm away from the body", elbow = "elbow bend", wrist = "hand after the forearm"
        case thigh = "thigh swing", knee = "knee bend", foot = "foot pitch", lift = "ankle height", reach = "ankle ahead of the hips", wide = "ankle to the side"
        /// Parts that exist on both sides
        var paired: Bool { [.arm, .armOut, .elbow, .wrist, .thigh, .knee, .foot, .lift, .reach, .wide].contains(self) }
        /// The middle of the body moves to one side with one step, and to the other side with the next
        var alternating: Bool { [.sway, .hipTurn, .hipDrop, .chestTurn, .chestDrop, .chestSide, .headTurn].contains(self) }
        var unit: String { [.sway, .bounce, .surge, .headRoll, .lift, .reach, .wide].contains(self) ? "mm" : "deg" }
    }
    /// Side 0 is right. For the left side, directions to the side are mirrored, so both sides compare directly.
    func measure(_ p: Part, _ i: Int = 0) -> Float {
        let deg: Float = 180 / .pi, s: Float = i == 0 ? 1 : -1
        func swing(_ a: V3, _ b: V3) -> Float { atan2f(b.x - a.x, a.y - b.y) * deg }                    // 0 when it hangs, positive ahead
        func out(_ a: V3, _ b: V3) -> Float { atan2f((b.z - a.z) * s, length(V2(b.x - a.x, b.y - a.y))) * deg }
        func turn(_ r: V3, _ l: V3) -> Float { atan2f(r.x - l.x, r.z - l.z) * deg }                     // positive when the right side is ahead
        func drop(_ r: V3, _ l: V3) -> Float { atan2f(r.y - l.y, length(V2(r.x - l.x, r.z - l.z))) * deg }   // positive when the right side is higher
        switch p {
        case .sway: return hips.z * 1000
        case .bounce: return hips.y * 1000
        case .surge: return hips.x * 1000
        case .hipTurn: return turn(hip[0], hip[1])
        case .hipDrop: return drop(hip[0], hip[1])
        case .chestTurn: return turn(shoulder[0], shoulder[1])
        case .chestDrop: return drop(shoulder[0], shoulder[1])
        case .chestSide: return atan2f(neck.z - waist.z, neck.y - waist.y) * deg
        case .chestLean: return atan2f(neck.x - waist.x, neck.y - waist.y) * deg
        case .headTurn: return atan2f(nose.z - head.z, nose.x - head.x) * deg
        case .headNod: return atan2f(nose.y - head.y, length(V2(nose.x - head.x, nose.z - head.z))) * deg
        case .headRoll: return (head.x - neck.x) * 1000
        case .arm: return swing(shoulder[i], elbow[i])
        case .armOut: return out(shoulder[i], elbow[i])
        case .elbow: return acosf(max(-1, min(1, dot(normalize(elbow[i] - shoulder[i]), normalize(wrist[i] - elbow[i]))))) * deg
        case .wrist: return swing(wrist[i], hand[i]) - swing(elbow[i], wrist[i])
        case .thigh: return swing(hip[i], knee[i])
        case .knee: return swing(hip[i], knee[i]) - swing(knee[i], ankle[i])
        case .foot: return atan2f(ball[i].y - ankle[i].y, length(V2(ball[i].x - ankle[i].x, ball[i].z - ankle[i].z))) * deg
        case .lift: return ankle[i].y * 1000
        case .reach: return (ankle[i].x - hips.x) * 1000
        case .wide: return (ankle[i].z - hips.z) * s * 1000
        }
    }
}

/// A repeating movement: a middle value and a few waves. Phase 0 is the moment when the right heel lands.
struct Wave: Codable {
    var mid: Float = 0, c: [Float] = [], s: [Float] = []
    static let count = 5
    func at(_ phase: Float) -> Float { var v = mid; for k in 0..<c.count { let a = 2 * .pi * phase * Float(k + 1); v += c[k] * cosf(a) + s[k] * sinf(a) }; return v }
    /// Lowest and highest value, and when the highest comes.
    var range: (low: Float, high: Float, when: Float) { var l: Float = 9e9, h: Float = -9e9, w: Float = 0; for k in 0..<100 { let v = at(Float(k) / 100); l = min(l, v); if v > h { h = v; w = Float(k) / 100 } }; return (l, h, w) }
    init() {}
    init(mid: Float, c: [Float], s: [Float]) { self.mid = mid; self.c = c; self.s = s }
    /// How far from the middle value.
    func move(_ phase: Float) -> Float { at(phase) - mid }
    /// Fits the waves to values at any phases.
    init(_ v: [(phase: Float, value: Float)]) {
        // Values are first put into 100 equal parts of the step, so an uneven spread does no harm.
        var sum = [Float](repeating: 0, count: 100), n = sum; for p in v { let k = min(99, Int(p.phase * 100)); sum[k] += p.value; n[k] += 1 }
        var bin = [Float](repeating: 0, count: 100); for k in 0..<100 { var j = k; while n[j % 100] == 0 && j < k + 100 { j += 1 }; bin[k] = sum[j % 100] / max(1, n[j % 100]) }
        mid = bin.reduce(0, +) / 100
        for h in 1...Self.count { var a: Float = 0, b: Float = 0; for k in 0..<100 { let t = 2 * .pi * (Float(k) + 0.5) / 100 * Float(h); a += bin[k] * cosf(t); b += bin[k] * sinf(t) }; c.append(a / 50); s.append(b / 50) }
    }
    /// The part that is the same for both feet (each step alike), or the part that changes side with each step.
    func only(alternating: Bool) -> Wave { var w = self; for k in 0..<c.count where (k % 2 == 0) != alternating { w.c[k] = 0; w.s[k] = 0 }; if alternating { w.mid = 0 }; return w }
    /// The same movement half a step later.
    var half: Wave { var w = self; for k in 0..<c.count where k % 2 == 0 { w.c[k] = -c[k]; w.s[k] = -s[k] }; return w }
    static func mean(_ all: [Wave]) -> Wave { var w = Wave(); let n = Float(all.count); w.mid = all.map(\.mid).reduce(0, +) / n; for k in 0..<count { w.c.append(all.map { $0.c[k] }.reduce(0, +) / n); w.s.append(all.map { $0.s[k] }.reduce(0, +) / n) }; return w }
}

/// A walk in a straight line, cut into steps and measured.
struct Walk {
    let name: String
    var waves: [Figure.Part: Wave] = [:], left: [Figure.Part: Wave] = [:], speed: Float = 0, period: Float = 0, stance: Float = 0
    /// When the right heel landed, as positions in the list of figures
    private(set) var lands: [Int] = []
    /// Part of the time that a heel is on the ground
    private(set) var heelDown: Float = 0
    var steps: Float { 120 / max(period, 0.01) }
    var stride: Float { speed * period }

    /// The figures must already face +x. Time between them is dt.
    init?(_ name: String, _ all: [Figure], dt: Float) {
        self.name = name; guard all.count > 30 else { return nil }
        // The right heel lands when the right ankle is farthest ahead of the hips.
        let ahead = all.map { $0.ankle[0].x - $0.hips.x }, w = Int(0.3 / dt); for k in w..<max(w, all.count - w) where ahead[k] > 0.15 && ahead[k] == ahead[(k - w)...(k + w)].max()! && k - (lands.last ?? -999) > w { lands.append(k) }
        guard lands.count > 1 else { return nil }
        let a = lands.first!, b = lands.last!; period = Float(b - a) * dt / Float(lands.count - 1); speed = (all[b].hips.x - all[a].hips.x) / (Float(b - a) * dt)
        var got: [Figure.Part: [(phase: Float, value: Float)]] = [:], gotLeft = got, down = 0
        let z0 = all[a...b].map(\.hips.z).reduce(0, +) / Float(b - a + 1), z1 = (all[b].hips.z - all[a].hips.z) / Float(b - a), low = all.flatMap { [$0.ankle[0].y, $0.ankle[1].y] }.min()!
        for n in 0..<lands.count - 1 { for k in lands[n]..<lands[n + 1] {
            let t = Float(k - lands[n]) / Float(lands[n + 1] - lands[n]); var f = all[k]; let x = all[a].hips.x + speed * Float(k - a) * dt, z = z0 + z1 * (Float(k) - Float(a + b) / 2), move = V3(x, low, z)
            if k > 0 && length(all[k].ball[0] - all[k - 1].ball[0]) / dt < 0.25 * speed { down += 1 }
            f = f.map { $0 - move }
            for p in Figure.Part.allCases { got[p, default: []].append((t, f.measure(p, 0))); if p.paired { gotLeft[p, default: []].append((t, f.measure(p, 1))) } }
        } }
        let heels = all[a...b].flatMap { [$0.heel[0].y, $0.heel[1].y] }.sorted(), floor = heels[heels.count / 20]; heelDown = Float(heels.filter { $0 < floor + 0.012 }.count) / Float(heels.count)
        for (p, v) in got { waves[p] = Wave(v) }; for (p, v) in gotLeft { left[p] = Wave(v) }; stance = Float(down) / Float(b - a)
    }
}

extension Person {
    /// The joints of the man in the game.
    var figure: Figure {
        typealias S = PersonShape; var f = Figure()
        func at(_ b: Bone, _ p: V3) -> V3 { let q = bones[b.rawValue] * SIMD4(p, 1); return V3(q.x, q.y, q.z) }
        f.hips = at(.hips, S.joint(.hips)); f.waist = at(.chest, S.waist); f.neck = at(.head, S.neck); f.head = at(.head, S.neck + V3(0.01, 0.17, 0)); f.nose = at(.head, S.neck + V3(0.13, 0.17, 0))
        for i in 0..<2 {
            let m = V3(1, 1, i == 0 ? 1 : -1), b: [Bone] = i == 0 ? [.thighR, .shinR, .footR, .toesR, .armR, .foreR, .handR] : [.thighL, .shinL, .footL, .toesL, .armL, .foreL, .handL]
            f.hip[i] = at(b[0], S.hip * m); f.knee[i] = at(b[1], S.knee * m); f.ankle[i] = at(b[2], S.ankle * m); f.ball[i] = at(b[3], S.ball * m); f.toe[i] = at(b[3], (S.ball + V3(0.06, 0, 0)) * m); f.heel[i] = at(b[2], V3(-0.065, S.ball.y, S.ankle.z) * m)
            f.shoulder[i] = at(b[4], S.shoulder * m); f.elbow[i] = at(b[5], S.elbow * m); f.wrist[i] = at(b[6], S.wrist * m); f.hand[i] = at(b[6], (S.wrist + V3(0.01, -0.14, 0)) * m)
        }
        return f
    }
}
