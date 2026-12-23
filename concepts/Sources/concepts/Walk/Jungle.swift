import Foundation
import simd

/// Fills in the area you can walk: land shapes, thickets and glades, and what the sea leaves behind.
enum Jungle {
    // MARK: Land

    /// A stream from the hills to the sea, crossing the old trail beyond the clearing.
    static let streamPath = [V2(132, -146), V2(112, -158), V2(97, -153), V2(82, -165), V2(66, -163), V2(52, -178), V2(36, -176), V2(20, -187), V2(4, -184), V2(-12, -192), V2(-40, -194)]
    /// A faint side path from the clearing to an old ring of stones.
    static let sidePath = [V2(54, -121), V2(66, -112), V2(77, -114), V2(88, -103), V2(101, -101), V2(112, -92)]
    static let ring = V2(114, -89), ringRadius: Float = 10
    /// Set to the waterline when the land is shaped.
    nonisolated(unsafe) private(set) static var tidePools = V2(0, 0)
    /// A shrub mound to take test pictures of.
    nonisolated(unsafe) private(set) static var moundSpot: V2?
    nonisolated(unsafe) private(set) static var logSpot: V2?, logEnd = V2(0, 0)

    /// Distance from a line of points, and how far along it, 0...1.
    static func near(_ line: [V2], _ p: V2) -> (d: Float, t: Float) {
        var best: (Float, Float) = (1e9, 0)
        for k in 0..<(line.count - 1) {
            let a = line[k], b = line[k + 1] - a, t = max(0, min(1, dot(p - a, b) / dot(b, b))), d = length(p - a - b * t)
            if d < best.0 { best = (d, (Float(k) + t) / Float(line.count - 1)) }
        }
        return best
    }
    static func bend(_ p: V2) -> V2 { p + V2(noise(V3(p.x / 9, 1, p.y / 9)), noise(V3(p.x / 9, 6, p.y / 9))) * 2.6 }
    /// The stream begins in a round pool, where a spring falls from a ledge of rock.
    static func stream(_ p: V2) -> (d: Float, t: Float) { let b = bend(p), q = near(streamPath, b); return (min(q.d, length(b - streamPath[0]) - 1.8) - 0.35 * noise(V3(p.x / 2.5, 3, p.y / 2.5)), q.t) }
    /// The middle of that pool, and the direction from there to the ledge.
    static let spring: V2 = { var p = streamPath[0]; for _ in 0..<30 { p += (streamPath[0] - bend(p)) * 0.6 }; return p }(), uphill = normalize(streamPath[0] - streamPath[1]), ledge: Float = 2.6
    /// Metres uphill and to the side of the pool.
    static func fromSpring(_ p: V2) -> V2 { let q = p - spring; return V2(dot(q, uphill), q.y * uphill.x - q.x * uphill.y) }
    static func atSpring(_ up: Float, _ side: Float) -> V2 { spring + uphill * up + V2(-uphill.y, uphill.x) * side }
    /// Where a point lies on the stream: metres downstream, metres to the side, and its share of the whole length.
    /// Neighbouring stretches blend into each other, so nothing jumps at the bends.
    static func course(_ p: V2) -> (along: Float, across: Float, share: Float) {
        let q = bend(p), n = streamPath.count - 1; var d = [Float](), a = [V3](), start: Float = 0
        for k in 0..<n {
            let o = streamPath[k], L = length(streamPath[k + 1] - o), u = (streamPath[k + 1] - o) / L, v = q - o, s = dot(v, u), c = max(0, min(L, s))
            d.append(length(v - u * c)); a.append(V3(start + s, v.y * u.x - v.x * u.y, (Float(k) + c / L) / Float(n))); start += L
        }
        let near = d.min()!; var sum = V3(0, 0, 0), total: Float = 0
        for k in 0..<n { let w = expf(-(d[k] - near) / 0.8); sum += a[k] * w; total += w }
        sum /= total; return (sum.x, sum.y, sum.z)
    }
    static func side(_ p: V2) -> Float { min(near(sidePath, bend(p)).d, length(p - ring) - 4) }
    /// Kept clear of trees: trail, clearing, side path, ring and stream.
    static func open(_ p: V2) -> Float { min(Beach.open(p), min(near(sidePath, bend(p)).d - 0.6, min(length(p - ring) - ringRadius, min(length(p - spring) - 6, stream(p).d - 0.6)))) }

    static func field(_ p: V2, _ size: Float, _ k: Float) -> Float { noise(V3(p.x / size, k, p.y / size)) + 0.45 * noise(V3(p.x / size * 2.3, k + 3, p.y / size * 2.3)) }
    /// The most open natural glade within reach, for test pictures.
    static func glade() -> V2 { var best = V2(0, 0), top: Float = -9; for x in stride(from: Float(30), to: 130, by: 3) { for z in stride(from: Float(-200), to: 40, by: 3) { let p = V2(x, z), f = field(p, 36, 40); if Beach.inland(p) > 45 && open(p) > 12 && f > top { top = f; best = p } } }; return best }

    static func shape(_ land: Terrain) {
        // The stream bed only ever goes downhill, so it cuts a gully through any rise.
        let n = 240; var bed = [Float](repeating: 0, count: n + 1), low: Float = 1e9
        for k in 0...n {
            let g = Float(k) / Float(n) * Float(streamPath.count - 1), i = min(Int(g), streamPath.count - 2), p = streamPath[i] + (streamPath[i + 1] - streamPath[i]) * (g - Float(i))
            low = min(low - 0.004, land.height(p) - 0.55); bed[k] = low
        }
        for _ in 0..<12 { for k in 1..<n { bed[k] = (bed[k - 1] + 2 * bed[k] + bed[k + 1]) / 4 } }
        land.relief = { p, h in
            let inland = Beach.inland(p); if inland < -12 { return h }
            var y = h
            let clear = smooth(2, 8, min(Beach.open(p), length(p - ring) - ringRadius + 3)), wild = smooth(26, 50, inland) * clear
            // Hollows, humps and small ledges under the trees.
            y += wild * (1.5 * fbm(V3(p.x / 21, 11, p.y / 21), 3) + 0.45 * smooth(0.05, 0.22, noise(V3(p.x / 13, 14, p.y / 13))))
            // Low dunes behind the beach.
            y += 0.62 * max(0, noise(V3(p.x / 8, 21, p.y / 11)) + 0.12) * smooth(8, 14, inland) * smooth(30, 20, inland) * smooth(1.5, 5, Beach.trail(p)) * smooth(3, 7, length(p))
            let s = stream(p); if s.d < 14 {
                let g = s.t * Float(n), i = min(Int(g), n - 1), b = mix(bed[i], bed[i + 1], g - Float(i))
                let bank = b + 0.10 * smooth(0.5, 1.1, s.d) + 0.62 * powf(max(0, s.d - 0.9), 1.15)
                y = min(y, max(bank, min(y, b)))
            }
            let f = fromSpring(p); if abs(f.y) < 12 && f.x > 1 && f.x < 18 {
                let edge = 0.35 * noise(V3(p.x / 1.1, 31, p.y / 1.1)), top = bed[0] + 0.05 + ledge + 0.25 * noise(V3(p.x / 2, 33, p.y / 2))
                y = max(y, mix(y, top, smooth(3.0, 4.0, f.x + edge * smooth(0.6, 1.4, abs(f.y))) * smooth(10, 4, abs(f.y)) * smooth(17, 8, f.x)))
            }
            return y
        }
        land.level = { p, y in
            let d = stream(p).d; if d > 1.5 { return y }
            let g = min(course(p).share, 0.9999) * Float(n), i = Int(max(0, g)), b = mix(bed[i], bed[i + 1], max(0, g) - Float(i)) + 0.05
            return mix(y, b, smooth(1.45, 1.15, d) * smooth(-1, 1.5, Beach.inland(p)))
        }
        // Above zero is stream, below zero is side path.
        land.marks = { p in
            let s = stream(p); if s.d < 2 { let w = smooth(1.35, 0.95, s.d) * smooth(-1, 1.5, Beach.inland(p)); if w > 0 { return w } }
            return -0.9 * smooth(1.25, 0.5, side(p) + 0.35 * noise(V3(p.x / 1.7, 2, p.y / 1.7)))
        }
        var x: Float = -20; while Beach.inland(V2(x, -84)) < -1.5 { x += 0.25 }; tidePools = V2(x, -84)
    }

    // MARK: Small things

    static func duneGrass(blades: Int, height: ClosedRange<Float>, spread: Float, droop: ClosedRange<Float>, dry: ClosedRange<Float>, heads: Int, seed: Int, far: Bool = false) -> Mesh {
        var r = RNG(seed), m = Mesh()
        for b in 0..<blades {
            let a = r.next() * 6.28, q = r.next() * 6.28, rad = spread * r.next().squareRoot(), o = V3(cosf(q) * rad, -0.05, sinf(q) * rad), h = r.range(height.lowerBound, height.upperBound) * (1 - 0.35 * rad / max(spread, 0.01)), e = r.range(droop.lowerBound, droop.upperBound)
            let d = V3(cosf(a), 0, sinf(a)), w = V3(-d.z, 0, d.x) * (far ? 0.0115 : 0.0048), s = r.range(dry.lowerBound, dry.upperBound)
            func at(_ t: Float) -> V3 { o + d * (e * h * t * t) + V3(0, h * (t - 0.42 * e * t * t * t), 0) }
            if far { if b % 5 < 2 { let c = w * 0.72; m.tri(at(0) - w, at(0) + w, at(0.5) + c, .grass, s); m.tri(at(0) - w, at(0.5) + c, at(0.5) - c, .grass, s); m.tri(at(0.5) - c, at(0.5) + c, at(1), .grass, s) } } else { for k in 0..<4 { let t0 = Float(k) / 4, t1 = Float(k + 1) / 4, w0 = w * (1 - t0 * 0.9), w1 = w * (1 - t1); m.quad(at(t0) - w0, at(t0) + w0, at(t1) + w1, at(t1) - w1, .grass, s) } }
            if b < heads { for _ in 0..<16 { let t = r.range(0.80, 1.0), c = at(t), v = V3(r.range(-1, 1), r.range(0, 1), r.range(-1, 1)) * 0.028; m.tri(c, c + v + w, c + v * 1.6, .grass, 1) } }
        }
        return m
    }
    /// Water running over a ledge: a wide fall and two thin ones beside it. The origin is on the pool, below the lip.
    /// floor gives the height of the rock at a point, so that the water lies on it.
    static func springWater(floor: (V2) -> Float) -> Mesh {
        var m = Mesh()
        for (x, wide, seed) in [(0, 0.36, 1), (0.52, 0.10, 2), (-0.47, 0.07, 3)] as [(Float, Float, Int)] {
            let lip = V2(x, -0.35), H = floor(lip) + 0.03
            m.surface(wide > 0.2 ? 28 : 10, 60, .falls, 0.5) { u, v in
                let g = u * 2 - 1, t = max(0, (v - 0.3) / 0.7), back = 1.5 * max(0, 1 - v / 0.3), spread = wide * (0.70 + 0.45 * t) * (1 + 0.35 * noise(V3(v * 6, Float(seed) * 5, g > 0 ? 3 : 8)))
                let bump = 0.07 * noise(V3(g * 4 + Float(seed) * 9, v * 3.5, 2)), z = -0.35 - back * 0.9 + 1.55 * t + 0.10 * (1 - g * g) + bump, px = x * (1 - 0.3 * back / 1.5) + g * spread
                // On top it follows the rock. Past the lip it falls freely, but never behind the rock face.
                return V3(px, t <= 0 ? floor(V2(px, z)) + 0.05 * (1 - g * g) + 0.01 : max(H * (1 - powf(t, 1.7)) - 0.05 * t, floor(V2(px, z)) + 0.02), z)
            }
        }
        return m
    }
    /// Low plant that creeps over the sand, with round leaves and a few bright flowers.
    static func creeper(seed: Int) -> Mesh {
        var r = RNG(seed), m = Mesh()
        for k in 0..<9 {
            let a = Float(k) * 0.7 + r.range(-0.3, 0.3), L = r.range(0.7, 1.9), bend = r.range(-0.9, 0.9)
            func at(_ t: Float) -> V3 { let b = a + bend * t; return V3(cosf(b), 0, sinf(b)) * (L * t) + V3(0, 0.035 + 0.02 * sinf(t * 17), 0) }
            m.tube((0...8).map { at(Float($0) / 8) }, (0...8).map { _ in 0.006 }, 4, .grass, 0.9)
            for j in 1..<Int(L * 15) {
                let t = Float(j) / (L * 15), p = at(t), q = r.next() * 6.28, d = normalize(V3(cosf(q), r.range(0.25, 0.8), sinf(q))), w = normalize(cross(d, V3(0, 1, 0))), R = r.range(0.035, 0.06), c = p + d * (R + 0.03), s = r.range(0.2, 0.8)
                m.picture(from: p, along: normalize(c - p), across: w, size: R * 2.7, normal: V3(d.x * 0.4, 0.9, d.z * 0.4), .leafOne, s, curved: false)
                if r.next() < 0.05 { let f = p + V3(0, 0.075, 0); for i in 0..<5 { let x = Float(i) * 1.257; m.tri(f, f + V3(cosf(x), 0.5, sinf(x)) * 0.04, f + V3(cosf(x + 1.2), 0.5, sinf(x + 1.2)) * 0.04, .flower, 0.1) } }
            }
        }
        return m
    }
    static func spiralShell(_ m: inout Mesh, _ at: V3, _ size: Float, _ a: Float, _ s: Float) {
        let d = V3(cosf(a), 0.12, sinf(a)), w = V3(-sinf(a), 0, cosf(a)), up = cross(w, d) * -1
        m.surface(14, 20, .shell, s) { u, v in let x = v * 1.0, R = 0.36 * (1 - v) * (1 + 0.16 * abs(sinf(v * 17))) * size, b = u * 6.283; return at + d * (x * size) + (w * cosf(b) + up * sinf(b)) * R + V3(0, 0.22 * size, 0) }
    }
    static func fanShell(_ m: inout Mesh, _ at: V3, _ size: Float, _ a: Float, _ s: Float) {
        let d = V3(cosf(a), 0, sinf(a)), w = V3(-sinf(a), 0, cosf(a))
        m.surface(28, 7, .shell, s) { u, v in let b = (u - 0.5) * 2.5, R = v * size * (1 + 0.05 * cosf(u * 88)), rib = 0.035 * size * cosf(u * 88) * v; return at + d * (cosf(b) * R) + w * (sinf(b) * R) + V3(0, size * 0.42 * sinf(.pi * min(1, 0.12 + v * 0.80)) * cosf(b * 0.55) + rib, 0) }
    }
    /// A scatter of shells, broken bits and pebbles about a metre across.
    static func shells(count: Int, seed: Int) -> Mesh {
        var r = RNG(seed), m = Mesh()
        for k in 0..<count {
            let q = r.next() * 6.28, R = 0.75 * r.next().squareRoot(), p = V3(cosf(q) * R, 0.0, sinf(q) * R * 0.55), s = r.next(), a = r.next() * 6.28
            switch k % 5 {
            case 0: fanShell(&m, p, r.range(0.022, 0.05), a, s)
            case 1: spiralShell(&m, p, r.range(0.03, 0.075), a, s)
            default: let z = r.range(0.010, 0.034), f = V3(r.range(0.7, 1.3), r.range(0.4, 0.7), r.range(0.7, 1.2)); m.surface(8, 5, k % 5 == 2 ? .shell : .rock, s) { u, v in p + V3(cosf(u * 6.283) * sinf(v * .pi), cosf(v * .pi), sinf(u * 6.283) * sinf(v * .pi)) * f * z + V3(0, z * 0.3, 0) }
            }
        }
        return m
    }
    /// Weathered silver branch or trunk, washed up by the sea.
    static func driftwood(length L: Float, radius R: Float, arms: Int, seed: Int) -> Mesh {
        var r = RNG(seed), m = Mesh(); let off = r.next() * 50
        func limb(_ a: V3, _ d: V3, _ L: Float, _ R: Float, _ n: Int) {
            let bow = V3(r.range(-0.2, 0.2), r.range(0, 0.14), r.range(-0.2, 0.2)) * L, w = normalize(cross(d, V3(0.1, 1, 0))), up = cross(w, d)
            func c(_ t: Float) -> V3 { a + d * (L * t) + bow * sinf(t * 3.14) + V3(0, 0.06 * L * noise(V3(t * 3, off, 1)), 0) }
            m.surface(R > 0.05 ? 60 : 18, 40, .drift, r.next()) { u, v in let b = u * 6.283, k = R * (1.05 - 0.72 * v) * (1 + 0.20 * noise(V3(cosf(b) * 1.6, sinf(b) * 1.6, v * L * 1.4 + off)) + 0.05 * cosf(b * 7) + (R > 0.05 ? 0.045 * cosf(b * 13 + 3 * noise(V3(b, v * 8, off))) + 0.025 * cosf(b * 21 + 5 * noise(V3(b * 2, v * 11, off))) : 0)) * (v > 0.985 ? 0.05 : v < 0.01 ? 0.4 : 1); return c(v) + (w * cosf(b) + up * sinf(b)) * k }
            for _ in 0..<n { let t = r.range(0.25, 0.85), q = r.next() * 6.28; limb(c(t), normalize(d * 0.6 + w * cosf(q) + up * abs(sinf(q))), L * r.range(0.18, 0.4), R * 0.45, 0) }
        }
        limb(V3(-L / 2, R * 0.55, 0), V3(1, 0, 0), L, R, arms); return m
    }
    static func seaweed(seed: Int) -> Mesh {
        var r = RNG(seed), m = Mesh()
        for _ in 0..<150 {
            let a = r.next() * 6.28, q = r.next() * 6.28, R = 0.42 * powf(r.next(), 1.6), o = V3(cosf(q) * R * 1.5, 0.008 + 0.05 * r.next() * (1 - R / 0.42), sinf(q) * R * 0.45), L = r.range(0.12, 0.42), s = r.next(), k = r.range(3, 9), w0 = r.range(0.006, 0.016)
            m.surface(2, 9, .weed, s) { u, v in let b = a + 0.8 * sinf(v * k); return o + V3(cosf(b), 0, sinf(b)) * (L * v) + V3(-sinf(b), 0, cosf(b)) * ((u - 0.5) * 2 * w0 * (1.1 - v)) + V3(0, 0.022 * abs(sinf(v * 7 + q)), 0) }
        }
        return m
    }
    static func starfish(seed: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed); let s = r.range(0.40, 0.75)
        m.surface(60, 8, .shell, s) { u, v in let b = u * 6.283, arm = 0.34 + 0.66 * powf(abs(cosf(b * 2.5)), 1.7), R = 0.13 * arm * v; return V3(cosf(b) * R, 0.035 * (1 - v * v) + 0.004, sinf(b) * R) }
        return m
    }
    /// Old stone arch that holds itself up: wedge-shaped blocks up to a keystone, on two piers that go down into the ground.
    static func standingArch(seed: Int) -> Mesh {
        var m = Mesh(), r = RNG(seed); let R: Float = 2.6, spring: Float = 1.25, count = 13
        func block(_ c: V3, _ x: V3, _ y: V3, _ half: V3, wedge: Float) {
            let off = r.next() * 60, turn = r.range(-0.04, 0.04), shift = V3(0, 0, r.range(-0.035, 0.035)), size = half * V3(r.range(0.95, 1.05), 1, r.range(0.94, 1.06))
            m.surface(44, 32, .rock, r.next()) { u, v in
                let th = u * 2 * .pi, ph = v * .pi, d = V3(sinf(ph) * cosf(th), cosf(ph), sinf(ph) * sinf(th)), b = d / powf(powf(abs(d.x), 7) + powf(abs(d.y), 7) + powf(abs(d.z), 7), 1 / 7)
                let q = (x * (b.x * size.x + turn * b.z * size.z) + y * (b.y * size.y * (1 + wedge * b.x)) + V3(0, 0, b.z * size.z)) * (1 + 1.3 * weathered(b * 0.5 + c, off)); return c + shift + q
            }
        }
        for k in 0..<count {
            let a = (Float(k) + 0.5) / Float(count) * .pi, out = V3(cosf(a), sinf(a), 0), key = k == count / 2
            block(out * (R + (key ? 0.05 : 0)) + V3(0, spring, 0), out, V3(-sinf(a), cosf(a), 0), V3(key ? 0.46 : 0.36, .pi * R / Float(count) / 2 * 1.05, key ? 0.44 : 0.40), wedge: 0.14)
        }
        for side: Float in [-1, 1] { for k in 0..<6 { block(V3(side * R, spring - 0.29 - 0.58 * Float(k), 0), V3(side, 0, 0), V3(0, 1, 0), V3(0.38 + 0.012 * Float(k), 0.305, 0.42 + 0.012 * Float(k)), wedge: 0) } }
        return m
    }
    /// Rock rounded by water and weather. Broken faces meet in soft edges, and the widest part stands above the ground,
    /// so the sides go down steeply instead of spreading out like a tent.
    static func wornRock(_ kind: Int, detail: Int) -> Mesh {
        let shapes: [(size: V3, faces: Int, soft: Float, depth: ClosedRange<Float>)] = [
            (V3(0.95, 0.68, 0.84), 7, 10, 0.78...0.96), (V3(1.10, 0.44, 0.88), 6, 12, 0.76...0.94), (V3(0.88, 0.74, 0.80), 9, 20, 0.70...0.90), (V3(1.00, 0.58, 0.74), 4, 7, 0.84...0.98), (V3(1.05, 0.60, 0.92), 8, 14, 0.74...0.94)]
        let q = shapes[kind % shapes.count]; var r = RNG(910 + kind), m = Mesh(); let off = V3(r.next(), r.next(), r.next()) * 80
        let faces = (0..<q.faces).map { _ in (normalize(V3(r.range(-1, 1), r.range(-0.5, 0.9), r.range(-1, 1))), r.range(q.depth.lowerBound, q.depth.upperBound)) }
        m.surface(detail * 2, detail, .rock, r.next()) { a, b in
            let th = a * 2 * .pi, ph = b * .pi, d = V3(sinf(ph) * cosf(th), cosf(ph), sinf(ph) * sinf(th)); var sum = expf(-q.soft)
            for (n, k) in faces { let c = dot(d, n); if c > 0.05 { sum += expf(-q.soft * min(k / c, 4)) } }
            let rad = -logf(sum) / q.soft + 0.16 * noise(d * 1.4 + off) + 0.06 * fbm(d * 3.1 + off, 3) + 0.022 * fbm(d * 10 + off, 3)
            return d * rad * q.size + V3(0, q.size.y * 0.42, 0)
        }
        return m
    }
    /// Fallen trunk going back to earth: moss, broken branches, shelf fungus and seedlings. The body and the
    /// broken ends share one outline, so there is never a gap between them.
    static func fallenLog(length L: Float, radius R: Float, seed: Int, level: Int) -> Mesh {
        var r = RNG(seed), m = Mesh(); let off = r.next() * 60, sides = level == 0 ? 72 : 24
        func middle(_ x: Float) -> V3 { V3(x, R * 0.62 + 0.05 * sinf(x * 0.7 + off), 0.05 * L * sinf(x * 2.6 / L + off)) }
        func around(_ b: Float) -> V3 { V3(0, sinf(b), cosf(b)) }
        func radius(_ b: Float, _ x: Float) -> Float {
            let c = cosf(b), s = sinf(b)
            return R * (1 - 0.22 * (x / L + 0.5)) * (1 + 0.17 * noise(V3(c * 1.3, s * 1.3, x * 0.8 + off)) + 0.035 * noise(V3(c * 5, s * 5, x * 1.6 + off)) + 0.022 * cosf(b * 17 + 4 * noise(V3(c * 2, s * 2, x * 1.3 + off))))
        }
        func edge(_ b: Float, _ e: Float) -> Float { e * (L / 2 + R * (0.16 * noise(V3(cosf(b) * 1.8, sinf(b) * 1.8, e * 9 + off)) + 0.10 * noise(V3(cosf(b) * 6, sinf(b) * 6, e * 7 + off)))) }
        m.surface(sides, level == 0 ? 110 : 40, .mossy, 0.4) { u, v in let b = u * 2 * .pi, x = mix(edge(b, -1), edge(b, 1), v); return middle(x) + around(b) * radius(b, x) }
        // Bare wood. The shade runs from 0.5 at the heart to 1 at the bark, and the shader draws the rings from it.
        func wood(_ nv: Int, _ out: V3, _ f: (Float, Float) -> V3) {
            let first = m.v.count; m.surface(sides, nv, .mossy, 0.5, f)
            for k in first..<m.v.count { let row = (k - first) / (sides + 1); m.v[k] = Vertex(m.v[k].p, row == 0 ? out : V3(m.v[k].nx, m.v[k].ny, m.v[k].nz), .mossy, 0.5 + 0.5 * Float(row) / Float(nv)) }
        }
        for e: Float in [-1, 1] {
            wood(level == 0 ? 16 : 6, V3(e, 0, 0)) { u, v in
                let b = u * 2 * .pi, x = edge(b, e), q = around(b) * radius(b, x) * v, inner = e * (L / 2 - R * (0.10 + 0.07 * noise(V3(q.y / R * 3, q.z / R * 3, e * 5 + off))))
                return middle(x) * V3(0, 1, 1) + q + V3(mix(inner, x, smooth(0.80, 1, v)), 0, 0)
            }
        }
        for _ in 0..<4 {
            let x = r.range(-0.4, 0.4) * L, a = r.range(0.4, 2.7), lean = r.range(0.1, 0.7), d = normalize(around(a) + V3(lean, 0, 0)), w = normalize(cross(d, V3(1, 0, 0))), h = cross(d, w), o = middle(x) + around(a) * R * 0.55, S = R * r.range(1.0, 2.2), t = R * r.range(0.13, 0.24), q = r.next() * 40
            func stub(_ b: Float, _ v: Float) -> V3 { o + d * (S * v + (v > 0.5 ? t * 0.7 * noise(V3(cosf(b) * 2, sinf(b) * 2, q)) : 0)) + (w * cosf(b) + h * sinf(b)) * t * (1 + 0.9 * smooth(0.55, 0.15, v) - 0.3 * v) * (1 + 0.2 * noise(V3(cosf(b) * 1.5, sinf(b) * 1.5, v * 3 + q))) }
            m.surface(sides / 3, 12, .mossy, 0.4) { u, v in stub(u * 2 * .pi, v) }
            wood(4, d) { u, v in let b = u * 2 * .pi, c = o + d * (S - t * 0.15); return c + (stub(b, 1) - c) * v }
        }
        // Shelf fungus grows out of the sides, in small groups.
        var x: Float = 0, side: Float = 1
        for k in 0..<14 {
            if k % 4 == 0 { x = r.range(-0.42, 0.42) * L; side = r.next() < 0.5 ? 0 : .pi }
            let b = side + r.range(-0.1, 0.75) * (side == 0 ? 1 : -1), px = x + r.range(-0.25, 0.25), n = around(b), o = middle(px) + n * (radius(b, px) - 0.012), g: Float = n.z < 0 ? -1 : 1, W = r.range(0.04, 0.10)
            m.surface(12, 5, .shell, 0.95) { u, v in let a = (u - 0.5) * 3.3, c = min(v * 1.7, 1), under = max(0, (v - 0.6) / 0.4); return o + V3(sinf(a) * W * c * (1 - 0.35 * under), 0.020 * (1 - c * c) - 0.022 * under, g * cosf(a) * W * c * (1 - 0.6 * under)) }
        }
        for _ in 0..<22 {
            let x = r.range(-0.47, 0.47) * L, b = r.range(1.0, 2.1), a = r.next() * 6.28, d = normalize(V3(cosf(a) * 0.7, 1, sinf(a) * 0.7)), w = normalize(cross(d, V3(sinf(a), 0.1, -cosf(a)))), S = r.range(0.08, 0.24)
            m.picture(from: middle(x) + around(b) * (radius(b, x) - 0.01), along: d, across: w, size: S, normal: V3(d.x * 0.5, 0.85, d.z * 0.5), r.next() < 0.6 ? .sprig : .leafOne, r.next(), curved: level == 0)
        }
        return m
    }
    /// Clump of very large heart-shaped leaves on arching stalks.
    static func heartLeaves(height H: Float, count: Int, seed: Int, fine: Bool) -> Mesh {
        var r = RNG(seed), m = Mesh()
        for k in 0..<count {
            let a = Float(k) * 2.4 + r.range(-0.4, 0.4), out = V3(cosf(a), 0, sinf(a)), w = V3(-out.z, 0, out.x), h = H * r.range(0.45, 1.05), far = H * r.range(0.25, 0.65), S = H * r.range(0.26, 0.42), s = r.range(0.15, 0.9)
            let top = out * far + V3(0, h, 0); m.tube([V3(0, -0.05, 0), out * (far * 0.35) + V3(0, h * 0.62, 0), top], [0.028 * H, 0.020 * H, 0.012 * H], fine ? 6 : 3, .palmLeaf, 0.8)
            let d = normalize(out + V3(0, -0.75, 0)), up = normalize(cross(w, d)) * (cross(w, d).y < 0 ? -1 : 1)
            m.surface(fine ? 16 : 4, fine ? 14 : 4, .palmLeaf, s) { u, v in
                let g = u * 2 - 1, wide = powf(sinf(.pi * min(1, powf(v, 0.62) * 0.97 + 0.03)), 0.75), lobe = v < 0.3 ? -0.30 * abs(g) * (1 - v / 0.3) : 0
                return top + d * (S * (v * 1.5 - 0.25 + lobe)) + w * (S * 0.62 * wide * g) + up * (S * (0.16 * abs(g) - 0.18 * v * v + 0.012 * cosf(g * 22) * (1 - v)))
            }
        }
        return m
    }

    // MARK: Planting

    static func grow(_ old: BeachWorld) -> BeachWorld {
        let land = old.land; var world = old; world.meshes = Array(old.meshes[0..<3]); world.place = Array(old.place[0..<3]); world.groups = [:]
        func add(_ name: String, _ k: [ObjectKind]) -> Int {
            let first = world.meshes.count; for (i, x) in k.enumerated() { world.kinds[first + i] = x; world.meshes.append(x.lods[0]) }
            world.groups[name] = first..<world.meshes.count; return first
        }
        func one(_ m: Mesh, _ end: Float, solid: Bool = false) -> ObjectKind { ObjectKind(lods: [m], ends: [end], solid: solid) }

        // Making many plants takes a while, so every core helps.
        let T: [Float] = [17, 46, 98, 9000]
        let trees: [Species] = [
            Species(height: 15, seed: 60), Species(height: 18, spread: 0.9, seed: 61), Species(height: 16, spread: 1.2, clump: 0.13, seed: 64),
            Species(height: 13, trunk: 0.017, bare: 0.50, spread: 1.7, rise: 0.12...0.5, clump: 0.10, pale: 0.12, seed: 62),                                   // flat and wide
            Species(height: 22, trunk: 0.013, bare: 0.56, spread: 0.65, rise: 0.5...1.2, leaves: 24_000, leaf: 0.40, clump: 0.085, seed: 63),                   // tall and thin
            Species(height: 9, trunk: 0.016, bare: 0.34, spread: 1.0, leaves: 27_000, leaf: 0.30, clump: 0.12, stems: 3, seed: 65),                             // several trunks
            Species(height: 14, trunk: 0.015, bare: 0.45, spread: 1.2, rise: 0.1...0.7, leaves: 42_000, leaf: 0.24, slim: 0.16, clump: 0.11, pale: 0.25, lean: 0.38, seed: 66),   // leaning, fine pale leaves
            Species(height: 12, trunk: 0.016, spread: 1.1, leaves: 26_000, leaf: 0.34, slim: 0.34, clump: 0.12, flowers: 0.13, seed: 67),                       // in flower
            Species(height: 30, trunk: 0.034, bare: 0.50, spread: 1.35, rise: 0.15...0.7, forks: 5, leaves: 52_000, leaf: 0.46, clump: 0.072, buttress: 2.6, vines: 26, seed: 68), // giant
        ]
        let small: [Species] = [
            Species(height: 5.5, trunk: 0.011, bare: 0.42, spread: 0.8, depth: 2, leaves: 3_200, leaf: 0.30, clump: 0.14, seed: 90),                            // sapling
            Species(height: 2.6, trunk: 0.013, bare: 0.20, spread: 1.4, leaves: 9_500, leaf: 0.165, clump: 0.15, seed: 91),
            Species(height: 2.2, trunk: 0.012, bare: 0.16, spread: 1.3, leaves: 9_000, leaf: 0.15, slim: 0.36, clump: 0.17, flowers: 0.05, seed: 92),
            Species(height: 1.6, trunk: 0.012, bare: 0.12, spread: 1.6, rise: 0.2...0.8, leaves: 9_000, leaf: 0.11, clump: 0.20, pale: 0.2, seed: 93),
            Species(height: 3.2, trunk: 0.012, bare: 0.22, spread: 0.9, rise: 0.5...1.2, leaves: 8_000, leaf: 0.27, slim: 0.17, clump: 0.13, stems: 2, seed: 94),
        ]
        var made = [ObjectKind?](repeating: nil, count: trees.count + small.count)
        made.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let b = b
            DispatchQueue.concurrentPerform(iterations: b.count) { i in
                b[i] = i < trees.count ? trees[i].kind(i == 8 ? [30, 75, 150, 9000] : T, card: true) : small[i - trees.count].kind(i == trees.count ? [16, 38, 66, 170] : [12, 30, 52, 150], card: false, solid: i == trees.count)
            }
        }
        let vineOf = [0, 1, 2, 3, 5], vines = add("vines", vineOf.map { trees[$0].vineKind() })
        let tree = add("trees", made[0..<trees.count].map { $0! }), shrub = add("shrubs", made[trees.count...].map { $0! })
        let palmAt = old.groups["palms"]!, palms = add("palms", palmAt.map { ObjectKind(lods: [old.meshes[$0]], ends: [140, 9000], card: true, trunk: 0.24, canopy: 1.5) })
        let rocks = add("rocks", (0..<5).map { ObjectKind(lods: [wornRock($0, detail: 80), wornRock($0, detail: 26), wornRock($0, detail: 12)], ends: [14, 32, 420], solid: true) })
        let plane = add("plane", old.groups["plane"]!.map { one(old.meshes[$0], 2500, solid: true) })
        let stones = add("stones", old.groups["stones"]!.enumerated().map { one($0.offset == 2 ? standingArch(seed: 7) : old.meshes[$0.element], 900, solid: true) } + [stonePost(height: 2.2, seed: 15), stonePost(height: 2.9, seed: 16), stonePost(height: 1.5, seed: 17)].map { one($0, 400, solid: true) })
        let ferns = add("ferns", [(0.85, 15, 141), (0.72, 13, 142), (1.0, 17, 143), (0.95, 18, 144), (0.58, 12, 145)].map { fernKind(size: $0.0, count: $0.1, seed: $0.2) })
        let treeFerns = add("tree ferns", [fernKind(size: 2.0, trunk: 3.0, count: 18, seed: 146), fernKind(size: 1.7, trunk: 1.7, count: 16, seed: 147)])
        let big = add("big leaves", [(1.7, 9, 6), (1.1, 7, 7), (2.5, 11, 8)].map { h, n, s in ObjectKind(lods: [heartLeaves(height: h, count: n, seed: s, fine: true), heartLeaves(height: h, count: n, seed: s, fine: false)], ends: [14, 130]) } + [one(paddlePlant(height: 2.9, seed: 8, flowers: false), 110), one(paddlePlant(height: 1.7, seed: 7, flowers: true), 100)])
        let grass = add("grass", [
            [false, true].map { duneGrass(blades: 120, height: 0.35...0.95, spread: 0.22, droop: 0.2...0.7, dry: 0.0...0.9, heads: 0, seed: 120, far: $0) }, [false, true].map { duneGrass(blades: 170, height: 0.6...1.35, spread: 0.30, droop: 0.4...1.0, dry: 0.2...0.8, heads: 14, seed: 121, far: $0) },
            [false, true].map { duneGrass(blades: 46, height: 0.15...0.5, spread: 0.13, droop: 0.2...0.9, dry: 0.0...0.5, heads: 0, seed: 122, far: $0) }, [false, true].map { duneGrass(blades: 70, height: 0.3...0.8, spread: 0.18, droop: 0.6...1.3, dry: 0.75...1.0, heads: 4, seed: 123, far: $0) },
            [false, true].map { duneGrass(blades: 90, height: 0.10...0.30, spread: 0.42, droop: 0.3...1.1, dry: 0.0...0.45, heads: 0, seed: 124, far: $0) }, [false, true].map { duneGrass(blades: 28, height: 0.7...1.5, spread: 0.10, droop: 0.15...0.5, dry: 0.4...1.0, heads: 9, seed: 125, far: $0) }].map { ObjectKind(lods: $0, ends: [26, 95]) })
        let tufts = add("tufts", [(56, 0.19, 0.13, 1), (44, 0.26, 0.10, 2), (76, 0.14, 0.20, 3)].map { n, h, w, k in ObjectKind(lods: (0..<2).map { softTuft(blades: n, height: Float(h), spread: Float(w), seed: 160 + k, level: $0) }, ends: [9, 42]) })
        let spout = add("spring", [one(springWater(floor: { land.ground(atSpring(3.9 - $0.y, -$0.x)) - land.ground(spring) }), 160)])
        let creepers = add("creepers", (0..<3).map { one(creeper(seed: 130 + $0), 120) })
        let shell = add("shells", (0..<4).map { one(shells(count: [26, 14, 40, 9][$0], seed: 140 + $0), 45) })
        let drift = add("driftwood", [(3.6, 0.17, 4, 1), (2.1, 0.09, 3, 2), (1.0, 0.035, 2, 3), (5.2, 0.27, 3, 4), (0.6, 0.02, 1, 5)].map { L, R, n, s in one(driftwood(length: L, radius: R, arms: n, seed: 150 + s), L > 2 ? 260 : 60, solid: R > 0.2) })
        let weed = add("seaweed", (0..<3).map { one(seaweed(seed: 160 + $0), 75) }), star = add("starfish", (0..<3).map { one(starfish(seed: 170 + $0), 55) })
        let moundSize: [(R: Float, H: Float)] = [(2.3, 1.55), (1.7, 1.25), (2.9, 1.75), (1.15, 0.85)]
        var beachMade = [Mesh](repeating: Mesh(), count: 18)
        beachMade.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let b = b
            DispatchQueue.concurrentPerform(iterations: 18) { i in b[i] = i < 12 ? BeachPlants.mound(radius: moundSize[i / 3].R, height: moundSize[i / 3].H, seed: 200 + i / 3, level: i % 3) : BeachPlants.smallTree(height: 2.6, seed: 210 + (i - 12) / 3, level: i % 3) }
        }
        let mounds = add("mounds", (0..<4).map { ObjectKind(lods: Array(beachMade[$0 * 3..<$0 * 3 + 3]) + [BeachPlants.mound(radius: moundSize[$0].R, height: moundSize[$0].H, seed: 200 + $0, level: 3)], ends: [9, 26, 55, 420], trunk: moundSize[$0].R * 0.82) })
        let crooked = add("beach trees", (0..<2).map { ObjectKind(lods: Array(beachMade[12 + $0 * 3..<15 + $0 * 3]), ends: [9, 26, 420], trunk: 0.22) })
        let seedlings = add("seedlings", (0..<3).map { one(BeachPlants.seedling(seed: 220 + $0), 70) })
        let young = add("young palms", [(0.9, 0.1, 1), (1.7, 0.35, 2)].map { h, l, s in ObjectKind(lods: [palm(height: h, lean: l, seed: 230 + s, nuts: 0)], ends: [200], trunk: 0.2) })
        let fans = add("fan palms", [2.4, 3.4].map { ObjectKind(lods: [BeachPlants.fanPalm(height: $0, seed: Int($0 * 100))], ends: [240], trunk: 0.16) })
        let conches = add("conches", (0..<3).map { one(BeachPlants.conch(seed: 240 + $0), 75) })
        let stumps = add("stumps", (0..<2).map { ObjectKind(lods: [BeachPlants.stump(seed: 250 + $0, level: 0), BeachPlants.stump(seed: 250 + $0, level: 1)], ends: [22, 400], solid: true) })
        let logs = add("logs", [(7, 0.42, 1), (4.2, 0.30, 2), (10, 0.62, 3)].map { L, R, s in ObjectKind(lods: [fallenLog(length: L, radius: R, seed: 180 + s, level: 0), fallenLog(length: L, radius: R, seed: 180 + s, level: 1)], ends: [16, 130], solid: true) })

        var r = RNG(4242)
        func put(_ mesh: Int, _ p: V2, _ s: Float = 1, sink: Float = 0.05, angle: Float? = nil) {
            // On a slope a rock settles until its downhill side is in the ground too.
            var sink = sink; if (rocks..<rocks + 5).contains(mesh) { let y = land.ground(p); sink += [V2(1, 0), V2(-1, 0), V2(0, 1), V2(0, -1)].map { max(0, y - land.ground(p + $0 * (s * 0.8))) }.max()! * 0.85 }
            world.place.append(Placement(mesh: mesh, pos: V3(p.x, land.ground(p) - sink, p.y), angle: angle ?? r.next() * 6.28, scale: s, shade: r.next())) }
        func pick(_ first: Int, _ n: Int) -> Int { first + min(n - 1, Int(r.next() * Float(n))) }
        let field = Jungle.field

        // Keep the wreck, palms, posts and arch where they were, and thin the forest into groves and glades.
        for p in old.place.dropFirst(3) {
            let q = V2(p.pos.x, p.pos.z); var n = p
            func inside(_ g: String) -> Int? { old.groups[g]!.contains(p.mesh) ? p.mesh - old.groups[g]!.lowerBound : nil }
            if let k = inside("plane") { n.mesh = plane + k; world.place.append(n) }
            else if let k = inside("stones") { n.mesh = stones + k; world.place.append(n) }
            else if let k = inside("palms") { if stream(q).d > 2 { n.mesh = palms + k; world.place.append(n) } }
            else if let k = inside("rocks") {
                // The land here was reshaped since these were placed, so set them down again.
                let y = [V2(0, 0), V2(1, 0), V2(-1, 0), V2(0, 1), V2(0, -1)].map { land.ground(q + $0 * (n.scale * 0.8)) }.min()!; n.mesh = rocks + k; n.pos.y = min(n.pos.y, y - n.scale * 0.12); world.place.append(n)
            }
            else if let k = inside("ferns") { if open(q) > 0.8 { n.mesh = ferns + k; world.place.append(n) } }
            else if inside("trees") != nil {
                let walk = q.x > -330 && q.x < 330 && q.y > -470, wood = field(q, 36, 40), kind = field(q, 24, 50), x = r.next()
                if walk {
                    if open(q) < 3.2 || q.y > -240 && stream(q).d < 2.5 { continue }
                    let glade = smooth(0.10, 0.27, wood), dense = smooth(0.0, -0.45, wood)
                    if x > mix(mix(0.21, 0.40, dense), 0.02, glade) { continue }
                }
                let y = r.next(), s: Int
                // Neighbours tend to be of the same sort.
                if y < 0.45 { s = kind > 0.35 ? 3 : kind > 0.1 ? 6 : kind > -0.1 ? 0 : kind > -0.35 ? 4 : 5 } else { s = [0, 1, 2, 3, 4, 5, 6, 7][min(7, Int(r.next() * 8))] }
                n.mesh = tree + s; n.scale = walk ? 0.80 + 0.55 * powf(r.next(), 1.3) : p.scale
                world.place.append(n)
                // Vines favour the thick, shady parts, and the edges of the trail where you will meet them.
                if walk, let v = vineOf.firstIndex(of: s), length(q - V2(60, -110)) < 230, r.next() < 0.16 + 0.30 * smooth(0.1, -0.4, wood) + 0.35 * smooth(9, 4, open(q)) { n.mesh = vines + v; world.place.append(n) }
            }
        }
        // A few giants, spaced well apart, that you can spot from the beach and walk to.
        var giants: [V2] = []
        for _ in 0..<4_000 { let p = V2(r.range(10, 320), r.range(-440, 20)); if Beach.inland(p) > 48 && open(p) > 5 && !giants.contains(where: { length($0 - p) < 46 }) { giants.append(p) } }
        world.place.removeAll { p in (tree..<tree + 8).contains(p.mesh) && giants.contains { length($0 - V2(p.pos.x, p.pos.z)) < 5.5 } }
        for g in giants { put(tree + 8, g, r.range(0.8, 1.15), sink: 0.4) }

        // Forest floor. Open sun, deep shade and wet banks each have their own plants.
        for _ in 0..<150_000 {
            let p = V2(r.range(-60, 150), r.range(-228, 68)), inland = Beach.inland(p); guard inland > 25 else { continue }
            let o = open(p), x = r.next(), y = r.next(), wood = field(p, 36, 40), patch = field(p, 7, 60), sort = field(p, 11, 70), wet = smooth(9, 1.5, stream(p).d), sun = max(smooth(0.08, 0.25, wood), smooth(4, 0, Beach.open(p)))
            guard Beach.trail(p) > 1.25 + 0.3 * patch, side(p) > 0.75, stream(p).d > 1.15, length(p - V2(24, -79)) > 6 else { continue }
            if x < 0.030 && o > 1.6 && patch > 0.05 - 0.2 * wet { put(y < 0.4 ? pick(ferns, 5) : y < 0.8 ? pick(big, 3) : pick(big + 3, 2), p, r.range(0.55, 1.25)) }
            else if x < 0.055 + 0.05 * wet && patch > -0.1 { put(pick(ferns, 5), p, r.range(0.6, 1.4)) }
            else if x < 0.075 && o > 2 && sort > 0.12 { put(shrub + 1 + min(3, Int((sort - 0.12) * 9)), p, r.range(0.35, 1.25)) }
            else if x < 0.082 && o > 2.4 { put(shrub, p, r.range(0.35, 1.2)) }
            else if x < 0.0835 + 0.006 * wet && o > 2.4 { put(pick(treeFerns, 2), p, r.range(0.75, 1.35), sink: 0.1) }
            else if x < 0.0850 && o > 3.2 {
                // A trunk comes to rest across the slope, and clear of the trail.
                let k = pick(logs, 3), size = r.range(0.6, 1.1), first = r.next() * 6.28, half = [3.5, 2.1, 5][k - logs] * size
                func along(_ a: Float) -> [V2] { [-1, -0.5, 0, 0.5, 1].map { p + V2(cosf(a), -sinf(a)) * (half * $0) } }
                func cost(_ a: Float) -> Float { let q = along(a), h = q.map { land.ground($0) }; return h.max()! - h.min()! + (q.contains { Beach.trail($0) < 1.8 || side($0) < 0.9 } ? 50 : 0) }
                let a = (0..<24).map { first + Float($0) * .pi / 24 }.min { cost($0) < cost($1) }!, low = along(a).map { land.ground($0) }.min()!
                if cost(a) < 1.2 { put(k, p, size, sink: 0.05 + 0.9 * (land.ground(p) - low), angle: a); if Jungle.logSpot == nil || length(p - V2(30, -80)) < length(Jungle.logSpot! - V2(30, -80)) { Jungle.logSpot = p; Jungle.logEnd = along(a)[4] } }
                else { _ = r.next() }
            }
            else if x < 0.089 + 0.02 * wet { let s = 0.10 + 1.0 * powf(r.next(), 5); if o > s + 0.6 || s < 0.3 { put(pick(rocks, 5), p, s, sink: s * 0.28) } }
            else if x < 0.0925 && patch > 0 { put(pick(creepers, 3), p, r.range(0.8, 1.7), sink: 0) }
            else if x < 0.0925 + 0.34 * sun * smooth(-0.35, 0.3, patch) { put(sort > 0 ? grass + 4 : pick(grass, 3), p, r.range(0.5, 1.05)) }
        }
        // Stones along the stream, and stepping stones where the trail crosses it.
        for _ in 0..<5_000 { let p = V2(r.range(-34, 134), r.range(-200, -140)), d = stream(p).d; if d > 0.35 && d < 1.7 && r.next() < 0.35 { let s = 0.05 + 0.32 * powf(r.next(), 3); put(pick(rocks, 5), p, s, sink: s * 0.3) } }
        // The spring: water runs out from under a boulder, falls down the ledge and gathers in the pool.
        world.place.append(Placement(mesh: spout, pos: V3(atSpring(3.9, 0).x, land.ground(spring), atSpring(3.9, 0).y), angle: atan2f(-uphill.x, -uphill.y)))
        for (n, (up, side, s, sink)) in ([(5.75, 0.1, 1.0, 0.10), (4.75, 1.45, 0.95, 0.30), (4.8, -1.5, 1.05, 0.34), (5.0, 3.1, 1.3, 0.45), (5.2, -3.3, 1.2, 0.42), (2.9, 1.6, 0.75, 0.24), (2.8, -1.75, 0.85, 0.26), (2.2, 2.9, 0.65, 0.22), (1.9, -3.1, 0.55, 0.18), (2.5, 0.75, 0.30, 0.10), (2.55, -0.7, 0.24, 0.08)] as [(Float, Float, Float, Float)]).enumerated() {
            let p = atSpring(up, side); world.place.append(Placement(mesh: rocks + n % 5, pos: V3(p.x, land.ground(p) - sink, p.y), angle: Float(n) * 1.9, scale: s, shade: Float(n % 7) / 7))
        }
        for (k, side, up, s) in [(ferns + 2, 4.2, 1.5, 1.2), (ferns + 3, -4.1, 1.0, 1.1), (ferns, 3.9, -1.2, 0.9), (ferns + 1, -4.3, -1.4, 1.0), (ferns + 4, 2.3, 4.6, 0.9), (ferns, -2.5, 4.7, 0.8), (treeFerns, 5.6, 3.4, 1.0), (treeFerns + 1, -5.7, 2.6, 1.1), (big, 5.0, -0.2, 0.8), (big + 1, -5.2, 0.2, 0.9)] as [(Int, Float, Float, Float)] { put(k, atSpring(up, side), s) }
        // Two blocks that fell from the top of the arch long ago.
        put(rocks + 2, V2(37.6, -135.9), 0.42, sink: 0.14); put(rocks + 4, V2(45.4, -136.2), 0.34, sink: 0.12)
        // The old ring: some stones stand, some have fallen.
        for k in 0..<9 where k != 6 { let a = Float(k) * 0.698 + 0.3; put(stones + 3 + k % 3, ring + V2(cosf(a), sinf(a)) * 6.2, r.range(0.9, 1.25), sink: k % 4 == 1 ? 1.5 : 0.35) }

        // MARK: Beach and dunes
        // Shrub mounds stand in groups behind the beach, with gaps of open sand between them.
        var taken = world.place.filter { palms..<palms + palmAt.count ~= $0.mesh || stones..<stones + 6 ~= $0.mesh || rocks..<rocks + 5 ~= $0.mesh }.map { (p: V2($0.pos.x, $0.pos.z), r: Float(1.0)) }
        func room(_ p: V2, _ r: Float) -> Bool { !taken.contains { length($0.p - p) < $0.r + r } }
        for _ in 0..<9_000 {
            let p = V2(r.range(-90, 110), r.range(-228, 68)), d = Beach.inland(p), k = Int(r.next() * 4), s = r.range(0.75, 1.15), R = moundSize[min(k, 3)].R * s
            guard d > 13.5 + R, d < 29, Beach.trail(p) > R + 2.2, length(p) > R + 7, stream(p).d > R + 1, field(p, 17, 130) > -0.05, room(p, R * 0.62) else { continue }
            put(mounds + min(k, 3), p, s, sink: 0.06); taken.append((p, R * 0.75)); if moundSpot == nil && p.y < -34 && p.y > -80 { moundSpot = p }
        }
        let bushes = world.place.filter { mounds..<mounds + 4 ~= $0.mesh }.map { (p: V2($0.pos.x, $0.pos.z), r: moundSize[$0.mesh - mounds].R * $0.scale * 1.05) }
        let low = [ferns..<ferns + 5, treeFerns..<treeFerns + 2, big..<big + 5, shrub..<shrub + 5, grass..<grass + 6, creepers..<creepers + 3, rocks..<rocks + 5]
        world.place.removeAll { p in let q = V2(p.pos.x, p.pos.z); return Beach.inland(q) < 36 && low.contains { $0 ~= p.mesh } && bushes.contains { length($0.p - q) < $0.r + (shrub..<shrub + 5 ~= p.mesh ? 0.8 : 0) } }
        for (n, first, kinds, lo, hi, gap) in [(16, crooked, 2, Float(12), Float(27), Float(1.6)), (24, young, 2, 10.5, 26, 1.3), (13, fans, 2, 13, 28, 1.2)] {
            var left = n; for _ in 0..<4_000 where left > 0 { let p = V2(r.range(-90, 110), r.range(-228, 68)), d = Beach.inland(p); if d > lo && d < hi && Beach.trail(p) > 2.6 && length(p) > 7 && stream(p).d > 2 && room(p, gap) { put(pick(first, kinds), p, first == young ? r.range(0.30, 0.55) : r.range(0.8, 1.2), sink: 0.03); taken.append((p, gap)); left -= 1 } }
        }
        for _ in 0..<170_000 {
            let p = V2(r.range(-90, 110), r.range(-228, 68)), d = Beach.inland(p), x = r.next(), y = r.next(); guard d > 9, d < 31, Beach.trail(p) > 1.7, length(p) > 3.5, stream(p).d > 1.6, room(p, 0) else { continue }
            // Grass gathers on the dune tops, in families of one sort.
            let dune = noise(V3(p.x / 8, 21, p.y / 11)), patch = field(p, 5.5, 80) + 0.9 * dune, sort = field(p, 13, 90)
            if patch > 0.02 && x < 0.62 * smooth(0.02, 0.55, patch) { put(y < 0.65 ? grass + (sort > 0.2 ? 1 : sort > -0.05 ? 0 : sort > -0.3 ? 3 : 5) : pick(grass, 6), p, r.range(0.45, 1.25)) }
            else if x < 0.004 { put(grass + 2, p, r.range(0.5, 1.1)) }
            else if x < 0.016 && field(p, 9, 100) > 0.30 && d > 11 { put(pick(creepers, 3), p, r.range(0.7, 1.3), sink: 0.0) }
            else if x < 0.026 && field(p, 6, 140) > 0.05 { put(pick(seedlings, 3), p, r.range(0.7, 1.4), sink: 0) }
        }
        for _ in 0..<60_000 {
            let p = V2(r.range(-90, 60), r.range(-228, 68)), d = Beach.inland(p); guard d > 0.6, d < 15, length(p) > 1.6, stream(p).d > 2.5 else { continue }
            // The last high tide drew a wandering line. Heavier things ride a little higher.
            let line = d - 6.4 - 1.5 * noise(V3(p.y / 11, 5, 0)) - 0.5 * noise(V3(p.y / 2.7, 8, 0)), x = r.next(), thick = field(p, 8, 110), far = length(p - V2(1.8, -15.5)) > 3
            if abs(line) < 0.55 && x < 0.012 * smooth(0.0, 0.5, thick) { put(pick(weed, 3), p, r.range(0.6, 1.3), sink: 0.0) }
            else if abs(line) < 0.8 && x < 0.30 { put(pick(shell, 4), p, r.range(0.8, 1.25), sink: 0.004) }
            else if x > 0.990 && line < 0 { put(shell + 3, p, r.range(0.8, 1.3), sink: 0.004) }
            else if abs(line - 0.8) < 1.0 && x > 0.962 && far { put(r.next() < 0.5 ? drift + 2 : drift + 4, p, r.range(0.7, 1.3), sink: 0.01) }
            else if abs(line - 2.2) < 1.5 && x > 0.9935 && far { put(pick(drift, 2), p, r.range(0.7, 1.15), sink: 0.03) }
        }
        for _ in 0..<700 { let p = V2(r.range(-90, 60), r.range(-228, 68)), d = Beach.inland(p); if d > 5 && d < 12 && length(p) > 2.5 && stream(p).d > 1.8 && r.next() < 0.10 { put(pick(conches, 3), p, r.range(0.7, 1.15), sink: 0.015) } }
        put(conches, V2(2.6, -4.4), 1.1, sink: 0.012, angle: 0.6); put(stumps, V2(5.4, -17.5), 1.0, sink: 0.12, angle: 0.5); put(stumps + 1, V2(-1 + 9, -62), 1.15, sink: 0.14, angle: 2.2)
        put(drift + 3, V2(8.0, -33), 1.0, sink: 0.07, angle: 0.9); put(drift, V2(4.6, -9.5), 0.9, sink: 0.04, angle: 2.3)
        // Rocks at the waterline, holding still pools with starfish.
        let t = tidePools
        for k in 0..<34 {
            let a = r.next() * 6.28, R = k < 16 ? r.range(2.3, 3.5) : r.range(3.3, 6.2), p = t + V2(cosf(a) * R, sinf(a) * R * 1.35), s = k < 16 ? r.range(0.45, 0.95) : r.range(0.15, 0.7)
            put(pick(rocks, 5), p, s, sink: s * 0.22)
        }
        for _ in 0..<16 { let a = r.next() * 6.28, R = r.range(0.4, 2.2); put(pick(star, 3), t + V2(cosf(a) * R, sinf(a) * R * 1.3), r.range(0.7, 1.4), sink: 0) }
        for (x, z, s) in [(13, -34, 0.9), (14.6, -35.2, 0.5), (-1, -112, 1.5), (1.6, -113.5, 0.7), (16, 22, 1.2)] as [(Float, Float, Float)] { put(pick(rocks, 5), V2(x, z), s, sink: s * 0.28) }
        // Grass grows thickest against things that mowing animals and feet cannot reach: rocks, fallen trunks, posts and trees.
        var g = RNG(4242)
        for q in world.place {
            let p = V2(q.pos.x, q.pos.z); guard p.x > -60, p.x < 150, p.y > -228, p.y < 68, Beach.inland(p) > 24 else { continue }
            func tuft(_ at: V2, _ lo: Float, _ hi: Float) {
                guard Beach.trail(at) > 1.3, side(at) > 0.75, stream(at).d > 1.0 else { return }
                world.place.append(Placement(mesh: tufts + min(2, Int(g.next() * 3)), pos: V3(at.x, land.ground(at) - 0.03, at.y), angle: g.next() * 6.28, scale: g.range(lo, hi), shade: g.next()))
            }
            if rocks..<rocks + 5 ~= q.mesh, q.scale > 0.10 {
                // More on one side than the other, so that it does not look like a collar.
                let a = g.next() * 6.28; for _ in 0..<(5 + Int(q.scale * 16)) { let b = a + g.range(-2.4, 2.4), R = q.scale * g.range(0.80, 1.0) + 0.01; tuft(p + V2(cosf(b), sinf(b)) * R, 0.45 + 0.35 * min(1, q.scale), 0.75 + 0.55 * min(1, q.scale)) }
            } else if logs..<logs + 3 ~= q.mesh {
                let half = [3.5, 2.1, 5][q.mesh - logs] * q.scale, d = V2(cosf(q.angle), -sinf(q.angle)), n = V2(-d.y, d.x)
                for _ in 0..<Int(half * 7) { let off: Float = (g.next() < 0.5 ? -1 : 1) * g.range(0.22, 0.42) * q.scale; tuft(p + d * (half * g.range(-0.95, 0.95)) + n * off, 0.6, 1.2) }
            } else if stones..<stones + 6 ~= q.mesh || tree..<tree + 9 ~= q.mesh && g.next() < 0.6 {
                let R = tree..<tree + 9 ~= q.mesh ? world.kinds[q.mesh]!.trunk * q.scale : 0.40 * q.scale
                if stones + 2 != q.mesh { for _ in 0..<4 { let b = g.next() * 6.28; tuft(p + V2(cosf(b), sinf(b)) * (R * 1.15 + 0.06), 0.6, 1.2) } }
            }
        }
        for _ in 0..<60_000 {
            let p = V2(g.range(-60, 150), g.range(-228, 68)); guard Beach.inland(p) > 25 else { continue }
            let wood = field(p, 36, 40), sun = max(smooth(0.08, 0.25, wood), smooth(4, 0, Beach.open(p)))
            if g.next() < 0.10 + 0.75 * sun * smooth(-0.3, 0.3, field(p, 2.6, 75)), Beach.trail(p) > 1.35, side(p) > 0.75, stream(p).d > 1.05 { world.place.append(Placement(mesh: tufts + min(2, Int(g.next() * 3)), pos: V3(p.x, land.ground(p), p.y), angle: g.next() * 6.28, scale: g.range(0.6, 1.3), shade: g.next())) }
        }
        Timber.prepare(&world)
        print("  \(world.place.count) objects of \(world.kinds.count) sorts, \(giants.count) giant trees")
        return world
    }
}
