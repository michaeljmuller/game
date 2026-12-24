import Foundation
import Metal
import MetalFX
import MetalPerformanceShaders
import QuartzCore
import simd

typealias M4 = simd_float4x4

// These match the structs in walk.metal.
private struct FrameData {
    var viewProj = M4(), prevViewProj = M4(), invViewProj = M4(), plainViewProj = M4()
    var shadow: (M4, M4, M4, M4) = (M4(), M4(), M4(), M4())
    var eye = SIMD4<Float>(), prev = SIMD4<Float>(), size = SIMD4<Float>(), cascade = SIMD4<Float>()
    var patchBox = SIMD4<Float>(), farBox = SIMD4<Float>(), canopyBox = SIMD4<Float>(), drift = SIMD4<Float>()
}
private struct KindData { var lodEnd = SIMD4<Float>(repeating: 0); var firstSlot: UInt32 = 0, lods: UInt32 = 0; var radius: Float = 0, midY: Float = 0 }
private struct PlacedData { var pos: MTLPackedFloat3, angle, scale, shade: Float; var kind: UInt32, tilt: UInt32 = 0, tilt0: UInt32 = 0, butt: UInt32 = 0; var fade: Float = 1 }
private struct CullData {
    var plane: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero, .zero)
    var eye = SIMD4<Float>(); var count: UInt32 = 0, firstSlot: UInt32 = 0, minLod: UInt32 = 0; var reach: Float = 0
    var shadowPass: Float = 0, lodScale: Float = 1; var fadeSlot: UInt32 = 0, pad: Float = 0
}
private struct BakeView { var m = M4(), info = SIMD4<Float>() }

struct Camera { var eye = V3(0, 2, 0), yaw: Float = 0, pitch: Float = 0, fov: Float = 47 }

final class WalkRenderer {
    let dev: MTLDevice, queue: MTLCommandQueue, land: Terrain
    private var render: [String: MTLRenderPipelineState] = [:], compute: [String: MTLComputePipelineState] = [:]
    private var vb: MTLBuffer!, ib: MTLBuffer!, placed: MTLBuffer!, kindBuf: MTLBuffer!, grid: MTLBuffer!, gridIdx: MTLBuffer!, ringIdx: MTLBuffer!, layerBuf: MTLBuffer!
    /// 1 in play. Larger values change detail sooner, which the approach test uses.
    private var kindAt: [Int: Int] = [:]
    var detailScale: Float = 1
    /// Parts of the picture to leave out, so that `walk cost` can measure them.
    var off: Set<String> = []
    /// Stops the eye from adjusting to shade, so that a test can compare brightness.
    var steadyEye = false
    private var gridCount = 0, ringCount = 0, placedCount = 0
    private struct Slot { var start: UInt32, count: UInt32, base: Int32, capacity: Int, card: Bool, cut: Bool }
    private var slots: [Slot] = [], slotBase: [UInt32] = []
    private var argBufs: [MTLBuffer] = [], idBuf: MTLBuffer!
    private var nearH: MTLTexture!, farH: MTLTexture!, nearN: MTLTexture!, farN: MTLTexture!, course: MTLTexture!, contact: MTLTexture!, sky: MTLTexture!, canopy: MTLTexture!
    private var twigs: MTLTexture!, twigNormals: MTLTexture!
    private var cards: MTLTexture!, cardNormals: MTLTexture!, shadowMap: MTLTexture!
    private let depthOn: MTLDepthStencilState, depthSky: MTLDepthStencilState, depthOff: MTLDepthStencilState, depthShadow: MTLDepthStencilState
    var look = Uniforms()
    private let frames = DispatchSemaphore(value: 2)
    private var frameNo = 0, prevPlain: M4?, prevTime: Float = 0, prevEye = V3.zero
    private var cascadeEye = [V3](repeating: V3(9e9, 0, 0), count: 4), cascadeM = [M4](repeating: M4(1), count: 4)
    private let cascadeHalf: [Float] = [9, 34, 130, 430], cascadeLod: [UInt32] = [1, 2, 3, 3], shadowSize = 3072
    private static let views = 6        // camera, four shadows, and things changing detail
    // Sized to the window
    private var w = 0, h = 0, outW = 0, outH = 0
    private var color: MTLTexture!, color2: MTLTexture!, motion: MTLTexture!, depth: MTLTexture!, ao: MTLTexture!, smoothOut: MTLTexture!, small: [MTLTexture] = []
    private var scaler: MTLFXTemporalScaler?
    private(set) var gpuMs: Double = 0
    var worstMs: Double = 0         // slowest since the game last reset it
    var timings: [Double] = []
    /// Set to time each drawing stage separately. Only for scripted runs.
    var profile = false
    private(set) var stageMs: [String: Double] = [:]
    private var sampleSets: [MTLCounterSampleBuffer] = [], stageNames: [String] = []
    private var samples: MTLCounterSampleBuffer? { sampleSets.isEmpty ? nil : sampleSets[frameNo % 3] }
    /// Notes what each frame did, so slow ones can be explained later. Nil in scripted runs and with --no-record.
    var record: FrameRecorder?
    private func stage(_ name: String) -> Int? {
        guard profile else { return nil }
        if sampleSets.isEmpty, dev.supportsCounterSampling(.atStageBoundary), let set = dev.counterSets?.first(where: { $0.name == MTLCommonCounterSet.timestamp.rawValue }) {
            let d = MTLCounterSampleBufferDescriptor(); d.counterSet = set; d.storageMode = .shared; d.sampleCount = 64; let made = (0..<3).compactMap { _ in try? dev.makeCounterSampleBuffer(descriptor: d) }; if made.count == 3 { sampleSets = made }
        }
        guard samples != nil, stageNames.count < 32 else { return nil }
        stageNames.append(name); return (stageNames.count - 1) * 2
    }
    private func timeStage(_ p: MTLRenderPassDescriptor, _ name: String) {
        guard let i = stage(name) else { return }
        let a = p.sampleBufferAttachments[0]!; a.sampleBuffer = samples; a.startOfVertexSampleIndex = i; a.endOfFragmentSampleIndex = i + 1
        a.endOfVertexSampleIndex = MTLCounterDontSample; a.startOfFragmentSampleIndex = MTLCounterDontSample
    }
    private static func resolve(_ b: MTLCounterSampleBuffer?, _ names: [String]) -> [String: Double] {
        guard let b, !names.isEmpty, let d = try? b.resolveCounterRange(0..<names.count * 2) else { return [:] }
        return d.withUnsafeBytes { p in let t = p.bindMemory(to: UInt64.self); return Dictionary(names.enumerated().map { ($1, t[$0 * 2 + 1] > t[$0 * 2] ? Double(t[$0 * 2 + 1] - t[$0 * 2]) / 1e6 : 0) }, uniquingKeysWith: +) }
    }
    /// Objects drawn in the last frame, by view (0 is the camera, the rest are shadows), as thousands of triangles.
    /// The sorts of object that draw the most triangles in the last frame, as "name, detail level, thousands, of which blending".
    func heaviest(_ world: BeachWorld, _ n: Int = 12) -> [String] {
        let a = argBufs[(frameNo + 2) % 3].contents().assumingMemoryBound(to: UInt32.self), S = slots.count; var list: [(String, Int, Int)] = []
        func count(_ v: Int, _ s: Int) -> Int { let k = (v * S + s) * 5; return Int(a[k]) * Int(a[k + 1]) / 3000 }
        for (i, k) in world.kinds.sorted(by: { $0.key < $1.key }) { guard let at = kindAt[i] else { continue }
            let group = world.groups.first { $0.value.contains(i) }!; let first = at
            for l in 0..<k.ends.count { list.append(("\(group.key) \(i - group.value.lowerBound + 1) level \(l)", count(0, first + l), count(5, first + l))) }
        }
        return list.sorted { $0.1 + $0.2 > $1.1 + $1.2 }.prefix(n).map { "\($0.0): \($0.1 + $0.2)k triangles, \($0.2)k of them blending" }
    }
    func triangles() -> [Int] {
        let a = argBufs[(frameNo + 2) % 3].contents().assumingMemoryBound(to: UInt32.self)
        return (0..<Self.views).map { v in (0..<slots.count).reduce(0) { let k = (v * slots.count + $1) * 5; return $0 + Int(a[k]) * Int(a[k + 1]) / 3 } / 1000 }
    }

    init(world: BeachWorld) {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { fail("This needs a Mac with Metal.") }
        dev = d; queue = q; land = world.land
        func ds(_ f: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState { let x = MTLDepthStencilDescriptor(); x.depthCompareFunction = f; x.isDepthWriteEnabled = write; return d.makeDepthStencilState(descriptor: x)! }
        depthOn = ds(.greater, true); depthSky = ds(.greaterEqual, false); depthOff = ds(.always, false); depthShadow = ds(.lessEqual, true)
        do {
            let src = try ["scene", "walk"].map { try String(contentsOf: Bundle.module.url(forResource: $0, withExtension: "metal", subdirectory: "Shaders")!, encoding: .utf8) }.joined(separator: "\n")
            let lib = try d.makeLibrary(source: src, options: nil)
            func rp(_ name: String, _ v: String, _ f: String?, _ colors: [MTLPixelFormat], depth: Bool = true, fading: Bool = false, cut: Bool = false) throws {
                var on = fading, holes = cut; let k = MTLFunctionConstantValues(); k.setConstantValue(&on, type: .bool, index: 0); k.setConstantValue(&holes, type: .bool, index: 1)
                let p = MTLRenderPipelineDescriptor()
                p.vertexFunction = try lib.makeFunction(name: v, constantValues: k); if let f { p.fragmentFunction = try lib.makeFunction(name: f, constantValues: k) }
                for (i, c) in colors.enumerated() { p.colorAttachments[i].pixelFormat = c }
                if depth { p.depthAttachmentPixelFormat = .depth32Float }
                render[name] = try d.makeRenderPipelineState(descriptor: p)
            }
            let g: [MTLPixelFormat] = [.rgba16Float, .rg16Float]
            try rp("ground", "groundVertex", "groundFragment", g); try rp("obj", "objVertex", "objFragment", g); try rp("card", "cardVertex", "cardFragment", g)
            try rp("obj fading", "objVertex", "objFragment", g, fading: true); try rp("card fading", "cardVertex", "cardFragment", g, fading: true)
            try rp("obj cut", "objVertex", "objFragment", g, cut: true); try rp("obj cut fading", "objVertex", "objFragment", g, fading: true, cut: true); try rp("shadow cut", "shadowVertex", "shadowCut", [], cut: true); try rp("bake cut", "bakeVertex", "bakeFragment", [.rgba8Unorm, .rgba8Unorm], cut: true)
            try rp("beast", "beastVertex", "beastFragment", g); try rp("beast shadow", "beastShadow", nil, [])
            try rp("person", "personVertex", "personFragment", g); try rp("person shadow", "personShadow", nil, [])
            try rp("held", "heldVertex", "objFragment", g); try rp("bit", "bitVertex", "bitFragment", g)
            try rp("sky", "fullVertex", "skyFragment", g); try rp("sea", "seaVertex", "seaFragment", g, depth: false); try rp("shadow", "shadowVertex", nil, [])
            try rp("bake", "bakeVertex", "bakeFragment", [.rgba8Unorm, .rgba8Unorm]); try rp("finish", "fullVertex", "finishFragment", [.rgba16Float], depth: false)
            for n in ["cull", "contact", "applyContact", "shrink", "bakeClouds", "bakeGalaxy", "smallSky"] { compute[n] = try d.makeComputePipelineState(function: lib.makeFunction(name: n)!) }
        } catch { fail("Shader error: \(error)") }
        startPeople(); loadGround(); loadObjects(world); loadAnimals(); loadObstacles(world); loadPeople(); loadHeld(); life = Life(ground: { [unowned self] in self.ground($0) }); bakeClouds()
    }

    private func texture(_ w: Int, _ h: Int, _ f: MTLPixelFormat, mips: Bool = false, layers: Int = 1, shared: Bool = false, target: Bool = false) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: mips)
        if layers > 1 { d.textureType = .type2DArray; d.arrayLength = layers }
        d.usage = target ? [.shaderRead, .renderTarget, .shaderWrite] : [.shaderRead, .shaderWrite]
        if f == .depth32Float { d.usage = [.shaderRead, .renderTarget] }
        d.storageMode = shared ? .shared : .private
        guard let t = dev.makeTexture(descriptor: d) else { fail("Out of GPU memory") }
        return t
    }
    private func now(_ body: (MTLCommandBuffer) -> Void) { let cb = queue.makeCommandBuffer()!; body(cb); cb.commit(); cb.waitUntilCompleted(); if let e = cb.error { fail("GPU error: \(e)") } }
    private func mipmap(_ t: [MTLTexture]) { now { cb in let b = cb.makeBlitCommandEncoder()!; t.forEach { b.generateMipmaps(for: $0) }; b.endEncoding() } }

    // MARK: Ground

    private var fineHeights: [Float] = [], fineN = 0
    private func loadGround() {
        func build(_ N: Int, _ o: V2, _ c: Float, _ f: @escaping (V2) -> Float, _ extra: @escaping (V2) -> Float) -> (MTLTexture, MTLTexture, [Float]) {
            var hs = [Float](repeating: 0, count: N * N), ns = [Float16](repeating: 0, count: N * N * 4)
            hs.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let p = b.baseAddress!
                DispatchQueue.concurrentPerform(iterations: N) { z in for x in 0..<N { p[z * N + x] = f(o + V2(Float(x), Float(z)) * c) } } }
            hs.withUnsafeBufferPointer { hb in ns.withUnsafeMutableBufferPointer { nb in
                nonisolated(unsafe) let p = hb.baseAddress!, q = nb.baseAddress!
                DispatchQueue.concurrentPerform(iterations: N) { z in for x in 0..<N {
                    let dx = p[z * N + min(x + 1, N - 1)] - p[z * N + max(x - 1, 0)], dz = p[min(z + 1, N - 1) * N + x] - p[max(z - 1, 0) * N + x]
                    let n = normalize(V3(-dx, 2 * c, -dz)), i = (z * N + x) * 4
                    q[i] = Float16(n.x); q[i + 1] = Float16(n.z); q[i + 2] = Float16(p[z * N + x]); q[i + 3] = Float16(extra(o + V2(Float(x), Float(z)) * c))
                } }
            } }
            let ht = texture(N, N, .r32Float, shared: true), nt = texture(N, N, .rgba16Float, mips: true, shared: true), r = MTLRegionMake2D(0, 0, N, N)
            ht.replace(region: r, mipmapLevel: 0, withBytes: hs, bytesPerRow: N * 4); nt.replace(region: r, mipmapLevel: 0, withBytes: ns, bytesPerRow: N * 8)
            return (ht, nt, hs)
        }
        fineN = land.patchCells
        let a = build(fineN, land.patchMin, land.patchSize / Float(fineN - 1)) { self.land.drawnHeight($0) } _: { self.land.marks?($0) ?? 0 }
        nearH = a.0; nearN = a.1; fineHeights = a.2
        let b = build(land.n, land.origin, land.cell) { self.land.height($0) } _: { self.land.biome($0) }
        farH = b.0; farN = b.1; mipmap([nearN, farN])

        // For the stream: metres downstream, metres to the side, and the direction of the flow.
        let C = 600, step = land.patchSize / Float(C - 1); var flow = [SIMD4<Float>](repeating: .zero, count: C * C)
        flow.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let p = b.baseAddress!, o = land.patchMin
            DispatchQueue.concurrentPerform(iterations: C) { z in for x in 0..<C {
                let q = o + V2(Float(x), Float(z)) * step; if Jungle.stream(q).d > 4 { continue }
                let a = Jungle.course(q), e: Float = 0.4, g = V2(Jungle.course(q + V2(e, 0)).along - Jungle.course(q - V2(e, 0)).along, Jungle.course(q + V2(0, e)).along - Jungle.course(q - V2(0, e)).along), d = g / max(length(g), 1e-5)
                p[z * C + x] = SIMD4(a.along, a.across, d.x, d.y)
            } } }
        course = texture(C, C, .rgba32Float, shared: true); course.replace(region: MTLRegionMake2D(0, 0, C, C), mipmapLevel: 0, withBytes: flow, bytesPerRow: C * 16)

        // One flat grid, used by every ring. Rings leave a hole where the finer ring sits.
        let H = 128, W = H * 2 + 1
        var v: [V2] = [], full: [UInt32] = [], ring: [UInt32] = []
        for z in 0..<W { for x in 0..<W { v.append(V2(Float(x - H), Float(z - H))) } }
        for z in 0..<(W - 1) { for x in 0..<(W - 1) {
            let k = UInt32(z * W + x), q = [k, k + UInt32(W), k + 1, k + 1, k + UInt32(W), k + UInt32(W) + 1]
            full += q
            if !(x >= 67 && x < W - 1 - 67 && z >= 67 && z < W - 1 - 67) { ring += q }
        } }
        grid = dev.makeBuffer(bytes: v, length: v.count * 8)!; gridIdx = dev.makeBuffer(bytes: full, length: full.count * 4)!; ringIdx = dev.makeBuffer(bytes: ring, length: ring.count * 4)!
        gridCount = full.count; ringCount = ring.count
    }
    /// Height of the ground under a point, exactly as drawn near the start.
    func ground(_ p: V2) -> Float {
        let g = (p - land.patchMin) / land.patchSize * Float(fineN - 1)
        if g.x < 1 || g.y < 1 || g.x > Float(fineN - 2) || g.y > Float(fineN - 2) { return coarse(p) }
        let x = Int(g.x), y = Int(g.y), f = g - V2(Float(x), Float(y)), k = y * fineN + x
        return mix(mix(fineHeights[k], fineHeights[k + 1], f.x), mix(fineHeights[k + fineN], fineHeights[k + fineN + 1], f.x), f.y)
    }

    /// The same smooth curve the shader draws through the coarse grid.
    private func coarse(_ p: V2) -> Float {
        let g = (p - land.origin) / land.cell, i = V2(floorf(g.x), floorf(g.y)), f = g - i
        func w(_ t: Float) -> [Float] { let a = 1 - t; return [a * a * a / 6, (3 * t * t * t - 6 * t * t + 4) / 6, (3 * a * a * a - 6 * a * a + 4) / 6, t * t * t / 6] }
        let wx = w(f.x), wy = w(f.y); var s: Float = 0
        for y in 0..<4 { for x in 0..<4 { s += wx[x] * wy[y] * land.height(land.origin + (i + V2(Float(x - 1), Float(y - 1))) * land.cell) } }
        return s
    }

    // MARK: Objects

    private(set) var detail: [(String, [Mesh])] = []

    private func loadObjects(_ world: BeachWorld) {
        let src = world.kinds
        for n in ["shrubs", "trees", "mounds", "beach trees", "ferns", "tree ferns"] { for (k, i) in world.groups[n]!.enumerated() where src[i]!.lods.count > 2 { detail.append(("\(n) \(k + 1)", src[i]!.lods)) } }
        var meshes: [Mesh] = [], kinds: [KindData] = [], kindOf: [Int: Int] = [:], layers: [UInt32] = [], cardKinds: [(Int, Mesh)] = []
        var counts = [Int: Int](); for p in world.place { counts[p.mesh, default: 0] += 1 }
        var quad = Mesh()
        for (x, y) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] { quad.v.append(Vertex(V3(x, y, 0), V3(0, 0, 1), .leaf)) }
        quad.i = [0, 1, 2, 0, 2, 3]; meshes.append(quad)
        var refs: [(mesh: Int, capacity: Int, card: Bool)] = []
        for i in src.keys.sorted() {
            let s = src[i]!; var k = KindData(); if s.spare > 0 { counts[i, default: 0] += s.spare }
            for (j, e) in s.ends.enumerated() { k.lodEnd[j] = e }
            k.firstSlot = UInt32(refs.count); k.lods = UInt32(s.ends.count)
            var lo = V3(repeating: 1e9), hi = V3(repeating: -1e9); for v in s.lods[0].v { lo = min(lo, v.p); hi = max(hi, v.p) }
            k.midY = (lo.y + hi.y) / 2
            k.radius = s.lods[0].v.reduce(Float(0)) { max($0, length($1.p - V3(0, k.midY, 0))) }
            for m in s.lods { refs.append((meshes.count, counts[i] ?? 0, false)); meshes.append(m) }
            if s.card { layers.append(UInt32(cardKinds.count)); cardKinds.append((kinds.count, s.lods.count > 1 ? s.lods[1] : s.lods[0])); refs.append((0, counts[i] ?? 0, true)) } else { layers.append(0) }
            kindOf[i] = kinds.count; kinds.append(k); kindAt[i] = Int(k.firstSlot)
        }
        let stride = MemoryLayout<Vertex>.stride, nv = meshes.reduce(0) { $0 + $1.v.count }, ni = meshes.reduce(0) { $0 + $1.i.count }
        vb = dev.makeBuffer(length: nv * stride)!; ib = dev.makeBuffer(length: ni * 4)!
        var vo = 0, io = 0, where_: [(Int, Int, Int, Bool)] = []
        for m in meshes {
            m.v.withUnsafeBytes { vb.contents().advanced(by: vo * stride).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            m.i.withUnsafeBytes { ib.contents().advanced(by: io * 4).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            where_.append((io, m.i.count, vo, m.v.contains { $0.aux >= 27 })); vo += m.v.count; io += m.i.count
        }
        slots = refs.map { let q = where_[$0.mesh]; return Slot(start: UInt32(q.0), count: UInt32(q.1), base: Int32(q.2), capacity: $0.capacity, card: $0.card, cut: q.3) }
        var at: UInt32 = 0
        for _ in 0..<Self.views { for s in slots { slotBase.append(at); at += UInt32(s.capacity) } }
        idBuf = dev.makeBuffer(length: Int(at) * 4, options: .storageModePrivate)!
        argBufs = (0..<3).map { _ in dev.makeBuffer(length: slots.count * Self.views * 20)! }
        placedAt = []; var n = 0
        var data = world.place.compactMap { p -> PlacedData? in
            guard let k = kindOf[p.mesh] else { placedAt.append(-1); return nil }; placedAt.append(n); n += 1
            return PlacedData(pos: MTLPackedFloat3Make(p.pos.x, p.pos.y, p.pos.z), angle: p.angle, scale: p.scale, shade: p.shade, kind: UInt32(k))
        }
        // Room for things that appear while the game runs, such as stumps and logs
        kindIndex = kindOf; spare = Array((data.count..<data.count + Self.spareRoom).reversed()); data += [PlacedData](repeating: PlacedData(pos: MTLPackedFloat3Make(0, -999, 0), angle: 0, scale: 0, shade: 0, kind: 0), count: Self.spareRoom)
        placedCount = data.count
        placed = dev.makeBuffer(bytes: data, length: data.count * MemoryLayout<PlacedData>.stride)!
        kindBuf = dev.makeBuffer(bytes: kinds, length: kinds.count * MemoryLayout<KindData>.stride)!
        layerBuf = dev.makeBuffer(bytes: layers, length: layers.count * 4)!
        bakeTwigs(stride: stride)
        bakeCards(cardKinds.map { (kinds[$0.0], $0.1) }, stride: stride)
        bakeCanopy(world); bakeContact(world)
        print("  \(ni / 3 / 1000)k unique triangles, \(data.count) objects, \(slots.count) kinds and detail levels")
    }

    // MARK: Changing things while the game runs

    /// One object that can change: where it stands, which way it leans (in radians, `toward` is an angle on the ground), where it is cut, and how solid it looks.
    struct Thing { var mesh: Int, pos: V3, angle: Float = 0, scale: Float = 1, shade: Float = 0.5, tilt: Float = 0, toward: Float = 0, cut: V2 = .zero, fade: Float = 1 }
    static let spareRoom = 4096
    /// Where each object of the world is in the list on the graphics chip. -1 if it is not drawn.
    private(set) var placedAt: [Int] = []; private var kindIndex: [Int: Int] = [:], spare: [Int] = []
    func newPlace() -> Int? { spare.popLast() }
    func giveBack(_ i: Int) { hide(i); spare.append(i) }
    func hide(_ i: Int) { placed.contents().assumingMemoryBound(to: PlacedData.self)[i].scale = 0 }
    /// `was` is the lean in the frame before, so that moving things stay sharp.
    func show(_ i: Int, _ t: Thing, was: Float? = nil) {
        func pack(_ a: Float) -> UInt32 { let turn = (t.toward / (2 * .pi) + 4).truncatingRemainder(dividingBy: 1), k = Int16(max(-32767, min(32767, a / .pi * 32767))); return k == 0 ? 0 : UInt32(UInt16(bitPattern: k)) << 16 | UInt32(turn * 65535) }
        let butt = t.cut.x > 0 ? UInt32(Float16(t.cut.y).bitPattern) << 16 | UInt32(Float16(t.cut.x).bitPattern) : 0
        placed.contents().assumingMemoryBound(to: PlacedData.self)[i] = PlacedData(pos: MTLPackedFloat3Make(t.pos.x, t.pos.y, t.pos.z), angle: t.angle, scale: t.scale, shade: t.shade, kind: UInt32(kindIndex[t.mesh]!), tilt: pack(t.tilt), tilt0: pack(was ?? t.tilt), butt: butt, fade: t.fade)
    }
    func scaleOf(_ i: Int) -> Float { placed.contents().assumingMemoryBound(to: PlacedData.self)[i].scale }
    /// Far shadows are kept for many frames. Call this when something large changed.
    func refreshShadows() { for c in 1..<4 { cascadeEye[c] = V3(9e9, 0, 0) } }

    /// The tool in your hand: where the hand and the tool are now, and where they were in the frame before.
    struct Held { var hand: M4, oldHand: M4, tool: M4, oldTool: M4, axe: Bool, arm: M4? = nil, oldArm: M4? = nil }
    var held: Held?
    struct Bit { var at = SIMD4<Float>(), old = SIMD4<Float>(), turn = SIMD4<Float>(0, 1, 0, 0), color = SIMD4<Float>() }
    var bits: [Bit] = []
    private var axeV: MTLBuffer!, axeI: MTLBuffer!, axeCount = 0, bitBufs: [MTLBuffer] = []
    static let maxBits = 2000
    private func loadHeld() {
        let m = Hands.axe(); axeV = dev.makeBuffer(bytes: m.v, length: m.v.count * MemoryLayout<Vertex>.stride)!; axeI = dev.makeBuffer(bytes: m.i, length: m.i.count * 4)!; axeCount = m.i.count
        bitBufs = (0..<3).map { _ in dev.makeBuffer(length: Self.maxBits * MemoryLayout<Bit>.stride)! }
    }
    /// Sets the shape of the hand, as a fist or around the handle of the axe
    func setHand(_ s: PersonShape.Shape, axe: Bool) {
        let v = s.v.map(PersonVertex.init); hand[axe ? 1 : 0] = (dev.makeBuffer(bytes: v, length: v.count * MemoryLayout<PersonVertex>.stride)!, dev.makeBuffer(bytes: s.i, length: s.i.count * 4)!, s.i.count)
    }
    private var hand: [(v: MTLBuffer, i: MTLBuffer, count: Int)?] = [nil, nil]
    private func drawHeld(_ e: MTLRenderCommandEncoder) {
        if let h = held {
            // Nearest part of the depth range, so that leaves and trunks never cut through the hand
            e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(w), height: Double(self.h), znear: 0.7, zfar: 1)); defer { e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(w), height: Double(self.h), znear: 0, zfar: 1)) }
            let p = (personBufs[frameNo % 3].contents() + 15 * Self.personStride).assumingMemoryBound(to: M4.self), n = Bone.allCases.count; for b in 0..<n { p[b] = h.hand; p[b + n] = prevPlain == nil ? h.hand : h.oldHand }; if let a = h.arm { p[1] = a; p[1 + n] = prevPlain == nil ? a : h.oldArm ?? a }; p[n * 2] = M4(0)
            e.setRenderPipelineState(render["person"]!); e.setVertexBuffer(personBufs[frameNo % 3], offset: 15 * Self.personStride, index: 2)
            if let k = hand[h.axe ? 1 : 0] { e.setVertexBuffer(k.v, offset: 0, index: 1); e.drawIndexedPrimitives(type: .triangle, indexCount: k.count, indexType: .uint32, indexBuffer: k.i, indexBufferOffset: 0) }
            if h.axe { var t = [h.tool, prevPlain == nil ? h.tool : h.oldTool]; e.setRenderPipelineState(render["held"]!); e.setVertexBuffer(axeV, offset: 0, index: 1); e.setVertexBytes(&t, length: 128, index: 2); e.drawIndexedPrimitives(type: .triangle, indexCount: axeCount, indexType: .uint32, indexBuffer: axeI, indexBufferOffset: 0) }
        }
        let n = min(bits.count, Self.maxBits); if n == 0 { return }
        bits.withUnsafeBytes { bitBufs[frameNo % 3].contents().copyMemory(from: $0.baseAddress!, byteCount: n * MemoryLayout<Bit>.stride) }
        e.setRenderPipelineState(render["bit"]!); e.setVertexBuffer(bitBufs[frameNo % 3], offset: 0, index: 1); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
    }

    /// Photographs each sort of leafy twig, for the trees and shrubs to wear.
    private func bakeTwigs(stride: Int) {
        let S = 1024, kinds = Twigs.kinds, z = texture(S, S, .depth32Float)
        twigs = texture(S, S, .rgba8Unorm, mips: true, layers: kinds.count, target: true); twigNormals = texture(S, S, .rgba8Unorm, mips: true, layers: kinds.count, target: true)
        for (layer, kind) in kinds.enumerated() {
            let m = Twigs.mesh(kind), v = dev.makeBuffer(bytes: m.v, length: m.v.count * stride)!, i = dev.makeBuffer(bytes: m.i, length: m.i.count * 4)!
            now { cb in
                let p = MTLRenderPassDescriptor()
                for (j, t) in [twigs!, twigNormals!].enumerated() { p.colorAttachments[j].texture = t; p.colorAttachments[j].slice = layer; p.colorAttachments[j].loadAction = .clear; p.colorAttachments[j].storeAction = .store; p.colorAttachments[j].clearColor = MTLClearColorMake(0, 0, 0, 0) }
                p.depthAttachment.texture = z; p.depthAttachment.clearDepth = 1; p.depthAttachment.loadAction = .clear
                var b = BakeView(m: M4(rows: [SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, -0.25, 0.5), SIMD4(0, 0, 0, 1)]), info: SIMD4(0, 0, 1, 0))
                let e = cb.makeRenderCommandEncoder(descriptor: p)!
                e.setRenderPipelineState(render["bake"]!); e.setDepthStencilState(depthShadow); e.setVertexBuffer(v, offset: 0, index: 1)
                e.setVertexBytes(&b, length: MemoryLayout<BakeView>.stride, index: 0); e.setFragmentBytes(&b, length: MemoryLayout<BakeView>.stride, index: 0)
                e.drawIndexedPrimitives(type: .triangle, indexCount: m.i.count, indexType: .uint32, indexBuffer: i, indexBufferOffset: 0); e.endEncoding()
            }
        }
        mipmap([twigs, twigNormals])
    }
    /// The twig pictures side by side, for checking.
    func saveTwigs(_ url: URL) {
        let S = 1024, n = Twigs.kinds.count, b = dev.makeBuffer(length: S * S * 4 * n)!
        now { cb in let e = cb.makeBlitCommandEncoder()!; for k in 0..<n { e.copy(from: twigs, sourceSlice: k, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: S, height: S, depth: 1), to: b, destinationOffset: k * S * S * 4, destinationBytesPerRow: S * 4, destinationBytesPerImage: S * S * 4) }; e.endEncoding() }
        let p = b.contents().assumingMemoryBound(to: UInt8.self); var f = [Float](repeating: 1, count: S * n * S * 4)
        // Average color and coverage of every smaller copy: all sizes should agree.
        for k in 0..<n { var line = "  \(Twigs.kinds[k]):"; for level in [0, 2, 4, 6, 8] {
            let W = S >> level, q = dev.makeBuffer(length: W * W * 4)!; now { cb in let e = cb.makeBlitCommandEncoder()!; e.copy(from: twigs, sourceSlice: k, sourceLevel: level, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: W, height: W, depth: 1), to: q, destinationOffset: 0, destinationBytesPerRow: W * 4, destinationBytesPerImage: W * W * 4); e.endEncoding() }
            let c = q.contents().assumingMemoryBound(to: UInt8.self); var g = 0, al = 0, dark = 0; for i in 0..<W * W { g += Int(c[i * 4 + 1]); al += Int(c[i * 4 + 3]); if c[i * 4 + 3] > 115 && Int(c[i * 4 + 1]) * 5 < Int(c[i * 4 + 3]) { dark += 1 } }
            line += String(format: "  1/%d green %.2f cover %.2f black %d", 1 << level, Float(g) / Float(al), Float(al) / Float(W * W * 255), dark) }; print(line) }
        for k in 0..<n { for y in 0..<S { for x in 0..<S { let i = ((k * S + y) * S + x) * 4, o = (y * S * n + k * S + x) * 4; if p[i + 3] > 127 { for c in 0..<3 { let v = Float(p[i + c]) / 255; f[o + c] = v * v } } } } }
        Renderer.writePNG(f, S * n, S, url)
    }
    private func bakeCards(_ list: [(KindData, Mesh)], stride: Int) {
        let S = 384
        cards = texture(S * 16, S * 3, .rgba8Unorm, mips: true, layers: list.count, target: true); cardNormals = texture(S * 16, S * 3, .rgba8Unorm, mips: true, layers: list.count, target: true)
        let z = texture(S * 16, S * 3, .depth32Float)
        for (layer, (k, m)) in list.enumerated() {
            let v = dev.makeBuffer(bytes: m.v, length: m.v.count * stride)!, i = dev.makeBuffer(bytes: m.i, length: m.i.count * 4)!
            now { cb in
                let p = MTLRenderPassDescriptor()
                for (j, t) in [cards!, cardNormals!].enumerated() { p.colorAttachments[j].texture = t; p.colorAttachments[j].slice = layer; p.colorAttachments[j].loadAction = .clear; p.colorAttachments[j].storeAction = .store; p.colorAttachments[j].clearColor = MTLClearColorMake(0, 0, 0, 0) }
                p.depthAttachment.texture = z; p.depthAttachment.clearDepth = 1; p.depthAttachment.loadAction = .clear
                let e = cb.makeRenderCommandEncoder(descriptor: p)!
                e.setRenderPipelineState(render["bake cut"]!); e.setFragmentTexture(twigs, index: 7); e.setDepthStencilState(depthShadow); e.setVertexBuffer(v, offset: 0, index: 1)
                for el in 0..<3 { for az in 0..<16 {
                    let a = Float(az) / 16 * 2 * .pi, u = Float(el) * .pi / 6, d = V3(cosf(a) * cosf(u), sinf(u), sinf(a) * cosf(u)), right = V3(sinf(a), 0, -cosf(a))
                    var top = cross(right, -d); if top.y < 0 { top = -top }
                    let c = V3(0, k.midY, 0), R = k.radius
                    var b = BakeView(m: M4(rows: [SIMD4(right / R, -dot(right, c) / R), SIMD4(top / R, -dot(top, c) / R), SIMD4(-d / (2 * R), dot(d, c) / (2 * R) + 0.5), SIMD4(0, 0, 0, 1)]), info: SIMD4(d, 0))
                    e.setViewport(MTLViewport(originX: Double(az * S), originY: Double(el * S), width: Double(S), height: Double(S), znear: 0, zfar: 1))
                    e.setScissorRect(MTLScissorRect(x: az * S, y: el * S, width: S, height: S))
                    e.setVertexBytes(&b, length: MemoryLayout<BakeView>.stride, index: 0); e.setFragmentBytes(&b, length: MemoryLayout<BakeView>.stride, index: 0)
                    e.drawIndexedPrimitives(type: .triangle, indexCount: m.i.count, indexType: .uint32, indexBuffer: i, indexBufferOffset: 0)
                } }
                e.endEncoding()
            }
        }
        mipmap([cards, cardNormals])
    }

    private var shadeMap: [UInt8] = [], adapt: Float = 0
    private func shadeAt(_ p: V2) -> Float {
        let q = (p - canopyMin) / canopySize * 1024; if q.x < 4 || q.y < 4 || q.x > 1019 || q.y > 1019 { return 0 }
        var s: Float = 0; for y in -1...1 { for x in -1...1 { s += Float(shadeMap[(Int(q.y) + y * 3) * 1024 + Int(q.x) + x * 3]) / 255 } }; return s / 9
    }
    private let canopyMin = V2(-520, -1030), canopySize: Float = 1100
    private func bakeCanopy(_ world: BeachWorld) {
        let N = 1024; shadeSum = [Float](repeating: 0, count: N * N)
        for p in world.place { if let shade = world.kinds[p.mesh]?.canopy, shade > 0 { _ = addShade(V2(p.pos.x, p.pos.z), shade * p.scale, 1) } }
        shadeMap = shadeSum.map { UInt8(255 * (1 - expf(-$0 * 1.3))) }
        canopy = texture(N, N, .r8Unorm, shared: true)
        canopy.replace(region: MTLRegionMake2D(0, 0, N, N), mipmapLevel: 0, withBytes: shadeMap, bytesPerRow: N)
    }
    /// Adds or removes the shade of one tree. The forest floor gets lighter where a tree is gone.
    func changeShade(_ at: V2, radius: Float, grows: Bool) {
        guard let b = addShade(at, radius, grows ? 1 : -1) else { return }; let N = 1024, w = b.x1 - b.x0, h = b.y1 - b.y0; var part = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { let k = (y + b.y0) * N + x + b.x0, s = UInt8(255 * (1 - expf(-max(0, shadeSum[k]) * 1.3))); shadeMap[k] = s; part[y * w + x] = s } }
        canopy.replace(region: MTLRegionMake2D(b.x0, b.y0, w, h), mipmapLevel: 0, withBytes: part, bytesPerRow: w)
    }
    private var shadeSum: [Float] = []
    private func addShade(_ at: V2, _ radius: Float, _ sign: Float) -> (x0: Int, x1: Int, y0: Int, y1: Int)? {
        let N = 1024, k = Float(N) / canopySize
        let q = (at - canopyMin) * k, r = radius * k; if q.x < -r || q.y < -r || q.x > Float(N) + r || q.y > Float(N) + r { return nil }
        let x0 = max(0, Int(q.x - r)), x1 = min(N, Int(q.x + r) + 1), y0 = max(0, Int(q.y - r)), y1 = min(N, Int(q.y + r) + 1); if x0 >= x1 || y0 >= y1 { return nil }
        for y in y0..<y1 { for x in x0..<x1 { let d = length(V2(Float(x), Float(y)) - q) / r; if d < 1 { shadeSum[y * N + x] += (1 - d * d) * 0.75 * sign } } }
        return (x0, x1, y0, y1)
    }

    /// How much light the ground loses to whatever stands on it. Without this, things in the shade look pasted on.
    private func bakeContact(_ world: BeachWorld) {
        let N = 4096, k = Float(N) / land.patchSize; var c = [Float](repeating: 1, count: N * N)
        var kind: [Int: (rim: [Float], soft: Bool)] = [:]
        for (names, soft) in [(["rocks", "stones", "logs", "stumps", "driftwood"], false), (["ferns", "big leaves", "shrubs", "mounds", "grass"], true)] { for n in names { for i in world.groups[n] ?? 0..<0 {
            // The outline near the ground, as a distance for each of 32 directions.
            var rim = [Float](repeating: 0, count: 32)
            for v in world.kinds[i]?.lods.last?.v ?? [] where soft || v.py > -0.1 && v.py < 0.6 { let a = Int((atan2f(v.pz, v.px) / 6.28319 + 1) * 32) % 32; rim[a] = max(rim[a], length(V2(v.px, v.pz))) }
            if n == "stones" && i == world.groups[n]!.lowerBound + 2 { continue }        // the arch stands on two piers, not on its middle
            kind[i] = (rim, soft)
        } } }
        for p in world.place {
            let trunk = world.kinds[p.mesh]?.trunk ?? 0, q = (V2(p.pos.x, p.pos.z) - land.patchMin) * k, s = kind[p.mesh]
            guard s != nil || trunk > 0 else { continue }
            let rim = s?.rim.max() ?? trunk, soft = s?.soft ?? false, fall = soft ? 0.05 : s == nil ? 0.5 : min(0.50, 0.12 + 0.35 * rim * p.scale), r = (rim * p.scale + fall) * k
            if q.x + r < 1 || q.y + r < 1 || q.x - r > Float(N - 2) || q.y - r > Float(N - 2) { continue }
            for y in max(0, Int(q.y - r))...min(N - 1, Int(q.y + r) + 1) { for x in max(0, Int(q.x - r))...min(N - 1, Int(q.x + r) + 1) {
                let d = (V2(Float(x) + 0.5, Float(y) + 0.5) - q) / k, l = length(d); var R = rim * p.scale
                if let s { let a = ((atan2f(d.y, d.x) + p.angle) / 6.28319 + 4) * 32, i = Int(a), f = a - Float(i); R = mix(s.rim[i % 32], s.rim[(i + 1) % 32], f) * p.scale }
                let o: Float = soft ? 0.55 * powf(max(0, 1 - l / max(R, 0.01)), 0.8) : l < R ? 0.85 : 0.85 * powf(max(0, 1 - (l - R) / fall), 2)
                c[y * N + x] *= 1 - o
            } }
        }
        let b = c.map { UInt8(255 * (1 - $0)) }
        contact = texture(N, N, .r8Unorm, shared: true); contact.replace(region: MTLRegionMake2D(0, 0, N, N), mipmapLevel: 0, withBytes: b, bytesPerRow: N)
    }

    /// The time of day, from 0 to 24. The sun, the moons, the sky and the shadows follow it.
    var hour: Float = 14.93
    var night: Float { heavens.night.x }
    /// The age of each moon: 0 is new and 0.5 is full. And the old station, while it is in the sky.
    var moonAge: Float = 0.5, smallAge: Float = 0.3, station: (along: Float, path: UInt32)?
    private var stationWas: V3?, galaxy: MTLTexture!
    private var skyAt: Float = -1, skyWas: Double = -1, lastHour: Float = 14.93, clouds: MTLTexture!, heavens = Heavens()
    private func bakeClouds() {
        look.day = 1; look.contrast = 0.22; look.bloom = 0.05; look.peak = 1; setHour(); cascadeEye = cascadeEye.map { _ in V3(9e9, 0, 0) }
        clouds = texture(8192, 2048, .rgba8Unorm, mips: true, layers: 3); sky = texture(2048, 512, .rgba16Float, mips: true)
        galaxy = texture(4096, 2048, .rg11b10Float); now { cb in let e = cb.makeComputeCommandEncoder()!; e.setComputePipelineState(compute["bakeGalaxy"]!); e.setTexture(galaxy, index: 0); e.dispatchThreads(MTLSize(width: 4096, height: 2048, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); e.endEncoding() }
        shadowMap = texture(shadowSize, shadowSize, .depth32Float, layers: 4)
    }
    /// Seconds of wind so far. `skyAhead` tells the hour and the age of the moon some seconds from now. Without it, as in test
    /// pictures, the clouds stand still.
    var cloudClock: Double = 0, skyAhead: ((Double) -> (hour: Float, moonAge: Float))?
    private static let cloudStep = 6.0, cloudRows = 2048
    private static func drift(_ seconds: Double) -> V2 { V2(Float(seconds * 46), Float(seconds * -25)) }
    /// The three versions of the clouds: which one it is, how many rows are drawn, and its lights.
    private var versions = [(id: Int, rows: Int, L: [SIMD4<Float>])](repeating: (-1, 0, []), count: 3), stillSky: (hour: Float, moonAge: Float, clock: Double) = (-1, -1, -1), cloudWas: Double = 0
    private func bake(_ s: Int, to rows: Int, _ cb: MTLCommandBuffer) {
        guard rows > versions[s].rows else { return }
        var at = SIMD2<UInt32>(UInt32(versions[s].rows), UInt32(s)), L = versions[s].L; let e = cb.makeComputeCommandEncoder()!
        e.setComputePipelineState(compute["bakeClouds"]!); e.setTexture(clouds, index: 0); e.setBytes(&L, length: 16 * L.count, index: 0); e.setBytes(&at, length: 8, index: 1)
        e.dispatchThreads(MTLSize(width: clouds.width, height: rows - versions[s].rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 4, depth: 1)); e.endEncoding(); versions[s].rows = rows
        if rows == Self.cloudRows { let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: clouds.makeTextureView(pixelFormat: clouds.pixelFormat, textureType: .type2DArray, levels: 0..<clouds.mipmapLevelCount, slices: s..<(s + 1))!); b.endEncoding() }
    }
    private func bakeNow(_ s: Int) { while versions[s].rows < Self.cloudRows { now { bake(s, to: min(Self.cloudRows, versions[s].rows + 256), $0) } } }
    /// Clouds take too long to draw in one frame. So the next version is always being drawn, a few rows each frame. Until it is
    /// needed, the wind moves the last two versions, and one blends into the other.
    private func moveClouds(_ cb: MTLCommandBuffer) {
        let step = Self.cloudStep, here = Self.drift(cloudClock), since = here - Self.drift(cloudWas); cloudWas = cloudClock
        heavens.wind = length(since) < 50 ? SIMD4(lowHalf: since, highHalf: .zero) : .zero
        guard let skyAhead else {
            if stillSky != (hour, moonAge, cloudClock) { stillSky = (hour, moonAge, cloudClock); versions[0] = (-1, 0, Heavens.cloudLights(hour, moonAge) + [SIMD4(lowHalf: here, highHalf: .zero)]); bakeNow(0) }
            heavens.flow = .zero; heavens.shift = .zero; return
        }
        let n = Int(floor(cloudClock / step)), part = cloudClock / step - Double(n)
        func begin(_ s: Int, _ id: Int) { let t = Double(id) * step, a = skyAhead(t - cloudClock); versions[s] = (id, 0, Heavens.cloudLights(a.hour, a.moonAge) + [SIMD4(lowHalf: Self.drift(t), highHalf: .zero)]) }
        func slot(_ id: Int, not other: Int) -> Int { if let s = versions.firstIndex(where: { $0.id == id }) { return s }; let s = (0..<3).first { $0 != other && !(n...n + 1).contains(versions[$0].id) }!; begin(s, id); return s }
        stillSky.hour = -1; let a = slot(n, not: -1); bakeNow(a); let b = slot(n + 1, not: a); bakeNow(b)
        let c = 3 - a - b; if versions[c].id != n + 2 { begin(c, n + 2) }; bake(c, to: min(Self.cloudRows, Int(part / 0.92 * Double(Self.cloudRows))), cb)
        heavens.flow = SIMD4(Float(a), Float(b), Float(part), 0); heavens.shift = SIMD4(lowHalf: here - Self.drift(Double(n) * step), highHalf: here - Self.drift(Double(n + 1) * step))
    }
    /// True if the light moved since the last frame.
    @discardableResult private func setHour() -> Bool {
        let (h, l) = Heavens.at(hour, before: lastHour, moonAge: moonAge, smallAge: smallAge, station: station, stationBefore: stationWas); heavens = h; stationWas = station == nil ? nil : V3(h.station.x, h.station.y, h.station.z); look.keyDir = v4(l.dir); look.keyColor = v4(l.color); look.exposure = 0.66 * l.exposure; look.lampColor = v4(l.level); look.milky = h.night.x
        let moved = hour != lastHour; if min(abs(hour - lastHour), 24 - abs(hour - lastHour)) > 0.2 { refreshShadows() }; lastHour = hour; return moved
    }

    // MARK: People

    /// Everything near the path of the man who walks, and the same made wider by the room that his body and arms need.
    private(set) var obstacles: Obstacles!, noGo: Obstacles!
    private func loadObstacles(_ world: BeachWorld) {
        obstacles = Obstacles(world: world, ground: { [unowned self] in self.ground($0) }) { q in q.y > -66 && q.y < 0 && abs(q.x - Person.shoreline(q.y, 3.6).x) < 8 }
        noGo = obstacles.wider(0.45)
    }
    /// A man walks up and down the beach.
    lazy var people: [Person] = {
        let g: (V2) -> Float = { [unowned self] in self.ground($0) }
        return [Person(.stroll(from: -9, to: -58, inland: 3.6), at: Person.shoreline(-20, 3.6), yaw: .pi / 2, seed: 5, footing: { Footing.at($0, ground: g) }, blocked: { [unowned self] in self.noGo.contains($0) || g($0) < 0.05 }, ground: g)]
    }()
    /// Someone who stands near the start. Only the checks and test pictures use this person, not the game.
    func addModel() { let home = V2(1.6, -5.5); people.append(Person(.stand, at: home, yaw: atan2f(home.y, -home.x), seed: 8, ground: { [unowned self] in self.ground($0) })) }
    private struct PersonVertex {
        var p, n: MTLPackedFloat3; var aux: Float; var bones: SIMD4<UInt8>
        init(_ v: PersonShape.Vert) { p = MTLPackedFloat3Make(v.p.x, v.p.y, v.p.z); n = MTLPackedFloat3Make(v.n.x, v.n.y, v.n.z); aux = v.aux; bones = SIMD4(v.bones.0, v.bones.1, UInt8(v.weight * 255), UInt8(v.open * 255)) }
    }
    private var personMesh: [(start: Int, count: Int, base: Int)] = [], personV: MTLBuffer!, personI: MTLBuffer!, personBufs: [MTLBuffer] = []
    private static let personStride = (Bone.allCases.count * 2 + 1) * 64
    private var personShapes = [PersonShape.Shape](repeating: .init(), count: 3); private let personWork = DispatchGroup()
    /// Makes the shape while the other objects load, because it takes a few seconds.
    private var handShapes = [PersonShape.Shape]()
    private func startPeople() {
        DispatchQueue.global(qos: .userInitiated).async(group: personWork) { [self] in
            do { let m = try HandModel(), p = HandPoses.load(); handShapes = [m.shape(p.fist), m.shape(p.grip)]; Hands.elbows = [m.elbow(p.fist), m.elbow(p.grip)] } catch { fail("Cannot read the arm: \(error.localizedDescription)") }
        }
        for k in 0..<3 { DispatchQueue.global(qos: .userInitiated).async(group: personWork) { [self] in let s = PersonShape.make(rough: [1, 2.2, 4][k]); objc_sync_enter(self); personShapes[k] = s; objc_sync_exit(self) } } }
    private func loadPeople() {
        var shapes = [PersonShape.Shape](repeating: .init(), count: 3)
        personWork.wait(); shapes = personShapes; personShapes = []; for (k, s) in handShapes.enumerated() { setHand(s, axe: k == 1) }; handShapes = []
        var v: [PersonVertex] = [], i: [UInt32] = []
        for s in shapes { personMesh.append((i.count, s.i.count, v.count)); i += s.i; v += s.v.map(PersonVertex.init) }
        personV = dev.makeBuffer(bytes: v, length: v.count * MemoryLayout<PersonVertex>.stride)!; personI = dev.makeBuffer(bytes: i, length: i.count * 4)!; personBufs = (0..<3).map { _ in dev.makeBuffer(length: 16 * Self.personStride)! }
        if args.first == "walk" { print("  a person of \(shapes.prefix(3).map { $0.i.count / 3000 }) thousand triangles") }
    }
    private func placePeople() {
        let p = personBufs[frameNo % 3].contents()
        for (k, q) in people.prefix(15).enumerated() { let m = (p + k * Self.personStride).assumingMemoryBound(to: M4.self); for b in q.bones.indices { m[b] = q.bones[b]; m[b + q.bones.count] = prevPlain == nil ? q.bones[b] : q.oldBones[b] }; m[q.bones.count * 2] = M4(SIMD4(q.gaze.x, q.gaze.y, q.blink, 0), .zero, .zero, .zero) }
    }
    private func drawPeople(_ e: MTLRenderCommandEncoder, _ eye: V3, shadow: Bool) {
        e.setVertexBuffer(personV, offset: 0, index: 1)
        for (k, q) in people.prefix(15).enumerated() {
            let d = length(V3(q.pos.x, eye.y, q.pos.y) - eye); if d > 350 { continue }
            let m = personMesh[min(2, (d < 7 ? 0 : d < 22 ? 1 : 2) + (shadow && d > 3 ? 1 : 0))]; e.setVertexBuffer(personBufs[frameNo % 3], offset: k * Self.personStride, index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: m.count, indexType: .uint32, indexBuffer: personI, indexBufferOffset: m.start * 4, instanceCount: 1, baseVertex: m.base, baseInstance: 0)
        }
    }

    // MARK: Animals

    var life: Life?
    private var beastMesh: [(start: Int, count: Int, base: Int)] = [], beastV: MTLBuffer!, beastI: MTLBuffer!, beastBufs: [MTLBuffer] = [], beastRuns: [(sort: Int, first: Int, count: Int)] = []
    private func loadAnimals() {
        var v: [Vertex] = [], i: [UInt32] = []
        for s in Life.Sort.allCases { let m = Life.mesh(s); beastMesh.append((i.count, m.i.count, v.count)); v += m.v; i += m.i }
        beastV = dev.makeBuffer(bytes: v, length: v.count * MemoryLayout<Vertex>.stride)!; beastI = dev.makeBuffer(bytes: i, length: i.count * 4)!
        beastBufs = (0..<3).map { _ in dev.makeBuffer(length: 2048 * 80)! }
    }
    private func placeAnimals(_ eye: V3) {
        beastRuns = []; guard let all = life?.all else { return }
        let p = beastBufs[frameNo % 3].contents().assumingMemoryBound(to: SIMD4<Float>.self); var n = 0
        for a in all where n < 2048 {
            let d = length(a.pos - eye), far: Float = a.sort == .gull || a.sort == .parrot ? 900 : a.sort == .fish || a.sort == .wader ? 90 : 45; if d > far || a.hidden > 0.97 { continue }
            p[n * 5] = SIMD4(a.pos, a.size); p[n * 5 + 1] = SIMD4(a.yaw, a.pitch, a.roll, a.phase); p[n * 5 + 2] = SIMD4(Float(a.sort.rawValue), min(a.shade, 0.999), a.active, 0); p[n * 5 + 3] = SIMD4(a.oldPos, 0); p[n * 5 + 4] = SIMD4(a.oldRot, a.oldPhase)
            if beastRuns.last?.sort == a.sort.rawValue { beastRuns[beastRuns.count - 1].count += 1 } else { beastRuns.append((a.sort.rawValue, n, 1)) }
            n += 1
        }
    }
    private func drawAnimals(_ e: MTLRenderCommandEncoder) {
        e.setVertexBuffer(beastV, offset: 0, index: 1); e.setVertexBuffer(beastBufs[frameNo % 3], offset: 0, index: 2)
        for b in beastRuns { let m = beastMesh[b.sort]; e.drawIndexedPrimitives(type: .triangle, indexCount: m.count, indexType: .uint32, indexBuffer: beastI, indexBufferOffset: m.start * 4, instanceCount: b.count, baseVertex: m.base, baseInstance: b.first) }
    }

    // MARK: Drawing

    /// scale is the share of full resolution that is actually drawn before upscaling.
    func resize(_ W: Int, _ H: Int, scale: Float) {
        let a = Int(Float(W) * scale), b = Int(Float(H) * scale)
        if W == outW && H == outH && a == w && b == h { return }
        for _ in 0..<2 { frames.wait() }; defer { for _ in 0..<2 { frames.signal() } }
        outW = W; outH = H; w = a; h = b; prevPlain = nil
        color = texture(w, h, .rgba16Float, target: true); color2 = texture(w, h, .rgba16Float, target: true); motion = texture(w, h, .rg16Float, target: true)
        depth = texture(w, h, .depth32Float); ao = texture((w + 1) / 2, (h + 1) / 2, .r8Unorm); smoothOut = texture(W, H, .rgba16Float, target: true)
        small = [4, 4, 16, 16].map { texture(max(1, W / $0), max(1, H / $0), .rgba16Float) }
        let d = MTLFXTemporalScalerDescriptor()
        d.inputWidth = w; d.inputHeight = h; d.outputWidth = W; d.outputHeight = H
        d.colorTextureFormat = .rgba16Float; d.depthTextureFormat = .depth32Float; d.motionTextureFormat = .rg16Float; d.outputTextureFormat = .rgba16Float
        scaler = MTLFXTemporalScalerDescriptor.supportsDevice(dev) ? d.makeTemporalScaler(device: dev) : nil
        if scaler == nil { print("  MetalFX is not available, so edges will not be smoothed") }
    }

    private func halton(_ i: Int, _ b: Int) -> Float { var f: Float = 1, r: Float = 0, k = i; while k > 0 { f /= Float(b); r += f * Float(k % b); k /= b }; return r }
    private static func planes(_ m: M4, far: Bool) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        let t = m.transpose, r = (t.columns.0, t.columns.1, t.columns.3)
        func n(_ p: SIMD4<Float>) -> SIMD4<Float> { p / max(length(V3(p.x, p.y, p.z)), 1e-9) }
        return (n(r.2 + r.0), n(r.2 - r.0), n(r.2 + r.1), n(r.2 - r.1), far ? SIMD4(0, 0, 0, 1e9) : n(r.2))
    }

    /// Waits until every frame so far is complete.
    func finish() { for _ in 0..<2 { frames.wait() }; for _ in 0..<2 { frames.signal() } }
    func draw(_ cam: Camera, time: Float, into target: MTLTexture, present: MTLDrawable? = nil, peak: Float = 1) {
        frames.wait(); record?.mark(.queue); stageNames = []
        let near: Float = 0.06, f = 1 / tanf(cam.fov / 2 * .pi / 180), aspect = Float(w) / Float(h)
        let fwd = V3(sinf(cam.yaw) * cosf(cam.pitch), sinf(cam.pitch), -cosf(cam.yaw) * cosf(cam.pitch)), right = V3(cosf(cam.yaw), 0, sinf(cam.yaw)), up = cross(right, fwd)
        let view = M4(rows: [SIMD4(right, -dot(right, cam.eye)), SIMD4(up, -dot(up, cam.eye)), SIMD4(-fwd, dot(fwd, cam.eye)), SIMD4(0, 0, 0, 1)])
        // Reversed depth with no far limit keeps precision for both your hands and the far peak.
        func proj(_ j: V2) -> M4 { M4(rows: [SIMD4(f / aspect, 0, -j.x, 0), SIMD4(0, f, -j.y, 0), SIMD4(0, 0, 0, near), SIMD4(0, 0, -1, 0)]) }
        let jp = scaler == nil ? V2(0, 0) : V2(halton(frameNo % 16 + 1, 2) - 0.5, halton(frameNo % 16 + 1, 3) - 0.5)
        let plain = proj(V2(0, 0)) * view, jittered = proj(V2(2 * jp.x / Float(w), -2 * jp.y / Float(h))) * view
        var F = FrameData()
        F.viewProj = jittered; F.plainViewProj = plain; F.prevViewProj = prevPlain ?? plain; F.invViewProj = jittered.inverse
        F.eye = SIMD4(cam.eye, time); F.prev = SIMD4(prevEye, prevPlain == nil ? time : prevTime); F.size = SIMD4(Float(w), Float(h), near, Float(frameNo))
        F.cascade = SIMD4(cascadeHalf[0], cascadeHalf[1], cascadeHalf[2], cascadeHalf[3])
        F.patchBox = SIMD4(land.patchMin.x, land.patchMin.y, 1 / land.patchSize, Float(fineN)); F.farBox = SIMD4(land.origin.x, land.origin.y, 1 / land.size, Float(land.n)); F.canopyBox = SIMD4(canopyMin.x, canopyMin.y, 1 / canopySize, 1024)

        // Near shadows follow every frame. While the sun moves, the others take turns, one every second frame.
        // While it is still, far ones are redrawn only after walking some distance.
        F.drift = SIMD4(lowHalf: Self.drift(cloudClock), highHalf: .zero); let moved = setHour(), turn = [1, 0, 2, 0, 1, 0, 3, 0][frameNo % 8]
        let L = V3(look.keyDir.x, look.keyDir.y, look.keyDir.z), sx = normalize(cross(V3(0, 1, 0), L)), sy = cross(L, sx)
        var fresh: [Int] = [], budget = 1
        for c in 0..<4 {
            let half = cascadeHalf[c], first = cascadeEye[c].x > 1e8
            if c > 0 { guard first || (moved ? c == turn : (length(cam.eye - cascadeEye[c]) > half * 0.05 || (c == 1 && frameNo % 3 == 0)) && budget > 0) else { continue }; if !first && !moved { budget -= 1 } }
            let texel = half * 2 / Float(shadowSize), cx = (dot(sx, cam.eye) / texel).rounded() * texel, cy = (dot(sy, cam.eye) / texel).rounded() * texel, deepness: Float = half + 420
            cascadeM[c] = M4(rows: [SIMD4(sx / half, -cx / half), SIMD4(sy / half, -cy / half), SIMD4(-L / (2 * deepness), dot(L, cam.eye) / (2 * deepness) + 0.5), SIMD4(0, 0, 0, 1)])
            cascadeEye[c] = cam.eye; fresh.append(c)
        }
        F.shadow = (cascadeM[0], cascadeM[1], cascadeM[2], cascadeM[3])
        var U = look; U.peak = peak

        placeAnimals(cam.eye); placePeople()
        // Your eyes adjust to the shade.
        let shade = shadeAt(V2(cam.eye.x, cam.eye.z)); adapt = prevPlain == nil ? shade : adapt + (shade - adapt) * 0.02; if !steadyEye { U.exposure *= 1 + 1.35 * adapt }
        let cb = queue.makeCommandBuffer()!, args = argBufs[frameNo % 3], S = slots.count, FS = MemoryLayout<FrameData>.stride, US = MemoryLayout<Uniforms>.stride
        let ap = args.contents().assumingMemoryBound(to: UInt32.self)
        for v in 0..<Self.views { for (s, q) in slots.enumerated() {
            let k = (v * S + s) * 5; ap[k] = q.count; ap[k + 1] = 0; ap[k + 2] = q.start; ap[k + 3] = UInt32(bitPattern: q.base); ap[k + 4] = slotBase[v * S + s]
        } }
        let cp = MTLComputePassDescriptor()
        if let i = stage("choose") { let a = cp.sampleBufferAttachments[0]!; a.sampleBuffer = samples; a.startOfEncoderSampleIndex = i; a.endOfEncoderSampleIndex = i + 1 }
        moveClouds(cb)
        if skyAt != hour || skyWas != cloudClock {
            skyAt = hour; skyWas = cloudClock; let k = cb.makeComputeCommandEncoder()!; k.setComputePipelineState(compute["smallSky"]!); k.setTexture(sky, index: 0); k.setTexture(clouds, index: 1); k.setBytes(&heavens, length: MemoryLayout<Heavens>.stride, index: 0)
            k.dispatchThreads(MTLSize(width: sky.width, height: sky.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); k.endEncoding(); let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: sky); b.endEncoding()
        }
        let ce = cb.makeComputeCommandEncoder(descriptor: cp)!
        ce.setComputePipelineState(compute["cull"]!); ce.setBuffer(placed, offset: 0, index: 0); ce.setBuffer(kindBuf, offset: 0, index: 1); ce.setBuffer(args, offset: 0, index: 3); ce.setBuffer(idBuf, offset: 0, index: 4)
        func cull(_ c: CullData) { var c = c; c.count = UInt32(placedCount); ce.setBytes(&c, length: MemoryLayout<CullData>.stride, index: 2); ce.dispatchThreads(MTLSize(width: placedCount, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)) }
        cull(CullData(plane: Self.planes(plain, far: false), eye: SIMD4(cam.eye, 0), lodScale: detailScale, fadeSlot: UInt32(5 * S)))
        for c in fresh { cull(CullData(plane: Self.planes(cascadeM[c], far: true), eye: SIMD4(cam.eye, 0), firstSlot: UInt32((c + 1) * S), minLod: cascadeLod[c], reach: cascadeHalf[c] * 1.5 + 60, shadowPass: 1)) }
        ce.endEncoding()

        for c in fresh where !off.contains("shadow \(c)") && !off.contains("shadows") {
            let p = MTLRenderPassDescriptor(); p.depthAttachment.texture = shadowMap; p.depthAttachment.slice = c; p.depthAttachment.loadAction = .clear; p.depthAttachment.clearDepth = 1; p.depthAttachment.storeAction = .store; timeStage(p, "shadow \(c)")
            let e = cb.makeRenderCommandEncoder(descriptor: p)!
            e.setRenderPipelineState(render["shadow"]!); e.setDepthStencilState(depthShadow); e.setDepthClipMode(.clamp); e.setDepthBias(0, slopeScale: 1.5, clamp: 0.002)
            var t = time; e.setVertexBytes(&cascadeM[c], length: 64, index: 0); e.setVertexBuffer(vb, offset: 0, index: 1); e.setVertexBuffer(placed, offset: 0, index: 2); e.setVertexBuffer(idBuf, offset: 0, index: 3); e.setVertexBytes(&t, length: 4, index: 4)
            e.setFragmentTexture(twigs, index: 7)
            for cut in [false, true] { e.setRenderPipelineState(render[cut ? "shadow cut" : "shadow"]!); for (s, q) in slots.enumerated() where !q.card && q.cut == cut { e.drawIndexedPrimitives(type: .triangle, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0, indirectBuffer: args, indirectBufferOffset: ((c + 1) * S + s) * 20) } }
            if c == 0 { e.setRenderPipelineState(render["beast shadow"]!); drawAnimals(e) }
            if c < 2 { e.setRenderPipelineState(render["person shadow"]!); drawPeople(e, cam.eye, shadow: true) }
            e.endEncoding()
        }

        let p = MTLRenderPassDescriptor()
        for (j, t) in [color!, motion!].enumerated() { p.colorAttachments[j].texture = t; p.colorAttachments[j].loadAction = .dontCare; p.colorAttachments[j].storeAction = .store }
        p.depthAttachment.texture = depth; p.depthAttachment.loadAction = .clear; p.depthAttachment.clearDepth = 0; p.depthAttachment.storeAction = .store; timeStage(p, "world")
        let e = cb.makeRenderCommandEncoder(descriptor: p)!
        e.setDepthStencilState(depthOn); e.setVertexBytes(&F, length: FS, index: 0); e.setFragmentBytes(&F, length: FS, index: 0); e.setFragmentBytes(&U, length: US, index: 1)
        e.setFragmentTexture(sky, index: 4); e.setFragmentTexture(shadowMap, index: 5); e.setFragmentTexture(canopy, index: 6); e.setFragmentTexture(nearN, index: 2)
        e.setVertexBuffer(vb, offset: 0, index: 1); e.setVertexBuffer(placed, offset: 0, index: 2); e.setVertexBuffer(idBuf, offset: 0, index: 3); e.setVertexBuffer(kindBuf, offset: 0, index: 4); e.setVertexBuffer(layerBuf, offset: 0, index: 5)
        e.setFragmentTexture(twigs, index: 7); e.setFragmentTexture(twigNormals, index: 8)
        for (card, cut, fading) in [(false, false, false), (false, false, true), (false, true, false), (false, true, true), (true, false, false), (true, false, true)] {
            if off.contains(card ? "cards" : cut ? "leaves" : "solid") || fading && off.contains("fading") { continue }
            e.setRenderPipelineState(render[(card ? "card" : cut ? "obj cut" : "obj") + (fading ? " fading" : "")]!)
            if card { e.setFragmentTexture(cards, index: 0); e.setFragmentTexture(cardNormals, index: 1) }
            for (s, q) in slots.enumerated() where q.card == card && (card || q.cut == cut) { e.drawIndexedPrimitives(type: .triangle, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0, indirectBuffer: args, indirectBufferOffset: ((fading ? 5 * S : 0) + s) * 20) }
        }
        e.setRenderPipelineState(render["beast"]!); drawAnimals(e)
        e.setRenderPipelineState(render["person"]!); drawPeople(e, cam.eye, shadow: false); drawHeld(e)
        e.setRenderPipelineState(render["ground"]!); e.setFragmentTexture(course, index: 9); e.setFragmentTexture(contact, index: 10); e.setVertexBuffer(grid, offset: 0, index: 1); e.setVertexTexture(nearH, index: 0); e.setVertexTexture(farH, index: 1); e.setFragmentTexture(nearN, index: 2); e.setFragmentTexture(farN, index: 3)
        if !off.contains("ground") { e.drawIndexedPrimitives(type: .triangle, indexCount: gridCount, indexType: .uint32, indexBuffer: gridIdx, indexBufferOffset: 0, instanceCount: 1, baseVertex: 0, baseInstance: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: ringCount, indexType: .uint32, indexBuffer: ringIdx, indexBufferOffset: 0, instanceCount: 9, baseVertex: 0, baseInstance: 1) }
        e.setRenderPipelineState(render["sky"]!); e.setFragmentTexture(clouds, index: 0); e.setFragmentTexture(galaxy, index: 1); e.setFragmentBytes(&heavens, length: MemoryLayout<Heavens>.stride, index: 2); e.setDepthStencilState(depthSky); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()

        func pass(_ name: String, _ tex: [MTLTexture], _ W: Int, _ H: Int) {
            let k = cb.makeComputeCommandEncoder()!; k.setComputePipelineState(compute[name]!); for (i, t) in tex.enumerated() { k.setTexture(t, index: i) }
            k.setBytes(&F, length: FS, index: 0); k.dispatchThreads(MTLSize(width: W, height: H, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); k.endEncoding()
        }
        if !off.contains("corners") { pass("contact", [depth, ao], ao.width, ao.height) }; pass("applyContact", [color, ao, color2], w, h)

        let wp = MTLRenderPassDescriptor()
        for (j, t) in [color2!, motion!].enumerated() { wp.colorAttachments[j].texture = t; wp.colorAttachments[j].loadAction = .load; wp.colorAttachments[j].storeAction = .store }
        timeStage(wp, "sea")
        let we = cb.makeRenderCommandEncoder(descriptor: wp)!
        we.setRenderPipelineState(render["sea"]!); we.setVertexBytes(&F, length: FS, index: 0); we.setFragmentBytes(&F, length: FS, index: 0); we.setFragmentBytes(&U, length: US, index: 1)
        for (i, t) in [depth!, color!, nearN!, farN!, sky!, shadowMap!].enumerated() { we.setFragmentTexture(t, index: i) }
        if !off.contains("sea") { we.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4) }; we.endEncoding()

        var final: MTLTexture = color2
        if let s = scaler, !off.contains("sharpening") {
            s.colorTexture = color2; s.depthTexture = depth; s.motionTexture = motion; s.outputTexture = smoothOut; s.isDepthReversed = true
            s.jitterOffsetX = -jp.x; s.jitterOffsetY = -jp.y; s.motionVectorScaleX = 1; s.motionVectorScaleY = 1; s.reset = prevPlain == nil; s.preExposure = 1
            s.encode(commandBuffer: cb); final = smoothOut
        }
        if !off.contains("glow") {
        pass("shrink", [final, small[0]], small[0].width, small[0].height)
        MPSImageGaussianBlur(device: dev, sigma: Float(outW) * 0.0012 / 4 * 2).encode(commandBuffer: cb, sourceTexture: small[0], destinationTexture: small[1])
        pass("shrink", [small[1], small[2]], small[2].width, small[2].height)
        MPSImageGaussianBlur(device: dev, sigma: Float(outW) * 0.012 / 16).encode(commandBuffer: cb, sourceTexture: small[2], destinationTexture: small[3])
        }
        let fp = MTLRenderPassDescriptor(); fp.colorAttachments[0].texture = target; fp.colorAttachments[0].loadAction = .dontCare; fp.colorAttachments[0].storeAction = .store
        timeStage(fp, "finish")
        let fe = cb.makeRenderCommandEncoder(descriptor: fp)!
        fe.setRenderPipelineState(render["finish"]!); for (i, t) in [final, small[1], small[3]].enumerated() { fe.setFragmentTexture(t, index: i) }
        fe.setFragmentBytes(&U, length: US, index: 0); fe.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); fe.endEncoding()
        if let present { cb.present(present) }
        let note = record, number = note?.number ?? 0, set = samples, names = stageNames, asked = CACurrentMediaTime()
        cb.addCompletedHandler { [self] b in
            if let err = b.error { print("GPU error: \(err)") }
            let ms = (b.gpuEndTime - b.gpuStartTime) * 1000
            DispatchQueue.main.async { self.worstMs = max(self.worstMs, ms); self.gpuMs = self.gpuMs == 0 ? ms : self.gpuMs * 0.95 + ms * 0.05 }
            if let note {
                let times = Self.resolve(set, names), a = args.contents().assumingMemoryBound(to: UInt32.self); var seen = 0, shadowed = 0
                for k in 0..<Self.views * S { let n = Int(a[k * 5]) * Int(a[k * 5 + 1]) / 3; if k < S || k >= 5 * S { seen += n } else { shadowed += n } }
                let late = (b.gpuStartTime - asked) * 1000; DispatchQueue.main.async { note.finished(number, gpu: ms, delay: late, stages: times, seen: seen / 1000, shadowed: shadowed / 1000) }
            }
            timings.append(ms); if timings.count > 4000 { timings.removeFirst(2000) }
            frames.signal()
        }
        cb.commit()
        prevPlain = plain; prevTime = time; prevEye = cam.eye; frameNo += 1
        record?.mark(.encode)
        if present == nil { cb.waitUntilCompleted(); if profile { for (n, t) in Self.resolve(set, names) { stageMs[n, default: 0] += t } } }
    }
    func cut() { prevPlain = nil }
    func target(_ W: Int, _ H: Int) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: W, height: H, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared; return dev.makeTexture(descriptor: d)!
    }
    /// The colors of a picture, for sharing. Take them before the next frame, and make the file later.
    func pixels(_ t: MTLTexture) -> [Float16] { var a = [Float16](repeating: 0, count: t.width * t.height * 4); t.getBytes(&a, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0); return a }
    func save(_ t: MTLTexture, _ url: URL) {
        var a = [Float16](repeating: 0, count: t.width * t.height * 4); t.getBytes(&a, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        Renderer.writePNG(a.map { Float($0) }, t.width, t.height, url)
    }
}
