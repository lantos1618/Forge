import Foundation

/// Native SignaturePad, OneShot UI0.13.0 src/lib/editor.tsx,
/// commit83a885a0c3893547752ca8f33aea8c3add2ede92. Pointer times are seconds.
/// Coordinates are normalized for native resizing; widths remain CSS-point widths.
/// Prepared vector meshes change only with input, undo/clear or canvas size.
public struct UISignaturePad: Sendable {
    public enum PointerKind: Sendable { case mouse, pen, touch }
    public enum ConfirmResult: Equatable, Sendable {
        case empty
        case confirmed(Int)
        case exportFailed
    }
    public struct Point: Sendable, Equatable {
        public let x, y, time, width: Double
    }
    public struct Stroke: Sendable, Equatable { public fileprivate(set) var points: [Point] }
    public struct Snapshot: Sendable, Equatable {
        public let strokes: [Stroke]
        public var strokeCount: Int { strokes.count }
    }
    public struct Layout: Sendable {
        public let bounds, pad, undo, clear, confirm: Rect
    }
    public struct Pose: Sendable { public let offset, scale: Double }
    public let canvasHeight: Double
    public private(set) var strokes: [Stroke] = []
    private(set) var meshes: [[UIChartVertex]] = []
    public private(set) var isDrawing = false
    public private(set) var confirmed = false
    public private(set) var announcement = ""
    private(set) var rejectionAt: Double?
    private(set) var confirmationAt: Double?
    private var preparedWidth = 0.0, preparedHeight = 0.0
    private var lastTime: Double?
    private var guideFrom = 1.0, guideTo = 1.0
    private var guideAt: Double?

    public init(height: Double = 170) { canvasHeight = height.isFinite && height > 0 ? height : 170 }
    public var strokeCount: Int { strokes.count }
    public var snapshot: Snapshot { Snapshot(strokes: strokes) }
    public var canvasLabel: String {
        strokes.isEmpty
            ? "Signature area, draw with mouse, pen or finger"
            : "Signature, \(strokes.count) " + (strokes.count == 1 ? "stroke" : "strokes")
    }
    public func height(width: Double) -> Double { canvasHeight + 12 + (width >= 216 ? 32 : 72) }
    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    public func layout(in rect: Rect) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            let zero = Rect(0, 0, 0, 0)
            return Layout(bounds: zero, pad: zero, undo: zero, clear: zero, confirm: zero)
        }
        let pad = Rect(rect.x, rect.y, rect.width, min(canvasHeight, rect.height))
        let toolbarY = pad.y + pad.height + 12
        let stacked = rect.width < 216
        let undo = Rect(rect.x, toolbarY, min(60, rect.width), 32)
        let clear = Rect(rect.x + min(68, rect.width), toolbarY, min(60, max(0, rect.width - 68)), 32)
        let confirm = Rect(
            stacked ? rect.x : rect.x + rect.width - 80, toolbarY + (stacked ? 40 : 0), min(80, rect.width), 32)
        return Layout(bounds: rect, pad: pad, undo: undo, clear: clear, confirm: confirm)
    }
    private static func local(_ p: Point, width: Double, height: Double) -> UIChartVertex {
        UIChartVertex(p.x * width, p.y * height)
    }
    private static func joined(_ strip: [UIChartVertex], to vertices: inout [UIChartVertex]) {
        guard let first = strip.first else { return }
        if let last = vertices.last {
            vertices.append(last)
            vertices.append(first)
        }
        vertices.append(contentsOf: strip)
    }
    private static func disk(_ center: UIChartVertex, radius: Double) -> [UIChartVertex] {
        var result: [UIChartVertex] = []
        for step in 0...12 {
            let angle = Double(step) * 2 * Double.pi / 12
            result.append(center)
            result.append(UIChartVertex(center.x + cos(angle) * radius, center.y + sin(angle) * radius))
        }
        return result
    }
    private static func segment(_ stroke: Stroke, index: Int, width: Double, height: Double) -> [UIChartVertex] {
        let a = local(stroke.points[index - 1], width: width, height: height)
        let b = local(stroke.points[index], width: width, height: height)
        let previous = index >= 2 ? local(stroke.points[index - 2], width: width, height: height) : nil
        let start = previous.map { UIChartVertex(($0.x + a.x) / 2, ($0.y + a.y) / 2) } ?? a
        let end = UIChartVertex((a.x + b.x) / 2, (a.y + b.y) / 2)
        let radius = stroke.points[index].width / 2
        // A fixed subdivision cap visibly cuts corners on long captured moves.
        // Quadratic chord error is |start - 2a + end| / (4 * steps²).
        let curvature = hypot((start.x - a.x) + (end.x - a.x), (start.y - a.y) + (end.y - a.y))
        let steps = Int(min(512, max(2, ceil(sqrt(curvature / (4 * 0.125))))))
        var vertices: [UIChartVertex] = []
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            let u = 1 - t
            let p = UIChartVertex(
                u * u * start.x + 2 * u * t * a.x + t * t * end.x, u * u * start.y + 2 * u * t * a.y + t * t * end.y)
            let dx = 2 * u * (a.x - start.x) + 2 * t * (end.x - a.x)
            let dy = 2 * u * (a.y - start.y) + 2 * t * (end.y - a.y)
            let length = hypot(dx, dy)
            let nx = length > 0.000001 ? -dy / length : 0
            let ny = length > 0.000001 ? dx / length : 1
            vertices.append(UIChartVertex(p.x + nx * radius, p.y + ny * radius))
            vertices.append(UIChartVertex(p.x - nx * radius, p.y - ny * radius))
        }
        joined(disk(start, radius: radius), to: &vertices)
        joined(disk(end, radius: radius), to: &vertices)
        return vertices
    }
    private static func mesh(_ stroke: Stroke, width: Double, height: Double) -> [UIChartVertex] {
        guard let first = stroke.points.first else { return [] }
        if stroke.points.count == 1 { return disk(local(first, width: width, height: height), radius: first.width / 2) }
        var vertices: [UIChartVertex] = []
        for i in 1..<stroke.points.count {
            joined(segment(stroke, index: i, width: width, height: height), to: &vertices)
        }
        return vertices
    }
    /// Only size changes rebuild existing curves. Origin changes while scrolling
    /// need only an affine translation of the cached triangles during draw.
    public mutating func prepare(width: Double, height: Double) {
        guard width.isFinite, height.isFinite, width > 0, height > 0, preparedWidth != width || preparedHeight != height
        else { return }
        preparedWidth = width
        preparedHeight = height
        meshes = strokes.map { Self.mesh($0, width: width, height: height) }
    }
    private mutating func changed() {
        confirmed = false
        rejectionAt = nil
        confirmationAt = nil
        announcement = ""
    }
    /// Source touch-none: a press inside the pad captures immediately in every
    /// direction; there is no sideways-intent threshold for handwriting.
    @discardableResult public mutating func beginPointer(x: Double, y: Double, in pad: Rect, at time: Double) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite, pad.isFiniteAndNonEmpty, pad.contains(x, y)
        else { return false }
        prepare(width: pad.width, height: pad.height)
        let localX = x - pad.x
        let localY = y - pad.y
        let normalizedX = localX / pad.width
        let normalizedY = localY / pad.height
        guard [localX, localY, normalizedX, normalizedY].allSatisfy(\.isFinite) else { return false }
        let point = Point(x: normalizedX, y: normalizedY, time: time, width: 2.2)
        if strokes.isEmpty { setGuide(visible: false, at: time) }
        strokes.append(Stroke(points: [point]))
        meshes.append(Self.disk(Self.local(point, width: pad.width, height: pad.height), radius: 1.1))
        changed()
        isDrawing = true
        lastTime = time
        return true
    }
    @discardableResult public mutating func movePointer(
        x: Double, y: Double, in pad: Rect, at time: Double,
        kind: PointerKind = .mouse, pressure: Double = 0
    ) -> Bool {
        guard accepts(time), isDrawing, x.isFinite, y.isFinite,
            pad.isFiniteAndNonEmpty, let previous = strokes.last?.points.last
        else { return false }
        let localX = x - pad.x
        let localY = y - pad.y
        let normalizedX = localX / pad.width
        let normalizedY = localY / pad.height
        guard [localX, localY, normalizedX, normalizedY].allSatisfy(\.isFinite) else { return false }
        prepare(width: pad.width, height: pad.height)
        let distance = hypot(localX - previous.x * pad.width, localY - previous.y * pad.height)
        let velocity = distance / max(1, (time - previous.time) * 1000)
        let target = kind == .pen && pressure.isFinite && pressure > 0 ? min(1, pressure) * 4 : 3.2 - velocity * 1.2
        let width = max(0.9, min(3.2, target * 0.6 + previous.width * 0.4))
        let point = Point(x: normalizedX, y: normalizedY, time: time, width: width)
        let index = strokes.count - 1
        strokes[index].points.append(point)
        if strokes[index].points.count == 2 { meshes[index] = [] }
        Self.joined(
            Self.segment(strokes[index], index: strokes[index].points.count - 1, width: pad.width, height: pad.height),
            to: &meshes[index])
        lastTime = time
        return true
    }
    /// Pointer cancellation retains its partial stroke, matching the source.
    public mutating func endPointer() { isDrawing = false }
    public mutating func cancelPointer() { isDrawing = false }
    @discardableResult public mutating func undo(at time: Double? = nil) -> Bool {
        let now = time ?? lastTime ?? 0
        guard accepts(now), !strokes.isEmpty else { return false }
        isDrawing = false
        strokes.removeLast()
        meshes.removeLast()
        changed()
        lastTime = now
        if strokes.isEmpty { setGuide(visible: true, at: now) }
        return true
    }
    @discardableResult public mutating func clear(at time: Double? = nil) -> Bool {
        let now = time ?? lastTime ?? 0
        guard accepts(now), !strokes.isEmpty else { return false }
        isDrawing = false
        strokes = []
        meshes = []
        changed()
        lastTime = now
        setGuide(visible: true, at: now)
        return true
    }
    private mutating func setGuide(visible: Bool, at time: Double) {
        guideFrom = guideOpacity(at: time)
        guideTo = visible ? 1 : 0
        guideAt = time
    }
    public func guideOpacity(at time: Double, reducedMotion: Bool = false) -> Double {
        guard !reducedMotion, time.isFinite, let start = guideAt else { return guideTo }
        let fraction = min(1, max(0, (time - start) / 0.3))
        let ease = 1 - pow(1 - fraction, 3)
        return guideFrom + (guideTo - guideFrom) * ease
    }
    /// Optional export receives an immutable normalized snapshot. A failed host
    /// export must not claim confirmation; calling without a callback is valid,
    /// as the source onConfirm prop is optional.
    @discardableResult public mutating func confirm(at time: Double, using export: ((Snapshot) -> Bool)? = nil)
        -> ConfirmResult
    {
        guard accepts(time) else { return .exportFailed }
        lastTime = time
        isDrawing = false
        guard !strokes.isEmpty else {
            confirmed = false
            confirmationAt = nil
            rejectionAt = time
            announcement = "Add a signature before confirming."
            return .empty
        }
        guard export?(snapshot) ?? true else {
            confirmed = false
            confirmationAt = nil
            announcement = "Signature could not be exported. Try again."
            return .exportFailed
        }
        confirmed = true
        rejectionAt = nil
        confirmationAt = time
        announcement = "Signature captured. \(strokeCount) " + (strokeCount == 1 ? "stroke." : "strokes.")
        return .confirmed(strokeCount)
    }
    public func pose(at time: Double, reducedMotion: Bool = false) -> Pose {
        guard time.isFinite, !reducedMotion else { return Pose(offset: 0, scale: 1) }
        var offset = 0.0
        var scale = 1.0
        if let start = rejectionAt, time >= start, time < start + 0.35 {
            let values = [0.0, -5, 5, -2.5, 2.5, 0]
            let position = (time - start) / 0.35 * 5
            let index = min(4, Int(position))
            offset = values[index] + (values[index + 1] - values[index]) * (position - Double(index))
        }
        if let start = confirmationAt, time >= start, time < start + 0.4 {
            let t = (time - start) / 0.4
            scale = 1 + 0.015 * (t < 0.5 ? t * 2 : (1 - t) * 2)
        }
        return Pose(offset: offset, scale: scale)
    }
    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard time.isFinite, !reducedMotion else { return false }
        return (rejectionAt.map { time >= $0 && time < $0 + 0.35 } ?? false)
            || (confirmationAt.map { time >= $0 && time < $0 + 0.4 } ?? false)
            || (guideAt.map { time >= $0 && time < $0 + 0.3 && guideFrom != guideTo } ?? false)
    }
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, at time: Double, focused: String? = nil,
        hovered: String? = nil, reducedMotion: Bool = false, into list: inout L
    ) {
        let layout = layout(in: rect)
        guard layout.pad.width > 0, layout.pad.height > 0 else { return }
        let p = pose(at: time, reducedMotion: reducedMotion)
        let base = layout.pad
        let pad = Rect(
            base.x + p.offset - base.width * (p.scale - 1) / 2, base.y - base.height * (p.scale - 1) / 2,
            base.width * p.scale, base.height * p.scale)
        list.commands.append(.rounded(pad, 8, .panel))
        if confirmed { list.commands.append(.roundedStroke(pad.inset(-2), 10, 3, .success.opacity(0.15))) }
        list.commands.append(.clipRounded(pad, 8))
        for vertices in meshes where !vertices.isEmpty {
            list.commands.append(
                .triangleStrip(vertices.map { UIChartVertex(pad.x + $0.x * p.scale, pad.y + $0.y * p.scale) }, .text))
        }
        let guide = guideOpacity(at: time, reducedMotion: reducedMotion)
        if guide > 0.001 {
            let left = pad.x + 36
            let right = max(left, pad.x + pad.width - 20)
            let y = pad.y + pad.height - 34
            var x = left
            while x < right {
                list.commands.append(.line(x, y, min(right, x + 4), y, 1, .line.opacity(guide)))
                x += 7
            }
            list.text("Sign here", left, y + 5, max(0, right - left), size: 11, ink: .muted.opacity(guide))
        }
        list.text("✕", pad.x + 18, pad.y + pad.height - 40, 16, size: 13, ink: .muted)
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(pad.inset(0.5), 8, 1, confirmed ? .success : .line))
        let canvas = ControlRegion<L.Action>(
            base, .choose, id + ".canvas",
            accessibility: .init(
                label: canvasLabel,
                help: "Draw with mouse, pen or finger. Undo removes one stroke; Clear removes all strokes.",
                role: .staticText))
        list.hits.append(canvas)
        for (title, button, value, enabled) in [
            (UIStrings.Action.undo, layout.undo, id + ".undo", !strokes.isEmpty),
            (UIStrings.Action.clear, layout.clear, id + ".clear", !strokes.isEmpty),
            ("Confirm", layout.confirm, id + ".confirm", true),
        ] {
            let visible = button.clipped(to: rect)
            guard visible.width > 0, visible.height > 0 else { continue }
            UIControls.button(
                title, in: visible, variant: title == "Confirm" ? .primary : .secondary,
                state: !enabled ? .disabled : (focused == value ? .focused : (hovered == value ? .hovered : .normal)),
                action: .choose, value: value, accessibilityLabel: title + " signature", into: &list)
        }
        if !announcement.isEmpty {
            let status = ControlRegion<L.Action>(
                layout.pad, .choose, id + ".status",
                accessibility: .init(
                    label: announcement, help: confirmed ? "The signature was accepted." : announcement,
                    role: .staticText))
            list.hits.append(status)
        }
    }
}
