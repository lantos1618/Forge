import Foundation

/// Width/selection-dependent field metrics and bounded chip presence/FLIP.
/// Preparing an unchanged field performs no CoreText measurement.
public struct UIAsyncOptionsLayout: Sendable {
    public struct Chip: Sendable {
        public let value, title: String
        public let dot: Ink?
        public fileprivate(set) var target, from: Rect
        public fileprivate(set) var entered, exited, moved: Double?
        public fileprivate(set) var initialOpacity = 1.0, initialScale = 1.0
    }
    public private(set) var chips: [Chip] = [], fieldHeight = 36.0
    private(set) var input = Rect(32, 0, 0, 36), revision = 0
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, coarse = false
    public var inputFontSize: Double { coarse ? 16 : 13 }
    private var key = "", initialized = false, targetHeight = 36.0
    public init() {}
    public var isAnimating: Bool {
        visible && chips.contains { $0.entered != nil || $0.exited != nil || $0.moved != nil }
    }
    public func rect(_ chip: Chip) -> Rect {
        guard let at = chip.moved, !reducedMotion else { return chip.target }
        return Rect.mix(chip.from, chip.target, UIAsyncOptions.spring((lastTime - at) / 0.35, bounce: 0.3))
    }
    public func opacity(_ chip: Chip) -> Double {
        if let at = chip.exited {
            return chip.initialOpacity * (1 - UIAsyncOptions.easeOut((lastTime - at) / (reducedMotion ? 0.1 : 0.12)))
        }
        if let at = chip.entered {
            return chip.initialOpacity + (1 - chip.initialOpacity)
                * (reducedMotion
                    ? min(1, max(0, (lastTime - at) / 0.15)) : UIFeedbackCurve.spring.value((lastTime - at) / 0.35))
        }
        return 1
    }
    public func scale(_ chip: Chip) -> Double {
        if reducedMotion { return 1 }
        if let at = chip.exited {
            return chip.initialScale + (0.6 - chip.initialScale) * UIAsyncOptions.easeOut((lastTime - at) / 0.12)
        }
        if let at = chip.entered {
            return chip.initialScale + (1 - chip.initialScale) * UIFeedbackCurve.spring.value((lastTime - at) / 0.35)
        }
        return 1
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        chips.removeAll { $0.exited.map { !visible || now - $0 >= (reducedMotion ? 0.1 : 0.12) } ?? false }
        for i in chips.indices {
            if !visible || chips[i].entered.map({ now - $0 >= (reducedMotion ? 0.15 : 0.35) }) == true {
                chips[i].entered = nil
            }
            if !visible || reducedMotion || chips[i].moved.map({ now - $0 >= 0.35 }) == true {
                chips[i].moved = nil
                chips[i].from = chips[i].target
            }
        }
        updatePresentationExtent()
    }
    public mutating func prepare(
        _ model: UIAsyncOptions, width: Double, coarse: Bool = false, at now: Double, visible: Bool, reducedMotion: Bool
    ) {
        guard width.isFinite, width >= 0, now.isFinite, now >= lastTime else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let values = model.selection
        let labels = values.map { model.label(of: $0) }
        let signatures = zip(values, labels).map { value, title in
            value + "=" + title
                + (model.option(of: value)?.dot.map { "=\($0.r),\($0.g),\($0.b),\($0.a),\($0.role?.rawValue ?? "")" }
                    ?? "")
        }
        let next = "\(model.mode):\(width):\(coarse):\(model.locked):" + signatures.joined(separator: "\u{1}")
        guard key != next else { return }
        key = next
        self.coarse = coarse
        revision += 1
        let height = coarse ? 40.0 : 36.0
        if model.mode == .single {
            targetHeight = height
            fieldHeight = height
            input = Rect(32, 0, max(0, width - 44), height)
            chips = []
            initialized = true
            return
        }
        var x = 6.0
        var y = 4.0
        var desired: [Chip] = []
        let available = max(0, width - 32)
        let inputMinimum = min(max(0, available - 6), UIFeedbackText.width("00000000", size: coarse ? 16 : 13) + 8)
        for (value, title) in zip(values, labels) {
            let dot = model.option(of: value)?.dot
            let w = min(
                max(0, available - 6),
                UIFeedbackText.width(title, size: 12) + (model.locked ? 16 : 36) + (dot == nil ? 0 : 14))
            if x + w > available, x > 6 {
                x = 6
                y += 28
            }
            let target = Rect(x, y, w, 24)
            if let old = chips.first(where: { $0.value == value }) {
                let displayed = rect(old)
                let op = opacity(old)
                let s = scale(old)
                desired.append(
                    Chip(
                        value: value, title: title, dot: dot, target: target, from: displayed,
                        entered: old.exited != nil && visible ? now : old.entered, exited: nil,
                        moved: visible && !reducedMotion && displayed != target && values.count <= 200 ? now : nil,
                        initialOpacity: old.exited != nil ? op : old.initialOpacity,
                        initialScale: old.exited != nil ? s : old.initialScale))
            } else {
                desired.append(
                    Chip(
                        value: value, title: title, dot: dot, target: target, from: target,
                        entered: initialized && visible ? now : nil, exited: nil, moved: nil,
                        initialOpacity: initialized && visible ? 0 : 1,
                        initialScale: initialized && visible && !reducedMotion ? 0.6 : 1))
            }
            x += w + 4
        }
        if x + inputMinimum > available, x > 6 {
            x = 6
            y += 28
        }
        input = Rect(x, y, max(0, available - x), 28)
        targetHeight = max(height, y + 32)
        for old in chips where !values.contains(old.value) {
            if old.exited != nil {
                desired.append(old)
            } else if visible {
                var leaving = old
                leaving.from = rect(old)
                leaving.target = leaving.from
                leaving.initialOpacity = opacity(old)
                leaving.initialScale = scale(old)
                leaving.entered = nil
                leaving.moved = nil
                leaving.exited = now
                desired.append(leaving)
            }
        }
        chips = desired
        initialized = true
        updatePresentationExtent()
    }
    /// Keep moving/removing chips fully drawn and clickable in a native field
    /// while source pop/FLIP boxes still extend beyond the settled flow height.
    private mutating func updatePresentationExtent() {
        var extent = targetHeight
        for chip in chips {
            let top =
                chip.moved != nil
                ? max(chip.from.y, chip.target.y) + abs(chip.target.y - chip.from.y) * 0.2 : chip.target.y
            extent = max(extent, top + 24 + 4 + (chip.entered != nil ? 2 : 0))
        }
        if fieldHeight != extent {
            fieldHeight = extent
            revision += 1
        }
    }
}
