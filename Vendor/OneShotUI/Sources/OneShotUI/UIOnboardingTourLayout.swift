import Foundation

extension UIOnboardingTour {
    public struct Geometry: Sendable, Equatable {
        public var spotlight, tooltip: Rect, above: Bool, arrowX: Double
        public init(spotlight: Rect, tooltip: Rect, above: Bool, arrowX: Double) {
            self.spotlight = spotlight
            self.tooltip = tooltip
            self.above = above
            self.arrowX = arrowX
        }
    }
    public struct Layout: Sendable {
        public let bounds, spotlight, tooltip, title, body, footer, next: Rect, skip: Rect?
        public let titleLines, bodyLines: [String], above: Bool, arrowX: Double, index, count: Int
        public let spotlightOpacity, tooltipOpacity, tooltipY, contentOpacity, contentX: Double, exiting: Bool
    }
    /// Exact source placement in region coordinates: 4px target pad, fitInside
    /// margin8, 12px gap, flip at bottom6, pin above at6, arrow [12,tw-22].
    public static func place(target: Rect, in region: Rect, tooltipWidth: Double, tooltipHeight: Double) -> Geometry {
        let x = target.x - region.x - 4
        let y = target.y - region.y - 4
        let w = target.width + 8
        let h = target.height + 8
        let left = max(8, min(region.width - tooltipWidth - 8, x))
        var top = y + h + 12
        var above = false
        if top + tooltipHeight > region.height - 6 {
            top = max(6, y - tooltipHeight - 12)
            above = true
        }
        let arrow = max(12, min(tooltipWidth - 22, x + w / 2 - left - 5))
        return Geometry(
            spotlight: Rect(x, y, w, h), tooltip: Rect(left, top, tooltipWidth, tooltipHeight), above: above,
            arrowX: arrow)
    }
    /// Pure intrinsic text/geometry cache; it never advances time or visibility.
    public mutating func measure(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0, open else { return }
        let selected = steps[step]
        let tipWidth = min(250, max(0, width - 16))
        let key = MetricKey(step: selected, width: tipWidth, coarse: coarse)
        guard key != metricKey else { return }
        metricKey = key
        metricRevision += 1
        let inner = max(1, tipWidth - 26)
        let title = UIFeedbackText.lines(selected.title, width: inner, size: 13, bold: true)
        let body =
            selected.body.flatMap { $0.isEmpty ? nil : $0 }.map { UIFeedbackText.lines($0, width: inner, size: 12) }
            ?? []
        let titleHeight = Double(max(1, title.count)) * 19.5
        let bodyHeight = Double(body.count) * 18
        let footerY = 13 + titleHeight + (body.isEmpty ? 0 : 4 + bodyHeight + 12)
        metrics = Metrics(
            width: tipWidth, height: footerY + (coarse ? 32 : 30) + 13, title: title, body: body,
            titleHeight: titleHeight, bodyHeight: bodyHeight, footerY: footerY, buttonHeight: coarse ? 32 : 30,
            nextWidth: UIFeedbackText.width(
                step == steps.count - 1 ? UIStrings.Action.done : UIStrings.Action.next, size: 12) + 26,
            skipWidth: UIFeedbackText.width("Skip", size: 12) + 26)
    }
    /// Targets are host-supplied global rectangles. The source observes wrapper
    /// and tooltip resize, then remeasures the current target. A missing target
    /// returns without clearing the previous placement; it never closes a tour.
    public mutating func prepare(
        in bounds: Rect, targets: [String: Rect], at now: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime, bounds.x.isFinite, bounds.y.isFinite, bounds.width.isFinite,
            bounds.height.isFinite, bounds.width >= 0, bounds.height >= 0
        else { return }
        advance(at: now, visible: available, reducedMotion: reducedMotion)
        guard open else { return }
        if !tooltipPresent {
            tooltipPresent = true
            tooltipAlpha = UIFeedbackValue(0)
            contentAlpha = UIFeedbackValue(0)
            tooltipAlpha.retarget(
                1, at: now, duration: reducedMotion ? 0.15 : 0.35, curve: reducedMotion ? .linear : .spring,
                snap: !available)
            contentAlpha.retarget(
                1, at: now, duration: reducedMotion ? 0.15 : 0.2, curve: reducedMotion ? .linear : .cssEaseOut,
                snap: !available)
        }
        measure(width: bounds.width, coarse: coarse)
        guard let metrics else { return }
        displayedStep = steps[step]
        displayedIndex = step
        displayedCount = steps.count
        let wasReady = ready
        let previous = geometry
        if let target = targets[steps[step].target], target.x.isFinite, target.y.isFinite, target.width.isFinite,
            target.height.isFinite, target.width >= 0, target.height >= 0
        {
            let next = Self.place(
                target: target, in: bounds, tooltipWidth: metrics.width, tooltipHeight: metrics.height)
            if previous != next { layoutRevision += 1 }
            geometry = next
            retained = next
            let snap = previous == nil || !available || reducedMotion
            spotlightMotion.retarget(next.spotlight, at: now, duration: 0.5, snap: snap)
            // Only left and top transition in CSS. Width/height reflow at once.
            var old = tooltipMotion.value
            old.width = next.tooltip.width
            old.height = next.tooltip.height
            tooltipMotion.value = old
            tooltipMotion.from.width = next.tooltip.width
            tooltipMotion.from.height = next.tooltip.height
            var oldTarget = tooltipMotion.target
            oldTarget.width = next.tooltip.width
            oldTarget.height = next.tooltip.height
            tooltipMotion.target = oldTarget
            tooltipMotion.retarget(next.tooltip, at: now, duration: 0.45, snap: snap)
        } else if var old = geometry {
            old.tooltip.width = metrics.width
            old.tooltip.height = metrics.height
            geometry = old
            retained = old
            tooltipMotion.value.width = metrics.width
            tooltipMotion.value.height = metrics.height
            tooltipMotion.target.width = metrics.width
            tooltipMotion.target.height = metrics.height
            tooltipMotion.from.width = metrics.width
            tooltipMotion.from.height = metrics.height
        }
        if !wasReady, ready {
            exiting = false
            spotlightAlpha = UIFeedbackValue(0)
            spotlightAlpha.retarget(1, at: now, duration: reducedMotion ? 0.15 : 0.25, curve: .linear, snap: !available)
            effects.append(.focusNext)
        }
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard let geo = retained, let metrics, displayedStep != nil else { return nil }
        func global(_ r: Rect) -> Rect { Rect(bounds.x + r.x, bounds.y + r.y, r.width, r.height) }
        let spotlight = global(spotlightMotion.value)
        let tip = global(tooltipMotion.value)
        let x = tip.x + 13
        let w = max(0, tip.width - 26)
        let title = Rect(x, tip.y + 13, w, metrics.titleHeight)
        let body = Rect(x, title.y + title.height + 4, w, metrics.bodyHeight)
        let footer = Rect(x, tip.y + metrics.footerY, w, metrics.buttonHeight)
        let next = Rect(tip.x + tip.width - 13 - metrics.nextWidth, footer.y, metrics.nextWidth, footer.height)
        let skip =
            displayedIndex < displayedCount - 1
            ? Rect(next.x - 6 - metrics.skipWidth, footer.y, metrics.skipWidth, footer.height) : nil
        let alpha = min(1, max(0, tooltipAlpha.value))
        let content = min(1, max(0, contentAlpha.value))
        // The transform uses the spring's overshoot; opacity clamps to [0,1].
        let dy = reducedMotion ? 0 : 8 * (1 - tooltipAlpha.value)
        return Layout(
            bounds: bounds, spotlight: spotlight, tooltip: tip, title: title, body: body, footer: footer, next: next,
            skip: skip, titleLines: metrics.title, bodyLines: metrics.body, above: geo.above, arrowX: geo.arrowX,
            index: displayedIndex, count: displayedCount, spotlightOpacity: min(1, max(0, spotlightAlpha.value)),
            tooltipOpacity: alpha, tooltipY: dy, contentOpacity: content,
            contentX: reducedMotion ? 0 : 6 * (1 - contentAlpha.value), exiting: exiting)
    }
    public func id(for control: Control, prefix: String) -> String { prefix + "." + control.rawValue }
    public func control(for value: String, prefix: String) -> Control? {
        guard value.hasPrefix(prefix + ".") else { return nil }
        return Control(rawValue: String(value.dropFirst(prefix.count + 1)))
    }
}

extension UIOnboardingTour {
    struct MetricKey: Sendable, Equatable { let step: Step, width: Double, coarse: Bool }
    struct Metrics: Sendable {
        let width, height: Double, title, body: [String], titleHeight, bodyHeight, footerY, buttonHeight, nextWidth,
            skipWidth: Double
    }
}
