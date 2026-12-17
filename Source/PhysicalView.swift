import SwiftUI
import simd

extension PhysicalScene {
    // Fit to the initial placement so gravity and dragging don't move the camera.
    var framing: (SIMD2<Double>, Double) {
        var low = SIMD2<Double>(repeating: .infinity)
        var high = -low
        for (b, p) in zip(bodies, initial) {
            low = simd_min(low, p.center - b.half)
            high = simd_max(high, p.center + b.half)
        }
        let delta = high - low
        let span = max(delta.x / 54, delta.y / 20, 0.1)
        return ((low + high) / 2, span)
    }
}
extension PhysicalBody {
    func tint(_ state: PhysicalState) -> SIMD3<Float> {
        if material == "Aluminium" {
            let t = Float(clamp((state.heat.kelvin - 298.15) / 635.3))
            return SIMD3<Float>(0.21, 0.54, 0.79) * (1 - t) + SIMD3<Float>(
                1, 0.39 + 0.44 * Float(state.heat.fraction), 0.11) * t
        }
        switch material {
        case "Rubber": return [0.12, 0.18, 0.23]
        case "Concrete": return [0.43, 0.49, 0.55]
        case "Steel": return [0.33, 0.49, 0.59]
        default: return [0.12, 0.58, 0.52]
        }
    }
}
extension FieldView {
    func physicalSection(_ c: inout GraphicsContext, _ scene: PhysicalScene, _ u: Double) {
        let (mid, span) = scene.framing
        let scale = u / span
        c.translateBy(x: u * 32, y: u * 14)
        for (i, b) in scene.bodies.enumerated() {
            let a = s.e.materialState.solids[i]
            let p = (a.center - mid) * scale
            var g = c
            g.translateBy(x: p.x, y: -p.y)
            g.rotate(by: .radians(-a.theta))
            func profile(_ cut: PhysicalBody.Cut) -> Path {
                let rect = CGRect(
                    x: -cut.w * scale / 2, y: -cut.h * scale / 2, width: cut.w * scale, height: cut.h * scale)
                return cut.shape == "circle" ? Path(ellipseIn: rect) : Path(rect)
            }
            var path = profile(b.outer)
            if let cut = b.hole { path.addPath(profile(cut)) }
            if b.turned && b.inner > 0 { path.addPath(profile(.init(shape: "rect", w: 2 * b.inner, h: b.h))) }
            let color = b.tint(a)
            g.fill(
                path, with: .color(Color(red: Double(color.x), green: Double(color.y), blue: Double(color.z))),
                style: FillStyle(eoFill: true))
            g.stroke(path, with: .color(.black.opacity(0.38)), lineWidth: 1 / s.zoom)
            if b.round {
                strokeLine(
                    &g, .init(x: b.w * scale * 0.34, y: 0), .init(x: b.w * scale * 0.46, y: 0), .white,
                    2 / s.zoom)
            }
            if s.labels && b.w * scale * s.zoom > 55 && b.h * scale * s.zoom > 18 && b.hole == nil && !b.turned
            {
                g.draw(
                    Text(b.id).font(.system(size: 11 / s.zoom, weight: .semibold)).foregroundColor(.white),
                    at: .zero)
            }
        }
    }
}
extension Hull {
    mutating func physicalMesh(_ scene: PhysicalScene, _ states: [PhysicalState]) {
        let (mid, span) = scene.framing
        center = .init(Float(mid.x), Float(mid.y), 0)
        fit = Float(max(span, (scene.bodies.map(\.depth).max() ?? 0) / 35))
        for (i, b) in scene.bodies.enumerated() {
            let a = states[i]
            let tint = b.tint(a)
            groups.append((vertices.count, b.id))
            // Sample the same angles on both outlines, including every rectangular corner.
            var angles = (0..<72).map { Double($0) * Double.pi / 36 }
            for item in [b.outer, b.hole].compactMap({ $0 }) where item.shape == "rect" {
                let t = atan2(item.h, item.w)
                angles += [t, .pi - t, .pi + t, 2 * Double.pi - t]
            }
            angles.sort()
            func point(_ t: Double, _ inside: Bool, _ front: Bool) -> SIMD3<Float> {
                let x = cos(t)
                let y = sin(t)
                let sign = front ? 1.0 : -1.0
                if b.turned {
                    let r = inside ? b.inner : b.w / 2
                    return .init(Float(a.center.x + r * x), Float(a.center.y + sign * b.h / 2), Float(-r * y))
                }
                let shape = inside ? b.hole : b.outer
                let r =
                    shape.map { $0.shape == "circle" ? $0.w / 2 : min($0.w / abs(x), $0.h / abs(y)) / 2 } ?? 0
                return .init(
                    Float(a.center.x + r * cos(t + a.theta)), Float(a.center.y + r * sin(t + a.theta)),
                    Float(sign * b.depth / 2))
            }
            func quad(
                _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ shade: Float
            ) {
                for p in [a, b, c, a, c, d] {
                    vertices.append(.init(point: .init(p, 1), color: .init(tint * shade, 1)))
                }
            }
            for (t, v) in zip(angles, angles.dropFirst() + [2 * Double.pi]) where v - t > 1e-9 {
                let a = point(t, false, true)
                let b1 = point(v, false, true)
                let c = point(v, false, false)
                let d = point(t, false, false)
                let e = point(t, true, true)
                let f = point(v, true, true)
                let g = point(v, true, false)
                let h = point(t, true, false)
                quad(a, b1, f, e, 1)
                quad(d, h, g, c, 0.72)
                quad(a, d, c, b1, Float(0.77 + 0.2 * sin(t)))
                if e != f { quad(e, f, g, h, 0.56) }
            }
        }
    }
}
