import Foundation
import simd

/// What a swing can hit but not cut: the plane, rocks, stone ruins, dead wood and the ground.
/// The map in Walker only knows where feet can go. This looks at the real shapes, so a gap under a wing is a gap.
final class Hard {
    enum Stuff: String { case metal, stone, wood, sand }
    struct Hit { var at: V3, normal: V3, stuff: Stuff, away: Float }
    private struct Shape { var tri: [(a: V3, b: V3, c: V3, stuff: Stuff)], low: V3, high: V3 }
    private var shapes: [Int: Shape] = [:], cells: [SIMD2<Int32>: [Placement]] = [:]
    private let ground: (V2) -> Float
    /// From the eye to the thing, in metres.
    static let reach: Float = 2.1

    init(_ world: BeachWorld, ground: @escaping (V2) -> Float) {
        self.ground = ground; var sorts = Set<Int>()
        for g in ["rocks", "stones", "plane", "driftwood", "stumps", "logs", "young palms", "tree ferns"] { sorts.formUnion(world.groups[g].map(Array.init) ?? []) }
        for (m, k) in world.kinds where k.solid && world.timber[m] == nil { sorts.insert(m) }
        for m in sorts {
            let mesh = world.kinds[m]?.lods[0] ?? world.meshes[m]; var s = Shape(tri: [], low: V3(repeating: 9e9), high: V3(repeating: -9e9))
            for k in stride(from: 0, to: mesh.i.count, by: 3) {
                let a = mesh.v[Int(mesh.i[k])]; guard let stuff = Self.stuff(a.aux) else { continue }; let b = mesh.v[Int(mesh.i[k + 1])].p, c = mesh.v[Int(mesh.i[k + 2])].p
                s.tri.append((a.p, b, c, stuff)); s.low = min(s.low, min(a.p, min(b, c))); s.high = max(s.high, max(a.p, max(b, c)))
            }
            if !s.tri.isEmpty { shapes[m] = s }
        }
        for p in world.place {
            guard let s = shapes[p.mesh] else { continue }; let R = length(max(simd_abs(s.low), simd_abs(s.high))) * p.scale, a = Self.cell(V2(p.pos.x - R, p.pos.z - R)), b = Self.cell(V2(p.pos.x + R, p.pos.z + R))
            for y in a.y...b.y { for x in a.x...b.x { cells[SIMD2(x, y), default: []].append(p) } }
        }
    }
    private static func cell(_ p: V2) -> SIMD2<Int32> { SIMD2(Int32(floorf(p.x / 6)), Int32(floorf(p.y / 6))) }
    private static func stuff(_ aux: Float) -> Stuff? {
        switch Mat(rawValue: Int(aux)) { case .metal, .paint, .stripe, .glass: return .metal; case .rock, .redRock: return .stone; case .bark, .palmBark, .drift, .wood, .mossy: return .wood; default: return nil }
    }

    /// The first thing on a straight line from the eye.
    func first(_ from: V3, _ dir: V3, reach: Float = Hard.reach) -> Hit? {
        var best: Hit?, near = reach; let end = from + dir * reach, a = Self.cell(V2(min(from.x, end.x), min(from.z, end.z))), b = Self.cell(V2(max(from.x, end.x), max(from.z, end.z)))
        for y in a.y...b.y { for x in a.x...b.x { for p in cells[SIMD2(x, y)] ?? [] {
            let s = shapes[p.mesh]!, c = cosf(p.angle), n = sinf(p.angle)
            func inside(_ v: V3) -> V3 { V3(v.x * c - v.z * n, v.y, v.x * n + v.z * c) }
            func outside(_ v: V3) -> V3 { V3(v.x * c + v.z * n, v.y, -v.x * n + v.z * c) }
            let o = inside(from - p.pos) / p.scale, d = inside(dir) / p.scale
            // The box first, because most things are not on the line
            var t0: Float = 0, t1 = near; for k in 0..<3 { if abs(d[k]) < 1e-7 { if o[k] < s.low[k] || o[k] > s.high[k] { t1 = -1 }; continue }; let u = (s.low[k] - o[k]) / d[k], v = (s.high[k] - o[k]) / d[k]; t0 = max(t0, min(u, v)); t1 = min(t1, max(u, v)) }
            if t0 > t1 { continue }
            for q in s.tri {
                let e = q.b - q.a, f = q.c - q.a, h = cross(d, f), det = dot(e, h); if abs(det) < 1e-9 { continue }
                let w = o - q.a, u = dot(w, h) / det; if u < 0 || u > 1 { continue }; let g = cross(w, e), v = dot(d, g) / det; if v < 0 || u + v > 1 { continue }
                let t = dot(f, g) / det; if t > 0.05 && t < near { near = t; var m = normalize(outside(cross(e, f))); if dot(m, dir) > 0 { m = -m }; best = Hit(at: from + dir * t, normal: m, stuff: q.stuff, away: t) }
            }
        } } }
        var t: Float = 0; while t < near { t += 0.04; let p = from + dir * t, y = ground(V2(p.x, p.z)); if p.y < 0 && y < 0 { break }; if p.y < y { return t < near ? Hit(at: V3(p.x, y, p.z), normal: V3(0, 1, 0), stuff: .sand, away: t) : best } }
        return best
    }
}
