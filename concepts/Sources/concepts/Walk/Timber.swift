import Foundation
import simd

/// What one sort of tree leaves behind when it is cut: its stump, its logs, and where the cut is.
struct Timber {
    var stump: Int, cut: Float, butt: Float, stem: Float, height: Float, logs: [Int], leaf: V3
    static let logSizes: [Float] = [0.10, 0.17, 0.27, 0.42]

    /// Makes the stumps and logs from the trees themselves, so that they fit exactly.
    static func prepare(_ world: inout BeachWorld) {
        func add(_ name: String, _ k: [ObjectKind]) -> Int {
            let first = world.meshes.count; for (i, x) in k.enumerated() { world.kinds[first + i] = x; world.meshes.append(x.lods[0]) }
            world.groups[name] = first..<world.meshes.count; return first
        }
        let logs = add("cut logs", [Mat.bark, .palmBark, .drift].enumerated().flatMap { n, bark in logSizes.enumerated().map { ObjectKind(lods: [log(radius: $1, bark: bark, seed: n * 10 + $0), log(radius: $1, bark: bark, seed: n * 10 + $0, sides: 8)], ends: [22, 160], spare: WalkRenderer.spareRoom) } })
        let green = V3(0.085, 0.20, 0.026)
        for (group, cut, bark, leaf) in [("trees", 0.6, 0, green), ("palms", 0.5, 1, V3(0.16, 0.23, 0.035)), ("beach trees", 0.28, 2, V3(0.13, 0.24, 0.05)), ("fan palms", 0.35, 1, V3(0.14, 0.25, 0.04))] as [(String, Float, Int, V3)] {
            let sorts = Array(world.groups[group]!); var stumps: [ObjectKind] = [], made: [(Float, Float, Float, Float)] = []
            for m in sorts {
                let giant = world.kinds[m]!.trunk > 1, y = giant ? 1.6 : cut, whole = world.kinds[m]!.lods[0], (below, loops) = split(whole, at: y), main = loops.max { reach($0) < reach($1) } ?? []
                var stump = below; for l in loops { cap(&stump, l, up: true) }
                // The same cut closes the end of the falling trunk. In a standing tree it is hidden inside the bark.
                for k in world.kinds[m]!.lods.indices { for l in loops { cap(&world.kinds[m]!.lods[k], l, up: false) } }
                let R = giant ? world.kinds[m]!.trunk : (main.map { length(V2($0.x, $0.z)) }.max() ?? world.kinds[m]!.trunk) * 1.1
                stumps.append(ObjectKind(lods: [stump], ends: [260], spare: 1500)); made.append((y, R, giant ? 0.6 : max(0.03, min(reach(main), R)), whole.v.reduce(Float(0)) { max($0, $1.py) }))
            }
            let first = add("cut stumps of \(group)", stumps)
            for (k, m) in sorts.enumerated() { world.timber[m] = Timber(stump: first + k, cut: made[k].0, butt: made[k].1, stem: made[k].2, height: made[k].3, logs: (0..<logSizes.count).map { logs + bark * logSizes.count + $0 }, leaf: leaf) }
        }
    }
    private static func reach(_ l: [V3]) -> Float { let c = l.reduce(V3.zero, +) / Float(l.count); return l.map { length($0 - c) }.max() ?? 0 }

    /// The part of the wood below a height, and the outlines of the cut.
    private static func split(_ m: Mesh, at y: Float) -> (Mesh, [[V3]]) {
        var out = Mesh(), ends: [(V3, V3)] = []
        for k in stride(from: 0, to: m.i.count, by: 3) {
            let t = [m.v[Int(m.i[k])], m.v[Int(m.i[k + 1])], m.v[Int(m.i[k + 2])]]
            guard t.contains(where: { $0.py < y }), let mat = Mat(rawValue: Int(t[0].aux)), [.bark, .palmBark, .drift].contains(mat), mat != .bark || t[0].aux - Float(Int(t[0].aux)) > 0.5 else { continue }      // thin hanging vines have a darker shade
            var poly: [Vertex] = [], edge: [V3] = []
            for j in 0..<3 {
                let a = t[j], b = t[(j + 1) % 3]; if a.py <= y { poly.append(a) }
                if (a.py <= y) != (b.py <= y) { let f = (y - a.py) / (b.py - a.py); var v = a; v.px += (b.px - a.px) * f; v.py = y; v.pz += (b.pz - a.pz) * f; v.nx += (b.nx - a.nx) * f; v.ny += (b.ny - a.ny) * f; v.nz += (b.nz - a.nz) * f; poly.append(v); edge.append(v.p) }
            }
            if poly.count < 3 { continue }; let base = UInt32(out.v.count); out.v += poly; for j in 1..<UInt32(poly.count - 1) { out.i += [base, base + j, base + j + 1] }
            if edge.count == 2 && length(edge[0] - edge[1]) > 1e-5 { ends.append((edge[0], edge[1])) }
        }
        // Join the pieces of the outline that touch
        var id: [SIMD2<Int32>: Int] = [:], pts: [V3] = [], parent: [Int] = []
        func find(_ a: Int) -> Int { var a = a; while parent[a] != a { a = parent[a] }; return a }
        func node(_ p: V3) -> Int { let k = SIMD2<Int32>(Int32((p.x * 2000).rounded()), Int32((p.z * 2000).rounded())); if let i = id[k] { return i }; id[k] = pts.count; pts.append(p); parent.append(parent.count); return pts.count - 1 }
        for (a, b) in ends { let i = find(node(a)), j = find(node(b)); parent[i] = j }
        return (out, Dictionary(grouping: pts.indices, by: find).values.map { $0.map { pts[$0] } }.filter { $0.count >= 5 && reach($0) > 0.03 })
    }
    /// Closes a cut with bare wood. The shade tells the shader how far from the heart it is.
    private static func cap(_ m: inout Mesh, _ loop: [V3], up: Bool) {
        let c = loop.reduce(V3.zero, +) / Float(loop.count), ring = loop.sorted { atan2f($0.z - c.z, $0.x - c.x) < atan2f($1.z - c.z, $1.x - c.x) }, n = V3(0, up ? 1 : -1, 0), base = UInt32(m.v.count), S = UInt32(ring.count)
        let steps: [Float] = [0.02, 0.5, 0.93, 1]
        for t in steps { for p in ring { m.v.append(Vertex(c + (p - c) * t, n, .wood, max(0.02, t))) } }
        for k in 0..<UInt32(steps.count - 1) { for j in 0..<S { let a = base + k * S + j, b = base + k * S + (j + 1) % S; m.i += [a, b, a + S, b, b + S, a + S] } }
    }
    /// A sawn log that stands on its end. The game lays it down.
    private static func log(radius R: Float, bark: Mat, seed: Int, sides: Int = 20) -> Mesh {
        var m = Mesh(); let L: Float = 1.7, off = Float(seed) * 3.7
        func at(_ a: Float, _ y: Float) -> V3 { V3(cosf(a), 0, sinf(a)) * (R * (1 + 0.07 * noise(V3(cosf(a) * 1.2, sinf(a) * 1.2, y + off)) + (bark == .palmBark ? 0.03 * sinf(y * 60) : 0))) + V3(0, y, 0) }
        let rows = bark == .palmBark && sides > 10 ? 60 : 8
        m.surface(sides, rows, bark, 0.6) { u, v in at(u * 2 * .pi, v * L) }
        for y in [Float(0), L] { cap(&m, (0..<sides).map { at(Float($0) / Float(sides) * 2 * .pi, y) }, up: y > 0) }
        return m
    }
}
