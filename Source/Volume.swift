import Metal
import SwiftUI
import simd

struct Vertex3 {
    var point: SIMD4<Float>
    var color: SIMD4<Float>
}
struct Hull {
    var housing = [Vertex3]()
    var mmScale: Float = 1
    var center = SIMD3<Float>.zero, fit: Float = 1
    var vertices = [Vertex3]()
    var groups = [(Int, String)]()
    mutating func prism(
        _ a: Double, _ b: Double, _ w: Double, _ h: Double, _ z0: Double, _ z1: Double,
        _ tint: SIMD3<Float>, _ name: String, pivot: CGPoint = .zero, theta: Double = 0
    ) {
        if z1 <= z0 || w <= 0 || h <= 0 { return }
        let c = cos(theta)
        let s = sin(theta)
        func v(_ i: Double, _ j: Double, _ z: Double) -> SIMD3<Float> {
            let x = i - pivot.x
            let y = j - pivot.y
            return SIMD3(Float(pivot.x + c * x - s * y - 32), Float(14 - pivot.y - c * y - s * x), Float(z))
        }
        let pts = [
            v(a, b, z0), v(a + w, b, z0), v(a + w, b + h, z0), v(a, b + h, z0),
            v(a, b, z1), v(a + w, b, z1), v(a + w, b + h, z1), v(a, b + h, z1),
        ]
        groups.append((vertices.count, name))
        for (face, light) in [
            ([0, 1, 2, 3], 0.62), ([4, 7, 6, 5], 1.0), ([0, 4, 5, 1], 1.12), ([3, 2, 6, 7], 0.51),
            ([1, 5, 6, 2], 0.66), ([0, 3, 7, 4], 0.80),
        ] {
            for j in [0, 1, 2, 0, 2, 3] {
                vertices.append(.init(point: .init(pts[face[j]], 1), color: .init(tint * Float(light), 1)))
            }
        }
    }
    init(_ e: Engine, limit: Double?, valve: Bool = false, focus: CGPoint? = nil, separateHousing: Bool = false)
    {
        let d = e.design
        if let scene = d.settings.device?.scene {
            physicalMesh(scene, e.materialState.solids)
            return
        }
        let z = limit ?? 51
        center = .init(Float(d.width / 2 - 32), Float(14 - d.height / 2), 0)
        fit = Float(max(d.width / 64, d.height / 28))
        if let focus {
            center = .init(Float(focus.x) - 32, 14 - Float(focus.y), 0)
        } else if valve, let a = d.ring {
            center = .init(Float(a.x0 + a.width / 2) / 4 - 32, 14 - Float(a.axis) / 4, 0)
        }
        if d.settings.turns != nil {
            mmScale = Float(d.scale)
            d.turned.prepareCut(z, engine: e)
            for (i, body) in d.turned.visible.enumerated() where !body.0.isEmpty {
                if i == 0 && separateHousing {
                    housing = body.0
                    continue
                }
                groups.append((vertices.count, body.1))
                let offset: Float = i == 0 ? 0 : Float(e.slides[i - 1].x * 1000 / d.scale)
                for var v in body.0 {
                    v.point.x += offset
                    vertices.append(v)
                }
            }
            for (i, b) in d.guides.enumerated() {
                guard let coil = b.spec.coil, let axis = d.turn(for: b.id)?.axis else { continue }
                helix(coil, axis: axis, offset: e.slides[i].x, scale: d.scale, limit: z, name: b.id + ".Spring")
            }
            return
        }
        let levels = d.levels
        let steel = SIMD3<Float>(0.55, 0.61, 0.67)
        let gold = SIMD3<Float>(1, 0.66, 0.25)
        for (lo, hi) in zip(levels, levels.dropFirst()) where lo < z {
            let profiles = d.planarProfiles((lo + hi) / 2)
            for p in profiles {
                if let shape = p.polygon {
                    extrude(shape, offset: 0, low: lo, high: min(hi, z), tint: steel, name: p.id)
                }
            }
            let mask = d.section((lo + hi) / 2, omitting: profiles)
            var used = mask
            for j in 0..<ny {
                for i in 0..<nx where used[j * nx + i] != 0 {
                    var end = i + 1
                    var row = j + 1
                    while end < nx && used[j * nx + end] != 0 { end += 1 }
                    while row < ny && (i..<end).allSatisfy({ used[row * nx + $0] != 0 }) { row += 1 }
                    for y in j..<row { for x in i..<end { used[y * nx + x] = 0 } }
                    prism(
                        Double(i) / 4, Double(j) / 4, Double(end - i) / 4, Double(row - j) / 4, lo, min(hi, z),
                        hi <= (-5) || lo >= 5 ? steel * 0.82 : steel, "Housing")
                }
            }
        }
        let hi = min(5, z)
        for f in e.bodies {
            let a = f.part
            prism(a.x, a.y, a.w, a.h, -5, hi, gold, a.id, pivot: f.pivot, theta: f.angle)
        }
        if let spool = d.spool {
            let p = spool.body
            for r in spool.lands(e.fraction) {
                prism(r.minX, r.minY, r.width, r.height, -5, hi, [0.38, 0.74, 0.69], p.id)
            }
            prism(
                p.x + p.w / 2 - 0.45, spool.top, 0.9, spool.bottom - spool.top, -1, min(1, hi),
                [0.20, 0.5, 0.45], p.id)
        }
        if let p = d.membrane {
            let line = e.seal.profile(p)
            for (a, b) in zip(line, line.dropFirst()) {
                let x = b.x - a.x
                let y = b.y - a.y
                prism(
                    a.x, a.y - 0.30, hypot(x, y) + 0.07, 0.60, -5, hi, [0.38, 0.74, 0.69], p.id, pivot: a,
                    theta: atan2(y, x))
            }
            let pad = e.seal.pad(p)
            prism(pad.minX, pad.minY, pad.width, pad.height, -5, hi, [0.24, 0.60, 0.56], p.id)
        }
        // Include the same vertical face barriers as the 2D solver. The
        // narrow 0.14 mm render thickness is for visibility only.
        for (r, tint, name, shape) in e.mechanism() {
            if let shape {
                extrude(
                    shape, offset: r.minX - shape.bounds.minX, low: -5, high: min(5, z) + 0.008, tint: tint,
                    name: name)
                continue
            }
            prism(r.minX, r.minY, r.width, r.height, -5, min(5, z) + 0.008, tint, name)
        }
        for (i, guide) in d.guides.enumerated() {
            guard let coil = guide.spec.coil else { continue }
            let points = coil.profile(e.slides[i].x)
            for (a, b) in zip(points, points.dropFirst()) {
                prism(
                    a.x, a.y - 0.09, hypot(b.x - a.x, b.y - a.y) + 0.04, 0.18, -0.14, min(z + 0.02, 0.14), gold,
                    guide.id + ".Spring", pivot: a, theta: atan2(b.y - a.y, b.x - a.x))
            }
        }
        for col in d.seats where d.settings.device?.isRam != true {
            guard let span = d.spans[col] else { continue }
            var first = span.lowerBound / 4
            let end = span.upperBound / 4
            for p in d.ports.filter({ $0.x == col }).sorted(by: { $0.y < $1.y }) {
                let (loc, r) = e.portWindow(p)
                let mid = loc / 4
                let gap = r / 4
                prism(
                    Double(col) / 4 - 0.07, first, 0.14, mid - gap - first, -5, hi, [0.16, 0.34, 0.38], "Seat")
                first = mid + gap
            }
            prism(Double(col) / 4 - 0.07, first, 0.14, end - first, -5, hi, [0.16, 0.34, 0.38], "Seat")
        }
    }
    func obj() -> String {
        var text = "# Valve Lab · millimetres · Y up\n"
        for v in vertices { text += "v \(v.point.x*mmScale) \(v.point.y*mmScale) \(v.point.z*mmScale)\n" }
        for (k, group) in groups.enumerated() {
            let (i, name) = group
            let end = k + 1 < groups.count ? groups[k + 1].0 : vertices.count
            text += "g \(name)_\(i)\n"
            for j in stride(from: i + 1, to: end, by: 3) { text += "f \(j) \(j+1) \(j+2)\n" }
        }
        return text
    }
}

final class ModelRenderer {
    let device: MTLDevice, queue: MTLCommandQueue, state: MTLRenderPipelineState,
        depthState: MTLDepthStencilState
    var scalar: MTLTexture
    init(_ e: Engine) throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: nx, height: ny, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = e.device.makeTexture(descriptor: descriptor) else {
            throw EngineFailure("Cannot allocate section texture")
        }
        scalar = texture
        device = e.device
        queue = e.device.makeCommandQueue() ?? e.queue
        let lib = try e.device.makeLibrary(
            source: """
                #include <metal_stdlib>
                using namespace metal;
                struct V { float4 point; float4 color; };
                struct Out { float4 pos [[position]]; float4 color; };
                vertex Out modelVertex(device const V* v [[buffer(0)]], constant float4x4& m [[buffer(1)]], uint i [[vertex_id]]) {
                    return {m*v[i].point,v[i].color};
                }
                fragment float4 modelColor(Out in [[stage_in]], texture2d<float> field [[texture(0)]]) {
                    if (in.color.w >= 0) return in.color;
                    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
                    float4 c=field.sample(s,in.color.xy);
                    if(c.a<0.5) discard_fragment();
                    return float4(c.rgb / c.a,1.0);
                }
                """, options: nil)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "modelVertex")
        d.fragmentFunction = lib.makeFunction(name: "modelColor")
        d.colorAttachments[0].pixelFormat = .rgba8Unorm
        d.depthAttachmentPixelFormat = .depth32Float
        state = try device.makeRenderPipelineState(descriptor: d)
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .less
        ds.isDepthWriteEnabled = true
        depthState = device.makeDepthStencilState(descriptor: ds)!
    }
    static func transform(_ hull: Hull, _ yaw: Double, _ pitch: Double, _ zoom: Double, _ pan: CGSize)
        -> simd_float4x4
    {
        let a = simd_quatf(angle: Float(yaw), axis: [0, 1, 0])
        let b = simd_quatf(angle: Float(pitch), axis: [1, 0, 0])
        var projection = simd_float4x4(
            diagonal: SIMD4(Float(zoom / 45) / hull.fit, Float(zoom / 19.6875) / hull.fit, -0.006 / hull.fit, 1)
        )
        projection.columns.3.x = Float(2 * pan.width)
        projection.columns.3.y = Float(-2 * pan.height)
        projection.columns.3.z = 0.5
        var shift = matrix_identity_float4x4
        shift.columns.3 = .init(-hull.center, 1)
        return projection * simd_float4x4(b * a) * shift
    }
    // Retain the array backing the cached buffer. A new cut or design
    // creates new storage, even when its vertex count is unchanged.
    private var cachedHousing = [Vertex3]()
    private var housingBuffer: MTLBuffer?
    private var colorTarget: MTLTexture?
    private var depthTarget: MTLTexture?
    func render(
        _ hull: Hull, _ yaw: Double, _ pitch: Double, _ zoom: Double, pan: CGSize = .zero,
        flow: FlowPlane? = nil
    )
        -> CGImage?
    {
        let w = 1792
        let h = 784
        func texture(_ format: MTLPixelFormat) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: w, height: h, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = .renderTarget
            return device.makeTexture(descriptor: d)!
        }
        if colorTarget == nil {
            colorTarget = texture(.rgba8Unorm)
            depthTarget = texture(.depth32Float)
        }
        guard let color = colorTarget, let depth = depthTarget else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.935, 0.943, 0.951, 1)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        let command = queue.makeCommandBuffer()!
        let enc = command.makeRenderCommandEncoder(descriptor: pass)!
        if let flow {
            let nx = flow.width
            let ny = flow.height
            if scalar.width != nx || scalar.height != ny {
                let d = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba8Unorm, width: nx, height: ny, mipmapped: false)
                d.usage = .shaderRead
                d.storageMode = .shared
                guard let resized = device.makeTexture(descriptor: d) else {
                    enc.endEncoding()
                    return nil
                }
                scalar = resized
            }
            flow.pixels.withUnsafeBytes {
                scalar.replace(
                    region: MTLRegionMake2D(0, 0, nx, ny), mipmapLevel: 0, withBytes: $0.baseAddress!,
                    bytesPerRow: nx * 4)
            }
        }
        enc.setFragmentTexture(scalar, index: 0)
        enc.setRenderPipelineState(state)
        enc.setDepthStencilState(depthState)
        var transform = Self.transform(hull, yaw, pitch, zoom, pan)
        enc.setVertexBytes(&transform, length: 64, index: 1)
        if !hull.housing.isEmpty {
            let unchanged = cachedHousing.withUnsafeBufferPointer { previous in
                hull.housing.withUnsafeBufferPointer { current in
                    current.count == previous.count && current.baseAddress == previous.baseAddress
                }
            }
            if !unchanged || housingBuffer == nil {
                cachedHousing = hull.housing
                housingBuffer = cachedHousing.withUnsafeBytes {
                    device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
                }
            }
            guard let housingBuffer else {
                enc.endEncoding()
                return nil
            }
            enc.setVertexBuffer(housingBuffer, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: cachedHousing.count)
        }
        if !hull.vertices.isEmpty {
            let buffer = hull.vertices.withUnsafeBytes {
                device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)!
            }
            enc.setVertexBuffer(buffer, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: hull.vertices.count)
        }
        if let flow {
            let buffer = flow.vertices.withUnsafeBytes {
                device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)!
            }
            enc.setVertexBuffer(buffer, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: flow.vertices.count)
        }
        enc.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.error == nil else { return nil }
        var bytes = Data(count: w * h * 4)
        bytes.withUnsafeMutableBytes {
            color.getBytes(
                $0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: .init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: bytes as CFData)!, decode: nil, shouldInterpolate: true,
            intent: .defaultIntent)
    }
}
