import RealityKit
import Metal
import simd

/// Bloom + aerial haze + light grade, run from ARView's post-process callback.
/// RealityKit has no public bloom or fog, so this is a small compute pipeline.
/// Runs on the render thread; the class is deliberately not main-actor isolated.
nonisolated final class PostFX: @unchecked Sendable {
    struct Params { var hazeDensity: SIMD4<Float>; var misc: SIMD4<Float>; var misc2: SIMD4<Float> }

    var hazeColor = SIMD3<Float>(1.0, 0.82, 0.62)
    var fogDensity: Float = 0.0022
    var bloomStrength: Float = 0.9
    var threshold: Float = 0.62
    var enabled = true
    private(set) var failed = false

    private var bright: MTLComputePipelineState?, down2: MTLComputePipelineState?
    private var blur: MTLComputePipelineState?, composite: MTLComputePipelineState?
    private var quarterA: MTLTexture?, quarterB: MTLTexture?, sixteenthA: MTLTexture?, sixteenthB: MTLTexture?
    private var sizeKey = ""
    private(set) var frames = 0

    @MainActor func attach(to view: ARView) {
        var cb = ARView.RenderCallbacks()
        cb.prepareWithDevice = { @Sendable [self] device in self.prepare(device) }
        cb.postProcess = { @Sendable [self] ctx in self.encode(ctx) }
        view.renderCallbacks = cb
    }

    func prepare(_ device: MTLDevice) {
        guard let lib = device.makeDefaultLibrary() else { failed = true; return }
        func pipe(_ n: String) -> MTLComputePipelineState? {
            guard let f = lib.makeFunction(name: n) else { return nil }
            return try? device.makeComputePipelineState(function: f)
        }
        bright = pipe("bright_down"); down2 = pipe("down2"); blur = pipe("blur"); composite = pipe("composite")
        failed = bright == nil || down2 == nil || blur == nil || composite == nil
    }

    private func tex(_ device: MTLDevice, _ w: Int, _ h: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
        return device.makeTexture(descriptor: d)
    }

    private func grid(_ enc: MTLComputeCommandEncoder, _ pipe: MTLComputePipelineState, _ w: Int, _ h: Int) {
        enc.setComputePipelineState(pipe)
        enc.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }

    func encode(_ ctx: ARView.PostProcessContext) {
        let src = ctx.sourceColorTexture, dst = ctx.targetColorTexture
        frames += 1
        guard enabled, !failed, let bright, let down2, let blur, let composite,
              dst.usage.contains(.shaderWrite) else {
            if let b = ctx.commandBuffer.makeBlitCommandEncoder(), src.pixelFormat == dst.pixelFormat {
                b.copy(from: src, to: dst); b.endEncoding()
            }
            return
        }
        let w = src.width, h = src.height
        let key = "\(w)x\(h)"
        if key != sizeKey {
            sizeKey = key
            quarterA = tex(ctx.device, w / 4, h / 4); quarterB = tex(ctx.device, w / 4, h / 4)
            sixteenthA = tex(ctx.device, w / 16, h / 16); sixteenthB = tex(ctx.device, w / 16, h / 16)
        }
        guard let qa = quarterA, let qb = quarterB, let sa = sixteenthA, let sb = sixteenthB,
              let enc = ctx.commandBuffer.makeComputeCommandEncoder() else { return }
        var p = Params(hazeDensity: SIMD4(hazeColor, fogDensity),
                       misc: SIMD4(bloomStrength, threshold, ctx.projection[2][2], ctx.projection[3][2]),
                       misc2: SIMD4(Float(ctx.time), 0.35, 1.12, 0))
        enc.setBytes(&p, length: MemoryLayout<Params>.size, index: 0)
        enc.setTexture(src, index: 0); enc.setTexture(qa, index: 1); grid(enc, bright, qa.width, qa.height)
        // blur quarter-res: H then V
        p.misc2.w = 0; enc.setBytes(&p, length: MemoryLayout<Params>.size, index: 0)
        enc.setTexture(qa, index: 0); enc.setTexture(qb, index: 1); grid(enc, blur, qb.width, qb.height)
        p.misc2.w = 1; enc.setBytes(&p, length: MemoryLayout<Params>.size, index: 0)
        enc.setTexture(qb, index: 0); enc.setTexture(qa, index: 1); grid(enc, blur, qa.width, qa.height)
        // wide glow at 1/16
        enc.setTexture(qa, index: 0); enc.setTexture(sa, index: 1); grid(enc, down2, sa.width, sa.height)
        p.misc2.w = 0; enc.setBytes(&p, length: MemoryLayout<Params>.size, index: 0)
        enc.setTexture(sa, index: 0); enc.setTexture(sb, index: 1); grid(enc, blur, sb.width, sb.height)
        p.misc2.w = 1; enc.setBytes(&p, length: MemoryLayout<Params>.size, index: 0)
        enc.setTexture(sb, index: 0); enc.setTexture(sa, index: 1); grid(enc, blur, sa.width, sa.height)
        // composite
        enc.setTexture(src, index: 0); enc.setTexture(ctx.sourceDepthTexture, index: 1)
        enc.setTexture(qa, index: 2); enc.setTexture(sa, index: 3); enc.setTexture(dst, index: 4)
        grid(enc, composite, dst.width, dst.height)
        enc.endEncoding()
    }
}
