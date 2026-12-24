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
                    Setting(group: "On the handle", name: "Forward", key: "forward", low: -30, high: 30), Setting(group: "On the handle", name: "Away from the palm", key: "away", low: -20, high: 30), Setting(group: "On the handle", name: "Slant", key: "slant", low: -40, high: 40)]
    }()
}

/// Both poses that the game needs. They are kept in hand.json.
struct HandPoses: Codable, Equatable {
    var fist = HandPose(bends: ["1 across": 34, "1 lean": 2, "1 middle": 26, "1 side": -14, "1 tip": 48, "1 turn": 2, "2 knuckle": 66, "2 middle": 98, "2 side": -6, "2 tip": 62, "3 knuckle": 67, "3 middle": 100, "3 tip": 62, "4 knuckle": 68, "4 middle": 98, "4 side": 1, "4 tip": 60, "5 knuckle": 64, "5 middle": 94, "5 side": 3, "5 tip": 58, "cup": 5])
    var grip = HandPose(bends: ["1 across": 19, "1 lean": 1, "1 middle": 20, "1 tip": 24, "1 turn": -9, "2 knuckle": 38, "2 middle": 54, "2 side": -8, "2 tip": 29, "3 knuckle": 52, "3 middle": 55, "3 side": 1, "3 tip": 42, "4 knuckle": 54, "4 middle": 44, "4 side": 1, "4 tip": 40, "5 knuckle": 42, "5 middle": 36, "5 tip": 25, "away": 10, "cup": -2, "forward": 28, "slant": 17])
    static let file = URL(fileURLWithPath: "hand.json")
    static func load() -> HandPoses { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(HandPoses.self, from: $0) } ?? HandPoses() }
    func save() throws { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; try e.encode(self).write(to: Self.file) }
}

/// The right arm from MakeHuman, which can bend at every joint. docs/third-party.md tells where it comes from.
final class HandModel {
    private struct File: Decodable { struct Bone: Decodable { var name: String, parent: Int, head: [Float], tail: [Float], axis: [Float] }; var bones: [Bone], points: [[Float]], faces: [[Int]], weights: [[[Float]]] }
    private struct Bone { var name: String, parent: Int, head: V3, tail: V3, bend: V3 }
    private let bones: [Bone], points: [V3], weights: [[(bone: Int, part: Float)]], steps: [Step], quads: [SIMD4<Int32>]
    private var radius: [Float] = []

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

    init(_ url: URL = URL(fileURLWithPath: "../assets/models/makehuman/right-arm.json")) throws {
        let f = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)); func v(_ a: [Float]) -> V3 { V3(a[0], a[1], a[2]) }
        bones = f.bones.map { Bone(name: $0.name, parent: $0.parent, head: v($0.head), tail: v($0.tail), bend: -v($0.axis)) }
        var P = f.points.map(v); let shoulder = bones[0], up = normalize(shoulder.head - shoulder.tail); for i in P.indices { P[i] += up * 2.4 * max(0, dot(P[i] - shoulder.tail, up)) }        // longer than a real arm, so that its end never shows
        points = P; weights = f.weights.map { $0.map { (Int($0[0]), $0[1]) } }
        var q = f.faces.map { SIMD4(Int32($0[0]), Int32($0[1]), Int32($0[2]), Int32($0[3])) }, n = points.count, all = [Step]()
        for _ in 0..<2 { let (s, r) = Step.make(n, q); all.append(s); q = r; n = s.from.count - 1 }
        steps = all; quads = q
        // The thickness of each finger bone, for the shade between the fingers
        for (k, b) in bones.enumerated() { let near = points.indices.filter { weights[$0].first!.bone == k && weights[$0].first!.part > 0.7 }.map { Self.far(points[$0], b.head, b.tail) }.sorted(); radius.append(near.isEmpty ? 0 : near[near.count / 2]) }
    }
    private static func far(_ p: V3, _ a: V3, _ b: V3) -> Float { let d = b - a, t = max(0, min(1, dot(p - a, d) / dot(d, d))); return simd_length(p - a - d * t) }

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
        var p = steps[0].run(cage.map { SIMD4($0, 1) })
        // How much light reaches each point, past the bones of the hand
        let from = bones.firstIndex { $0.name == "metacarpal1" }!, rods = (from..<bones.count).map { (a: M[$0](bones[$0].head), b: M[$0](bones[$0].tail), r: radius[$0] * 0.92) }, n1 = Self.normals(p, Self.half(quads)), dirs = Self.sphere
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
        for i in p.indices { out.v.append(PersonShape.Vert(p: V3(p[i].x, p[i].y, p[i].z) + Hands.rest, n: n[i], aux: Float(PersonShape.Stuff.skin.rawValue), open: max(0.12, min(1, p[i].w)))) }
        for q in quads { for k in [0, 1, 2, 0, 2, 3] { out.i.append(UInt32(q[k])) } }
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
