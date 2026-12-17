import Foundation

/// Source orthographic dot globe. Vectors and raised great circles are built
/// once, while host-supplied monotonic ticks own all motion and visibility.
public struct UIGlobe: Sendable {
    public struct Hub: Sendable, Equatable {
        public let name: String, longitude, latitude: Double
        public init(_ name: String, _ longitude: Double, _ latitude: Double) {
            self.name = name
            self.longitude = longitude
            self.latitude = latitude
        }
    }
    public struct Route: Sendable, Equatable {
        public let from, to: Int, color: Ink, ms: Double?
        public init(from: Int, to: Int, color: Ink = .accent, ms: Double? = nil) {
            self.from = from
            self.to = to
            self.color = color
            self.ms = ms.flatMap { $0.isFinite ? $0 : nil }
        }
    }
    public enum Key: Sendable { case left, right, up, down, home, end, enter, space, escape }
    public enum Effect: Sendable, Equatable {
        case capturePointer(Bool)
        case focus(String)
    }
    public struct Layout: Sendable {
        public let bounds, toggle, globe, list: Rect, rows: [Rect]
        public let stacked: Bool
        public var radius: Double { min(globe.width, globe.height) * 0.42 }
        public var center: UIChartVertex { .init(globe.x + globe.width / 2, globe.y + globe.height / 2) }
    }
    struct Prepared: Sendable {
        let width, viewportWidth, height, globeWidth, globeHeight, controlHeight, rowHeight, listHeight, toggleWidth,
            headerHeight: Double, stacked, coarse: Bool, labels, latencies: [String], labelLines: [[String]],
            rowHeights, latencyWidths: [Double], headerLines: [String]
    }
    struct Drag: Sendable { var x, y, time: Double, touch: Bool }
    public let hubs: [Hub], routes: [Route], landVectors: [UIGeographyProjection.Vector],
        arcs: [[UIGeographyProjection.Vector]], hubVectors: [UIGeographyProjection.Vector], height: Double
    public private(set) var yaw = -10.0 * Double.pi / 180, pitch = -20.0 * Double.pi / 180
    private(set) var velocityYaw = 0.0, velocityPitch = 0.0, heads: [Double]
    public private(set) var autoRotate = true, highlightedRoute: Int?, focusedRoute: Int?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, hasRevealed = false, animationTime = 0.0,
        geometryRevision = 0, metricRevision = 0
    var prepared: Prepared?, dragState: Drag?, entranceAt: Double?, initialized = false, effects: [Effect] = []
    public init(hubs: [Hub], routes: [Route], land: [Double]? = nil, height: Double = 440) {
        self.hubs = hubs
        self.height = height.isFinite ? max(0, height) : 440
        let valid = Set(hubs.indices.filter { hubs[$0].longitude.isFinite && hubs[$0].latitude.isFinite })
        let filtered = routes.filter { valid.contains($0.from) && valid.contains($0.to) }
        self.routes = filtered
        let hubVectors = hubs.map { hub in
            hub.longitude.isFinite && hub.latitude.isFinite
                ? UIGeographyProjection.vector(lon: hub.longitude, lat: hub.latitude) : .init(0, 0, -2)
        }
        self.hubVectors = hubVectors
        arcs = filtered.map { UIGeographyProjection.arc(from: hubVectors[$0.from], to: hubVectors[$0.to]) }
        heads = filtered.indices.map { (Double($0) * 0.37).truncatingRemainder(dividingBy: 1) }
        let land = land ?? UIGeographyData.land
        var points: [UIGeographyProjection.Vector] = []
        if land.count >= 2 {
            for i in stride(from: 0, to: land.count - 1, by: 2) where land[i].isFinite && land[i + 1].isFinite {
                points.append(UIGeographyProjection.vector(lon: land[i], lat: land[i + 1]))
            }
        }
        landVectors = points
    }
    func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var isDragging: Bool { dragState != nil }
    public var isCoasting: Bool { abs(velocityYaw) + abs(velocityPitch) >= 0.002 }
    public var isAnimating: Bool {
        visible
            && (autoRotate || (dragState == nil && isCoasting) || (!reducedMotion && (!routes.isEmpty || !hubs.isEmpty))
                || entranceAt != nil)
    }
    public var nextDeadline: Double? { nil }
    public var preferredFrameInterval: Double { prepared?.coarse == true ? 1.0 / 30 : 1.0 / 60 }
    public var contentSize: (width: Double, height: Double) { (prepared?.width ?? 0, prepared?.height ?? 0) }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false, inView: Bool? = nil) {
        guard accepts(now) else { return }
        let dt = initialized && self.visible && visible ? min(0.05, max(0, now - lastTime)) : 0
        if !initialized { autoRotate = !reducedMotion }
        initialized = true
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if visible, inView ?? visible, !hasRevealed {
            hasRevealed = true
            entranceAt = reducedMotion ? nil : now
        }
        if !visible || reducedMotion { entranceAt = nil }
        if let start = entranceAt, now - start >= 0.8 { entranceAt = nil }
        if !visible, dragState != nil {
            dragState = nil
            velocityYaw = 0
            velocityPitch = 0
            effects.append(.capturePointer(false))
        }
        guard visible else { return }
        if dragState == nil {
            yaw = (yaw + (velocityYaw + (autoRotate ? 0.12 : 0)) * dt).truncatingRemainder(dividingBy: Double.pi * 2)
            pitch = min(1.2, max(-1.2, pitch + velocityPitch * dt))
            velocityYaw *= pow(0.95, dt * 60)
            velocityPitch *= pow(0.9, dt * 60)
            if abs(velocityYaw) + abs(velocityPitch) < 0.002 {
                velocityYaw = 0
                velocityPitch = 0
            }
        }
        if !reducedMotion {
            animationTime = (animationTime + dt).truncatingRemainder(dividingBy: 2)
            for i in heads.indices {
                heads[i] = (heads[i] + dt * (0.25 + (Double(i) * 0.13).truncatingRemainder(dividingBy: 0.2)))
                    .truncatingRemainder(dividingBy: 1.6)
            }
        }
    }
    public mutating func setAutoRotate(_ value: Bool, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        if autoRotate != value {
            autoRotate = value
            metricRevision += 1
        }
    }
    public mutating func highlight(_ route: Int?, at now: Double, toggle: Bool = false) {
        guard accepts(now), route == nil || routes.indices.contains(route!) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        highlightedRoute = toggle && highlightedRoute == route ? nil : route
    }
    public mutating func focus(_ route: Int?, at now: Double) {
        guard accepts(now), route == nil || routes.indices.contains(route!) else { return }
        focusedRoute = route
        highlight(route, at: now)
    }
    public mutating func outside(at now: Double) { highlight(nil, at: now) }
    public func routeIndex(for value: String, id: String = "globe") -> Int? {
        let prefix = id + ".route."
        guard value.hasPrefix(prefix), let i = Int(value.dropFirst(prefix.count)), routes.indices.contains(i) else {
            return nil
        }
        return i
    }
    @discardableResult public mutating func activate(
        _ value: String, id: String = "globe", at now: Double, touch: Bool = false
    ) -> Bool {
        guard accepts(now) else { return false }
        if value == id + ".auto" {
            setAutoRotate(!autoRotate, at: now)
            return true
        }
        guard let i = routeIndex(for: value, id: id) else { return false }
        highlight(i, at: now, toggle: touch)
        return true
    }
    @discardableResult public mutating func beginDrag(
        x: Double, y: Double, in bounds: Rect, at now: Double, touch: Bool = false, id: String = "globe",
        previousTime: Double? = nil
    ) -> Bool {
        guard accepts(now), x.isFinite, y.isFinite,
            previousTime == nil || (previousTime!.isFinite && previousTime! <= now), visible,
            let g = layout(in: bounds), g.globe.contains(x, y), g.radius > 0
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        dragState = Drag(x: x, y: y, time: previousTime ?? now, touch: touch)
        velocityYaw = 0
        velocityPitch = 0
        effects.append(.capturePointer(true))
        effects.append(.focus(id + ".surface"))
        return true
    }
    @discardableResult public mutating func drag(x: Double, y: Double, in bounds: Rect, at now: Double) -> Bool {
        guard accepts(now), x.isFinite, y.isFinite, let drag = dragState, let g = layout(in: bounds), g.radius > 0
        else { return false }
        let dx = x - drag.x
        let dy = drag.touch ? 0 : y - drag.y
        let dt = max(0.001, now - drag.time)
        let deltaYaw = dx / g.radius
        let deltaPitch = dy / g.radius
        guard [deltaYaw, deltaPitch, deltaYaw / dt, deltaPitch / dt].allSatisfy(\.isFinite) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        yaw = (yaw + deltaYaw).truncatingRemainder(dividingBy: Double.pi * 2)
        pitch = min(1.2, max(-1.2, pitch + deltaPitch))
        velocityYaw = deltaYaw / dt * 0.6
        velocityPitch = deltaPitch / dt * 0.6
        dragState = Drag(x: x, y: y, time: now, touch: drag.touch)
        return true
    }
    public mutating func endDrag(at now: Double, cancelled: Bool = false) {
        guard accepts(now), dragState != nil else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        dragState = nil
        effects.append(.capturePointer(false))
    }
    @discardableResult public mutating func key(
        _ key: Key, from value: String, id: String = "globe", at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), !modifiers.reservesNavigation else { return false }
        if key == .escape {
            outside(at: now)
            endDrag(at: now, cancelled: true)
            return true
        }
        if key == .enter || key == .space { return activate(value, id: id, at: now) }
        guard let i = routeIndex(for: value, id: id), !routes.isEmpty else { return false }
        let next: Int
        switch key {
        case .up, .left: next = (i + routes.count - 1) % routes.count
        case .down, .right: next = (i + 1) % routes.count
        case .home: next = 0
        case .end: next = routes.count - 1
        default: return false
        }
        focus(next, at: now)
        effects.append(.focus(id + ".route.\(next)"))
        return true
    }
    public func projection(_ vector: UIGeographyProjection.Vector, in g: Layout) -> UIGeographyProjection.Vector {
        UIGeographyProjection.project(vector, yaw: yaw, pitch: pitch, center: g.center, radius: g.radius)
    }
    public func landMarks(in g: Layout) -> [UIBatchMark] {
        landVectors.compactMap { v in
            let p = projection(v, in: g)
            guard p.z >= (-0.08) else { return nil }
            let k = p.z < 0 ? 0 : 1 + min(7, Int(floor(p.z * 8)))
            let alpha = k == 0 ? 0.08 : 0.25 + ((Double(k) - 0.5) / 8) * 0.6
            let size = 1.1 + max(0, p.z) * 0.9
            return UIBatchMark(p.x, p.y, size, opacity: alpha)
        }
    }
    public var entrance: (opacity: Double, scale: Double) {
        guard hasRevealed else { return (0, 0.92) }
        guard let at = entranceAt else { return (1, 1) }
        let p = UIFeedbackCurve.easeOut.value((lastTime - at) / 0.8)
        return (p, 0.92 + 0.08 * p)
    }
}

extension UIGlobe {
    mutating func recordGeometryPreparation() { geometryRevision += 1 }
}
