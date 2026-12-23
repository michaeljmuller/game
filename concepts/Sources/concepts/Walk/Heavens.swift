import Foundation
import simd

/// Where the sun and the moons are at each hour, and the colors that they give the sky, the clouds and the land.
/// The sun rises over the forest, passes south of the highest point, and sets over the sea.
struct Heavens {
    // Same order as in walk.metal
    var sun = SIMD4<Float>(), moon = SIMD4<Float>(), small = SIMD4<Float>()
    var zenith = SIMD4<Float>(), horizon = SIMD4<Float>(), west = SIMD4<Float>(), glow = SIMD4<Float>()
    var cloudSun = SIMD4<Float>(), cloudMoon = SIMD4<Float>(), disc = SIMD4<Float>()
    var axis = SIMD4<Float>()        // the sky turns around this. w is how far it has turned
    var pick = SIMD4<Float>()        // which two baked cloud lights to blend, for the sun and for the moon
    var night = SIMD4<Float>()       // x: 0 by day and 1 at night, y: stars, z: how far the sky turned since the last frame

    /// Light on the land from the sun or the moon, whichever is up.
    struct Light { var dir: V3, color: V3, exposure: Float, level: V3 }

    private static let east = V3(1, 0, 0), top = normalize(V3(0, 0.62, 0.42))
    static func onPath(_ a: Float) -> V3 { east * cosf(a) + top * sinf(a) }
    /// The clouds are lit in advance from these places on the path of the sun. The full moon uses the same path.
    static let baked: [Float] = [2, 12, 28, 50, 74, 100, 133.95, 152, 168, 178].map { $0 * .pi / 180 }

    private struct Row { var s: Float, zenith, horizon, west, glow, key, cloud: V3, exposure: Float }
    /// By the height of the sun: 1 is overhead, 0 is the horizon.
    private static let rows: [Row] = [
        Row(s: -0.27, zenith: V3(0.0050, 0.0115, 0.040), horizon: V3(0.018, 0.034, 0.074), west: V3(0.018, 0.034, 0.074), glow: .zero, key: .zero, cloud: .zero, exposure: 2.75),
        Row(s: -0.12, zenith: V3(0.010, 0.020, 0.085), horizon: V3(0.070, 0.065, 0.150), west: V3(0.300, 0.090, 0.080), glow: V3(0.10, 0.02, 0.02), key: .zero, cloud: V3(0.25, 0.06, 0.07), exposure: 2.9),
        Row(s: -0.02, zenith: V3(0.022, 0.042, 0.170), horizon: V3(0.220, 0.170, 0.300), west: V3(0.950, 0.280, 0.100), glow: V3(0.90, 0.22, 0.06), key: .zero, cloud: V3(1.20, 0.36, 0.17), exposure: 1.75),
        Row(s: 0.04, zenith: V3(0.028, 0.062, 0.250), horizon: V3(0.360, 0.300, 0.440), west: V3(1.150, 0.420, 0.140), glow: V3(1.50, 0.50, 0.12), key: V3(1.20, 0.48, 0.17), cloud: V3(1.90, 0.75, 0.32), exposure: 1.25),
        Row(s: 0.13, zenith: V3(0.022, 0.085, 0.360), horizon: V3(0.420, 0.460, 0.660), west: V3(0.950, 0.550, 0.300), glow: V3(1.40, 0.72, 0.28), key: V3(2.10, 1.25, 0.62), cloud: V3(2.30, 1.30, 0.70), exposure: 1.1),
        Row(s: 0.30, zenith: V3(0.016, 0.100, 0.470), horizon: V3(0.380, 0.580, 0.860), west: V3(0.550, 0.600, 0.720), glow: V3(1.10, 0.80, 0.50), key: V3(2.45, 1.95, 1.38), cloud: V3(2.50, 2.00, 1.45), exposure: 1),
        Row(s: 0.59, zenith: V3(0.014, 0.108, 0.520), horizon: V3(0.340, 0.620, 0.950), west: V3(0.340, 0.620, 0.950), glow: V3(1.00, 0.85, 0.62), key: V3(2.55, 2.28, 1.86), cloud: V3(2.55, 2.28, 1.86), exposure: 1)]
    private static func row(_ s: Float) -> Row {
        guard let n = rows.firstIndex(where: { $0.s > s }) else { return rows.last! }; if n == 0 { return rows[0] }
        let a = rows[n - 1], b = rows[n], t = (s - a.s) / (b.s - a.s); func m(_ x: V3, _ y: V3) -> V3 { x + (y - x) * t }
        return Row(s: s, zenith: m(a.zenith, b.zenith), horizon: m(a.horizon, b.horizon), west: m(a.west, b.west), glow: m(a.glow, b.glow), key: m(a.key, b.key), cloud: m(a.cloud, b.cloud), exposure: mix(a.exposure, b.exposure, t))
    }
    private static func place(_ a: Float) -> V2 {
        let k = baked.lastIndex { $0 <= a } ?? 0; if k + 1 >= baked.count { return V2(Float(baked.count - 1), 0) }
        return V2(Float(k), max(0, min(1, (a - baked[k]) / (baked[k + 1] - baked[k]))))
    }

    static func at(_ hour: Float, before: Float) -> (Heavens, Light) {
        let a = (hour - 6) / 12 * .pi, sun = onPath(a), moon = -sun, s = sun.y, c = row(s); var h = Heavens()
        // The small moon is ahead of the large one, on its own path, so it is never full.
        let b = a - 1.9, small = normalize(east * cosf(b) + normalize(V3(0, 0.80, -0.55)) * sinf(b))
        let full = smooth(0.02, 0.24, moon.y), silver = V3(0.16, 0.22, 0.34) * full
        h.sun = v4(sun); h.moon = v4(moon); h.small = v4(small); h.zenith = v4(c.zenith); h.horizon = v4(c.horizon); h.west = v4(c.west); h.glow = v4(c.glow)
        h.cloudSun = v4(c.cloud); h.cloudMoon = v4(silver * 0.62); h.disc = v4(simd_max(c.key, V3(1.2, 0.42, 0.13)) * 26 * smooth(-0.03, 0.0, s)); h.axis = v4(cross(east, top), a)
        func turned(_ x: Float) -> Float { let r = x.truncatingRemainder(dividingBy: 2 * .pi); return r < 0 ? r + 2 * .pi : r }
        let up = turned(a) > 1.5 * .pi ? 0 : min(turned(a), .pi), other = turned(a + .pi) > 1.5 * .pi ? 0 : min(turned(a + .pi), .pi), p = place(up), q = place(other)
        h.pick = SIMD4(p.x, p.y, q.x, q.y); var step = hour - before; if abs(step) > 12 { step -= step > 0 ? 24 : -24 }
        h.night = SIMD4(smooth(-0.02, -0.22, s), smooth(-0.06, -0.22, s), abs(step) < 0.2 ? step / 12 * .pi : 0, 0)
        // Light that comes in almost flat would throw endless shadows, so it stays a little above the horizon.
        var dir = s > 0 ? sun : moon; dir.y = max(dir.y, 0.075); dir = normalize(dir)
        let color = s > 0 ? c.key : silver
        func total(_ k: V3, _ y: Float, _ z: V3, _ w: V3) -> V3 { k * y + (z + w) * 0.6 }
        let r = rows.last!, whole = total(r.key, 0.597, r.zenith, r.horizon)
        return (h, Light(dir: dir, color: color, exposure: c.exposure, level: total(color, dir.y, c.zenith, c.horizon) / whole))
    }
}
