import Foundation
import simd

/// The bend of every joint, in degrees from the open hand of the model. A missing value is 0.
struct HandPose: Codable, Equatable {
    var bends: [String: Float] = [:]
    subscript(_ k: String) -> Float { get { bends[k] ?? 0 } set { bends[k] = newValue } }

    struct Setting { var group: String, name: String, key: String, low: Float, high: Float }
    static let settings: [Setting] = {
        var s = [Setting]()
        for (f, n) in [(1, "Thumb"), (2, "Index finger"), (3, "Middle finger"), (4, "Ring finger"), (5, "Little finger")] {
            if f == 1 { s += [Setting(group: n, name: "Across the palm", key: "1 across", low: -40, high: 80), Setting(group: n, name: "Up and down", key: "1 side", low: -60, high: 60), Setting(group: n, name: "Turn", key: "1 turn", low: -90, high: 90), Setting(group: n, name: "Middle joint", key: "1 middle", low: -30, high: 80), Setting(group: n, name: "Middle, sideways", key: "1 lean", low: -30, high: 30), Setting(group: n, name: "Last joint", key: "1 tip", low: -30, high: 90)]; continue }
            s += [Setting(group: n, name: "Knuckle", key: "\(f) knuckle", low: -40, high: 90), Setting(group: n, name: "Middle joint", key: "\(f) middle", low: -20, high: 110), Setting(group: n, name: "Last joint", key: "\(f) tip", low: -20, high: 80), Setting(group: n, name: "Sideways", key: "\(f) side", low: -25, high: 25)]
        }
        return s + [Setting(group: "Hand", name: "Hollow of the palm", key: "cup", low: -10, high: 30), Setting(group: "Hand", name: "Wrist, down", key: "wrist", low: -60, high: 60), Setting(group: "Hand", name: "Wrist, sideways", key: "wrist side", low: -35, high: 35), Setting(group: "Hand", name: "Elbow", key: "elbow", low: -10, high: 90),
                    Setting(group: "On the handle", name: "Forward", key: "forward", low: -10, high: 60), Setting(group: "On the handle", name: "Away from the palm", key: "away", low: -20, high: 30), Setting(group: "On the handle", name: "Slant", key: "slant", low: -40, high: 40)]
    }()
}

/// Both poses that the game needs. They are kept in hand.json. The program holds a copy from the last build, for when it
/// runs without the project folder.
struct HandPoses: Codable, Equatable {
    var fist = HandPose(bends: ["1 across": 34, "1 lean": 2, "1 middle": 26, "1 side": -14, "1 tip": 48, "1 turn": 2, "2 knuckle": 66, "2 middle": 98, "2 side": -6, "2 tip": 62, "3 knuckle": 67, "3 middle": 100, "3 tip": 62, "4 knuckle": 68, "4 middle": 98, "4 side": 1, "4 tip": 60, "5 knuckle": 64, "5 middle": 94, "5 side": 3, "5 tip": 58, "cup": 5])
    var grip = HandPose(bends: ["1 across": 13.1, "1 lean": -2.4, "1 middle": 31.2, "1 side": 3.7, "1 tip": 32.1, "1 turn": -3.2, "2 knuckle": 61.6, "2 middle": 42.5, "2 side": -3.4, "2 tip": 31.3, "3 knuckle": 59.2, "3 middle": 60.9, "3 side": -0.2, "3 tip": 28.2, "4 knuckle": 56.8, "4 middle": 56.3, "4 side": -0.6, "4 tip": 21.6, "5 knuckle": 43.6, "5 middle": 52.6, "5 side": -1.6, "5 tip": 14.4, "away": 7, "cup": -3.8, "forward": 36, "slant": 12.8])
    static let file = URL(fileURLWithPath: "hand.json")
    static func load() -> HandPoses {
        for u in [file, Bundle.module.url(forResource: "hand", withExtension: "json")].compactMap({ $0 }) { if let p = (try? Data(contentsOf: u)).flatMap({ try? JSONDecoder().decode(HandPoses.self, from: $0) }) { return p } }
        return HandPoses()
    }
    func save() throws { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; try e.encode(self).write(to: Self.file) }
}

/// The right arm from MakeHuman, which can bend at every joint. docs/third-party.md tells where it comes from.
final class HandModel {
    private struct File: Decodable { struct Bone: Decodable { var name: String, parent: Int, head: [Float], tail: [Float], axis: [Float] }; var bones: [Bone], points: [[Float]], faces: [[Int]], weights: [[[Float]]], nails: [[Int]] }
    private struct Bone { var name: String, parent: Int, head: V3, tail: V3, bend: V3 }
    private let bones: [Bone], points: [V3], weights: [[(bone: Int, part: Float)]], steps: [Step], quads: [SIMD4<Int32>]
    /// The thickness of the flesh around each bone, in millimetres
    private static let flesh: [String: Float] = ["metacarpal1": 12.5, "metacarpal2": 12.5, "metacarpal3": 12, "metacarpal4": 11.5, "finger1-1": 13, "finger1-2": 11, "finger1-3": 9.6, "finger2-1": 10, "finger2-2": 8.9, "finger2-3": 7.6, "finger3-1": 10.4, "finger3-2": 9.1, "finger3-3": 7.8, "finger4-1": 9.8, "finger4-2": 8.5, "finger4-3": 7.3, "finger5-1": 8.6, "finger5-2": 7.5, "finger5-3": 6.6]
    private var radius: [Float] = []
    // The surface after one round of smoothing, in the open hand
    private var lean: [Float] = [], still: [V3] = [], near: [[Int32]] = [], detail: [V3] = [], owner: [Int] = [], pressed: [[Float]] = [], nails = Set<Int>(), upper: [Float] = []

    /// One round of smoothing: each new point is a blend of old points. The blends do not depend on the pose.
    private struct Step {
        var from: [Int32] = [0], index: [Int32] = [], part: [Float] = []
        mutating func add(_ p: [(Int, Float)]) { for (i, w) in p { index.append(Int32(i)); part.append(w) }; from.append(Int32(index.count)) }
        func run(_ v: [SIMD4<Float>]) -> [SIMD4<Float>] { (0..<from.count - 1).map { k in var s = SIMD4<Float>(); for j in Int(from[k])..<Int(from[k + 1]) { s += v[Int(index[j])] * part[j] }; return s } }
        /// The rules of Catmull and Clark, for a mesh of four-sided faces.
        static func make(_ n: Int, _ q: [SIMD4<Int32>]) -> (Step, [SIMD4<Int32>]) {
            struct Edge: Hashable { var a, b: Int32; init(_ x: Int32, _ y: Int32) { a = min(x, y); b = max(x, y) } }
            var edges = [Edge: Int](), list = [(Edge, [Int])](), around = [[Int]](repeating: [], count: n), rim = [[Int32]](repeating: [], count: n)
            for (f, c) in q.enumerated() { for k in 0..<4 { let e = Edge(c[k], c[(k + 1) % 4]); around[Int(c[k])].append(f); if let i = edges[e] { list[i].1.append(f) } else { edges[e] = list.count; list.append((e, [f])) } } }
            for (e, f) in list where f.count == 1 { rim[Int(e.a)].append(e.b); rim[Int(e.b)].append(e.a) }
            func corners(_ f: Int, _ w: Float) -> [(Int, Float)] { (0..<4).map { (Int(q[f][$0]), w / 4) } }
            var s = Step(); var next = [[(Int, Float)]](repeating: [], count: n); for (e, _) in list { next[Int(e.a)].append((Int(e.b), 1)); next[Int(e.b)].append((Int(e.a), 1)) }
            for i in 0..<n {
                if rim[i].count >= 2 { s.add([(i, 0.75), (Int(rim[i][0]), 0.125), (Int(rim[i][1]), 0.125)]); continue }
                let m = Float(around[i].count); if m == 0 { s.add([(i, 1)]); continue }
                // (middle of the faces + 2 x middle of the edges + (m - 3) x the point) / m
                let k = Float(next[i].count); var p = around[i].flatMap { corners($0, 1 / (m * m)) }; p += next[i].map { ($0.0, 1 / (k * m)) }; p.append((i, 1 / m + (m - 3) / m)); s.add(p)
            }
            for (e, f) in list { if f.count == 2 { s.add([(Int(e.a), 0.25), (Int(e.b), 0.25)] + corners(f[0], 0.25) + corners(f[1], 0.25)) } else { s.add([(Int(e.a), 0.5), (Int(e.b), 0.5)]) } }
            for f in q.indices { s.add(corners(f, 1)) }
            var out = [SIMD4<Int32>](); let E = n, F = n + list.count
            for (f, c) in q.enumerated() { for k in 0..<4 { out.append(SIMD4(c[k], Int32(E + edges[Edge(c[k], c[(k + 1) % 4])]!), Int32(F + f), Int32(E + edges[Edge(c[(k + 3) % 4], c[k])]!))) } }
            return (s, out)
        }
    }

    init() throws {
        let url = Bundle.module.url(forResource: "right-arm", withExtension: "json")!, f = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)); func v(_ a: [Float]) -> V3 { V3(a[0], a[1], a[2]) }
        bones = f.bones.map { Bone(name: $0.name, parent: $0.parent, head: v($0.head), tail: v($0.tail), bend: -v($0.axis)) }
        var P = f.points.map(v); let shoulder = bones[0], up = normalize(shoulder.head - shoulder.tail); for i in P.indices { P[i] += up * 2.4 * max(0, dot(P[i] - shoulder.tail, up)) }        // longer than a real arm, so that its end never shows
        points = P; weights = f.weights.map { $0.map { (Int($0[0]), $0[1]) } }
        var q = f.faces.map { SIMD4(Int32($0[0]), Int32($0[1]), Int32($0[2]), Int32($0[3])) }, n = points.count, all = [Step]()
        for _ in 0..<2 { let (s, r) = Step.make(n, q); all.append(s); q = r; n = s.from.count - 1 }
        steps = all; quads = q
        // The thickness of each finger bone, for the shade between the fingers
        nails = Set(f.nails.joined()); radius = bones.map { (Self.flesh[$0.name] ?? 0) / 1000 }; prepare()
        // How much each point follows the upper arm, for the elbow
        var part = weights.map { w in SIMD4<Float>(w.reduce(Float(0)) { bones[$1.bone].name.hasPrefix("upperarm") ? $0 + $1.part : $0 }, 0, 0, 0) }; for s in steps { part = s.run(part) }; upper = part.map { max(0, min(1, $0.x)) }
    }
    /// Everything about the open hand that a pose needs
    private func prepare() {
        let q = Self.half(quads), first = steps[0].run(points.map { SIMD4($0, 1) }), n = first.count, before = Self.normals(first, q)
        // Each point of the smoother surface belongs to the bone that moves it most.
        var share = [[Float]](repeating: [Float](repeating: 0, count: bones.count), count: points.count); for i in points.indices { for e in weights[i] { share[i][e.bone] = e.part } }
        let s0 = steps[0]; owner = (0..<n).map { k in var all = [Float](repeating: 0, count: bones.count); for j in Int(s0.from[k])..<Int(s0.from[k + 1]) { for b in all.indices { all[b] += share[Int(s0.index[j])][b] * s0.part[j] } }; return all.indices.max { all[$0] < all[$1] }! }
        var sets = [Set<Int32>](repeating: [], count: n), sides = [SIMD2<Int32>: Int](); for f in q { for k in 0..<4 { let a = f[k], b = f[(k + 1) % 4]; sets[Int(a)].insert(b); sets[Int(b)].insert(a); sides[SIMD2(min(a, b), max(a, b)), default: 0] += 1 } }
        for (e, c) in sides where c == 1 { sets[Int(e.x)] = []; sets[Int(e.y)] = [] }        // the cut end stays as it is
        near = sets.map { $0.sorted() }
        // Fingers a little thicker than in the model, and less flesh on the palm and at the root of the thumb
        lean = (0..<n).map { i in let name = bones[owner[i]].name; return !name.hasPrefix("finger") ? (name.hasPrefix("meta") || name == "wrist" ? -0.0022 * smooth(0.2, 0.8, -before[i].z) : 0) : name == "finger1-1" ? -0.0022 : name.hasPrefix("finger1") ? 0.0008 : 0.0006 }
        for _ in 0..<4 { lean = lean.indices.map { i in near[i].isEmpty ? lean[i] : lean[i] * 0.5 + near[i].reduce(Float(0)) { $0 + lean[Int($1)] } * (0.5 / Float(near[i].count)) } }
        still = (0..<n).map { i in V3(first[i].x, first[i].y, first[i].z) + before[i] * lean[i] }
        let soft = smoothed(still), f = frames(soft, q); detail = (0..<n).map { f[$0].transpose * (still[$0] - soft[$0]) }
        pressed = still.indices.map { i in bones.indices.map { radius[$0] > 0 ? max(0, radius[$0] - Self.far(still[i], bones[$0].head, bones[$0].tail)) : 0 } }
    }
    private static func far(_ p: V3, _ a: V3, _ b: V3) -> Float { let d = b - a, t = max(0, min(1, dot(p - a, d) / dot(d, d))); return simd_length(p - a - d * t) }

    /// Evens out the surface. This takes the pinches out of a bent joint, and also all the detail, which `detail` brings back.
    private func smoothed(_ p: [V3]) -> [V3] {
        var a = p, b = p; for _ in 0..<14 { for i in a.indices where !near[i].isEmpty { var s = V3(); for k in near[i] { s += a[Int(k)] }; b[i] = a[i] * 0.4 + s * (0.6 / Float(near[i].count)) }; swap(&a, &b) }; return a
    }
    /// Which way the surface faces at each point
    private func frames(_ p: [V3], _ q: [SIMD4<Int32>]) -> [simd_float3x3] {
        let n = Self.normals(p.map { SIMD4($0, 1) }, q); return p.indices.map { i in guard let k = near[i].first else { return simd_float3x3(1) }; let z = n[i], d = p[Int(k)] - p[i], x = normalize(d - z * dot(d, z)); return simd_float3x3(x, cross(z, x), z) }
    }

    private struct Move { var q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), t = V3()
        func callAsFunction(_ p: V3) -> V3 { q.act(p) + t }
        func then(_ o: Move) -> Move { Move(q: q * o.q, t: q.act(o.t) + t) }          // o happens first
        static func about(_ p: V3, _ q: simd_quatf) -> Move { Move(q: q, t: p - q.act(p)) }
        var undone: Move { Move(q: q.inverse, t: -q.inverse.act(t)) }
    }
    private func moves(_ pose: HandPose) -> [Move] {
        func deg(_ k: String) -> Float { pose[k] * .pi / 180 }
        var all = [Move](); for b in bones {
            let along = normalize(b.tail - b.head), side = normalize(cross(along, b.bend)); func turn(_ bend: Float, _ lean: Float = 0, _ twist: Float = 0) -> simd_quatf { simd_quatf(angle: bend, axis: b.bend) * simd_quatf(angle: lean, axis: side) * simd_quatf(angle: twist, axis: along) }
            var q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            if b.name.hasPrefix("finger") {
                let n = b.name.dropFirst(6), f = String(n.prefix(1)), k = n.suffix(1)
                if f == "1" { q = k == "1" ? turn(deg("1 across"), deg("1 side"), deg("1 turn")) : k == "2" ? turn(deg("1 middle"), deg("1 lean")) : turn(deg("1 tip")) }
                else { q = k == "1" ? turn(deg(f + " knuckle"), deg(f + " side")) : turn(deg(f + (k == "2" ? " middle" : " tip"))) }
            } else if b.name == "metacarpal3" { q = turn(deg("cup") * 0.5) } else if b.name == "metacarpal4" { q = turn(deg("cup")) }
            else if b.name == "wrist" { q = simd_quatf(angle: deg("wrist"), axis: V3(0, 1, 0)) * simd_quatf(angle: deg("wrist side"), axis: V3(0, 0, 1)) }
            else if b.name == "lowerarm01" { q = simd_quatf(angle: (pose["elbow"] - 48) * .pi / 180, axis: V3(0, 0, 1)) }        // the arm of the model is bent by 48 degrees
            let own = Move.about(b.head, q); all.append(b.parent < 0 ? own : all[b.parent].then(own))
        }
        // The hand keeps its place, and the arm moves instead.
        let back = all[bones.firstIndex { $0.name == "wrist" }!].undone; let place = Move(q: simd_quatf(angle: deg("slant"), axis: V3(0, 0, 1)), t: V3(pose["forward"], 0, pose["away"]) / 1000)
        return all.map { place.then(back.then($0)) }
    }

    /// Where the elbow is in a pose, and the direction from there to the shoulder, measured from the hand
    func elbow(_ pose: HandPose) -> (at: V3, up: V3, long: Float) {
        let m = moves(pose), f = bones.firstIndex { $0.name == "lowerarm01" }!, u = bones[f].parent, at = m[f](bones[f].head)
        let up = normalize(m[u](bones[u].head) - m[u](bones[u].tail)); return (at, up, points.map { dot(m[u]($0) - at, up) }.max()!)
    }
    /// The skin in a pose. The hand is at `Hands.rest`, like the other shapes for the hand.
    func shape(_ pose: HandPose) -> PersonShape.Shape {
        let M = moves(pose); typealias Q = SIMD4<Float>
        // Blended turns (dual quaternions) keep the thickness of a joint better than blended places.
        let dual = M.map { m -> (Q, Q) in let r = m.q.vector, d = (simd_quatf(ix: m.t.x, iy: m.t.y, iz: m.t.z, r: 0) * m.q).vector * 0.5; return (r, d) }
        var cage = [V3](repeating: .zero, count: points.count)
        for i in points.indices {
            var r = Q(), d = Q(); let w = weights[i], base = dual[w[0].bone].0
            for e in w { let (a, b) = dual[e.bone], s: Float = simd_dot(a, base) < 0 ? -e.part : e.part; r += a * s; d += b * s }
            let l = simd_length(r); r /= l; d /= l; let q = simd_quatf(vector: r), t = (simd_quatf(vector: d) * q.conjugate).imag * 2; cage[i] = q.act(points[i]) + t
        }
        // The thicker fingers, bent with their bones, without the pinches in the joints
        let q1 = Self.half(quads), rough = steps[0].run(cage.map { SIMD4($0, 1) }), out1 = Self.normals(rough, q1); var P = still.indices.map { i -> V3 in V3(rough[i].x, rough[i].y, rough[i].z) + out1[i] * lean[i] }
        let soft = smoothed(P), f = frames(soft, q1); for i in P.indices where !near[i].isEmpty { P[i] = soft[i] + f[i] * detail[i] }
        // Flesh that would pass through other flesh gives way, half on each side.
        let from = bones.firstIndex { $0.name == "metacarpal1" }!, rods = (from..<bones.count).map { (a: M[$0](bones[$0].head), b: M[$0](bones[$0].tail), r: radius[$0], of: $0) }
        func part(_ b: Int) -> Substring { bones[b].name.hasPrefix("finger") && bones[b].name != "finger1-1" ? bones[b].name.prefix(7) : "palm" }; let parts = bones.indices.map(part)
        var push = [V3](repeating: .zero, count: P.count)
        for i in P.indices where P[i].x > -0.09 { for s in rods where parts[s.of] != parts[owner[i]] {
            let d = s.b - s.a, t = max(0, min(1, dot(P[i] - s.a, d) / dot(d, d))), away = P[i] - s.a - d * t, l = simd_length(away), deep = s.r - l - pressed[i][s.of]
            if deep > 0 && l > 1e-5 { push[i] += away / l * min(deep * (parts[owner[i]] == "palm" ? 0.25 : 0.5), 0.003) }
        } }
        for _ in 0..<7 { push = push.indices.map { i in near[i].isEmpty ? push[i] : push[i] * 0.5 + near[i].reduce(V3()) { $0 + push[Int($1)] } * (0.5 / Float(near[i].count)) } }
        for i in P.indices { P[i] += push[i] }
        // Where a deep crease squeezes the surface together, it folds over itself. Evening it out closes the crease instead.
        var tight = P.indices.map { i -> Float in if near[i].isEmpty { return 0 }; var a: Float = 0, b: Float = 0; for k in near[i] { a += simd_length(P[Int(k)] - P[i]); b += simd_length(still[Int(k)] - still[i]) }; return smooth(0.80, 0.45, a / b) }
        for _ in 0..<2 { tight = tight.indices.map { i in near[i].reduce(tight[i]) { max($0, tight[Int($1)] * 0.7) } } }
        for _ in 0..<10 { P = P.indices.map { i in tight[i] == 0 ? P[i] : P[i] + (near[i].reduce(V3()) { $0 + P[Int($1)] } / Float(near[i].count) - P[i]) * (0.5 * tight[i]) } }
        var p = P.map { SIMD4($0, 1) }
        // How much light reaches each point, past the bones of the hand
        let n1 = Self.normals(p, q1), dirs = Self.sphere
        p.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let b = b; DispatchQueue.concurrentPerform(iterations: 32) { part in
            for i in stride(from: part, to: b.count, by: 32) where b[i].x > -0.09 {
                let o = V3(b[i].x, b[i].y, b[i].z), n = n1[i]; var light: Float = 0, all: Float = 0
                for d in dirs { let c = dot(d, n); if c < 0.08 { continue }; all += c; var open: Float = 1
                    for s in rods { let own = min(s.r, Self.far(o, s.a, s.b) - 0.003); if own <= 0 { continue }; for t in [Float(0.004), 0.009, 0.016, 0.026] { let k = Self.far(o + n * 0.0015 + d * t, s.a, s.b) - own; if k < 0 { open = min(open, 1 - smooth(0, 0.0025, -k)) } } }
                    light += c * open }
                b[i].w = all > 0 ? light / all : 1
            }
        } }
        p = steps[1].run(p); let n = Self.normals(p, quads); var out = PersonShape.Shape(); out.v.reserveCapacity(p.count); out.i.reserveCapacity(quads.count * 6)
        for i in p.indices { out.v.append(PersonShape.Vert(p: V3(p[i].x, p[i].y, p[i].z) + Hands.rest, n: n[i], aux: 11, bones: (0, 1), weight: 1 - upper[i], open: max(0.30, min(1, p[i].w)))) }
        // A nail has its own points, so that its edge is sharp. Sixteen small faces come from each face of the model.
        var twin = [Int32: UInt32]()
        for (f, q) in quads.enumerated() { let nail = nails.contains(f / 16); for k in [0, 1, 2, 0, 2, 3] { var i = UInt32(q[k]); if nail { if let t = twin[q[k]] { i = t } else { var v = out.v[Int(i)]; v.aux = 11.9; i = UInt32(out.v.count); out.v.append(v); twin[q[k]] = i } }; out.i.append(i) } }
        return out
    }
    /// The faces of the round before: four faces in a row share one old face, and each starts at an old corner.
    private static func half(_ q: [SIMD4<Int32>]) -> [SIMD4<Int32>] { stride(from: 0, to: q.count, by: 4).map { SIMD4(q[$0].x, q[$0 + 1].x, q[$0 + 2].x, q[$0 + 3].x) } }
    private static func normals(_ p: [SIMD4<Float>], _ q: [SIMD4<Int32>]) -> [V3] {
        var n = [V3](repeating: .zero, count: p.count); func v(_ i: Int32) -> V3 { let a = p[Int(i)]; return V3(a.x, a.y, a.z) }
        for f in q { let c = cross(v(f.z) - v(f.x), v(f.w) - v(f.y)); for k in 0..<4 { n[Int(f[k])] += c } }
        return n.map { let l = simd_length($0); return l > 0 ? $0 / l : V3(0, 0, 1) }
    }
    private static let sphere: [V3] = (0..<48).map { let y = 1 - 2 * (Float($0) + 0.5) / 48, a = Float($0) * 2.39996, r = sqrtf(1 - y * y); return V3(r * cosf(a), y, r * sinf(a)) }
}
