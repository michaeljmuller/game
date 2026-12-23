import CoreImage
import Foundation
import ImageIO
import Metal
import MetalPerformanceShaders
import UniformTypeIdentifiers
import simd

struct Uniforms {
    var eye = SIMD4<Float>(), right = SIMD4<Float>(), up = SIMD4<Float>(), fwd = SIMD4<Float>()
    var keyDir = SIMD4<Float>(), keyColor = SIMD4<Float>()
    var lampPos = SIMD4<Float>(), lampColor = SIMD4<Float>(), lampDir = SIMD4<Float>()
    var low = SIMD4<Float>(), mid = SIMD4<Float>(), high = SIMD4<Float>()
    var zenith = SIMD4<Float>(), horizon = SIMD4<Float>(), groundTint = SIMD4<Float>()
    var width: UInt32 = 0, height: UInt32 = 0, sampleBase: UInt32 = 0, sampleCount: UInt32 = 0
    var exposure: Float = 1, peak: Float = 1, bloom: Float = 0.1, aurora: Float = 1
    var contrast: Float = 0.38, day: Float = 0, burn: Float = 0, valley: Float = 0
    var desert: Float = 0, milky: Float = 0, pad0: Float = 0, pad1: Float = 0
}
struct InstanceData { var indexBase: UInt32, vertexBase: UInt32, shade: Float, angle: Float }
struct Placement { var mesh: Int, pos: V3, angle: Float = 0, scale: Float = 1, shade: Float = 0.5, mask: UInt32 = 1 }

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

final class Renderer {
    let dev: MTLDevice, queue: MTLCommandQueue
    private var pipes: [String: MTLComputePipelineState] = [:]
    private var vb: MTLBuffer!, ib: MTLBuffer!, instData: MTLBuffer!
    private var blas: [MTLAccelerationStructure] = [], tlas: MTLAccelerationStructure!

    init() {
        guard let d = MTLCreateSystemDefaultDevice(), d.supportsRaytracing, let q = d.makeCommandQueue() else { fail("This tool needs a Mac with Metal ray tracing.") }
        dev = d; queue = q
        do {
            let url = Bundle.module.url(forResource: "scene", withExtension: "metal", subdirectory: "Shaders")!
            let lib = try dev.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
            for n in ["bakeSky", "trace", "resolve", "grade"] { pipes[n] = try dev.makeComputePipelineState(function: lib.makeFunction(name: n)!) }
        } catch { fail("Shader error: \(error)") }
    }

    private func run(_ body: (MTLCommandBuffer) -> Void) {
        let cb = queue.makeCommandBuffer()!
        body(cb); cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { fail("GPU error: \(e)") }
    }

    private func build(_ d: MTLAccelerationStructureDescriptor) -> MTLAccelerationStructure {
        let s = dev.accelerationStructureSizes(descriptor: d)
        guard let a = dev.makeAccelerationStructure(size: s.accelerationStructureSize),
              let scratch = dev.makeBuffer(length: max(s.buildScratchBufferSize, 16), options: .storageModePrivate) else { fail("Out of GPU memory") }
        run { cb in
            let e = cb.makeAccelerationStructureCommandEncoder()!
            e.build(accelerationStructure: a, descriptor: d, scratchBuffer: scratch, scratchBufferOffset: 0)
            e.endEncoding()
        }
        return a
    }

    func load(meshes: [Mesh], placements: [Placement]) {
        let nv = meshes.reduce(0) { $0 + $1.v.count }, ni = meshes.reduce(0) { $0 + $1.i.count }
        let stride = MemoryLayout<Vertex>.stride
        vb = dev.makeBuffer(length: nv * stride)!; ib = dev.makeBuffer(length: ni * 4)!
        var vo = 0, io = 0, bases: [(Int, Int)] = []
        for m in meshes {
            m.v.withUnsafeBytes { vb.contents().advanced(by: vo * stride).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            m.i.withUnsafeBytes { ib.contents().advanced(by: io * 4).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            bases.append((vo, io))
            let g = MTLAccelerationStructureTriangleGeometryDescriptor()
            g.vertexBuffer = vb; g.vertexBufferOffset = vo * stride; g.vertexStride = stride; g.vertexFormat = .float3
            g.indexBuffer = ib; g.indexBufferOffset = io * 4; g.indexType = .uint32; g.triangleCount = m.i.count / 3; g.opaque = true
            let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]
            blas.append(build(d))
            vo += m.v.count; io += m.i.count
        }
        let idescs = placements.map { p -> MTLAccelerationStructureInstanceDescriptor in
            var d = MTLAccelerationStructureInstanceDescriptor()
            let c = cosf(p.angle) * p.scale, s = sinf(p.angle) * p.scale
            d.transformationMatrix.columns.0 = MTLPackedFloat3Make(c, 0, -s)
            d.transformationMatrix.columns.1 = MTLPackedFloat3Make(0, p.scale, 0)
            d.transformationMatrix.columns.2 = MTLPackedFloat3Make(s, 0, c)
            d.transformationMatrix.columns.3 = MTLPackedFloat3Make(p.pos.x, p.pos.y, p.pos.z)
            d.mask = p.mask; d.accelerationStructureIndex = UInt32(p.mesh); d.options = .opaque
            return d
        }
        let data = placements.map { InstanceData(indexBase: UInt32(bases[$0.mesh].1), vertexBase: UInt32(bases[$0.mesh].0), shade: $0.shade, angle: $0.angle) }
        instData = dev.makeBuffer(bytes: data, length: data.count * MemoryLayout<InstanceData>.stride)!
        let t = MTLInstanceAccelerationStructureDescriptor()
        t.instancedAccelerationStructures = blas; t.instanceCount = idescs.count
        t.instanceDescriptorBuffer = dev.makeBuffer(bytes: idescs, length: idescs.count * MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride)!
        tlas = build(t)
        print("  \(ni / 3 / 1_000_000)M unique triangles, \(placements.count) placed objects")
    }

    private func texture(_ w: Int, _ h: Int, _ f: MTLPixelFormat, mips: Bool = false, shared: Bool = false) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: mips)
        d.usage = [.shaderRead, .shaderWrite]; d.storageMode = shared ? .shared : .private
        return dev.makeTexture(descriptor: d)!
    }
    private func compute(_ cb: MTLCommandBuffer, _ name: String, _ w: Int, _ h: Int, _ set: (MTLComputeCommandEncoder) -> Void) {
        let e = cb.makeComputeCommandEncoder()!
        e.setComputePipelineState(pipes[name]!); set(e)
        e.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        e.endEncoding()
    }

    /// Returns seconds spent tracing. Writes a wide-color PNG and an HDR HEIC.
    func render(_ base: Uniforms, w: Int, h: Int, spp: Int, to url: URL) -> Double {
        var u = base; u.width = UInt32(w); u.height = UInt32(h); u.right.w = Float(w) / Float(h)
        let size = MemoryLayout<Uniforms>.stride
        let sky = texture(8192, 2048, .rgba16Float, mips: true)
        for strip in stride(from: 0, to: 2048, by: 256) {
            u.sampleBase = UInt32(strip)
            run { cb in compute(cb, "bakeSky", 8192, 256) { $0.setTexture(sky, index: 0); $0.setBytes(&u, length: size, index: 0) } }
        }
        run { cb in
            let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: sky); b.endEncoding()
        }
        let acc = texture(w, h, .rgba32Float), lin = texture(w, h, .rgba16Float)
        let start = Date(), step = 4
        for s in stride(from: 0, to: spp, by: step) {
            u.sampleBase = UInt32(s); u.sampleCount = UInt32(step)
            run { cb in
                compute(cb, "trace", w, h) { e in
                    e.setTexture(acc, index: 0); e.setTexture(sky, index: 1); e.setBytes(&u, length: size, index: 0)
                    e.setBuffer(vb, offset: 0, index: 1); e.setBuffer(ib, offset: 0, index: 2); e.setBuffer(instData, offset: 0, index: 3)
                    e.setAccelerationStructure(tlas, bufferIndex: 4); e.useResources(blas, usage: .read)
                }
            }
        }
        let secs = Date().timeIntervalSince(start)
        let blur = [0.0012, 0.006, 0.03].map { s -> MTLTexture in
            let t = texture(w, h, .rgba16Float)
            run { cb in
                if s == 0.0012 { compute(cb, "resolve", w, h) { $0.setTexture(acc, index: 0); $0.setTexture(lin, index: 1) } }
                let k = MPSImageGaussianBlur(device: dev, sigma: Float(s) * Float(w)); k.edgeMode = .clamp
                k.encode(commandBuffer: cb, sourceTexture: lin, destinationTexture: t)
            }
            return t
        }
        for (peak, hdr) in [(Float(1), false), (Float(5), true)] {
            u.peak = peak
            let out = texture(w, h, .rgba32Float, shared: true)
            run { cb in compute(cb, "grade", w, h) { e in
                for (i, t) in ([lin] + blur + [out]).enumerated() { e.setTexture(t, index: i) }
                e.setBytes(&u, length: size, index: 0)
            } }
            var px = [Float](repeating: 0, count: w * h * 4)
            out.getBytes(&px, bytesPerRow: w * 16, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            hdr ? Renderer.writeHDR(px, w, h, url.appendingPathExtension("heic")) : Renderer.writePNG(px, w, h, url.appendingPathExtension("png"))
        }
        return secs
    }

    /// A picture for sharing, with 8 bits for each color.
    static func pngData(_ px: [Float16], _ w: Int, _ h: Int) -> Data? {
        var o = [UInt8](repeating: 255, count: w * h * 4); let table = (0...4095).map { i -> UInt8 in let c = Float(i) / 4095; return UInt8((c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055) * 255 + 0.5) }
        // The dark end of the table is too coarse, so it is worked out there.
        for i in 0..<(w * h * 4) where i % 4 != 3 { let c = min(max(Float(px[i]), 0), 1); o[i] = c < 0.05 ? UInt8((c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055) * 255 + 0.5) : table[Int(c * 4095)] }
        let out = NSMutableData(), info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let from = CGDataProvider(data: Data(o) as CFData), let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: info, provider: from, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, nil); return CGImageDestinationFinalize(dst) ? out as Data : nil
    }
    static func writePNG(_ px: [Float], _ w: Int, _ h: Int, _ url: URL) {
        var o = [UInt16](repeating: 0, count: w * h * 4), clipped = 0
        for i in 0..<(w * h * 4) {
            if i % 4 == 3 { o[i] = 65535; continue }
            let c = min(max(px[i], 0), 1); if px[i] >= 0.999 { clipped += 1 }
            o[i] = UInt16((c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055) * 65535)
        }
        let data = o.withUnsafeBytes { Data($0) }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        guard let img = CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                bitmapInfo: info, provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { fail("Cannot write \(url.path)") }
        CGImageDestinationAddImage(dst, img, nil)
        if !CGImageDestinationFinalize(dst) { fail("Cannot write \(url.path)") }
        print(String(format: "  standard: %.3f%% of color values at maximum", Double(clipped) / Double(w * h * 3) * 100))
    }
    static func writeHDR(_ px: [Float], _ w: Int, _ h: Int, _ url: URL) {
        var top: Float = 0, over = 0
        for i in 0..<(w * h) { let m = max(px[i * 4], px[i * 4 + 1], px[i * 4 + 2]); top = max(top, m); if m > 1 { over += 1 } }
        let img = CIImage(bitmapData: px.withUnsafeBytes { Data($0) }, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf,
                          colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!)
        do {
            try CIContext().writeHEIF10Representation(of: img, to: url, colorSpace: CGColorSpace(name: CGColorSpace.displayP3_PQ)!,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.95])
        } catch { fail("Cannot write HDR image: \(error)") }
        print(String(format: "  HDR: peak %.2fx standard white, %.2f%% of pixels above it", top, Double(over) / Double(w * h) * 100))
    }
}
