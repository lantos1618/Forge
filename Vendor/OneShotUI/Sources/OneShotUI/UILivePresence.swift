import CoreText
import Foundation

/// Local presentation of externally supplied presence. This type never broadcasts
/// or samples a pointer: the host injects actual user events and consumes effects.
public struct UILivePresence: Sendable {
    public struct Collaborator: Sendable, Equatable {
        public var name: String, color: Ink
        public init(_ name: String, color: Ink) {
            self.name = name
            self.color = color
        }
    }
    public struct Point: Sendable, Equatable, Codable {
        public var x, y: Double
        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }
    }
    public struct Cursor: Sendable, Equatable {
        public var id: String?, name: String, color: Ink, x: Double, y: Double
        public init(id: String? = nil, name: String, color: Ink, x: Double, y: Double) {
            self.id = id
            self.name = name
            self.color = color
            self.x = x
            self.y = y
        }
        public var key: String { id ?? name }
    }
    public enum PointerKind: Sendable { case mouse, touch, pen }
    public enum Effect: Sendable, Equatable { case cursorMoved(Point?) }
    public private(set) var cursors: [Cursor], me: Collaborator?, label: String
    private(set) var lastTime = 0.0, geometryRevision = 0, metricRevision = 0
    public private(set) var contentSize = Rect(0, 0, 0, 240)
    public private(set) var mine: Point?
    private var displayedMine: Point?, ownOpacity = UIFeedbackValue(0)
    public var mineOpacity: Double { ownOpacity.value }
    private var positions: [String: Point] = [:], badgeWidths: [String: Double] = [:]
    private var width = -1.0, canvasHeight = 200.0, headerHeight = 28.0, visible = false, reduced = false,
        gliding = false
    private var effects: [Effect] = []
    public init(cursors: [Cursor] = [], me: Collaborator? = nil, label: String = "Shared document") {
        self.cursors = cursors
        self.me = me
        self.label = label
    }
    public var people: [Collaborator] {
        (me.map { [$0] } ?? []) + cursors.map { Collaborator($0.name, color: $0.color) }
    }
    public var countLabel: String { people.count == 1 ? "1 person here" : "\(people.count) people here" }
    public var accessibilityLabel: String {
        let names = people.map(\.name)
        return names.isEmpty ? label : label + ": " + names.formatted(.list(type: .and)) + " editing"
    }
    public var isAnimating: Bool { visible && ((!reduced && gliding) || ownOpacity.isAnimating) }
    public var preferredFrameInterval: Double { 1 / 60 }
    public func displayedPosition(for key: String) -> Point? { positions[key] }
    public mutating func synchronize(cursors: [Cursor], me: Collaborator?, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        advance(at: now, visible: visible, reducedMotion: reduced)
        self.cursors = cursors
        self.me = me
        if me == nil {
            mine = nil
            displayedMine = nil
            ownOpacity.reset(0)
        }
        updateMetrics()
        if width >= 0 { step(0) }
    }
    public mutating func prepare(width: Double, canvasHeight: Double = 200, actionHeight: Double = 0) {
        guard width.isFinite, canvasHeight.isFinite, actionHeight.isFinite, width >= 0 else { return }
        let h = max(200, canvasHeight)
        let header = max(28, actionHeight)
        if self.width != width || self.canvasHeight != h || headerHeight != header {
            self.width = width
            self.canvasHeight = h
            headerHeight = header
            contentSize = Rect(0, 0, width, h + header + 12)
            geometryRevision += 1
            step(0)
        }
        updateMetrics()
    }
    private mutating func updateMetrics() {
        let labels = Set(cursors.map { ($0.name.components(separatedBy: " ").first ?? "") } + ["You"])
        guard Set(badgeWidths.keys) != labels else { return }
        badgeWidths = Dictionary(
            uniqueKeysWithValues: labels.map {
                (
                    $0,
                    ceil(
                        CTLineGetTypographicBounds(
                            CTLineCreateWithAttributedString(
                                TextTypography.attributed(
                                    [StyledTextRun($0, .text, style: TextStyle(bold: true))], size: 11)), nil, nil, nil)
                    ) + 16
                )
            })
        metricRevision += 1
    }
    private mutating func step(_ dt: Double) {
        var next: [String: Point] = [:]
        var busy = false
        for c in cursors where c.x.isFinite && c.y.isFinite {
            let target = Point(c.x * max(0, width), c.y * canvasHeight)
            var p = positions[c.key] ?? target
            if reduced {
                p = target
            } else {
                let k = min(1, max(0, dt) * 2.2)
                p.x += (target.x - p.x) * k
                p.y += (target.y - p.y) * k
                if abs(target.x - p.x) + abs(target.y - p.y) < 0.5 { p = target } else { busy = true }
            }
            next[c.key] = p
        }
        positions = next
        gliding = busy
    }
    public mutating func advance(at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard now.isFinite, now >= lastTime else { return }
        let dt = self.visible && visible ? min(0.05, now - lastTime) : 0
        lastTime = now
        self.visible = visible
        reduced = reducedMotion
        ownOpacity.advance(at: now, snap: !visible)
        if ownOpacity.value == 0 && mine == nil { displayedMine = nil }
        if reducedMotion || visible { step(dt) }
    }
    public func canvasBounds(in rect: Rect) -> Rect {
        Rect(rect.x, rect.y + headerHeight + 12, max(0, rect.width), canvasHeight)
    }
    public func actionBounds(in rect: Rect) -> Rect {
        Rect(rect.x + max(0, rect.width - 32), rect.y + (headerHeight - 32) / 2, 32, 32)
    }
    @discardableResult public mutating func pointerMove(_ point: Point, at time: Double? = nil) -> Bool {
        let now = time ?? lastTime
        guard visible, me != nil, point.x.isFinite, point.y.isFinite, now.isFinite, now >= lastTime else {
            return false
        }
        advance(at: now, visible: visible, reducedMotion: reduced)
        mine = point
        displayedMine = point
        ownOpacity.retarget(1, at: now, duration: 0.15, curve: .standard)
        effects.append(
            .cursorMoved(Point(point.x / (width == 0 ? 1 : width), point.y / (canvasHeight == 0 ? 1 : canvasHeight))))
        return true
    }
    @discardableResult public mutating func pointerDown(_ point: Point, at now: Double? = nil) -> Bool {
        pointerMove(point, at: now)
    }
    public mutating func pointerLeave(kind: PointerKind, at time: Double? = nil) {
        let now = time ?? lastTime
        guard me != nil, kind == .mouse, now.isFinite, now >= lastTime else { return }
        advance(at: now, visible: visible, reducedMotion: reduced)
        mine = nil
        ownOpacity.retarget(0, at: now, duration: 0.15, curve: .standard, snap: !visible)
        effects.append(.cursorMoved(nil))
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public func draw<L: ControlDrawing>(id: String, in rect: Rect, actionWidth: Double = 0, into list: inout L) {
        guard rect.width == width else { return }
        let all = people
        for i in all.indices.reversed() {
            let r = Rect(rect.x + Double(i) * 24, rect.y + (headerHeight - 28) / 2, 28, 28)
            let p = all[i]
            list.commands.append(.ellipse(r.inset(-3.5), p.color))
            list.commands.append(.ellipse(r.inset(-2), .panel))
            let first = list.hits.count
            UIAvatar.draw(.init(p.name), id: id + ".avatar.\(i)", in: r, into: &list)
            for j in first..<list.hits.count { list.hits[j].accessibility.only = true }
        }
        let countX = rect.x + Double(max(0, all.count - 1)) * 24 + (all.isEmpty ? 0 : 28) + 8
        list.commands.append(
            .rightText(
                Rect(
                    countX, rect.y + (headerHeight - 20) / 2,
                    max(0, rect.width - (countX - rect.x) - actionWidth - (actionWidth > 0 ? 8 : 0)), 20), countLabel,
                12, .muted, false))
        let count = ControlRegion<L.Action>(
            Rect(countX, rect.y, max(0, rect.width - (countX - rect.x) - actionWidth), headerHeight), .choose,
            id + ".count", accessibility: .init(label: countLabel, role: .staticText, only: true))
        list.hits.append(count)
        let canvas = canvasBounds(in: rect)
        list.commands.append(.rounded(canvas, 8, .background))
        list.commands.append(.roundedStroke(canvas.inset(0.5), 8, 1, .line))
        let group = ControlRegion<L.Action>(
            canvas, .choose, id + ".canvas", accessibility: .init(label: accessibilityLabel, role: .group, only: true))
        list.hits.append(group)
    }
    /// Draw after canvas children. All cursor pixels and names are decorative;
    /// the canvas group and descriptive avatars carry the accessible content.
    public func drawCursors<L: ControlDrawing>(in rect: Rect, into list: inout L) {
        let canvas = canvasBounds(in: rect)
        list.commands.append(.clipRounded(canvas, 8))
        defer { list.commands.append(.unclip) }
        for c in cursors {
            if let p = positions[c.key] {
                drawCursor(
                    at: p, name: (c.name.components(separatedBy: " ").first ?? ""), color: c.color, canvas: canvas,
                    into: &list)
            }
        }
        if let me, let displayedMine, ownOpacity.value > 0 {
            drawCursor(
                at: displayedMine, name: "You", color: me.color, canvas: canvas, opacity: ownOpacity.value, into: &list)
        }
    }
    private func drawCursor<L: ControlDrawing>(
        at p: Point, name: String, color: Ink, canvas: Rect, opacity: Double = 1, into list: inout L
    ) {
        let x = canvas.x + p.x
        let y = canvas.y + p.y
        let color = color.opacity(opacity)
        let verts = [Point(1, 1), Point(14, 8), Point(8, 9.6), Point(5.4, 16)]
        list.commands.append(.triangle(x + 1, y + 1, x + 14, y + 8, x + 8, y + 9.6, color))
        list.commands.append(.triangle(x + 1, y + 1, x + 8, y + 9.6, x + 5.4, y + 16, color))
        for i in verts.indices {
            let a = verts[i]
            let b = verts[(i + 1) % verts.count]
            list.commands.append(.line(x + a.x, y + a.y, x + b.x, y + b.y, 1.4, Ink(1, 1, 1, opacity)))
        }
        let badge = Rect(x + 12, y + 14, badgeWidths[name] ?? 16, 20)
        list.commands.append(.rounded(badge, 5, color))
        list.commands.append(
            .styledText(
                Rect(badge.x + 8, badge.y + 2, max(0, badge.width - 16), 18),
                [StyledTextRun(name, .onPrimary.opacity(opacity), style: TextStyle(bold: true))], 11, false))
    }
}
