import MetalKit
import MetalPerformanceShaders
import OneShotUI

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

/// Shared GPU renderer. The host supplies drawing commands and colour resolution.
@MainActor
public final class MetalRenderer: NSObject, MTKViewDelegate {
    private var frameStatistics = FrameStatistics()
    public let device: any MTLDevice
    let queue: any MTLCommandQueue
    let pipeline: any MTLRenderPipelineState
    let glowPipeline: any MTLRenderPipelineState
    let circlePipeline: any MTLRenderPipelineState
    let radialPipeline: any MTLRenderPipelineState
    let roundedPipeline: any MTLRenderPipelineState
    let backdropPipeline: any MTLRenderPipelineState
    let copyPipeline: any MTLRenderPipelineState
    let white: any MTLTexture
    let glyphs: MetalTextTextures
    public var textRasterizationCount: Int { glyphs.rasterizationCount }
    /// Zero preserves the direct-rendering path. The host owns material policy.
    public var backdropBlurRadius: Double = 0 {
        didSet {
            if !backdropBlurRadius.isFinite || backdropBlurRadius <= 0 {
                backdrop.releaseTextures()
                backdrop.releaseKernels()
            }
        }
    }
    public let supportsBackdropBlur: Bool
    /// Successful backdrop composites in the most recent encode.
    public internal(set) var backdropPassCount = 0
    /// Cumulative scene and crop texture allocations; cached pixels are never reused.
    public var backdropTextureAllocationCount: Int { backdrop.allocationCount }
    /// Payload bytes retained by this renderer's scene/crop caches. Submitted
    /// command buffers may retain evicted textures until their GPU work ends.
    public var backdropCachedTextureBytes: Int { backdrop.cachedBytes }
    let backdrop: MetalBackdropTextures
    var images: MetalImageTextures
    var drawingLayers = MetalDrawingLayerCache()
    var drawingLayerDepth = 0
    /// Cumulative successful local prepasses / target allocations. Warm layers
    /// perform neither a child encode nor text rasterization.
    public var drawingLayerRenderCount: Int { drawingLayers.renders }
    public var drawingLayerAllocationCount: Int { drawingLayers.allocations }
    public var drawingLayerTextRasterizationCount: Int { drawingLayers.textRasterizations }
    public var drawingLayerRejectedCount: Int { drawingLayers.rejections }
    public var drawingLayerCachedTextureBytes: Int { drawingLayers.cachedBytes }
    public var drawingLayerCachedTextureCount: Int { drawingLayers.entries.count }
    /// Evicted textures may remain retained by submitted Metal work.
    public func releaseDrawingLayerTextures() {
        drawingLayers.entries.removeAll()
        drawingLayers.endFrame()
    }
    public var commands: [DrawCommand] = []
    public var beforeDraw: (() -> Void)?
    public var onFrameSubmitted: ((_ time: Double, _ cpuDuration: Double) -> Void)?
    public var onFramePresented: (@Sendable (Double) -> Void)?
    public var onFirstFramePresented: (@Sendable () -> Void)?
    let resolveInk: @MainActor (Ink) -> Ink

    public init(device: any MTLDevice, resolveInk: @escaping @MainActor (Ink) -> Ink = { $0 }) throws {
        self.resolveInk = resolveInk
        self.device = device
        supportsBackdropBlur = MPSSupportsMTLDevice(device)
        let shared = try MetalPipelines.shared(for: device)
        queue = shared.queue
        pipeline = shared.pipeline
        glowPipeline = shared.glowPipeline
        roundedPipeline = shared.roundedPipeline
        white = shared.white
        circlePipeline = shared.circlePipeline
        radialPipeline = shared.radialPipeline
        backdropPipeline = shared.backdropPipeline
        copyPipeline = shared.copyPipeline
        glyphs = MetalTextTextures(device: device, resolveInk: resolveInk)
        backdrop = MetalBackdropTextures(device: device)
        images = MetalImageTextures(device: device)
        super.init()
    }
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        #if os(macOS)
            if view.isPaused && view.enableSetNeedsDisplay { view.needsDisplay = true }
        #endif
    }
    public static func updateDrawableSize(for view: MTKView) {
        // Account for parent transforms when the host disables automatic drawable sizing.
        if let window = view.window, view.bounds.width > 0, view.bounds.height > 0 {
            let points = view.convert(view.bounds, to: nil).size
            #if os(iOS)
                let backingScale = window.screen.scale
            #else
                let backingScale = window.backingScaleFactor
            #endif
            let pixels = CGSize(
                width: ceil(points.width * backingScale), height: ceil(points.height * backingScale)
            )
            if view.drawableSize != pixels { view.drawableSize = pixels }
        }
    }

    public func draw(in view: MTKView) {
        let began = ProcessInfo.processInfo.systemUptime
        beforeDraw?()
        let preparationDuration = ProcessInfo.processInfo.systemUptime - began
        Self.updateDrawableSize(for: view)
        guard view.bounds.width > 0, view.bounds.height > 0,
            let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable
        else { return }
        submit(
            descriptor, drawable: drawable, size: view.bounds.size,
            preparationDuration: preparationDuration
        ) { command in
            command.present(drawable)
            command.commit()
        }
    }

    #if os(macOS)
        /// A Metal display link already acquired this drawable. This path is
        /// for color-only surfaces and does no drawable acquisition on the UI thread.
        public func draw(in view: MTKView, using drawable: any CAMetalDrawable) {
            let began = ProcessInfo.processInfo.systemUptime
            beforeDraw?()
            let descriptor = MTLRenderPassDescriptor()
            let attachment = descriptor.colorAttachments[0]!
            attachment.texture = drawable.texture
            attachment.clearColor = view.clearColor
            attachment.loadAction = .clear
            attachment.storeAction = .store
            submit(
                descriptor, drawable: drawable, size: view.bounds.size,
                preparationDuration: ProcessInfo.processInfo.systemUptime - began
            ) { command in
                command.commit()
                drawable.present()
            }
        }
    #endif

    private func submit(
        _ descriptor: MTLRenderPassDescriptor, drawable: any CAMetalDrawable, size: CGSize,
        preparationDuration: Double, present: (any MTLCommandBuffer) -> Void
    ) {
        guard let command = queue.makeCommandBuffer() else { return }
        let encodingBegan = ProcessInfo.processInfo.systemUptime
        guard
            encode(
                descriptor: descriptor, command: command, logicalSize: size,
                pixelSize: CGSize(width: drawable.texture.width, height: drawable.texture.height))
        else { return }
        // The simulator SDK omits drawable presentation handlers. Do not report
        // command completion as actual on-screen presentation timing.
        #if !targetEnvironment(simulator)
            if let onFramePresented {
                // Timestamp delivery on the same clock as other launch stages.
                // GPU presentedTime has a different time base after system sleep.
                drawable.addPresentedHandler { _ in
                    onFramePresented(ProcessInfo.processInfo.systemUptime)
                }
            }
            if let first = onFirstFramePresented {
                onFirstFramePresented = nil
                drawable.addPresentedHandler { _ in first() }
            }
        #endif
        present(command)
        let submitted = ProcessInfo.processInfo.systemUptime
        let cpuDuration = preparationDuration + submitted - encodingBegan
        frameStatistics.record(at: submitted, cpuDuration: cpuDuration)
        onFrameSubmitted?(submitted, cpuDuration)
    }
    public func counterLabel(at time: Double) -> String {
        frameStatistics.refresh(at: time)
        return "UI · " + frameStatistics.label
    }
    /// Image export uses exactly the same display list and GPU encoder as the window.
    public func image(size: CGSize, scale: Double = 2) throws -> CGImage {
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        guard scale.isFinite, scale > 0, pixelWidth.isFinite, pixelHeight.isFinite, pixelWidth >= 1, pixelHeight >= 1,
            pixelWidth <= 16384, pixelHeight <= 16384
        else { throw RenderError.invalidImageSize }
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.storageMode = .shared
        td.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: td), let command = queue.makeCommandBuffer() else {
            throw RenderError.unavailable
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard
            encode(
                descriptor: pass, command: command, logicalSize: size, pixelSize: CGSize(width: width, height: height))
        else { throw RenderError.unavailable }
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw RenderError.unavailable }
        return image
    }
    /// Hosts acknowledge image readiness only after a texture exists. Retained
    /// pixels may be prepared again after an offscreen owner is evicted.
    public func hasPreparedImage(_ key: String) -> Bool { images.hasPreparedImage(key) }
    public func prepareImage(_ pixels: ImagePreviewPixels, key: String) { images.prepareImage(pixels, key: key) }
    public func copyPreparedImages(from source: MetalRenderer) {
        for (key, pixels) in source.images.preparedPixels { prepareImage(pixels, key: key) }
    }
    public func retainPreparedImages(in commands: [DrawCommand]) { images.retainPreparedImages(in: commands) }
    func resolved(_ ink: Ink) -> Ink {
        resolveInk(ink)
    }
    public enum RenderError: Error { case unavailable, invalidImageSize }
}
