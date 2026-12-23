import Foundation
import simd

/// Where you are and how you move. No Apple-only code, so a server can run it later.
final class Walker {
    var pos: V3, vel = V3.zero, yaw: Float = -0.06, pitch: Float = 0.05
    var forward: Float = 0, side: Float = 0, run = false, jump = false
    /// People stand in the way like trees do.
    var others: [V2] = []
    private(set) var onGround = true, wet = false, stride: Float = 0, steps = 0
    private let ground: (V2) -> Float, inStream: (V2) -> Bool
    private var trunks: [SIMD2<Int32>: [V3]] = [:], solid = Set<SIMD2<Int32>>()
    private static let eyeHeight: Float = 1.7, body: Float = 0.32, fine: Float = 0.2

    init(world: BeachWorld, ground: @escaping (V2) -> Float) {
        self.ground = ground; inStream = { (world.land.marks?($0) ?? 0) > 0.5 }; pos = V3(0, ground(V2(0, 0)), 0)
        for p in world.place {
            guard let kind = world.kinds[p.mesh] else { continue }
            if kind.trunk > 0 { trunks[Self.key(V2(p.pos.x, p.pos.z), 8), default: []].append(V3(p.pos.x, p.pos.z, kind.trunk * p.scale)) }
            if kind.solid {
                // Mark every small square that a solid object fills between knee and head height.
                let m = world.meshes[p.mesh], c = cosf(p.angle), s = sinf(p.angle)
                let w = m.v.map { v -> V3 in V3(v.p.x * c + v.p.z * s, v.p.y, -v.p.x * s + v.p.z * c) * p.scale + p.pos }
                for k in Swift.stride(from: 0, to: m.i.count, by: 3) {
                    let a = w[Int(m.i[k])], b = w[Int(m.i[k + 1])] - a, d = w[Int(m.i[k + 2])] - a, n = min(60, Int(max(length(b), length(d), length(b - d)) / 0.15) + 1)
                    for i in 0...n { for j in 0...(n - i) {
                        let q = a + b * (Float(i) / Float(n)) + d * (Float(j) / Float(n)), h = q.y - max(ground(V2(q.x, q.z)), -1.1)
                        if h > 0.45 && h < 1.8 { solid.insert(Self.key(V2(q.x, q.z), Self.fine)) }
                    } }
                }
            }
        }
    }
    /// Steps a second. Running mostly lengthens the stride, so the pace rises only a little.
    static func pace(_ speed: Float) -> Float { speed < 3 ? 1.3 + 0.6 * speed / 3 : min(2.75, 1.9 + 0.24 * (speed - 3)) }
    private static func key(_ p: V2, _ s: Float) -> SIMD2<Int32> { SIMD2(Int32(floorf(p.x / s)), Int32(floorf(p.y / s))) }
    func blocked(_ p: V2) -> Bool {
        let k = Self.key(p, 8)
        for y in -1...1 { for x in -1...1 { for t in trunks[k &+ SIMD2(Int32(x), Int32(y))] ?? [] where length(V2(t.x, t.y) - p) < t.z + Self.body { return true } } }
        for o in others where length(o - p) < 0.28 + Self.body { return true }
        for i in 0..<8 { let a = Float(i) * .pi / 4; if solid.contains(Self.key(p + V2(cosf(a), sinf(a)) * Self.body, Self.fine)) { return true } }
        return false
    }
    /// The floor you stand on. In deep water you float with your head above the surface.
    private func floorAt(_ p: V2) -> Float { max(ground(p), -1.15) }

    func update(_ dt: Float) {
        let p = V2(pos.x, pos.z), here = ground(p); wet = here < 0.02 || inStream(p)
        var want = V2(sinf(yaw), -cosf(yaw)) * forward + V2(cosf(yaw), sinf(yaw)) * side
        if length(want) > 1 { want = normalize(want) }
        want *= (run ? 6.5 : 3.0) * (here < -0.4 ? 0.55 : 1)
        let grip = 1 - expf(-dt * (onGround ? 11 : 2)); vel.x += (want.x - vel.x) * grip; vel.z += (want.y - vel.z) * grip
        let move = V2(vel.x, vel.z) * dt, stuck = blocked(p); var q = p
        // Slide along whatever is in the way.
        for d in [V2(move.x, 0), V2(0, move.y)] {
            let n = q + d, len = length(d); if len < 1e-6 { continue }
            let climb = (floorAt(n + d / len * 0.3) - floorAt(q)) / (len + 0.3)
            if (blocked(n) && !stuck) || climb > 1.5 { if d.x != 0 { vel.x = 0 } else { vel.z = 0 }; continue }
            q = n
        }
        pos.x = q.x; pos.z = q.y
        let f = floorAt(q)
        if jump && onGround && here > -0.9 { vel.y = 4.6; onGround = false }; jump = false
        if onGround && pos.y - f < 0.35 { pos.y = f; vel.y = 0 }
        else { onGround = false; vel.y -= 12.5 * dt; pos.y += vel.y * dt; if pos.y <= f { pos.y = f; vel.y = 0; onGround = true; steps += 1 } }
        let speed = length(V2(vel.x, vel.z)); if onGround && speed > 0.3 { let old = stride; stride += dt * Self.pace(speed); if floorf(old) != floorf(stride) { steps += 1 } }
    }
    private(set) var leg = 0
    static let trail = [V2(3, -20), V2(10, -50), V2(20, -78), V2(27, -92), V2(36, -118)]
    /// Used by scripts: walk from the crash up the trail to the clearing, then look around.
    func autopilot(_ dt: Float) {
        let p = V2(pos.x, pos.z)
        if leg < Self.trail.count && length(Self.trail[leg] - p) < 1.5 { leg += 1 }
        guard leg < Self.trail.count else { forward = 0; yaw += 0.4 * dt; return }
        let d = Self.trail[leg] - p; var turn = atan2f(d.x, -d.y) - yaw; turn -= (turn / (2 * .pi)).rounded() * 2 * .pi
        yaw += turn * min(1, 3 * dt); forward = 1; run = true
    }
    private var smoothY: Float?
    func camera(_ dt: Float) -> Camera {
        let y = pos.y + Self.eyeHeight, k = 1 - expf(-dt * 16); smoothY = smoothY.map { $0 + (y - $0) * (onGround ? k : 1) } ?? y
        let bob = min(length(V2(vel.x, vel.z)) / 3, 1.3) * (onGround ? 1 : 0)
        return Camera(eye: V3(pos.x, smoothY! + 0.014 * bob * sinf(stride * 2 * .pi), pos.z), yaw: yaw, pitch: pitch)
    }
}
