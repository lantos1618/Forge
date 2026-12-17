import Metal
import OneShotUI

extension MetalRenderer {
    private struct Vertex {
        var position: SIMD2<Float>
        var uv: SIMD2<Float>
        var color: SIMD4<Float>
    }
    func linearGradient(
        _ rect: Rect, from: UIChartVertex, to: UIChartVertex, stops: [UIGradientStop], clip: Rect,
        encoder: any MTLRenderCommandEncoder
    ) {
        let mesh = UILinearGradient.mesh(
            in: rect, from: from, to: to, stops: stops, clip: clip, resolveInk: { self.resolved($0) })
        guard !mesh.isEmpty, mesh.allSatisfy({ Float($0.position.x).isFinite && Float($0.position.y).isFinite }) else {
            return
        }
        encoder.setFragmentTexture(white, index: 0)
        // Vertex is 32 bytes: 126 triangle vertices = 4032 bytes, below Metal's
        // 4096-byte setVertexBytes limit. Chunk only at triangle boundaries.
        var vertices: [Vertex] = []
        vertices.reserveCapacity(126)
        for offset in stride(from: 0, to: mesh.count, by: 126) {
            vertices.removeAll(keepingCapacity: true)
            for item in mesh[offset..<min(mesh.count, offset + 126)] {
                let color = item.ink
                vertices.append(
                    Vertex(
                        position: SIMD2(Float(item.position.x), Float(item.position.y)), uv: .zero,
                        color: SIMD4(Float(color.r), Float(color.g), Float(color.b), Float(color.a))))
            }
            encoder.setVertexBytes(vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        }
    }
    func batchMarks(
        _ marks: [UIBatchMark], shape: UIBatchMark.Shape, ink: Ink, clip: Rect, encoder: any MTLRenderCommandEncoder
    ) {
        let mesh = UIBatchDrawing.vertices(marks, ink: ink, clip: clip, resolveInk: { self.resolved($0) })
        guard !mesh.isEmpty, mesh.count <= Int.max / MemoryLayout<Vertex>.stride else { return }
        var vertices: [Vertex] = []
        vertices.reserveCapacity(mesh.count)
        for item in mesh {
            guard Float(item.position.x).isFinite, Float(item.position.y).isFinite else { return }
            let c = item.ink
            vertices.append(
                Vertex(
                    position: SIMD2(Float(item.position.x), Float(item.position.y)),
                    uv: SIMD2(Float(item.uv.x), Float(item.uv.y)),
                    color: SIMD4(Float(c.r), Float(c.g), Float(c.b), Float(c.a))))
        }
        let length = vertices.count * MemoryLayout<Vertex>.stride
        if length <= 4096 {
            encoder.setVertexBytes(vertices, length: length, index: 0)
        } else {
            guard let buffer = device.makeBuffer(bytes: vertices, length: length, options: .storageModeShared) else {
                return
            }
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        }
        encoder.setRenderPipelineState(shape == .circle ? circlePipeline : pipeline)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        encoder.setRenderPipelineState(pipeline)
    }
    private struct RadialStop {
        var position: SIMD4<Float>
        var color: SIMD4<Float>
    }
    func radialGradient(
        _ rect: Rect, from: UIChartVertex, fromRadius: Double, to: UIChartVertex, toRadius: Double,
        stops: [UIGradientStop], clip: Rect, encoder: any MTLRenderCommandEncoder
    ) {
        guard
            let geometry = UIRadialGradient.Geometry(
                in: rect, from: from, fromRadius: fromRadius, to: to, toRadius: toRadius),
            let values = UIRadialGradient.resolvedStops(stops, resolveInk: { self.resolved($0) }),
            values.count <= Int(UInt32.max),
            values.count <= Int.max / MemoryLayout<RadialStop>.stride
        else { return }
        let visible = rect.clipped(to: clip)
        guard UIBatchDrawing.valid(visible) else { return }
        let corners = [
            UIChartVertex(visible.x, visible.y), .init(visible.x + visible.width, visible.y),
            .init(visible.x + visible.width, visible.y + visible.height), .init(visible.x, visible.y + visible.height),
        ]
        var vertices: [Vertex] = []
        vertices.reserveCapacity(6)
        for i in [0, 1, 2, 0, 2, 3] {
            let p = corners[i]
            guard let uv = geometry.coordinate(p), [p.x, p.y, uv.x, uv.y].allSatisfy({ Float($0).isFinite }) else {
                return
            }
            vertices.append(
                Vertex(
                    position: SIMD2(Float(p.x), Float(p.y)), uv: SIMD2(Float(uv.x), Float(uv.y)),
                    color: SIMD4(repeating: 1)))
        }
        let gpuStops = values.map { stop -> RadialStop in
            let c = stop.ink
            let location = UIRadialGradient.StopLocation(stop.location)!
            return RadialStop(
                position: SIMD4(location.significand, Float(location.exponent), 0, 0),
                color: SIMD4(Float(c.r), Float(c.g), Float(c.b), Float(c.a)))
        }
        guard
            let buffer = device.makeBuffer(
                bytes: gpuStops, length: gpuStops.count * MemoryLayout<RadialStop>.stride, options: .storageModeShared)
        else { return }
        var cone = SIMD4<Float>(
            Float(geometry.delta.x), Float(geometry.delta.y), Float(geometry.radius), Float(geometry.radiusDelta))
        var count = UInt32(values.count)
        encoder.setRenderPipelineState(radialPipeline)
        encoder.setVertexBytes(vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
        encoder.setFragmentBytes(&cone, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBuffer(buffer, offset: 0, index: 3)
        encoder.setFragmentBytes(&count, length: MemoryLayout<UInt32>.stride, index: 4)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        encoder.setRenderPipelineState(pipeline)
    }
    func triangle(
        _ x: Double, _ y: Double, _ a: Double, _ b: Double, _ u: Double, _ v: Double, ink: Ink,
        encoder: any MTLRenderCommandEncoder
    ) {
        guard [x, y, a, b, u, v].allSatisfy({ $0.isFinite && abs($0) <= Double(Float.greatestFiniteMagnitude) }) else {
            return
        }
        let color = resolved(ink)
        let c = SIMD4<Float>(
            Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a), Float(color.a))
        let vertices = [
            Vertex(position: SIMD2(Float(x), Float(y)), uv: .zero, color: c),
            Vertex(position: SIMD2(Float(a), Float(b)), uv: .zero, color: c),
            Vertex(position: SIMD2(Float(u), Float(v)), uv: .zero, color: c),
        ]
        encoder.setVertexBytes(vertices, length: vertices.count * MemoryLayout<Vertex>.stride, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }
    func triangleStrip(_ points: [UIChartVertex], ink: Ink, encoder: any MTLRenderCommandEncoder) {
        let limit = Double(Float.greatestFiniteMagnitude)
        guard points.count >= 3,
            points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) <= limit && abs($0.y) <= limit })
        else { return }
        let color = resolved(ink)
        let rgba = SIMD4<Float>(
            Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a), Float(color.a))
        let vertices = points.map { Vertex(position: SIMD2(Float($0.x), Float($0.y)), uv: .zero, color: rgba) }
        let length = vertices.count * MemoryLayout<Vertex>.stride
        if length <= 4096 {
            encoder.setVertexBytes(vertices, length: length, index: 0)
        } else {
            guard let buffer = device.makeBuffer(bytes: vertices, length: length, options: .storageModeShared) else {
                return
            }
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        }
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vertices.count)
    }
    func arc(_ rect: Rect, start: Double, end: Double, width: Double, ink: Ink, encoder: any MTLRenderCommandEncoder) {
        guard [rect.x, rect.y, rect.width, rect.height, start, end, width].allSatisfy(\.isFinite), rect.width > 0,
            rect.height > 0, width > 0, end > start
        else { return }
        let span = min(2 * Double.pi, end - start)
        let steps = max(2, min(512, Int(ceil(span * max(rect.width, rect.height) / 2))))
        let color = resolved(ink)
        let c = SIMD4<Float>(
            Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a), Float(color.a))
        let cx = rect.x + rect.width / 2
        let cy = rect.y + rect.height / 2
        func vertex(_ angle: Double, _ outside: Bool) -> Vertex {
            let inset = outside ? width / 2 : -width / 2
            let rx = max(0, rect.width / 2 + inset)
            let ry = max(0, rect.height / 2 + inset)
            return Vertex(
                position: SIMD2(Float(cx + rx * cos(angle)), Float(cy + ry * sin(angle))), uv: .zero, color: c)
        }
        var vertices: [Vertex] = []
        vertices.reserveCapacity(steps * 6)
        for i in 0..<steps {
            let a = start + span * Double(i) / Double(steps)
            let b = start + span * Double(i + 1) / Double(steps)
            let outerA = vertex(a, true)
            let outerB = vertex(b, true)
            let innerA = vertex(a, false)
            let innerB = vertex(b, false)
            vertices += [outerA, outerB, innerA, outerB, innerB, innerA]
        }
        // Adjacent annular triangles share exact vertices; independent wide lines leave gaps.
        guard
            let buffer = device.makeBuffer(
                bytes: vertices, length: vertices.count * MemoryLayout<Vertex>.stride, options: .storageModeShared)
        else { return }
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }
    func stroke(
        _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, width: Double, ink: Ink,
        encoder: any MTLRenderCommandEncoder
    ) {
        let length = hypot(x2 - x1, y2 - y1)
        guard length > 0 else { return }
        let dx = -(y2 - y1) / length * width / 2
        let dy = (x2 - x1) / length * width / 2
        let color = resolved(ink)
        let c = SIMD4<Float>(
            Float(color.r * color.a), Float(color.g * color.a), Float(color.b * color.a), Float(color.a))
        func vertex(_ x: Double, _ y: Double) -> Vertex {
            Vertex(position: SIMD2(Float(x), Float(y)), uv: .zero, color: c)
        }
        let a = vertex(x1 + dx, y1 + dy)
        let b = vertex(x2 + dx, y2 + dy)
        let d = vertex(x1 - dx, y1 - dy)
        let e = vertex(x2 - dx, y2 - dy)
        let vertices = [a, b, d, b, e, d]
        encoder.setVertexBytes(vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
    /// Material composites and the final scene resolve already contain resolved
    /// premultiplied pixels. They must bypass host colour/tint resolution.
    func rawQuad(
        _ rect: Rect, texture: any MTLTexture, encoder: any MTLRenderCommandEncoder, rotation: Double = 0,
        opacity: Double = 1
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let points = UIDrawingLayer.corners(in: rect, rotation: rotation)
        let color = SIMD4<Float>(repeating: Float(opacity))
        let uv: [SIMD2<Float>] = [.init(0, 0), .init(1, 0), .init(0, 1), .init(1, 0), .init(1, 1), .init(0, 1)]
        let vertices = points.enumerated().map { index, p in
            Vertex(position: SIMD2(Float(p.x), Float(p.y)), uv: uv[index], color: color)
        }
        encoder.setVertexBytes(vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
    func quad(_ r: Rect, ink: Ink, texture: any MTLTexture, encoder: any MTLRenderCommandEncoder, rotation: Double = 0)
    {
        guard r.width > 0, r.height > 0 else { return }
        let ink = resolved(ink)
        let c = SIMD4<Float>(Float(ink.r * ink.a), Float(ink.g * ink.a), Float(ink.b * ink.a), Float(ink.a))
        let x = Float(r.x)
        let y = Float(r.y)
        let w = Float(r.width)
        let h = Float(r.height)
        var vertices = [
            Vertex(position: SIMD2(x, y), uv: SIMD2(0, 0), color: c),
            Vertex(position: SIMD2(x + w, y), uv: SIMD2(1, 0), color: c),
            Vertex(position: SIMD2(x, y + h), uv: SIMD2(0, 1), color: c),
            Vertex(position: SIMD2(x + w, y), uv: SIMD2(1, 0), color: c),
            Vertex(position: SIMD2(x + w, y + h), uv: SIMD2(1, 1), color: c),
            Vertex(position: SIMD2(x, y + h), uv: SIMD2(0, 1), color: c),
        ]
        if rotation != 0 {
            let center = SIMD2(x + w / 2, y + h / 2)
            let c = Float(cos(rotation))
            let s = Float(sin(rotation))
            for i in vertices.indices {
                let p = vertices[i].position - center
                vertices[i].position = center + SIMD2(p.x * c - p.y * s, p.x * s + p.y * c)
            }
        }
        encoder.setVertexBytes(vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
    func rounded(_ rect: Rect, radius: Double, ink: Ink, encoder: any MTLRenderCommandEncoder, strokeWidth: Double = 0)
    {
        guard rect.width > 0, rect.height > 0 else { return }
        var bounds = SIMD4<Float>(Float(rect.x), Float(rect.y), Float(rect.width), Float(rect.height))
        var style = SIMD4<Float>(Float(min(radius, min(rect.width, rect.height) / 2)), Float(strokeWidth), 0, 0)
        encoder.setRenderPipelineState(roundedPipeline)
        encoder.setFragmentBytes(&bounds, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&style, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        quad(rect, ink: ink, texture: white, encoder: encoder)
        encoder.setRenderPipelineState(pipeline)
    }
    func roundedStroke(_ rect: Rect, radius: Double, width: Double, ink: Ink, encoder: any MTLRenderCommandEncoder) {
        rounded(rect, radius: radius, ink: ink, encoder: encoder, strokeWidth: width)
    }
    func ellipse(_ r: Rect, ink: Ink, encoder: any MTLRenderCommandEncoder) {
        let ink = resolved(ink)
        let c = SIMD4<Float>(Float(ink.r * ink.a), Float(ink.g * ink.a), Float(ink.b * ink.a), Float(ink.a))
        let center = SIMD2<Float>(Float(r.x + r.width / 2), Float(r.y + r.height / 2))
        var vertices: [Vertex] = []
        for i in 0..<32 {
            let a = Double(i) * 2 * Double.pi / 32
            let b = Double(i + 1) * 2 * Double.pi / 32
            vertices.append(Vertex(position: center, uv: SIMD2(0.5, 0.5), color: c))
            vertices.append(
                Vertex(
                    position: SIMD2(center.x + Float(cos(a) * r.width / 2), center.y + Float(sin(a) * r.height / 2)),
                    uv: SIMD2(0.5, 0.5), color: c))
            vertices.append(
                Vertex(
                    position: SIMD2(center.x + Float(cos(b) * r.width / 2), center.y + Float(sin(b) * r.height / 2)),
                    uv: SIMD2(0.5, 0.5), color: c))
        }
        encoder.setVertexBytes(vertices, length: MemoryLayout<Vertex>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(white, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }
}
