import Foundation

/// One centered mark. `size` is its full side length or circle diameter.
public struct UIBatchMark: Codable, Sendable, Equatable {
    public enum Shape: String, Codable, Sendable { case square, circle }
    public var x, y, size, opacity: Double
    public init(_ x: Double, _ y: Double, _ size: Double, opacity: Double = 1) {
        self.x = x
        self.y = y
        self.size = size
        self.opacity = opacity
    }
}

/// CPU geometry shared by command consumers and Metal. Each visible mark emits exactly six vertices.
public enum UIBatchDrawing {
    public struct Vertex: Sendable, Equatable {
        public let position, uv: UIChartVertex
        /// Clamped premultiplied color, resolved once for the shared ink.
        public let ink: Ink
        public init(position: UIChartVertex, uv: UIChartVertex, ink: Ink) {
            self.position = position
            self.uv = uv
            self.ink = ink
        }
    }
    public static func vertices(_ marks: [UIBatchMark], ink: Ink, clip: Rect? = nil, resolveInk: (Ink) -> Ink = { $0 })
        -> [Vertex]
    {
        if let clip, !valid(clip) { return [] }
        guard let color = premultiplied(resolveInk(ink)) else { return [] }
        var result: [Vertex] = []
        result.reserveCapacity(min(marks.count, 100_000) * 6)
        for mark in marks {
            guard [mark.x, mark.y, mark.size, mark.opacity].allSatisfy(\.isFinite), mark.size > 0, mark.opacity > 0
            else { continue }
            let half = mark.size / 2
            let rect = Rect(mark.x - half, mark.y - half, mark.size, mark.size)
            guard valid(rect) else { continue }
            let visible = clip.map { rect.clipped(to: $0) } ?? rect
            guard valid(visible) else { continue }
            let alpha = min(1, max(0, mark.opacity))
            let c = Ink(color.r * alpha, color.g * alpha, color.b * alpha, color.a * alpha)
            guard c.a > 0 else { continue }
            let corners = [
                UIChartVertex(visible.x, visible.y), .init(visible.x + visible.width, visible.y),
                .init(visible.x + visible.width, visible.y + visible.height),
                .init(visible.x, visible.y + visible.height),
            ]
            for i in [0, 1, 2, 0, 2, 3] {
                let p = corners[i]
                result.append(
                    .init(position: p, uv: .init((p.x - rect.x) / mark.size, (p.y - rect.y) / mark.size), ink: c))
            }
        }
        return result
    }
    public static func premultiplied(_ color: Ink) -> Ink? {
        guard [color.r, color.g, color.b, color.a].allSatisfy(\.isFinite) else { return nil }
        let a = min(1, max(0, color.a))
        return Ink(min(1, max(0, color.r)) * a, min(1, max(0, color.g)) * a, min(1, max(0, color.b)) * a, a)
    }
    public static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, rect.x + rect.width, rect.y + rect.height].allSatisfy(\.isFinite)
            && rect.width > 0 && rect.height > 0
    }
}

/// Canvas two-circle radial geometry. Coordinates/radii are normalized to rect; circles may be nonconcentric.
public enum UIRadialGradient {
    public struct Geometry: Sendable, Equatable {
        public let rect: Rect, from: UIChartVertex, to: UIChartVertex, fromRadius: Double, toRadius: Double
        /// Coordinates relative to the first center in a common bounded unit.
        public let delta: UIChartVertex, radius: Double, radiusDelta: Double
        private let widthUnit, heightUnit, divisor, centerX, centerY: Double
        public init?(in rect: Rect, from: UIChartVertex, fromRadius: Double, to: UIChartVertex, toRadius: Double) {
            guard UIBatchDrawing.valid(rect),
                [from.x, from.y, to.x, to.y, fromRadius, toRadius].allSatisfy(\.isFinite), fromRadius >= 0,
                toRadius >= 0
            else { return nil }
            let base = max(rect.width, rect.height)
            let wx = rect.width / base
            let hy = rect.height / base
            let r = min(rect.width, rect.height) / base
            let cx = from.x * wx
            let cy = from.y * hy
            let tx = to.x * wx
            let ty = to.y * hy
            let r0 = fromRadius * r
            let r1 = toRadius * r
            guard [cx, cy, tx, ty, r0, r1].allSatisfy(\.isFinite) else { return nil }
            let divisor = max(1, abs(cx), abs(cy), abs(tx), abs(ty), r0, r1)
            self.rect = rect
            self.from = from
            self.to = to
            self.fromRadius = fromRadius
            self.toRadius = toRadius
            self.widthUnit = wx
            self.heightUnit = hy
            self.divisor = divisor
            self.centerX = cx / divisor
            self.centerY = cy / divisor
            self.delta = .init(tx / divisor - cx / divisor, ty / divisor - cy / divisor)
            self.radius = r0 / divisor
            self.radiusDelta = r1 / divisor - r0 / divisor
        }
        public func coordinate(_ point: UIChartVertex) -> UIChartVertex? {
            guard point.x.isFinite, point.y.isFinite else { return nil }
            let x = ((point.x - rect.x) / rect.width) * widthUnit / divisor - centerX
            let y = ((point.y - rect.y) / rect.height) * heightUnit / divisor - centerY
            guard x.isFinite, y.isFinite else { return nil }
            return .init(x, y)
        }
        public func progress(at point: UIChartVertex) -> Double? {
            coordinate(point).flatMap {
                UIRadialGradient.progress(relative: $0, delta: delta, radius: radius, radiusDelta: radiusDelta)
            }
        }
    }
    /// Greatest finite cone intersection with nonnegative radius. Identical circles and indeterminate cones are transparent.
    /// Scaling before products avoids overflow; a linear cone is solved without dividing by a vanishing quadratic term.
    public static func progress(relative p: UIChartVertex, delta d: UIChartVertex, radius: Double, radiusDelta: Double)
        -> Double?
    {
        guard [p.x, p.y, d.x, d.y, radius, radiusDelta].allSatisfy(\.isFinite), radius >= 0 else { return nil }
        if d.x == 0 && d.y == 0 && radiusDelta == 0 { return nil }
        let scale = max(abs(p.x), abs(p.y), abs(d.x), abs(d.y), abs(radius), abs(radiusDelta))
        guard scale > 0 else { return nil }
        let x = p.x / scale
        let y = p.y / scale
        let dx = d.x / scale
        let dy = d.y / scale
        let r = radius / scale
        let dr = radiusDelta / scale
        let distance = dx * dx + dy * dy
        let change = dr * dr
        let a = distance - change
        let b = -2 * (x * dx + y * dy + r * dr)
        let c = x * x + y * y - r * r
        let epsilon = 1e-7
        let aTolerance = epsilon * max(distance, change)
        let bTolerance = epsilon * 2 * (abs(x * dx) + abs(y * dy) + abs(r * dr))
        func accepts(_ t: Double) -> Bool { t.isFinite && r + t * dr >= 0 }
        if abs(a) <= aTolerance {
            guard abs(b) > bTolerance else { return nil }
            let t = -c / b
            return accepts(t) ? t : nil
        }
        let discriminant = b * b - 4 * a * c
        guard discriminant >= 0 else { return nil }
        let root = sqrt(discriminant)
        let q = -0.5 * (b + (b < 0 ? -root : root))
        let first = q == 0 ? -b / (2 * a) : q / a
        let second = q == 0 ? first : c / q
        return [first, second].filter(accepts).max()
    }
    /// Bounded GPU stop location. Keeping an exact binary exponent separate
    /// prevents a remote finite stop from rounding ordinary locations to zero.
    public struct StopLocation: Sendable, Equatable {
        public let significand: Float, exponent: Int32
        public init?(_ value: Double) {
            guard value.isFinite else { return nil }
            if value == 0 {
                significand = 0
                exponent = -2048
            } else {
                significand = Float(value < 0 ? -abs(value).significand : abs(value).significand)
                exponent = Int32(abs(value).exponent)
            }
        }
        public func isLessThanOrEqual(to other: Self) -> Bool {
            if significand == 0 || other.significand == 0 { return significand <= other.significand }
            if (significand < 0) != (other.significand < 0) { return significand < other.significand }
            if exponent != other.exponent {
                return significand > 0 ? exponent < other.exponent : exponent > other.exponent
            }
            return significand <= other.significand
        }
        /// Scale only the chosen interval, matching Metal's ldexp path. Each
        /// product is bounded even for opposite Double-extreme endpoints.
        public static func fraction(_ value: Self, between lower: Self, and upper: Self) -> Float {
            let exponent = max(value.exponent, lower.exponent, upper.exponent)
            func scaled(_ p: Self) -> Float {
                Float(
                    sign: p.significand < 0 ? .minus : .plus, exponent: Int(p.exponent - exponent),
                    significand: abs(p.significand))
            }
            let x = scaled(value)
            let a = scaled(lower)
            let b = scaled(upper)
            let length = b - a
            return length > 0 ? min(1, max(0, (x - a) / length)) : 1
        }
    }
    /// CSS stop fix-up in source order. Returned inks are resolved, premultiplied and role-free.
    public static func resolvedStops(_ stops: [UIGradientStop], resolveInk: (Ink) -> Ink = { $0 }) -> [UIGradientStop]?
    {
        guard !stops.isEmpty, stops.allSatisfy({ $0.location.isFinite }) else { return nil }
        var result: [UIGradientStop] = []
        result.reserveCapacity(stops.count)
        for stop in stops {
            guard let color = UIBatchDrawing.premultiplied(resolveInk(stop.ink)) else { return nil }
            result.append(.init(max(result.last?.location ?? stop.location, stop.location), color))
        }
        return result
    }
    /// Binary-search interpolation, including hard duplicates and endpoint extension. Input must be resolvedStops output.
    public static func color(at progress: Double, stops: [UIGradientStop]) -> Ink? {
        guard progress.isFinite, !stops.isEmpty else { return nil }
        var low = 0
        var high = stops.count
        while low < high {
            let m = low + (high - low) / 2
            if stops[m].location <= progress { low = m + 1 } else { high = m }
        }
        if low == 0 { return stops[0].ink }
        if low == stops.count { return stops[stops.count - 1].ink }
        let a = stops[low - 1]
        let b = stops[low]
        let scale = max(1, abs(progress), abs(a.location), abs(b.location))
        let lower = a.location / scale
        let upper = b.location / scale
        let t = upper == lower ? 1 : min(1, max(0, (progress / scale - lower) / (upper - lower)))
        return Ink(
            a.ink.r + (b.ink.r - a.ink.r) * t, a.ink.g + (b.ink.g - a.ink.g) * t, a.ink.b + (b.ink.b - a.ink.b) * t,
            a.ink.a + (b.ink.a - a.ink.a) * t)
    }
    public static func color(at point: UIChartVertex, geometry: Geometry, stops: [UIGradientStop]) -> Ink? {
        geometry.progress(at: point).flatMap { color(at: $0, stops: stops) }
    }
}
