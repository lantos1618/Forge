import Foundation

/// Two composable panes from OneShot UI 0.13 `layout.tsx:SplitPane`.
/// The host prepares/draws arbitrary children in `layout.first` and `second`.
/// This type owns only divider interaction, geometry, motion and semantics.
public struct UISplitPane: Sendable {
    public enum Direction: String, Sendable { case horizontal, vertical }
    public enum Magnets: Sendable {
        case disabled, standard
        case custom([UIMagnet.Mark])
    }
    public enum Effect: Equatable, Sendable {
        case capturePointer(Int, Bool)
        case focus(String)
        case announce(String)
        case haptic
    }
    public struct Accessibility: Sendable, Equatable {
        public let label, orientation: String
        public let minimum, maximum, value: Double
        public let valueText, keyShortcuts: String?
    }
    public struct Layout: Sendable, Equatable {
        public let bounds, first, second, divider, hit: Rect
        public let horizontal: Bool
        public let accessibility: Accessibility
    }
    public let direction: Direction, defaultSize, minimum, maximum, stackBelow: Double, label: String
    public let magnets: [UIMagnet.Mark]
    public private(set) var size: Double
    public private(set) var shownSize: Double
    public private(set) var layout: Layout?
    private(set) var lastTime = 0.0, revision: UInt64 = 0, metricRevision: UInt64 = 0
    public private(set) var focusedID: String?
    private(set) var snapLabel: String?
    public var isCapturing: Bool { pointer != nil }
    public var isAnimating: Bool { visible && !reduced && (motion != nil || bubbleMotion != nil) }
    public var nextDeadline: Double? {
        guard !disposed else { return nil }
        return [announcement?.at, isAnimating ? lastTime + 1 / (coarse ? 30 : 60) : nil].compactMap { $0 }.min()
    }
    public var stops: [Double] { UIMagnet.stops(magnets, options: .init(range: 0...100)) }
    private struct Motion: Sendable {
        let from, to, at, duration: Double
        let curve: UIFeedbackCurve

        func sample(at time: Double, snap: Bool) -> Double? {
            let progress = Swift.min(1, Swift.max(0, (time - at) / duration))
            guard !snap, progress < 1 else { return nil }
            return from + (to - from) * curve.value(progress)
        }
    }
    private struct Pointer: Sendable { let id: Int, touch: Bool, coarse: Bool }
    private var pointer: Pointer?, magnetState = UIMagnet.State(), lastZoneIndex: Int?, motion: Motion?,
        effects: [Effect] = []
    private var visible = false, available = false, reduced = false, coarse = false, disposed = false
    private var bounds = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), prefix = "layout.split"
    private var announcement: (text: String, at: Double)?
    private var bubbleText: String?, bubbleMotion: Motion?, bubbleShowing = false, bubbleProgress = 0.0
    private var bubbleWidth = 0.0
    var normalCommands: [DrawCommand] = [], activeCommands: [DrawCommand] = [], guideCommands: [DrawCommand] = [],
        bubbleCommands: [DrawCommand] = []

    public init(
        defaultSize: Double = 40, min: Double = 15, max: Double = 85, direction: Direction = .horizontal,
        stackBelow: Double = 640, label: String = "Resize panes", magnets: Magnets = .disabled
    ) {
        let hi = max.isFinite ? Swift.min(100, Swift.max(0, max)) : 85
        maximum = hi
        minimum = min.isFinite ? Swift.min(hi, Swift.max(0, min)) : Swift.min(15, hi)
        self.defaultSize = defaultSize.isFinite ? Swift.min(hi, Swift.max(0, defaultSize)) : Swift.min(40, hi)
        self.size = self.defaultSize
        shownSize = self.defaultSize
        self.direction = direction
        self.stackBelow = stackBelow.isFinite ? Swift.max(0, stackBelow) : 640
        self.label = label
        switch magnets {
        case .disabled: self.magnets = []
        case .custom(let values): self.magnets = values
        case .standard:
            self.magnets = [(0.0, "Collapse"), (100.0 / 3, "One third"), (50, "Half"), (200.0 / 3, "Two thirds")].filter
            { $0.0 <= hi }.map { .point($0.0, label: $0.1) }
        }
    }
    private func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    private static func valid(_ r: Rect) -> Bool {
        r.isFinite && r.width >= 0 && r.height >= 0 && r.width <= 16384 && r.height <= 16384
    }
    private static func percent(_ n: Double) -> String { "\(Int(n.rounded()))%" }
    private mutating func clearMotion() {
        motion = nil
        shownSize = size
        bubbleMotion = nil
        bubbleProgress = 0
        bubbleText = nil
        announcement = nil
    }
    private mutating func sample(at time: Double) {
        let snap = reduced || !visible
        if let motion {
            let value = motion.sample(at: time, snap: snap)
            shownSize = value ?? size
            if value == nil { self.motion = nil }
        }
        if let bubbleMotion {
            let value = bubbleMotion.sample(at: time, snap: snap)
            bubbleProgress = value ?? bubbleMotion.to
            if value == nil {
                self.bubbleMotion = nil
                if !bubbleShowing { bubbleText = nil }
            }
        }
        if let a = announcement, time >= a.at {
            effects.append(.announce(a.text))
            announcement = nil
        }
        lastTime = time
    }
    public mutating func prepare(
        in rect: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false, id: String = "layout.split"
    ) {
        guard accepts(time), Self.valid(rect), Self.valid(viewport) else { return }
        self.reduced = reducedMotion
        self.coarse = coarse
        self.available = available
        self.prefix = id
        bounds = rect
        self.viewport = viewport
        let clipped = rect.clipped(to: viewport)
        visible = available && clipped.width > 0 && clipped.height > 0
        sample(at: time)
        if !visible {
            finishDividerDrag(at: time)
            clearMotion()
        }
        rebuild()
    }
    private mutating func commit(_ value: Double, animated: String? = nil, at time: Double, collapse: Bool = true) {
        sample(at: time)
        let clamped = Swift.min(maximum, Swift.max(0, value))
        let next = collapse && pointer == nil && clamped < minimum ? 0 : clamped
        size = next
        if let animated, visible, !reduced, shownSize != next {
            motion = Motion(
                from: shownSize, to: next, at: time, duration: animated == "reset" ? 0.4 : 0.25,
                curve: animated == "reset" ? .soft : .spring)
        } else {
            motion = nil
            shownSize = next
        }
        revision &+= 1
        rebuild()
    }
    /// Accessibility/direct setting follows the source's keyboard clamp/collapse.
    @discardableResult public mutating func setValue(_ value: Double, at time: Double) -> Bool {
        guard accepts(time), available, value.isFinite else { return false }
        commit(value, at: time)
        return true
    }
    @discardableResult public mutating func reset(at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        commit(defaultSize, animated: "reset", at: time)
        return true
    }
    @discardableResult public mutating func doubleClick(at time: Double) -> Bool { reset(at: time) }
    @discardableResult public mutating func key(
        _ key: String, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), available, !isEditing, !isComposing, let g = layout else { return false }
        var jump = 0
        if !magnets.isEmpty {
            if key == .pageUp {
                jump = 1
            } else if key == .pageDown {
                jump = -1
            } else if !modifiers.intersection([.control, .command]).isEmpty, !modifiers.contains(.option) {
                if key == .arrowRight || key == .arrowUp {
                    jump = 1
                } else if key == .arrowLeft || key == .arrowDown {
                    jump = -1
                }
            }
        }
        if jump != 0, let to = UIMagnet.next(size, direction: jump, marks: magnets, options: .init(range: 0...100)) {
            commit(to, animated: "snap", at: time)
            return true
        }
        let step = modifiers.contains(.shift) ? 10.0 : 2.0
        let d: Double?
        if g.horizontal {
            d = key == .arrowLeft ? -step : (key == .arrowRight ? step : nil)
        } else {
            d = key == .arrowUp ? -step : (key == .arrowDown ? step : nil)
        }
        if let d {
            commit(size == 0 && d > 0 ? minimum : size + d, at: time)
            return true
        }
        if key == .home || key == .end {
            commit(key == .home ? 0 : maximum, at: time)
            return true
        }
        if key == .enter { return reset(at: time) }
        return false
    }
    /// Capture is a requested host lease. Only a host focus acknowledgement calls
    /// `focus`; requesting focus here never claims native responder success.
    @discardableResult public mutating func pointerDown(
        id: Int = 0, x: Double, y: Double, touch: Bool = false, pen: Bool = false, button: Int = 0,
        modifiers: UICompositeModifiers = [], at time: Double
    ) -> Bool {
        guard accepts(time), visible, button == 0, x.isFinite, y.isFinite, let g = layout, g.hit.contains(x, y) else {
            return false
        }
        sample(at: time)
        finishDividerDrag(at: time)
        magnetState = UIMagnet.State()
        lastZoneIndex = nil
        snapLabel = nil
        pointer = Pointer(id: id, touch: touch, coarse: touch || pen)
        effects.append(.capturePointer(id, true))
        effects.append(.focus(prefix + ".divider"))
        revision &+= 1
        rebuild()
        return true
    }
    @discardableResult public mutating func pointerMove(
        id: Int = 0, x: Double, y: Double, buttons: Int = 1, modifiers: UICompositeModifiers = [],
        additionalTouches: Int = 0, at time: Double
    ) -> Bool {
        guard accepts(time), let p = pointer, p.id == id, x.isFinite, y.isFinite, let g = layout else { return false }
        sample(at: time)
        let length = g.horizontal ? bounds.width : bounds.height
        guard buttons != 0, length > 0 else {
            finishDividerDrag(at: time)
            rebuild()
            return true
        }
        let raw = Swift.min(100, Swift.max(0, 100 * (g.horizontal ? (x - bounds.x) : (y - bounds.y)) / length))
        let r = UIMagnet.resolve(
            raw, marks: magnets, state: magnetState,
            options: .init(range: 0...100, pixels: length, radius: p.coarse ? 12 : 8, release: p.coarse ? 26 : 18),
            at: time, bypass: modifiers.contains(.option) || additionalTouches > 0)
        magnetState = r.state
        snapLabel = r.snapped?.label
        if r.captured, let hit = r.snapped {
            announcement = ("Snapped to " + (hit.label ?? Self.percent(hit.value)), time + 0.35)
            if p.touch { effects.append(.haptic) }
        }
        if r.zone?.index != lastZoneIndex {
            lastZoneIndex = r.zone?.index
            if let zone = r.zone, zone.pull == .inside, let label = zone.label, r.snapped == nil {
                announcement = ("In " + label, time + 0.35)
            }
        }
        updateBubble(show: r.snapped?.label != nil, at: time)
        // Source keeps the previous transition when the resolved value is equal.
        let value = Swift.min(maximum, Swift.max(0, r.value))
        if value != size {
            commit(value, animated: r.captured || r.released ? "snap" : nil, at: time, collapse: false)
        } else {
            revision &+= 1
            rebuild()
        }
        return true
    }
    /// Releases capture at the last applied size. A size below the minimum collapses.
    @discardableResult public mutating func pointerUp(
        id: Int = 0, x: Double, y: Double, cancelled: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time), pointer?.id == id, x.isFinite, y.isFinite else { return false }
        sample(at: time)
        finishDividerDrag(at: time)
        rebuild()
        return true
    }
    private mutating func finishDividerDrag(at time: Double) {
        guard let p = pointer else { return }
        pointer = nil
        effects.append(.capturePointer(p.id, false))
        magnetState = UIMagnet.State()
        lastZoneIndex = nil
        snapLabel = nil
        updateBubble(show: false, at: time)
        if size > 0 && size < minimum { commit(0, animated: "reset", at: time) }
        revision &+= 1
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        sample(at: time)
        finishDividerDrag(at: time)
        rebuild()
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        sample(at: time)
        focusedID = id
        rebuild()
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        sample(at: time)
        finishDividerDrag(at: time)
        effects.removeAll {
            if case .capturePointer(_, false) = $0 { return false }
            return true
        }
        clearMotion()
        visible = false
        available = false
        disposed = true
        layout = nil
        normalCommands = []
        activeCommands = []
        guideCommands = []
        bubbleCommands = []
    }
    public mutating func takeEffects() -> [Effect] {
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    private mutating func updateBubble(show: Bool, at time: Double) {
        if show, let snapLabel, bubbleText != snapLabel {
            bubbleText = snapLabel
            bubbleWidth = UIToolbarDrawing.width(snapLabel, size: 12) + 16
            metricRevision &+= 1
        }
        guard show != bubbleShowing else { return }
        bubbleShowing = show
        if reduced || !visible {
            bubbleProgress = show ? 1 : 0
            bubbleMotion = nil
            if !show { bubbleText = nil }
        } else {
            bubbleMotion = Motion(
                from: bubbleProgress, to: show ? 1 : 0, at: time, duration: show ? 0.25 : 0.1, curve: .spring)
        }
    }
}

extension UISplitPane {
    fileprivate mutating func rebuild() {
        guard !disposed else { return }
        let horizontal = direction == .horizontal && !(bounds.width > 0 && bounds.width < stackBelow)
        let extent = horizontal ? bounds.width : bounds.height
        let origin = horizontal ? bounds.x : bounds.y
        func strip(at start: Double, length: Double) -> Rect {
            horizontal ? Rect(start, bounds.y, length, bounds.height) : Rect(bounds.x, start, bounds.width, length)
        }
        let firstExtent = Swift.min(extent, Swift.max(0, extent * shownSize / 100))
        let start = origin + firstExtent
        let net = coarse ? 0.0 : -1.0
        let hitWidth = coarse ? 32.0 : 7.0
        let margin = coarse ? 16.0 : 4.0
        let first = strip(at: origin, length: firstExtent)
        let second = strip(at: start + net, length: Swift.max(0, extent - firstExtent - net))
        let divider = strip(at: start - margin, length: hitWidth)
        let hit = divider.clipped(to: bounds).clipped(to: viewport)
        let labelAt = UIMagnet.at(size, marks: magnets, options: .init(range: 0...100)).label
        let valueText = magnets.isEmpty ? nil : Self.percent(size) + (labelAt.map { ", " + $0 } ?? "")
        let accessibility = Accessibility(
            label: label, orientation: horizontal ? "vertical" : "horizontal", minimum: 0, maximum: maximum,
            value: size.rounded(), valueText: valueText, keyShortcuts: magnets.isEmpty ? nil : "PageUp PageDown")
        layout = Layout(
            bounds: bounds, first: first, second: second, divider: divider, hit: hit, horizontal: horizontal,
            accessibility: accessibility)
        let normalStart = start - (coarse ? 0.5 : 1)
        let activeStart = start - (coarse ? 0.5 : 2)
        normalCommands = [.clip(bounds), .fill(strip(at: normalStart, length: 1), .line)]
        activeCommands = [.clip(bounds), .fill(strip(at: activeStart, length: 3), .accent)]
        if coarse {
            let grip =
                horizontal
                ? Rect(start - 6, bounds.y + (bounds.height - 36) / 2, 12, 36)
                : Rect(bounds.x + (bounds.width - 36) / 2, start - 6, 36, 12)
            normalCommands += [.rounded(grip, 6, .panel), .roundedStroke(grip, 6, 1, .line)]
            activeCommands += [.rounded(grip, 6, .panel), .roundedStroke(grip, 6, 1, .accent)]
        }
        normalCommands.append(.unclip)
        activeCommands.append(.unclip)
        guideCommands = []
        if pointer != nil, !magnets.isEmpty {
            guideCommands.append(.clip(bounds))
            for v in stops where v > 0 && v <= maximum {
                let r = strip(at: origin + extent * v / 100 - 1, length: 1)
                guideCommands.append(.fill(r, .accent.opacity(abs(v - size) < 1e-6 ? 1 : 0.35)))
            }
            guideCommands.append(.unclip)
        }
        bubbleCommands = []
        if let text = bubbleText, bubbleProgress > 0 {
            let p = Swift.min(1, Swift.max(0, bubbleProgress))
            let scale = bubbleShowing ? 0.9 + 0.1 * p : 0.95 + 0.05 * p
            let centerX = horizontal ? start - 0.5 : bounds.x + bounds.width / 2
            let top = horizontal ? bounds.y + 12 : start - 0.5 - 14
            let bubble = Rect(
                centerX - bubbleWidth * scale / 2, top + (bubbleShowing ? 4 * (1 - p) : 2 * (1 - p)),
                bubbleWidth * scale, 28 * scale)
            bubbleCommands = [
                .clip(bounds), .rounded(bubble, 6, .text.opacity(p)),
                .centerText(bubble, text, 12 * scale, .onPrimary.opacity(p), false), .unclip,
            ]
        }
    }
}

extension UISplitPane {
    /// Appends cached divider chrome only. Prepare and draw child controls first;
    /// the divider paints last and retains pointer precedence over child hits.
    public func draw<L: ControlDrawing>(
        id: String = "layout.split", focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard visible, !disposed, let g = layout else { return }
        list.commands.append(contentsOf: guideCommands)
        list.commands.append(
            contentsOf: pointer != nil || (focused ?? focusedID) == id + ".divider" || hovered == id + ".divider"
                ? activeCommands : normalCommands)
        list.commands.append(contentsOf: bubbleCommands)
        guard g.hit.width > 0, g.hit.height > 0 else { return }
        let region = ControlRegion<L.Action>(
            g.hit, .choose, id + ".divider",
            accessibility: .init(
                label: g.accessibility.label,
                help:
                    "Arrow keys resize; Shift makes big steps. Home closes, End maximizes; Enter or double-click resets.",
                role: .separator, value: g.accessibility.value, minimum: 0, maximum: maximum,
                orientation: g.horizontal ? .vertical : .horizontal, valueDescription: g.accessibility.valueText,
                keyShortcuts: g.accessibility.keyShortcuts, enabled: available), keyboardID: id + ".divider",
            slider: UISliderValue(size, range: 0...maximum, step: 1, snapsToStep: false))
        list.hits.append(region)
    }
}
