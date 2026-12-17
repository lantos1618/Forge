import Metal
import MetalPerformanceShaders
import OneShotUI

/// Scene and crop textures plus blur kernels for backdrop materials. Only
/// allocations are cached; every frame copies fresh scene pixels.
@MainActor final class MetalBackdropTextures {
    private struct Key: Hashable { let width, height: Int }
    struct Crop {
        let original, blurred: any MTLTexture
        var used: UInt64
        var bytes: Int { original.width * original.height * 4 + blurred.width * blurred.height * 4 }
    }
    private let device: any MTLDevice
    private var scene: (any MTLTexture)?
    private var crops: [Key: Crop] = [:]
    private var kernels: [Float: MPSImageGaussianBlur] = [:]
    private var use: UInt64 = 0
    /// Cumulative scene and crop texture allocations.
    private(set) var allocationCount = 0
    var cachedBytes: Int { (scene.map { $0.width * $0.height * 4 } ?? 0) + crops.values.reduce(0) { $0 + $1.bytes } }
    init(device: any MTLDevice) { self.device = device }
    func releaseKernels() { kernels.removeAll() }
    private func makeTexture(width: Int, height: Int, usage: MTLTextureUsage) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = usage
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        allocationCount += 1
        return texture
    }
    func sceneTexture(width: Int, height: Int) -> (any MTLTexture)? {
        if let texture = scene, texture.width == width, texture.height == height { return texture }
        guard let texture = makeTexture(width: width, height: height, usage: [.renderTarget, .shaderRead]) else {
            return nil
        }
        scene = texture
        return texture
    }
    func releaseTextures() {
        scene = nil
        crops.removeAll()
    }
    func cropTextures(width: Int, height: Int) -> Crop? {
        let key = Key(width: width, height: height)
        use &+= 1
        if var cached = crops[key] {
            cached.used = use
            crops[key] = cached
            return cached
        }
        let budget = 32 * 1024 * 1024
        let required = width * height * 8
        // Bound both entry count and payload bytes before allocating. One
        // current oversized crop is allowed, with every other crop evicted.
        while !crops.isEmpty && (crops.count >= 4 || crops.values.reduce(0, { $0 + $1.bytes }) + required > budget) {
            guard let oldest = crops.min(by: { $0.value.used < $1.value.used })?.key else { break }
            crops.removeValue(forKey: oldest)
        }
        guard let original = makeTexture(width: width, height: height, usage: .shaderRead),
            let blurred = makeTexture(width: width, height: height, usage: [.shaderRead, .shaderWrite])
        else { return nil }
        // Bounded per-surface allocation cache. Command buffers retain resources
        // evicted while earlier frames are still running on the shared queue.
        let crop = Crop(original: original, blurred: blurred, used: use)
        crops[key] = crop
        return crop
    }
    func blurKernel(sigma: Float) -> MPSImageGaussianBlur {
        if let kernel = kernels[sigma] { return kernel }
        let kernel = MPSImageGaussianBlur(device: device, sigma: sigma)
        kernel.edgeMode = .clamp
        if kernels.count >= 8, let key = kernels.keys.first { kernels.removeValue(forKey: key) }
        kernels[sigma] = kernel
        return kernel
    }
}

extension MetalRenderer {
    /// A framebuffer-only drawable never becomes a sampled texture. Frames
    /// without an enabled, visible marker retain the original single pass.
    func needsBackdropScene(
        loadAction: MTLLoadAction, viewport: Rect, logicalSize: CGSize, pixelWidth: Int, pixelHeight: Int
    ) -> Bool {
        var markerClips = DisplayClipStack(viewport: viewport)
        return supportsBackdropBlur && backdropBlurRadius.isFinite && backdropBlurRadius > 0 && loadAction != .load
            && commands.contains { draw in
                markerClips.consume(draw)
                if case .backdrop(let rect, let radius, let opacity) = draw {
                    guard
                        let plan = UIBackdropLayout(
                            rect: rect, cornerRadius: radius, opacity: opacity, blurRadius: backdropBlurRadius,
                            logicalWidth: Double(logicalSize.width), logicalHeight: Double(logicalSize.height),
                            pixelWidth: pixelWidth, pixelHeight: pixelHeight, clip: markerClips.current)
                    else { return false }
                    return [plan.rect.x, plan.rect.y, plan.rect.width, plan.rect.height, plan.cornerRadius].allSatisfy({
                        Float($0).isFinite
                    })
                }
                return false
            }
    }
    /// Blurs the scene behind `rect` and composites it in place. Returns false
    /// only when the scene encoder cannot resume; a skipped backdrop is true.
    func compositeBackdrop(
        _ rect: Rect, radius: Double, opacity: Double, scene: any MTLTexture, command: any MTLCommandBuffer,
        logicalSize: CGSize, pass: MetalPass
    ) -> Bool {
        guard
            let plan = UIBackdropLayout(
                rect: rect, cornerRadius: radius, opacity: opacity, blurRadius: backdropBlurRadius,
                logicalWidth: Double(logicalSize.width), logicalHeight: Double(logicalSize.height),
                pixelWidth: pass.pixelWidth, pixelHeight: pass.pixelHeight, clip: pass.clip),
            [plan.rect.x, plan.rect.y, plan.rect.width, plan.rect.height, plan.cornerRadius].allSatisfy({
                Float($0).isFinite
            }),
            let crop = backdrop.cropTextures(width: plan.cropWidth, height: plan.cropHeight)
        else { return true }
        pass.encoder.endEncoding()
        guard let blit = command.makeBlitCommandEncoder() else {
            return resumeSceneEncoding(scene, command: command, pass: pass)
        }
        // Copy the entire bucket every frame, including the halo. A
        // later popup snapshots the scene after earlier composites.
        blit.copy(
            from: scene, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: plan.cropX, y: plan.cropY, z: 0),
            sourceSize: MTLSize(width: plan.cropWidth, height: plan.cropHeight, depth: 1),
            to: crop.original, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        backdrop.blurKernel(sigma: Float(plan.sigma)).encode(
            commandBuffer: command, sourceTexture: crop.original, destinationTexture: crop.blurred)
        guard resumeSceneEncoding(scene, command: command, pass: pass) else { return false }
        var bounds = SIMD4<Float>(Float(rect.x), Float(rect.y), Float(rect.width), Float(rect.height))
        var style = SIMD4<Float>(Float(plan.cornerRadius), Float(plan.opacity), 0, 0)
        var cropBounds = SIMD4<Float>(
            Float(plan.cropX), Float(plan.cropY), Float(plan.cropWidth), Float(plan.cropHeight))
        pass.encoder.setRenderPipelineState(backdropPipeline)
        pass.encoder.setFragmentBytes(&bounds, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        pass.encoder.setFragmentBytes(&style, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        pass.encoder.setFragmentBytes(&cropBounds, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
        pass.encoder.setFragmentTexture(crop.blurred, index: 1)
        rawQuad(rect.clipped(to: pass.clip), texture: crop.original, encoder: pass.encoder)
        pass.encoder.setRenderPipelineState(pipeline)
        backdropPassCount += 1
        return true
    }
    private func resumeSceneEncoding(_ scene: any MTLTexture, command: any MTLCommandBuffer, pass: MetalPass) -> Bool {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = scene
        descriptor.colorAttachments[0].loadAction = .load
        descriptor.colorAttachments[0].storeAction = .store
        guard let resumed = command.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        pass.encoder = resumed
        pass.restore(pipeline)
        return true
    }
}
