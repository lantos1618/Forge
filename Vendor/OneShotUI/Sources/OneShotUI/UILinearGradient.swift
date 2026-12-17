import Foundation

/// Pure geometry shared by display-list clients and the GPU renderer. A mesh
/// consists of a few clipped triangles per stop interval, never per-pixel strips.
public enum UILinearGradient {
    public struct Vertex: Sendable, Equatable {
        public let position: UIChartVertex
        /// Resolved, clamped, premultiplied RGBA; role is nil. Do not premultiply again.
        public let ink: Ink
        public init(position: UIChartVertex, ink: Ink) {
            self.position = position
            self.ink = ink
        }
    }
    /// CSS degrees: 0 points up, 90 right, 180 down, 270 left. The gradient
    /// line has length |width*sin(angle)| + |height*cos(angle)|. Returned points
    /// are normalized in rect, including points outside the box for oblique angles.
    public static func endpoints(in rect: Rect, cssAngle: Double) -> (UIChartVertex, UIChartVertex) {
        let center = UIChartVertex(0.5, 0.5)
        guard valid(rect), cssAngle.isFinite else { return (center, center) }
        let radians = cssAngle.truncatingRemainder(dividingBy: 360) * Double.pi / 180
        let sx = sin(radians)
        let cy = -cos(radians)
        let dx = abs(sx) < 1e-14 ? 0 : sx
        let dy = abs(cy) < 1e-14 ? 0 : cy
        let length = abs(rect.width * dx) + abs(rect.height * dy)
        let x = dx * (length / rect.width) / 2
        let y = dy * (length / rect.height) / 2
        guard x.isFinite, y.isFinite else { return (center, center) }
        return (.init(0.5 - x, 0.5 - y), .init(0.5 + x, 0.5 + y))
    }
    /// Resolve theme roles before interpolation. Locations follow CSS fix-up: a stop behind its predecessor moves to the
    /// predecessor location. Duplicate stops retain source order and form a jump.
    /// Stops outside 0...1 are supported, and endpoint colors extend indefinitely.
    /// Invalid geometry/stops produces no mesh. Coincident endpoints use the last
    /// stop as a solid fill. The optional clip never changes gradient coordinates.
    public static func mesh(
        in rect: Rect, from: UIChartVertex, to: UIChartVertex, stops: [UIGradientStop], clip: Rect? = nil,
        resolveInk: (Ink) -> Ink = { $0 }
    ) -> [Vertex] {
        guard valid(rect), [from.x, from.y, to.x, to.y].allSatisfy(\.isFinite), !stops.isEmpty,
            stops.allSatisfy({ $0.location.isFinite })
        else { return [] }
        if let clip, !valid(clip) { return [] }
        let visible = clip.map { rect.clipped(to: $0) } ?? rect
        guard valid(visible),
            [rect.x + rect.width, rect.y + rect.height, visible.x + visible.width, visible.y + visible.height]
                .allSatisfy(\.isFinite)
        else { return [] }
        var resolved: [UIGradientStop] = []
        resolved.reserveCapacity(stops.count)
        for stop in stops {
            let color = resolveInk(stop.ink)
            guard [color.r, color.g, color.b, color.a].allSatisfy(\.isFinite) else { return [] }
            let alpha = clamp(color.a)
            resolved.append(
                .init(stop.location, Ink(clamp(color.r) * alpha, clamp(color.g) * alpha, clamp(color.b) * alpha, alpha))
            )
        }
        for index in resolved.indices.dropFirst() {
            resolved[index].location = max(resolved[index - 1].location, resolved[index].location)
        }
        let dx = (to.x - from.x) * rect.width
        let dy = (to.y - from.y) * rect.height
        let length = hypot(dx, dy)
        guard dx.isFinite, dy.isFinite, length.isFinite else { return [] }
        let left = visible.x - rect.x
        let right = left + visible.width
        let top = visible.y - rect.y
        let bottom = top + visible.height
        let coordinates = [UIChartVertex(left, top), .init(right, top), .init(right, bottom), .init(left, bottom)]
        if length == 0 || resolved.count == 1 { return solid(coordinates, origin: rect, color: resolved.last!.ink) }
        let ux = dx / length
        let uy = dy / length
        let startX = from.x * rect.width
        let startY = from.y * rect.height
        guard startX.isFinite, startY.isFinite else { return [] }
        let polygon = coordinates.map { point in
            Point(x: point.x, y: point.y, t: ((point.x - startX) / length) * ux + ((point.y - startY) / length) * uy)
        }
        guard polygon.allSatisfy({ $0.t.isFinite }), let minimum = polygon.map(\.t).min(),
            let maximum = polygon.map(\.t).max(), maximum > minimum
        else { return [] }
        var result: [Vertex] = []
        func appendInterval(_ lower: Double, _ upper: Double, _ a: Ink, _ b: Ink) {
            guard upper > lower, upper > minimum, lower < maximum else { return }
            let region = clipped(clipped(polygon, at: lower, lower: true), at: upper, lower: false)
            guard region.count >= 3 else { return }
            func vertex(_ p: Point) -> Vertex {
                let progress = fraction(p.t, between: lower, and: upper)
                let ink = Ink(
                    a.r + (b.r - a.r) * progress, a.g + (b.g - a.g) * progress, a.b + (b.b - a.b) * progress,
                    a.a + (b.a - a.a) * progress)
                return Vertex(position: .init(rect.x + p.x, rect.y + p.y), ink: ink)
            }
            let first = region[0]
            for index in 1..<(region.count - 1) {
                let a = region[index]
                let b = region[index + 1]
                let area = (a.x - first.x) * (b.y - first.y) - (a.y - first.y) * (b.x - first.x)
                guard area.isFinite, area != 0 else { continue }
                result.append(contentsOf: [vertex(first), vertex(a), vertex(b)])
            }
        }
        let first = resolved[0]
        let last = resolved[resolved.count - 1]
        if minimum < first.location { appendInterval(minimum, min(maximum, first.location), first.ink, first.ink) }
        if resolved.count > 1 {
            for index in 0..<(resolved.count - 1) {
                let a = resolved[index]
                let b = resolved[index + 1]
                appendInterval(a.location, b.location, a.ink, b.ink)
            }
        }
        if maximum > last.location { appendInterval(max(minimum, last.location), maximum, last.ink, last.ink) }
        return result
    }
    private struct Point { let x, y, t: Double }
    private static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    private static func fraction(_ value: Double, between lower: Double, and upper: Double) -> Double {
        let scale = max(1, abs(value), abs(lower), abs(upper))
        let a = lower / scale
        let b = upper / scale
        guard a != b else { return 0 }
        return clamp((value / scale - a) / (b - a))
    }
    private static func valid(_ rect: Rect) -> Bool {
        rect.isFinite && rect.width > 0 && rect.height > 0
    }
    private static func clipped(_ points: [Point], at threshold: Double, lower: Bool) -> [Point] {
        guard var previous = points.last else { return [] }
        var output: [Point] = []
        output.reserveCapacity(points.count + 2)
        func inside(_ p: Point) -> Bool { lower ? p.t >= threshold : p.t <= threshold }
        for current in points {
            let previousInside = inside(previous)
            let currentInside = inside(current)
            if previousInside != currentInside {
                let progress = fraction(threshold, between: previous.t, and: current.t)
                output.append(
                    Point(
                        x: previous.x + (current.x - previous.x) * progress,
                        y: previous.y + (current.y - previous.y) * progress, t: threshold))
            }
            if currentInside { output.append(current) }
            previous = current
        }
        return output
    }
    private static func solid(_ points: [UIChartVertex], origin: Rect, color: Ink) -> [Vertex] {
        [0, 1, 2, 0, 2, 3].map { index in
            let p = points[index]
            return Vertex(position: .init(origin.x + p.x, origin.y + p.y), ink: color)
        }
    }
}
