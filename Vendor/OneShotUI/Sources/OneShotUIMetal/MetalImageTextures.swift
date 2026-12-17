import Metal
import OneShotUI

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

/// Host-prepared pixels and file images as textures. A value type: a drawing
/// layer's child renderer works on a copy, so its loads never reach the parent.
struct MetalImageTextures {
    let device: any MTLDevice
    private(set) var preparedPixels: [String: ImagePreviewPixels] = [:]
    private(set) var preparedTextures: [String: any MTLTexture] = [:]
    private var imageCache: [String: any MTLTexture] = [:]
    private var preparedImageGeneration: UInt64 = 0
    private(set) var preparedImageGenerations: [String: UInt64] = [:]
    init(device: any MTLDevice) { self.device = device }
    func hasPreparedImage(_ key: String) -> Bool { preparedTextures[key] != nil }
    mutating func prepareImage(_ pixels: ImagePreviewPixels, key: String) {
        guard preparedTextures[key] == nil, pixels.width > 0, pixels.height > 0, pixels.width <= 2048,
            pixels.height <= 2048,
            pixels.bytes.count == pixels.width * pixels.height * 4
        else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: pixels.width, height: pixels.height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return }
        pixels.bytes.withUnsafeBytes { buffer in
            if let address = buffer.baseAddress {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, pixels.width, pixels.height), mipmapLevel: 0, withBytes: address,
                    bytesPerRow: pixels.width * 4)
            }
        }
        preparedTextures[key] = texture
        preparedPixels[key] = pixels
        preparedImageGeneration &+= 1
        if preparedImageGeneration == 0 { preparedImageGeneration = 1 }
        preparedImageGenerations[key] = preparedImageGeneration
    }
    mutating func retainPreparedImages(in commands: [DrawCommand]) {
        guard let inspection = UIDrawingLayer.inspect(commands) else { return }
        let keys = Set(inspection.preparedImageKeys)
        preparedTextures = preparedTextures.filter { keys.contains($0.key) }
        preparedPixels = preparedPixels.filter { keys.contains($0.key) }
        preparedImageGenerations = preparedImageGenerations.filter { keys.contains($0.key) }
    }
    mutating func imageTexture(_ path: String) -> (any MTLTexture)? {
        if let cached = imageCache[path] { return cached }
        #if os(iOS)
            guard let image = UIImage(contentsOfFile: path)?.cgImage else { return nil }
        #else
            guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { return nil }
        #endif
        let ratio = min(1, 2048.0 / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * ratio))
        let h = max(1, Int(Double(image.height) * ratio))
        guard
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let texture = device.texture(uploading: context) else { return nil }
        if imageCache.count > 30 { imageCache.removeAll() }
        imageCache[path] = texture
        return texture
    }
}

extension MTLDevice {
    func texture(uploading context: CGContext) -> (any MTLTexture)? {
        guard let data = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: context.width, height: context.height, mipmapped: false)
        guard let texture = makeTexture(descriptor: descriptor) else { return nil }
        let row = context.bytesPerRow
        texture.replace(
            region: MTLRegionMake2D(0, 0, context.width, context.height), mipmapLevel: 0, withBytes: data,
            bytesPerRow: row)
        return texture
    }
}
