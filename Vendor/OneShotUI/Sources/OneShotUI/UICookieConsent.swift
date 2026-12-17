import Foundation

public struct UICookieCategory: Sendable, Equatable, Codable {
    public var id, label, description: String, required, defaultOn: Bool
    public init(_ id: String, label: String, description: String, required: Bool = false, defaultOn: Bool = false) {
        self.id = id
        self.label = label
        self.description = description
        self.required = required
        self.defaultOn = defaultOn
    }
}
/// The only persistence payload. The SDK never writes storage or enables trackers.
public struct UICookieChoice: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable { case accept, reject, custom }
    public var kind: Kind, allowed: [String: Bool]
    public init(kind: Kind, allowed: [String: Bool]) {
        self.kind = kind
        self.allowed = allowed
    }
}
/// Nonmodal controlled consent banner. `decide` emits a choice; the caller owns
/// `setOpen(false)` and may persist the Codable value in its own storage.
public struct UICookieConsent: Sendable {
    public enum Action: Sendable {
        case customise, accept, reject
        case toggle(String)
    }
    public struct Row: Sendable {
        public var category: UICookieCategory, bounds, label, detail, toggle: Rect, labelLines, detailLines: [String]
    }
    public struct Button: Sendable { public var id, title: String, rect: Rect }
    public struct Layout: Sendable {
        public var panel, viewport, collapse: Rect, titleRect, descriptionRect: Rect, titleLines,
            descriptionLines: [String], rows: [Row], buttons: [Button]
        public var naturalHeight, maximumScroll: Double
    }
    public let categories: [UICookieCategory], title, description: String
    public private(set) var open = false, custom = false, allowed: [String: Bool], lastDecision: UICookieChoice?
    private(set) var visible = false, reducedMotion = false, scroll = 0.0, lastTime = 0.0, layoutRevision = 0
    private var displayed = false, exitAt: Double?, exitFrom = 1.0, exitYFrom = 0.0, entryOpacityFrom = 0.0,
        entryYFrom = 40.0, entry = UIFeedbackValue(1), collapse = UIFeedbackValue(0)
    private var switchFill: [String: UIFeedbackValue] = [:]
    private var switchMotion: [String: UIFeedbackValue] = [:], flips: [String: Double] = [:]
    private var width = -1.0, height = -1.0, coarse = false, layout: Layout?, layoutKeyCustom = false
    public init(
        categories: [UICookieCategory], title: String = "We use cookies",
        description: String = "Essential cookies keep the site working. Others help us improve it.",
        initialAllowed: [String: Bool]? = nil
    ) {
        var seen = Set<String>()
        self.categories = categories.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        self.title = title
        self.description = description
        allowed = Dictionary(
            uniqueKeysWithValues: self.categories.map {
                ($0.id, $0.required || (initialAllowed?[$0.id] ?? $0.defaultOn))
            })
        switchMotion = allowed.mapValues { UIFeedbackValue($0 ? 1 : 0) }
        switchFill = switchMotion
    }
    public var mounted: Bool { displayed }
    public var isExiting: Bool { exitAt != nil }
    public var isAnimating: Bool {
        visible && !reducedMotion && displayed
            && (entry.isAnimating || collapse.isAnimating || !flips.isEmpty
                || switchMotion.values.contains { $0.isAnimating } || switchFill.values.contains { $0.isAnimating }
                || exitAt != nil)
    }
    public var nextDeadline: Double? { visible && !reducedMotion ? exitAt.map { $0 + 0.2 } : nil }
    public var opacity: Double {
        if let at = exitAt { return exitFrom * (1 - UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.2)) }
        return min(1, max(0, entryOpacityFrom + (1 - entryOpacityFrom) * entry.value))
    }
    public var translationY: Double {
        if let at = exitAt {
            return exitYFrom + (30 - exitYFrom) * UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.2)
        }
        return entryYFrom * (1 - entry.value)
    }
    public var categoryProgress: Double { min(1, max(0, collapse.value)) }
    public var focusOrder: [String] {
        (custom ? categories.filter { !$0.required }.map { "category." + $0.id } : []) + [
            "customise", "reject", "accept",
        ]
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func setOpen(_ next: Bool, at now: Double) {
        guard accepts(now), open != next else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        open = next
        if next {
            let reversing = displayed && exitAt != nil
            entryOpacityFrom = reversing ? opacity : 0
            entryYFrom = reversing ? translationY : 40
            displayed = true
            exitAt = nil
            entry.reset(visible && !reducedMotion ? 0 : 1)
            entry.retarget(1, at: now, duration: 0.4, curve: .spring, snap: !visible || reducedMotion)
        } else if visible && !reducedMotion && displayed {
            exitFrom = opacity
            exitYFrom = translationY
            exitAt = now
        } else {
            displayed = false
            exitAt = nil
            entry.reset(1)
        }
    }
    /// Restore host-owned data explicitly. Required categories remain locked on;
    /// unknown IDs are ignored. This does not make the banner open or decided.
    public mutating func restore(_ choice: UICookieChoice, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        for category in categories {
            let value = category.required || (choice.allowed[category.id] ?? category.defaultOn)
            allowed[category.id] = value
            switchMotion[category.id]?.reset(value ? 1 : 0)
            switchFill[category.id]?.reset(value ? 1 : 0)
        }
        flips = [:]
        lastDecision = UICookieChoice(kind: choice.kind, allowed: allowed)
    }
    @discardableResult public mutating func activate(_ action: Action, at now: Double) -> UICookieChoice? {
        guard accepts(now), open, !isExiting else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch action {
        case .customise:
            if custom { return decide(.custom, at: now) }
            custom = true
            layout = nil
            collapse.retarget(1, at: now, duration: 0.32, curve: .soft, snap: !visible || reducedMotion)
            return nil
        case .accept: return decide(.accept, at: now)
        case .reject: return decide(.reject, at: now)
        case .toggle(let id):
            guard custom, let category = categories.first(where: { $0.id == id }), !category.required else {
                return nil
            }
            let value = !(allowed[id] ?? false)
            allowed[id] = value
            switchFill[id]?.retarget(
                value ? 1 : 0, at: now, duration: 0.15, curve: .standard, snap: !visible || reducedMotion)
            switchMotion[id]?.retarget(
                value ? 1 : 0, at: now, duration: 0.4, curve: .spring, snap: !visible || reducedMotion)
            if visible && !reducedMotion { flips[id] = now }
            return nil
        }
    }
    private mutating func decide(_ kind: UICookieChoice.Kind, at now: Double) -> UICookieChoice {
        let values =
            kind == .custom
            ? allowed : Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.required || kind == .accept) })
        let choice = UICookieChoice(kind: kind, allowed: values)
        lastDecision = choice
        custom = false
        layout = nil
        collapse.retarget(0, at: now, duration: 0.32, curve: .soft, snap: !visible || reducedMotion)
        // `allowed` is intentionally not overwritten by Accept/Reject: the
        // source retains custom draft switches when settings are reopened.
        return choice
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        entry.advance(at: now, snap: snap)
        collapse.advance(at: now, snap: snap)
        for id in switchMotion.keys {
            switchMotion[id]?.advance(at: now, snap: snap)
            switchFill[id]?.advance(at: now, snap: snap)
        }
        flips = flips.filter { !snap && now - $0.value < 0.4 }
        if let at = exitAt, snap || now - at >= 0.2 {
            displayed = open
            exitAt = nil
            if !displayed {
                collapse.advance(at: now, snap: true)
                for id in switchMotion.keys {
                    switchMotion[id]?.advance(at: now, snap: true)
                    switchFill[id]?.advance(at: now, snap: true)
                }
                flips = [:]
            }
        }
        if snap { entry.reset(1) }
        clampScroll()
    }
    public mutating func prepare(in bounds: Rect, coarse: Bool = false) {
        guard [bounds.width, bounds.height].allSatisfy(\.isFinite), bounds.width >= 0, bounds.height >= 0 else {
            return
        }
        guard
            layout == nil || bounds.width != width || bounds.height != height || coarse != self.coarse
                || layoutKeyCustom != custom
        else { return }
        width = bounds.width
        height = bounds.height
        self.coarse = coarse
        layoutKeyCustom = custom
        let panelWidth = max(0, width - 16)
        let inner = max(0, panelWidth - 24)
        let titleLines = UIFeedbackText.lines(title, width: inner, size: 13, bold: true)
        let descriptionLines = UIFeedbackText.lines(description, width: inner, size: 12)
        let titleHeight = Double(titleLines.count) * 19
        let descriptionHeight = Double(descriptionLines.count) * 17
        let descriptionY = 12 + titleHeight + 2
        let collapseY = descriptionY + descriptionHeight + 10
        var rows: [Row] = []
        var rowY = 0.0
        let switchWidth = coarse ? 52.0 : 38.0
        let switchHeight = coarse ? 32.0 : 22.0
        for category in categories {
            let textWidth = max(1, inner - switchWidth - 12)
            let labelLines = UIFeedbackText.lines(
                category.label, width: max(1, textWidth - (category.required ? 16 : 0)), size: 13)
            let detailLines = UIFeedbackText.lines(category.description, width: textWidth, size: 12)
            let labelH = Double(labelLines.count) * 19
            let detailH = Double(detailLines.count) * 17
            let rowHeight = max(coarse ? 56 : 52, labelH + detailH + 16)
            rows.append(
                Row(
                    category: category, bounds: Rect(0, rowY, inner, rowHeight),
                    label: Rect(0, rowY + 8, textWidth, labelH), detail: Rect(0, rowY + 8 + labelH, textWidth, detailH),
                    toggle: Rect(
                        max(0, inner - switchWidth), rowY + (rowHeight - switchHeight) / 2, switchWidth, switchHeight),
                    labelLines: labelLines, detailLines: detailLines))
            rowY += rowHeight
        }
        let collapseHeight = rowY + 8
        let buttonHeight = coarse ? 36.0 : 30.0
        let first = custom ? "Save choices" : "Customise"
        let decisionWidth =
            max(UIFeedbackText.width("Reject all", size: 12), UIFeedbackText.width("Accept all", size: 12)) + 24
        let widths = [
            min(inner, UIFeedbackText.width(first, size: 12) + 24), min(inner, decisionWidth),
            min(inner, decisionWidth),
        ]
        var bands: [[Int]] = [[]]
        var used = 0.0
        for i in 0..<3 {
            if used > 0 && used + 6 + widths[i] > inner {
                bands.append([])
                used = 0
            }
            bands[bands.count - 1].append(i)
            used += (used > 0 ? 6 : 0) + widths[i]
        }
        var buttons: [Button] = []
        for (r, indices) in bands.enumerated() {
            let total = indices.reduce(0) { $0 + widths[$1] } + Double(max(0, indices.count - 1)) * 6
            var x = max(0, inner - total)
            for i in indices {
                buttons.append(
                    Button(
                        id: ["customise", "reject", "accept"][i], title: [first, "Reject all", "Accept all"][i],
                        rect: Rect(x, Double(r) * (buttonHeight + 6), widths[i], buttonHeight)))
                x += widths[i] + 6
            }
        }
        let footerHeight = Double(bands.count) * buttonHeight + Double(max(0, bands.count - 1)) * 6
        let natural = collapseY + collapseHeight + footerHeight + 12
        layout = Layout(
            panel: Rect(8, 0, panelWidth, 0), viewport: Rect(20, 0, inner, 0),
            collapse: Rect(0, collapseY, inner, collapseHeight), titleRect: Rect(0, 12, inner, titleHeight),
            descriptionRect: Rect(0, descriptionY, inner, descriptionHeight), titleLines: titleLines,
            descriptionLines: descriptionLines, rows: rows, buttons: buttons, naturalHeight: natural, maximumScroll: 0)
        layoutRevision += 1
        clampScroll()
    }
    public func geometry(in bounds: Rect) -> Layout? {
        guard var g = layout, bounds.width == width, bounds.height == height else { return nil }
        let collapseHeight = g.collapse.height * categoryProgress
        let footerHeight = (g.buttons.map { $0.rect.y + $0.rect.height }.max() ?? 0)
        let natural = g.collapse.y + collapseHeight + footerHeight + 12
        let panelHeight = min(max(0, height - 16), natural)
        let x = bounds.x + 8
        let y = bounds.y + height - 8 - panelHeight + translationY
        g.panel = Rect(x, y, g.panel.width, panelHeight)
        g.viewport = Rect(x + 12, y, max(0, g.panel.width - 24), panelHeight)
        g.naturalHeight = natural
        g.maximumScroll = max(0, natural - panelHeight)
        let sy = min(g.maximumScroll, max(0, scroll))
        func shift(_ r: Rect, dy: Double = 0) -> Rect { Rect(x + 12 + r.x, y + r.y + dy - sy, r.width, r.height) }
        g.titleRect = shift(g.titleRect)
        g.descriptionRect = shift(g.descriptionRect)
        let collapseY = g.collapse.y
        g.collapse = Rect(x + 12, y + collapseY - sy, g.collapse.width, collapseHeight)
        for i in g.rows.indices {
            g.rows[i].bounds = shift(g.rows[i].bounds, dy: collapseY)
            g.rows[i].label = shift(g.rows[i].label, dy: collapseY)
            g.rows[i].detail = shift(g.rows[i].detail, dy: collapseY)
            g.rows[i].toggle = shift(g.rows[i].toggle, dy: collapseY)
        }
        for i in g.buttons.indices { g.buttons[i].rect = shift(g.buttons[i].rect, dy: collapseY + collapseHeight) }
        return g
    }
    private mutating func clampScroll() {
        guard let g = geometry(in: Rect(0, 0, max(0, width), max(0, height))) else { return }
        scroll = min(g.maximumScroll, max(0, scroll))
    }
    /// Returns false at a scroll boundary so the outer page can consume it.
    @discardableResult public mutating func scroll(by delta: Double) -> Bool {
        guard mounted, delta.isFinite else { return false }
        let before = scroll
        scroll += delta
        clampScroll()
        return scroll != before
    }
    public mutating func reveal(_ control: String, in bounds: Rect) {
        guard let g = geometry(in: bounds) else { return }
        let target: Rect?
        if control.hasPrefix("category.") {
            target = g.rows.first { $0.category.id == String(control.dropFirst(9)) }?.bounds
        } else {
            target = g.buttons.first { $0.id == control }?.rect
        }
        guard let r = target else { return }
        if r.y < g.panel.y { scroll -= g.panel.y - r.y }
        if r.y + r.height > g.panel.y + g.panel.height { scroll += r.y + r.height - g.panel.y - g.panel.height }
        clampScroll()
    }
    public func switchFillPosition(_ id: String) -> Double { switchFill[id]?.value ?? ((allowed[id] ?? false) ? 1 : 0) }
    public func switchPosition(_ id: String) -> Double { switchMotion[id]?.value ?? ((allowed[id] ?? false) ? 1 : 0) }
    public func switchScaleX(_ id: String) -> Double {
        guard let at = flips[id] else { return 1 }
        return 1.3 - 0.3 * UIFeedbackCurve.pop.value((lastTime - at) / 0.4)
    }
}
