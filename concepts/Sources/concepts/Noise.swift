import Foundation
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

/// Small deterministic generator, so every asset is reproducible from its seed.
struct RNG {
    var s: UInt64
    init(_ seed: Int) { s = UInt64(truncatingIfNeeded: seed) &* 0x9E3779B97F4A7C15 &+ 0x1234567 }
    mutating func next() -> Float {
        s = s &+ 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24)
    }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * next() }
}

@inline(__always) func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

@inline(__always) private func hash3(_ x: Int32, _ y: Int32, _ z: Int32) -> UInt32 {
    var h = UInt32(bitPattern: x) &* 0x8da6b343 ^ UInt32(bitPattern: y) &* 0xd8163841 ^ UInt32(bitPattern: z) &* 0xcb1ab31f
    h ^= h >> 13; h = h &* 0x5bd1e995; h ^= h >> 15
    return h
}
@inline(__always) private func grad(_ h: UInt32, _ p: V3) -> Float {
    let a = Float(h & 0xffff) / 65535 * 2 * .pi
    let z = Float(h >> 16) / 65535 * 2 - 1
    let r = (1 - z * z).squareRoot()
    return p.x * r * cosf(a) + p.y * z + p.z * r * sinf(a)
}

/// 3D gradient noise, roughly -1...1.
func noise(_ p: V3) -> Float {
    let f = p.rounded(.down)
    let q = p - f
    let i = SIMD3<Int32>(f)
    let u = q * q * q * (q * (q * 6 - 15) + 10)
    @inline(__always) func g(_ a: Int32, _ b: Int32, _ c: Int32) -> Float {
        grad(hash3(i.x &+ a, i.y &+ b, i.z &+ c), q - V3(Float(a), Float(b), Float(c)))
    }
    let x00 = mix(g(0,0,0), g(1,0,0), u.x), x10 = mix(g(0,1,0), g(1,1,0), u.x)
    let x01 = mix(g(0,0,1), g(1,0,1), u.x), x11 = mix(g(0,1,1), g(1,1,1), u.x)
    return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z) * 1.5
}
func fbm(_ p: V3, _ octaves: Int) -> Float {
    var a: Float = 0.5, s: Float = 0, q = p
    for _ in 0..<octaves { s += a * noise(q); q = V3(q.z, q.x, q.y) * 2.03 + 17.1; a *= 0.5 }
    return s
}
/// Sharp crests, for mountain ridges.
func ridged(_ p: V2, _ octaves: Int) -> Float {
    var a: Float = 0.5, s: Float = 0, w: Float = 1, q = p
    for i in 0..<octaves {
        var n = 1 - abs(noise(V3(q.x, Float(i) * 7.3, q.y)))
        n = n * n * w
        w = min(max(n * 1.6, 0), 1)
        s += n * a
        a *= 0.5
        q = V2(q.x * 0.8 - q.y * 0.6, q.x * 0.6 + q.y * 0.8) * 2.07 + 5.3
    }
    return s
}
