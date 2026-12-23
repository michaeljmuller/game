import Foundation
import simd

/// What a walking person must go around, in small squares. No Apple-only code.
/// The player can step over low things. A person does not, so this map also holds what is only a little above the sand,
/// such as the end of a float of the plane.
struct Obstacles {
    private var filled = Set<SIMD2<Int32>>()
    private static let fine: Float = 0.1
    private static func key(_ p: V2) -> SIMD2<Int32> { SIMD2(Int32(floorf(p.x / fine)), Int32(floorf(p.y / fine))) }

    /// Only things for which `near` is true are part of the map.
    init(world: BeachWorld, ground: (V2) -> Float, near: (V2) -> Bool) {
        for p in world.place {
            guard let kind = world.kinds[p.mesh] else { continue }
            let at = V2(p.pos.x, p.pos.z)
            if kind.trunk > 0 && near(at) {
                let R = kind.trunk * p.scale, n = Int(R / Self.fine) + 1
                for y in -n...n { for x in -n...n { let d = V2(Float(x), Float(y)) * Self.fine; if length(d) <= R { filled.insert(Self.key(at + d)) } } }
            }
            if kind.solid { Self.surface(world.meshes[p.mesh], p, near: near) { q in
                let h = q.y - ground(V2(q.x, q.z)); if h > 0.10 && h < 1.95 { filled.insert(Self.key(V2(q.x, q.z))) }
            } }
        }
    }
    /// Visits points all over an object, close enough together to leave no gap in the map.
    private static func surface(_ m: Mesh, _ p: Placement, near: (V2) -> Bool, _ each: (V3) -> Void) {
        let c = cosf(p.angle), s = sinf(p.angle), w = m.v.map { v -> V3 in V3(v.p.x * c + v.p.z * s, v.p.y, -v.p.x * s + v.p.z * c) * p.scale + p.pos }
        for k in stride(from: 0, to: m.i.count, by: 3) {
            let a = w[Int(m.i[k])], b = w[Int(m.i[k + 1])] - a, d = w[Int(m.i[k + 2])] - a
            guard near(V2(a.x, a.z)) || near(V2(a.x + b.x, a.z + b.z)) || near(V2(a.x + d.x, a.z + d.z)) else { continue }
            let n = min(150, Int(max(length(b), length(d), length(b - d)) / 0.07) + 1)
            for i in 0...n { for j in 0...(n - i) { each(a + b * (Float(i) / Float(n)) + d * (Float(j) / Float(n))) } }
        }
    }
    /// Is anything closer than this?
    func hit(_ p: V2, within R: Float) -> Bool {
        let n = Int(R / Self.fine) + 1, k = Self.key(p)
        for y in -n...n { for x in -n...n {
            let q = k &+ SIMD2(Int32(x), Int32(y)); if !filled.contains(q) { continue }
            if length((V2(Float(q.x), Float(q.y)) + 0.5) * Self.fine - p) < R { return true }
        } }
        return false
    }
    /// The same map, with everything made wider by R. A person who keeps out of it with the middle of the body touches nothing.
    func wider(_ R: Float) -> Obstacles {
        var o = self; let n = Int(R / Self.fine) + 1
        for k in filled { for y in -n...n { for x in -n...n where length(V2(Float(x), Float(y))) * Self.fine <= R { o.filled.insert(k &+ SIMD2(Int32(x), Int32(y))) } } }
        return o
    }
    func contains(_ p: V2) -> Bool { filled.contains(Self.key(p)) }
}
