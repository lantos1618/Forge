import simd

private enum FlowProjection {
    static let cell: Float = 0.25
    static let origin = SIMD2<Float>(-32, 14)
    static let planeOffset: Float = 0.025
    static let arrowOffset: Float = 0.012
    static let margin = SIMD2<Float>(1.05, 1.10)
    static let redWeight: UInt32 = 3, greenWeight: UInt32 = 6, darkLimit: UInt32 = 1460
    static let byte: UInt32 = 255, greenShift = 8, blueShift = 16

    // Clip the range of grid indices against both viewport axes. For the row
    // range, include the full horizontal span so an oblique cut is conservative.
    static func visible(_ base: SIMD4<Float>, _ delta: SIMD4<Float>, count: Int,
                        span: SIMD4<Float> = .zero) -> ClosedRange<Double>? {
        var lo: Float = 0, hi = Float(count - 1)
        for axis in 0..<2 {
            let lower = -margin[axis] - base[axis] - max(0, span[axis])
            let upper = margin[axis] - base[axis] - min(0, span[axis])
            let slope = delta[axis]
            if slope == 0 {
                if lower > 0 || upper < 0 { return nil }
            } else {
                let a = lower / slope, b = upper / slope
                lo = max(lo, min(a, b))
                hi = min(hi, max(a, b))
                if lo > hi { return nil }
            }
        }
        return Double(lo)...Double(hi)
    }

    // The model pass writes opaque pixels. Mix with the scalar colour at the
    // anchor so weak vectors also fade in the model view.
    static func color(_ pixel: UInt32, _ strength: Double) -> SIMD4<Float> {
        let ink = UInt32(VelocityScale.ink)
        let fg = darkPixel(pixel) ? SIMD3<Float>(repeating: Float(byte))
            : SIMD3(Float((ink >> blueShift) & byte), Float((ink >> greenShift) & byte), Float(ink & byte))
        let bg = SIMD3(Float(pixel & byte), Float((pixel >> greenShift) & byte), Float((pixel >> blueShift) & byte))
        let opacity = Float(VelocityScale.opacity(strength))
        return SIMD4((bg + (fg - bg) * opacity) / Float(byte), 1)
    }
}

// The scalar texture and vector triangles lie on the solved XY section.
// They share the model transform and depth buffer, including when orbiting.
struct FlowPlane {
    let pixels: [UInt32]
    let width, height: Int
    var vertices = [Vertex3]()
    init(_ e: Engine, pixels: [UInt32], z: Double, vectors: Bool, traces: Bool = false, emphasize: Bool, transform: simd_float4x4, unit: Float) {
        let nx = e.nx
        let ny = e.ny
        width = nx
        height = ny
        self.pixels = pixels
        let origin = FlowProjection.origin
        let cell = FlowProjection.cell
        let depth = Float(z) - FlowProjection.planeOffset
        for (u, v) in [(0, 0), (1, 0), (1, 1), (0, 0), (1, 1), (0, 1)] {
            let x = Float(u)
            let y = Float(v)
            let point = origin + SIMD2(Float(nx) * x, -Float(ny) * y) * cell
            vertices.append(.init(point: .init(point.x, point.y, depth, 1), color: .init(x, y, 0, -1)))
        }
        guard vectors, unit > 0 else { return }
        let grid = VelocityGrid(e, layer: e.layerOffset(z), pointsPerCell: Double(unit * cell), emphasize: emphasize)
        let arrowZ = Float(z) - FlowProjection.arrowOffset
        let first = origin + SIMD2(cell / 2, -cell / 2)
        let base = transform * SIMD4<Float>(first.x, first.y, arrowZ, 1)
        let dx = transform.columns.0 * cell
        let dy = transform.columns.1 * -cell
        guard let rows = FlowProjection.visible(base, dy, count: ny, span: dx * Float(nx - 1)) else { return }
        for j in grid.samples(from: rows.lowerBound, to: rows.upperBound, count: ny) {
            let row = base + dy * Float(j)
            guard let columns = FlowProjection.visible(row, dx, count: nx) else { continue }
            for i in grid.samples(from: columns.lowerBound, to: columns.upperBound, count: nx) {
                if traces && !grid.seed(i,j) { continue }
                guard let arrow = grid.arrow(i, j) else { continue }
                if traces {
                    grid.trace(arrow) { from, to, idx in
                        let a = origin + SIMD2(Float(from.x), -Float(from.y))*cell
                        let b = origin + SIMD2(Float(to.x), -Float(to.y))*cell
                        let d = b-a
                        let side = simd_normalize(SIMD2(-d.y,d.x)) * (Float(VelocityScale.traceWidth)/(2*unit))
                        let tint = FlowProjection.color(pixels[idx], arrow.strength)
                        for point in [a-side,a+side,b+side,a-side,b+side,b-side] {
                            vertices.append(.init(point: .init(point.x,point.y,arrowZ,1), color:tint))
                        }
                    }
                }
                let k = arrow.cell
                let dir = SIMD2(Float(arrow.direction.x), -Float(arrow.direction.y))
                let normal = SIMD2(-dir.y, dir.x)
                let mid = first + SIMD2(Float(k % nx), -Float(k / nx)) * cell
                let offset = dir * (Float(arrow.length) / (2 * unit))
                let start = mid - offset
                let tip = mid + offset
                let neck = tip - dir * (Float(arrow.head) / unit)
                let side = normal * (Float(VelocityScale.stroke) / (2 * unit))
                let wing = normal * (Float(arrow.wing) / unit)
                let color = FlowProjection.color(pixels[k], arrow.strength)
                for p in [
                    start - side, start + side, neck + side, start - side, neck + side, neck - side,
                    neck - wing, neck + wing, tip,
                ] {
                    vertices.append(.init(point: .init(p.x, p.y, arrowZ, 1), color: color))
                }
            }
        }
    }
}
func darkPixel(_ pixel: UInt32) -> Bool {
    let r = pixel & FlowProjection.byte
    let g = (pixel >> FlowProjection.greenShift) & FlowProjection.byte
    let b = (pixel >> FlowProjection.blueShift) & FlowProjection.byte
    return r * FlowProjection.redWeight + g * FlowProjection.greenWeight + b < FlowProjection.darkLimit
}

// Walk both directions from the sampled centre through grid faces. A vector
// cannot continue on the other side of a thin wall, even when zoomed out.
func vectorSpan(_ x: Int, _ y: Int, _ u: Double, _ v: Double, _ desired: Double,
                _ mask: UnsafePointer<UInt8>, _ width: Int, _ height: Int) -> Double {
    let dx = u == 0 ? Double.infinity : 1 / abs(u)
    let dy = v == 0 ? Double.infinity : 1 / abs(v)
    var tx = 0.5 * dx, ty = 0.5 * dy
    var i = 0, j = 0
    while min(tx, ty) <= desired / 2 {
        let t = min(tx, ty)
        if tx <= ty { i += u > 0 ? 1 : -1; tx += dx }
        else { j += v > 0 ? 1 : -1; ty += dy }
        if x < abs(i) || x + abs(i) >= width || y < abs(j) || y + abs(j) >= height { return 2 * t }
        let k = x + y * width
        let offset = i + j * width
        if mask[k + offset] != 0 || mask[k - offset] != 0 { return 2 * t }
    }
    return desired
}
