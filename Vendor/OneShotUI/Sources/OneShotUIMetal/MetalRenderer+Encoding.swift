import CoreText
import Metal
import OneShotUI

/// The clip stack and encoder for one encode. A backdrop composite ends the
/// encoder and resumes on the scene texture, so draws read `encoder` here.
@MainActor final class MetalPass {
    var encoder: any MTLRenderCommandEncoder
    var size: SIMD2<Float>
    let scale, verticalScale: Double
    let pixelWidth, pixelHeight: Int
    private var clips: [Rect]
    private var roundedClips: [(Rect, Double)?] = [nil]
    var clip: Rect { clips.last! }
    init(encoder: any MTLRenderCommandEncoder, logicalSize: CGSize, pixelWidth: Int, pixelHeight: Int) {
        self.encoder = encoder
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        size = SIMD2<Float>(Float(logicalSize.width), Float(logicalSize.height))
        scale = Double(pixelWidth) / Double(logicalSize.width)
        verticalScale = Double(pixelHeight) / Double(logicalSize.height)
        clips = [Rect(0, 0, Double(logicalSize.width), Double(logicalSize.height))]
    }
    func updateRoundedClips() {
        let active = roundedClips.compactMap { $0 }
        let values = active.flatMap { rect, radius in
            [
                SIMD4<Float>(Float(rect.x), Float(rect.y), Float(rect.width), Float(rect.height)),
                SIMD4<Float>(Float(radius), 0, 0, 0),
            ]
        }
        var count = UInt32(active.count)
        encoder.setFragmentBytes(
            values.isEmpty ? [SIMD4<Float>.zero] : values,
            length: max(1, values.count) * MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentBytes(&count, length: MemoryLayout<UInt32>.stride, index: 2)
    }
    func pushClip(_ rect: Rect, radius: Double?) {
        let p = clips.last!
        let x = max(p.x, rect.x)
        let y = max(p.y, rect.y)
        let clipped = Rect(
            x, y, max(0, min(p.x + p.width, rect.x + rect.width) - x),
            max(0, min(p.y + p.height, rect.y + rect.height) - y))
        clips.append(clipped)
        roundedClips.append(radius.map { (rect, min(max(0, $0), min(rect.width, rect.height) / 2)) })
        updateRoundedClips()
    }
    func scissor(_ rect: Rect) {
        guard [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) else {
            encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: 0, height: 0))
            return
        }
        func edge(_ value: Double, _ scale: Double, _ limit: Int, up: Bool) -> Int {
            let value = min(Double(limit), max(0, value * scale))
            return Int(up ? ceil(value) : floor(value))
        }
        let x = edge(rect.x, scale, pixelWidth, up: false)
        let y = edge(rect.y, verticalScale, pixelHeight, up: false)
        let right = edge(rect.x + max(0, rect.width), scale, pixelWidth, up: true)
        let bottom = edge(rect.y + max(0, rect.height), verticalScale, pixelHeight, up: true)
        encoder.setScissorRect(
            MTLScissorRect(
                x: x, y: y, width: rect.width > 0 ? max(0, right - x) : 0,
                height: rect.height > 0 ? max(0, bottom - y) : 0))
    }
    func popClip() {
        if clips.count > 1 {
            clips.removeLast()
            roundedClips.removeLast()
            updateRoundedClips()
        }
    }
    func restore(_ pipeline: any MTLRenderPipelineState) {
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
        updateRoundedClips()
        scissor(clip)
    }
}

extension MetalRenderer {
    func encode(
        descriptor: MTLRenderPassDescriptor, command: any MTLCommandBuffer, logicalSize: CGSize, pixelSize: CGSize
    ) -> Bool {
        backdropPassCount = 0
        guard logicalSize.width.isFinite, logicalSize.height.isFinite, logicalSize.width > 0, logicalSize.height > 0,
            pixelSize.width.isFinite, pixelSize.height.isFinite, pixelSize.width >= 1, pixelSize.height >= 1,
            pixelSize.width <= 16384, pixelSize.height <= 16384
        else {
            backdrop.releaseTextures()
            return false
        }
        let pixelWidth = Int(pixelSize.width)
        let pixelHeight = Int(pixelSize.height)
        let viewport = Rect(0, 0, Double(logicalSize.width), Double(logicalSize.height))
        if drawingLayerDepth == 0 {
            drawingLayers.beginFrame()
            guard let inspection = UIDrawingLayer.inspect(commands) else {
                drawingLayers.rejections += 1
                return false
            }
            if inspection.layerCount > 0 {
                guard let palette = UIDrawingLayer.paletteFingerprint(resolveInk: { self.resolved($0) }) else {
                    drawingLayers.rejections += 1
                    return false
                }
                drawingLayers.palette = palette
            }
        }
        defer { if drawingLayerDepth == 0 { drawingLayers.endFrame() } }
        // All child encoders end before the parent encoder starts. The same
        // command buffer orders private target writes before sampled quads.
        let preparedLayers = prepareDrawingLayers(
            command: command, viewport: viewport, scaleX: Double(pixelWidth) / Double(logicalSize.width),
            scaleY: Double(pixelHeight) / Double(logicalSize.height))
        // An outer target is reusable only if every visible nested surface was
        // prepared. Root frames may still draw their other independent layers.
        guard preparedLayers || drawingLayerDepth == 0 else { return false }
        var composedLayers = true
        let needsScene = needsBackdropScene(
            loadAction: descriptor.colorAttachments[0].loadAction, viewport: viewport, logicalSize: logicalSize,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        if !needsScene { backdrop.releaseTextures() }
        let scene = needsScene ? backdrop.sceneTexture(width: pixelWidth, height: pixelHeight) : nil
        if scene == nil { backdrop.releaseTextures() }
        let renderPass: MTLRenderPassDescriptor
        if let scene {
            renderPass = MTLRenderPassDescriptor()
            renderPass.colorAttachments[0].texture = scene
            renderPass.colorAttachments[0].loadAction = descriptor.colorAttachments[0].loadAction
            renderPass.colorAttachments[0].clearColor = descriptor.colorAttachments[0].clearColor
            renderPass.colorAttachments[0].storeAction = .store
        } else {
            renderPass = descriptor
        }
        guard let encoder = command.makeRenderCommandEncoder(descriptor: renderPass) else { return false }
        glyphs.beginFrame()
        let pass = MetalPass(
            encoder: encoder, logicalSize: logicalSize, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        let scale = pass.scale
        let verticalScale = pass.verticalScale
        func textQuad(x: Double, y: Double, ink: Ink, texture: any MTLTexture) {
            // Core Text has already antialiased these pixels. Fractional quad
            // origins filter them a second time; preserve a 1:1 texel mapping,
            // including when drawable rounding makes the axis scales differ.
            let rect = Rect(
                (x * scale).rounded() / scale, (y * verticalScale).rounded() / verticalScale,
                Double(texture.width) / scale, Double(texture.height) / verticalScale)
            quad(rect, ink: ink, texture: texture, encoder: pass.encoder)
        }
        pass.restore(pipeline)
        for draw in commands {
            switch draw {
            case .clip(let rect):
                pass.pushClip(rect, radius: nil)
                pass.scissor(pass.clip)
            case .clipRounded(let rect, let radius):
                pass.pushClip(rect, radius: radius)
                pass.scissor(pass.clip)
            case .unclip:
                pass.popClip()
                pass.scissor(pass.clip)
            case .backdrop(let rect, let radius, let opacity):
                guard let scene else { continue }
                guard
                    compositeBackdrop(
                        rect, radius: radius, opacity: opacity, scene: scene, command: command,
                        logicalSize: logicalSize, pass: pass)
                else { return false }
            case .layer(let layer):
                guard let plan = layer.rasterPlan(scaleX: scale, scaleY: verticalScale) else {
                    composedLayers = false
                    continue
                }
                guard plan.isVisible(in: pass.clip) else { continue }
                guard let key = drawingLayerKey(layer, plan: plan), let texture = drawingLayers.pins[key] else {
                    composedLayers = false
                    continue
                }
                // Local colors/alpha were resolved in the prepass. Composite
                // premultiplied group alpha exactly once, without theme tint.
                rawQuad(
                    layer.destination, texture: texture, encoder: pass.encoder, rotation: layer.rotation,
                    opacity: plan.opacity)
            case .fill(let rect, let color): quad(rect, ink: color, texture: white, encoder: pass.encoder)
            case .linearGradient(let rect, let from, let to, let stops):
                linearGradient(rect, from: from, to: to, stops: stops, clip: pass.clip, encoder: pass.encoder)
            case .radialGradient(let rect, let from, let r0, let to, let r1, let stops):
                radialGradient(
                    rect, from: from, fromRadius: r0, to: to, toRadius: r1, stops: stops, clip: pass.clip,
                    encoder: pass.encoder)
            case .marks(let marks, let shape, let color):
                batchMarks(marks, shape: shape, ink: color, clip: pass.clip, encoder: pass.encoder)
            case .ellipse(let rect, let color): ellipse(rect, ink: color, encoder: pass.encoder)
            case .rounded(let rect, let radius, let color):
                rounded(rect, radius: radius, ink: color, encoder: pass.encoder)
            case .roundedStroke(let rect, let radius, let width, let ink):
                roundedStroke(rect, radius: radius, width: width, ink: ink, encoder: pass.encoder)
            case .arc(let rect, let start, let end, let thickness, let ink):
                arc(rect, start: start, end: end, width: thickness, ink: ink, encoder: pass.encoder)
            case .triangle(let x, let y, let a, let b, let u, let v, let ink):
                triangle(x, y, a, b, u, v, ink: ink, encoder: pass.encoder)
            case .triangleStrip(let points, let ink):
                triangleStrip(points, ink: ink, encoder: pass.encoder)
            case .line(let x1, let y1, let x2, let y2, let thickness, let ink):
                stroke(x1, y1, x2, y2, width: thickness, ink: ink, encoder: pass.encoder)
            case .text(let rect, let text, let size, let color, let mono),
                .rightText(let rect, let text, let size, let color, let mono):
                guard !text.isEmpty,
                    let prepared = glyphs.plainTextTexture(
                        text, size: size, mono: mono, scale: scale, maxWidth: rect.width, ink: color)
                else { continue }
                let texture = prepared.texture
                let saved = pass.clip
                let x = max(saved.x, rect.x)
                let y = max(saved.y, rect.y)
                let clip = Rect(
                    x, y, max(0, min(saved.x + saved.width, rect.x + rect.width) - x),
                    max(0, min(saved.y + saved.height, rect.y + rect.height) - y))
                pass.scissor(clip)
                let rightAligned: Bool
                if case .rightText = draw { rightAligned = true } else { rightAligned = false }
                let textX = rightAligned ? rect.x + rect.width - Double(texture.width) / scale : rect.x
                textQuad(x: textX, y: rect.y, ink: prepared.ink, texture: texture)
                pass.scissor(saved)
            case .wordmark(let rect, let value, let ink):
                if let texture = glyphs.textTexture(
                    runs: [StyledTextRun(value, Ink(1, 1, 1))], size: 24, mono: false, scale: scale,
                    maxWidth: rect.width, fontName: "HelveticaNeue-Medium", tracking: 0.2)
                {
                    textQuad(x: rect.x, y: rect.y, ink: ink, texture: texture)
                }
            case .centerText(let rect, let value, let size, let ink, let mono):
                if let prepared = glyphs.plainTextTexture(
                    value, size: size, mono: mono, scale: scale, maxWidth: rect.width, ink: ink)
                {
                    let texture = prepared.texture
                    let width = Double(texture.width) / scale
                    // Text textures include spare descent space. Centre the font's
                    // actual line metrics, rather than that padded bitmap.
                    let font = TextTypography.font(size: size, mono: mono)
                    let lineHeight = CTFontGetAscent(font) + CTFontGetDescent(font)
                    textQuad(
                        x: rect.x + (rect.width - width) / 2, y: rect.y + (rect.height - lineHeight) / 2 - 2,
                        ink: prepared.ink, texture: texture)
                }
            case .styledText(let rect, let runs, let size, let mono):
                guard rect.width > 0, !runs.isEmpty,
                    let texture = glyphs.textTexture(runs: runs, size: size, mono: mono, scale: scale)
                else { continue }
                let saved = pass.clip
                let x = max(saved.x, rect.x)
                let y = max(saved.y, rect.y)
                pass.scissor(
                    Rect(
                        x, y, max(0, min(saved.x + saved.width, rect.x + rect.width) - x),
                        max(0, min(saved.y + saved.height, rect.y + rect.height) - y)))
                textQuad(x: rect.x, y: rect.y, ink: Ink(1, 1, 1), texture: texture)
                pass.scissor(saved)
            case .image(let rect, let path):
                if let texture = images.imageTexture(path) {
                    let ratio = min(rect.width / Double(texture.width), rect.height / Double(texture.height))
                    let w = Double(texture.width) * ratio
                    let h = Double(texture.height) * ratio
                    quad(
                        Rect(rect.x + (rect.width - w) / 2, rect.y + (rect.height - h) / 2, w, h), ink: Ink(1, 1, 1),
                        texture: texture, encoder: pass.encoder)
                }
            case .preparedImage(let rect, let key, let opacity):
                if let texture = images.preparedTextures[key] {
                    quad(rect, ink: Ink(1, 1, 1, opacity), texture: texture, encoder: pass.encoder)
                }
            case .imagePreview(let rect, let path, _):
                // Render-only clients (including mobile) retain their existing
                // image behavior. Desktop surfaces resolve these markers into
                // prepared pixels and state controls before encoding.
                if let texture = images.imageTexture(path) {
                    quad(
                        rect.fitting(aspectRatio: Double(texture.width) / Double(texture.height)), ink: Ink(1, 1, 1),
                        texture: texture, encoder: pass.encoder)
                }
            case .mediaPreview(let rect, _, let kind):
                if kind == .video { rounded(rect, radius: 8, ink: .raised, encoder: pass.encoder) }
            case .tintedImage(let rect, let path, let ink):
                if let texture = images.imageTexture(path) {
                    quad(
                        rect.fitting(aspectRatio: Double(texture.width) / Double(texture.height)), ink: ink,
                        texture: texture, encoder: pass.encoder)
                }
            case .imageGlow(let rect, let path, let radius, let ink):
                if rect.width > 0, rect.height > 0, radius > 0, let texture = images.imageTexture(path) {
                    let fitted = rect.fitting(aspectRatio: Double(texture.width) / Double(texture.height))
                    var kernel = SIMD4<Float>(
                        Float(radius / fitted.width), Float(radius / fitted.height), Float(radius / (4 * fitted.width)),
                        Float(radius / (4 * fitted.height)))
                    pass.encoder.setRenderPipelineState(glowPipeline)
                    pass.encoder.setFragmentBytes(&kernel, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    quad(fitted.inset(-radius), ink: ink, texture: texture, encoder: pass.encoder)
                    pass.encoder.setRenderPipelineState(pipeline)
                }
            case .rotatedIcon(let rect, let name, let ink, let angle):
                if let texture = glyphs.iconTexture(name, size: rect.width, scale: scale) {
                    quad(rect, ink: ink, texture: texture, encoder: pass.encoder, rotation: angle)
                }
            case .icon(let rect, let name, let ink):
                if let texture = glyphs.iconTexture(name, size: rect.width, scale: scale) {
                    quad(rect, ink: ink, texture: texture, encoder: pass.encoder)
                }
            }
        }
        pass.encoder.endEncoding()
        if let scene {
            guard let output = command.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
            output.setRenderPipelineState(copyPipeline)
            output.setVertexBytes(&pass.size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            output.setScissorRect(MTLScissorRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            rawQuad(viewport, texture: scene, encoder: output)
            output.endEncoding()
        }
        glyphs.trimTextCache()
        return composedLayers || drawingLayerDepth == 0
    }
}
