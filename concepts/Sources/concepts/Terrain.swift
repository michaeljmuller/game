import Foundation
import simd

/// Height grid with rain-style erosion, in metres. The lake surface is at height 0.
final class Terrain {
    let n = 2600
    let size: Float = 10400
    let origin = V2(-5200, -8600)
    var h: [Float]
    var cell: Float { size / Float(n - 1) }
    static let hutAt = V2(33, -58)

    enum Kind { case peak, beach, valley, desert }
    let kind: Kind
    /// Extra landforms and ground markings used by the real-time version: streams, hollows and side paths.
    var relief: ((V2, Float) -> Float)?, marks: ((V2) -> Float)?
    /// Last word on the height, after all small detail: keeps the surface of a stream level from bank to bank.
    var level: ((V2, Float) -> Float)?
    /// 1 where the ground is mesa rock.
    func biome(_ p: V2) -> Float { kind == .beach ? Beach.mesa(p).mask : kind == .valley ? Valley.biome(p) : 0.5 }

    init(cache: URL, kind: Kind = .peak) {
        self.kind = kind
        h = [Float](repeating: 0, count: n * n)
        let bytes = n * n * 4
        if let d = try? Data(contentsOf: cache), d.count == bytes {
            _ = h.withUnsafeMutableBytes { d.copyBytes(to: $0) }
            return
        }
        let N = n, c = cell, o = origin
        h.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let p = b.baseAddress!
            DispatchQueue.concurrentPerform(iterations: N) { z in
                for x in 0..<N { p[z * N + x] = kind == .peak ? Terrain.base(o + V2(Float(x), Float(z)) * c) : kind == .desert ? Desert.base(o + V2(Float(x), Float(z)) * c) : kind == .beach ? Beach.base(o + V2(Float(x), Float(z)) * c) : Valley.base(o + V2(Float(x), Float(z)) * c) }
            }
        }
        erode(droplets: 2_600_000)
        h.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let p = b.baseAddress!
            DispatchQueue.concurrentPerform(iterations: N) { z in
                for x in 0..<N { p[z * N + x] = kind == .peak ? Terrain.shore(o + V2(Float(x), Float(z)) * c, p[z * N + x]) : kind == .desert ? Desert.shape(o + V2(Float(x), Float(z)) * c, p[z * N + x]) : kind == .beach ? Beach.shore(o + V2(Float(x), Float(z)) * c, p[z * N + x]) : Valley.shore(o + V2(Float(x), Float(z)) * c, p[z * N + x]) }
            }
        }
        h.withUnsafeBytes { try? Data($0).write(to: cache) }
    }

    static func base(_ p: V2) -> Float {
        let q = p / 1000
        let warp = V2(fbm(V3(q.x * 0.9, 1, q.y * 0.9), 4), fbm(V3(q.x * 0.9, 9, q.y * 0.9), 4)) * 0.45
        let w = q + warp
        func peak(_ c: V2, _ height: Float, _ radius: Float, _ sharp: Float) -> Float {
            let d = (length_squared((q + warp * 0.55) - c) / (radius * radius) + 0.009).squareRoot()
            return height * powf(max(0, 1 - d), sharp)
        }
        // One dominant summit with shoulders, and lower ranges on both sides.
        var m = peak(V2(0.35, -4.5), 1950, 2.5, 1.7)
        m = max(m, peak(V2(-0.95, -4.9), 1010, 2.0, 1.25))
        m = max(m, peak(V2(1.75, -4.7), 1060, 2.1, 1.3))
        m = max(m, peak(V2(-3.4, -3.4), 1000, 2.4, 1.2))
        m = max(m, peak(V2(3.8, -3.2), 930, 2.3, 1.2))
        m = max(m, peak(V2(-2.6, -6.6), 1250, 2.4, 1.2))
        m = max(m, peak(V2(3.0, -6.8), 1200, 2.4, 1.2))
        let r = ridged(w * 0.95 + 3.1, 7)
        let hills = 45 + 70 * fbm(V3(w.x * 1.6, 4, w.y * 1.6), 6)
        return hills + m * (0.66 + 0.40 * r) + 120 * r * smooth(100, 700, m)
    }

    /// Carves the lake and levels the ground under the hut.
    static func shore(_ p: V2, _ hIn: Float) -> Float {
        var d = length(V2((p.x + 60) / 430, (p.y + 560) / 575))
        d += 0.12 * fbm(V3(p.x / 170, 2, p.y / 170), 4)
        // A small point of land for the hut.
        d += 0.34 * exp(-length_squared((p - hutAt) / V2(21, 17)))
        let land = 0.9 + max(0, hIn) * smooth(1.05, 2.1, d) + 9 * smooth(1.0, 1.25, d) * smooth(20, 90, length(p - hutAt))
        let bed = -26 * smooth(0, 0.42, 1 - d) - 0.4
        var h = d < 1 ? mix(bed, land, smooth(0.955, 1.02, d)) : mix(mix(bed, land, smooth(0.955, 1.02, d)), land, smooth(1.0, 1.05, d))
        h = mix(1.35, h, smooth(4, 9, length(p - hutAt)))
        return h
    }

    private func erode(droplets: Int) {
        let N = n, radius = 3
        var brush: [(Int, Float)] = [], total: Float = 0
        for y in -radius...radius { for x in -radius...radius {
            let w = Float(radius) - (Float(x * x + y * y)).squareRoot()
            if w > 0 { brush.append((y * N + x, w)); total += w }
        } }
        brush = brush.map { ($0.0, $0.1 / total) }
        var r = RNG(5)
        let c = cell
        h.withUnsafeMutableBufferPointer { H in
            for _ in 0..<droplets {
                var p = V2(r.range(5, Float(N - 6)), r.range(5, Float(N - 6)))
                var dir = V2(0, 0), speed: Float = 1, water: Float = 1, sed: Float = 0
                for _ in 0..<64 {
                    let xi = Int(p.x), yi = Int(p.y), k = yi * N + xi
                    let f = p - V2(Float(xi), Float(yi))
                    let a = H[k] / c, b = H[k + 1] / c, d = H[k + N] / c, e = H[k + N + 1] / c
                    let g = V2(mix(b - a, e - d, f.y), mix(d - a, e - b, f.x))
                    let old = mix(mix(a, b, f.x), mix(d, e, f.x), f.y)
                    dir = dir * 0.08 - g * 0.92
                    let l = length(dir); if l < 1e-6 { break }
                    dir /= l; p += dir
                    if p.x < 5 || p.y < 5 || p.x > Float(N - 6) || p.y > Float(N - 6) { break }
                    let xj = Int(p.x), yj = Int(p.y), j = yj * N + xj
                    let u = p - V2(Float(xj), Float(yj))
                    let now = mix(mix(H[j], H[j + 1], u.x), mix(H[j + N], H[j + N + 1], u.x), u.y) / c
                    let dh = now - old
                    let cap = max(-dh, 0.01) * speed * water * 5
                    if sed > cap || dh > 0 {
                        let drop = dh > 0 ? min(dh, sed) : (sed - cap) * 0.3
                        sed -= drop
                        H[k] += drop * (1 - f.x) * (1 - f.y) * c; H[k + 1] += drop * f.x * (1 - f.y) * c
                        H[k + N] += drop * (1 - f.x) * f.y * c; H[k + N + 1] += drop * f.x * f.y * c
                    } else {
                        let take = min((cap - sed) * 0.28, -dh)
                        for (off, w) in brush { H[k + off] -= take * w * c }
                        sed += take
                    }
                    speed = min(6, max(0, speed * speed - dh * 4).squareRoot())
                    water *= 0.985
                }
            }
        }
    }

    @inline(__always) private func at(_ x: Int, _ z: Int) -> Float { h[min(max(z, 0), n - 1) * n + min(max(x, 0), n - 1)] }

    /// Smooth height between grid points.
    func height(_ p: V2) -> Float {
        let g = (p - origin) / cell
        let f = V2(floorf(g.x), floorf(g.y)), t = g - f
        let xi = Int(f.x), zi = Int(f.y)
        func w(_ t: Float) -> SIMD4<Float> {
            let a = 1 - t
            return SIMD4(a * a * a, 3 * t * t * t - 6 * t * t + 4, 3 * a * a * a - 6 * a * a + 4, t * t * t) / 6
        }
        let wx = w(t.x), wz = w(t.y)
        var s: Float = 0
        for j in 0..<4 { for i in 0..<4 { s += wx[i] * wz[j] * at(xi + i - 1, zi + j - 1) } }
        return s
    }
    /// Height with small wind-shaped drifts, for ground close to the camera.
    func detailed(_ p: V2) -> Float {
        if kind == .beach { let b = height(p), y = Beach.detailed(p, relief?(p, b) ?? b, ripples: relief == nil ? 1 : 0.3); return level?(p, y) ?? y }
        if kind == .desert { return Desert.detailed(p, Desert.base(p)) }
        if kind == .valley { return Valley.detailed(p, height(p)) }
        let b = height(p)
        let land = smooth(0.0, 0.9, b)
        let drift = fbm(V3(p.x * 0.16, 0, p.y * 0.3), 4) * 0.75
        let ripple = noise(V3(p.x * 1.1 + noise(V3(p.x * 0.4, 3, p.y * 0.4)) * 1.4, 5, p.y * 3.1)) * 0.035
        let lumps = fbm(V3(p.x * 1.3, 8, p.y * 1.3), 4) * 0.10
        let nearHut = smooth(7, 24, length(p - Terrain.hutAt))
        return b + (drift + ripple + lumps) * land * mix(0.12, 1, nearHut) + (1 - land) * fbm(V3(p.x, 2, p.y), 4) * 0.25
    }
    /// Height of whichever mesh is drawn at this point.
    func ground(_ p: V2) -> Float {
        if relief != nil { return drawnHeight(p) }      // the real-time version draws this height everywhere
        let l = p - patchMin
        let inside = l.x > 24 && l.y > 24 && l.x < patchSize - 24 && l.y < patchSize - 24
        return inside ? detailed(p) : height(p)
    }
    /// Fine height near the start, blended to the coarse height at the patch border so the two meet.
    func drawnHeight(_ q: V2) -> Float {
        let l = (q - patchMin) / patchSize, e = min(min(l.x, l.y), min(1 - l.x, 1 - l.y))
        return e <= 0 ? height(q) : mix(height(q), detailed(q), smooth(0, 0.08, e)) - 0.05 * (1 - smooth(0, 0.02, e))
    }
    func slopeUp(_ p: V2) -> Float {
        let e = cell
        let dx = height(p + V2(e, 0)) - height(p - V2(e, 0)), dz = height(p + V2(0, e)) - height(p - V2(0, e))
        return normalize(V3(-dx, 2 * e, -dz)).y
    }

    /// Finer mesh around the camera. The desert needs a large one for its cliffs.
    var patchMin: V2 { kind == .desert ? V2(-480, -930) : V2(-150, -230) }
    var patchSize: Float { kind == .desert ? 1000 : 300 }
    var patchCells: Int { kind == .desert ? 3600 : 2400 }

    func meshes() -> [Mesh] {
        func grid(_ N: Int, _ o: V2, _ c: Float, skipPatch: Bool, _ f: @escaping (V2) -> Float) -> Mesh {
            var hs = [Float](repeating: 0, count: N * N)
            hs.withUnsafeMutableBufferPointer { b in
                nonisolated(unsafe) let p = b.baseAddress!
                DispatchQueue.concurrentPerform(iterations: N) { z in for x in 0..<N { p[z * N + x] = f(o + V2(Float(x), Float(z)) * c) } }
            }
            var m = Mesh()
            m.v.reserveCapacity(N * N); m.i.reserveCapacity(N * N * 6)
            for z in 0..<N { for x in 0..<N {
                let dx = hs[z * N + min(x + 1, N - 1)] - hs[z * N + max(x - 1, 0)]
                let dz = hs[min(z + 1, N - 1) * N + x] - hs[max(z - 1, 0) * N + x]
                let q = o + V2(Float(x), Float(z)) * c
                m.v.append(Vertex(V3(q.x, hs[z * N + x], q.y), normalize(V3(-dx, 2 * c, -dz)), .terrain, self.biome(q)))
            } }
            let lo = patchMin + 8, hi = patchMin + patchSize - 8
            for z in 0..<(N - 1) { for x in 0..<(N - 1) {
                let q = o + V2(Float(x), Float(z)) * c
                if skipPatch && q.x > lo.x && q.y > lo.y && q.x + c < hi.x && q.y + c < hi.y { continue }
                let k = UInt32(z * N + x), W = UInt32(N)
                m.i += [k, k + W, k + 1, k + 1, k + W, k + W + 1]
            } }
            return m
        }
        let far = grid(n, origin, cell, skipPatch: true) { self.height($0) }
        let P = patchCells
        let near = grid(P, patchMin, patchSize / Float(P - 1), skipPatch: false) { self.drawnHeight($0) }
        return [far, near]
    }
}
