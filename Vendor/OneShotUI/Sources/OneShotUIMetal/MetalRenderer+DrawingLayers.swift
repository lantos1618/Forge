import Metal
import OneShotUI

/// Drawing-layer targets shared by a root renderer and its nested child
/// renderers. Frame pins and reservations reset at each root frame.
@MainActor final class MetalDrawingLayerCache {
    struct Entry {
        let texture: any MTLTexture, bytes: Int
        var used: UInt64
    }
    var entries: [UIDrawingLayer.CacheKey: Entry] = [:]
    var pins: [UIDrawingLayer.CacheKey: any MTLTexture] = [:]
    var reservations: [UIDrawingLayer.CacheKey: Int] = [:], rendering = Set<UIDrawingLayer.CacheKey>()
    var reservedBytes = 0, use: UInt64 = 0, palette: [UInt64] = []
    var renders = 0, allocations = 0, rejections = 0, textRasterizations = 0
    var cachedBytes: Int { entries.values.reduce(0) { $0 + $1.bytes } }
    func beginFrame() {
        pins.removeAll(keepingCapacity: true)
        reservations.removeAll(keepingCapacity: true)
        rendering.removeAll(keepingCapacity: true)
        reservedBytes = 0
    }
    func endFrame() {
        pins.removeAll(keepingCapacity: true)
        reservations.removeAll(keepingCapacity: true)
        rendering.removeAll(keepingCapacity: true)
        reservedBytes = 0
    }
    func reserve(_ key: UIDrawingLayer.CacheKey, bytes: Int) -> Bool {
        if reservations[key] != nil { return true }
        guard reservations.count < UIDrawingLayer.Limits.maximumPreparedLayersPerFrame,
            bytes <= UIDrawingLayer.Limits.maximumCachedBytes - reservedBytes
        else { return false }
        reservations[key] = bytes
        reservedBytes += bytes
        return true
    }
}

extension MetalRenderer {
    func drawingLayerKey(_ layer: UIDrawingLayer, plan: UIDrawingLayer.RasterPlan) -> UIDrawingLayer.CacheKey? {
        guard let inspection = UIDrawingLayer.inspect(layer.commands, startingDepth: drawingLayerDepth + 1) else {
            return nil
        }
        let stamps = inspection.preparedImageKeys.map {
            UIDrawingLayer.PreparedImageStamp($0, generation: images.preparedImageGenerations[$0] ?? 0)
        }
        let blur = backdropBlurRadius.isFinite ? min(40, max(0, backdropBlurRadius)) : 0
        return .init(
            layer: layer, plan: plan, palette: drawingLayers.palette, preparedImages: stamps,
            materialPolicy: [blur.bitPattern, supportsBackdropBlur ? 1 : 0])
    }
    /// Prepare existing frame hits before any misses can change the LRU. A
    /// visible warm target remains pinned for this frame, including admission;
    /// excess misses are transient rather than evicting the next frame's hits.
    @discardableResult func prepareDrawingLayers(
        command: any MTLCommandBuffer, viewport: Rect, scaleX: Double, scaleY: Double
    ) -> Bool {
        var clips = DisplayClipStack(viewport: viewport)
        var complete = true
        var visible: [(UIDrawingLayer, UIDrawingLayer.RasterPlan, UIDrawingLayer.CacheKey)] = []
        for draw in commands {
            clips.consume(draw)
            guard case .layer(let layer) = draw else { continue }
            guard let plan = layer.rasterPlan(scaleX: scaleX, scaleY: scaleY) else {
                drawingLayers.rejections += 1
                complete = false
                continue
            }
            guard plan.isVisible(in: clips.current) else { continue }
            guard drawingLayerDepth < UIDrawingLayer.Limits.maximumDepth, let key = drawingLayerKey(layer, plan: plan)
            else {
                drawingLayers.rejections += 1
                complete = false
                continue
            }
            visible.append((layer, plan, key))
        }
        // Reserve and pin every existing hit first. Cold surfaces cannot evict
        // a visible cached sibling which occurs later in command order.
        for (_, plan, key) in visible {
            guard drawingLayers.pins[key] == nil, var cached = drawingLayers.entries[key] else { continue }
            guard !drawingLayers.rendering.contains(key), drawingLayers.reserve(key, bytes: plan.bytes) else {
                drawingLayers.rejections += 1
                complete = false
                continue
            }
            drawingLayers.use &+= 1
            cached.used = drawingLayers.use
            drawingLayers.entries[key] = cached
            drawingLayers.pins[key] = cached.texture
        }
        for (layer, plan, key) in visible {
            if drawingLayers.pins[key] != nil { continue }
            guard !drawingLayers.rendering.contains(key), drawingLayers.reserve(key, bytes: plan.bytes) else {
                drawingLayers.rejections += 1
                complete = false
                continue
            }
            drawingLayers.use &+= 1
            // A nested prepass may have populated this key in the meantime.
            if var cached = drawingLayers.entries[key] {
                cached.used = drawingLayers.use
                drawingLayers.entries[key] = cached
                drawingLayers.pins[key] = cached.texture
                continue
            }
            drawingLayers.rendering.insert(key)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: plan.pixelWidth, height: plan.pixelHeight, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = [.renderTarget, .shaderRead]
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                drawingLayers.rendering.remove(key)
                drawingLayers.reservedBytes -= drawingLayers.reservations.removeValue(forKey: key) ?? 0
                drawingLayers.rejections += 1
                complete = false
                continue
            }
            drawingLayers.allocations += 1
            let child: MetalRenderer
            do { child = try MetalRenderer(device: device, resolveInk: resolveInk) } catch {
                drawingLayers.rendering.remove(key)
                drawingLayers.reservedBytes -= drawingLayers.reservations.removeValue(forKey: key) ?? 0
                drawingLayers.rejections += 1
                complete = false
                continue
            }
            child.drawingLayers = drawingLayers
            child.drawingLayerDepth = drawingLayerDepth + 1
            child.commands = layer.commands
            child.images = images
            child.backdropBlurRadius = backdropBlurRadius
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            let rendered = child.encode(
                descriptor: pass, command: command, logicalSize: CGSize(width: layer.width, height: layer.height),
                pixelSize: CGSize(width: plan.pixelWidth, height: plan.pixelHeight))
            drawingLayers.textRasterizations += child.textRasterizationCount
            drawingLayers.rendering.remove(key)
            guard rendered else {
                drawingLayers.reservedBytes -= drawingLayers.reservations.removeValue(forKey: key) ?? 0
                drawingLayers.rejections += 1
                complete = false
                continue
            }
            // Never evict a target already required by this frame. If all cache
            // slots/bytes are protected, sample this successful target directly
            // from its frame pin without admitting it to the bounded LRU.
            while drawingLayers.entries.count >= UIDrawingLayer.Limits.maximumCacheEntries
                || drawingLayers.cachedBytes > UIDrawingLayer.Limits.maximumCachedBytes - plan.bytes
            {
                guard
                    let oldest = drawingLayers.entries.filter({ drawingLayers.pins[$0.key] == nil }).min(by: {
                        $0.value.used < $1.value.used
                    })?.key
                else { break }
                drawingLayers.entries.removeValue(forKey: oldest)
            }
            if drawingLayers.entries.count < UIDrawingLayer.Limits.maximumCacheEntries,
                drawingLayers.cachedBytes <= UIDrawingLayer.Limits.maximumCachedBytes - plan.bytes
            {
                drawingLayers.entries[key] = MetalDrawingLayerCache.Entry(
                    texture: texture, bytes: plan.bytes, used: drawingLayers.use)
            }
            drawingLayers.pins[key] = texture
            drawingLayers.renders += 1
        }
        return complete
    }
}
