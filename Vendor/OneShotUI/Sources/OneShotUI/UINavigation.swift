import Foundation

#if canImport(CoreText)
    import CoreText
#endif

private enum Metrics {
    static let pageCellHeight = 32.0, pageCellGap = 3.0
}

private func navigationTextWidth(_ text: String) -> Double {
    #if canImport(CoreText)
        return ceil(
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(TextTypography.attributed([StyledTextRun(text, .text)], size: 13)),
                nil, nil, nil))
    #else
        return Double(text.count) * 7
    #endif
}
public struct UIBreadcrumb: Sendable {
    public var id, label: String
    public init(_ id: String, _ label: String) {
        self.id = id
        self.label = label
    }
}
public enum UIBreadcrumbs {
    public static func draw<List: ControlDrawing>(
        _ items: [UIBreadcrumb], id: String, in rect: Rect, focused: String? = nil, into list: inout List
    ) {
        var x = rect.x
        var y = rect.y
        list.commands.append(.clip(rect))
        for (index, item) in items.enumerated() {
            let last = index == items.count - 1
            let available = max(0, rect.width - (last ? 0 : 20))
            let w = min(available, navigationTextWidth(item.label) + 8)
            if x > rect.x, x + w + (last ? 0 : 20) > rect.x + rect.width {
                x = rect.x
                y += 32
            }
            guard y + 30 <= rect.y + rect.height else { break }
            let box = Rect(x, y, w, 30)
            let key = id + "." + item.id
            if last {
                list.text(item.label, x + 4, y + 6, max(0, w - 8), size: 13, ink: .text)
                list.hits.append(
                    ControlRegion(
                        box, .choose, key, accessibility: .init(label: item.label + ", current page", role: .staticText)
                    ))
            } else {
                UIControls.button(
                    "", in: box, variant: .ghost, state: focused == key ? .focused : .normal, action: .choose,
                    value: key, accessibilityLabel: item.label, into: &list)
                list.commands.append(.centerText(box, item.label, 13, .muted, false))
                list.commands.append(.icon(Rect(x + w + 3, y + 9, 12, 12), .chevronRight, .muted))
            }
            x += w + 20
        }
        list.commands.append(.unclip)
    }
}
public struct UIPagination: Sendable {
    public let page, total: Int
    public init(page: Int, total: Int) {
        self.total = max(1, total)
        self.page = min(max(1, page), max(1, total))
    }
    public var tokens: [Int?] {
        var values = Set([1, total, page])
        if page > 1 { values.insert(page - 1) }
        if page < total { values.insert(page + 1) }
        var result: [Int?] = []
        var previous = 0
        for number in values.sorted() {
            if previous > 0, number - previous > 1 { result.append(nil) }
            result.append(number)
            previous = number
        }
        return result
    }
    public func cellWidth(in rect: Rect) -> Double {
        min(32, max(0, (rect.width - Double(tokens.count + 1) * Metrics.pageCellGap) / Double(tokens.count + 2)))
    }
    public func indicator(in rect: Rect) -> Rect {
        let index = (tokens.firstIndex(where: { $0 == page }) ?? 0) + 1
        let w = cellWidth(in: rect)
        return Rect(rect.x + Double(index) * (w + Metrics.pageCellGap), rect.y, w, Metrics.pageCellHeight)
    }
    public func draw<List: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, indicatorX: Double? = nil, into list: inout List
    ) {
        guard rect.height >= Metrics.pageCellHeight else { return }
        let w = cellWidth(in: rect)
        let selection = indicator(in: rect)
        guard w >= 20 else { return }
        list.commands.append(.rounded(Rect(indicatorX ?? selection.x, rect.y, w, Metrics.pageCellHeight), 8, .panel))
        list.commands.append(
            .roundedStroke(Rect(indicatorX ?? selection.x, rect.y, w, Metrics.pageCellHeight), 8, 1, .line))
        var entries: [Int?] = [page > 1 ? page - 1 : nil]
        entries += tokens
        entries.append(page < total ? page + 1 : nil)
        for (index, number) in entries.enumerated() {
            let previous = index == 0
            let next = index == entries.count - 1
            let box = Rect(rect.x + Double(index) * (w + Metrics.pageCellGap), rect.y, w, Metrics.pageCellHeight)
            let key = id + "." + (previous ? "previous" : (next ? "next" : number.map(String.init) ?? "gap"))
            if !previous, !next, number == nil {
                list.commands.append(.centerText(box, "…", 12, .muted, false))
                continue
            }
            let label =
                previous
                ? "Previous page"
                : (next ? "Next page" : "Page \(number!) of \(total)" + (number == page ? ", current page" : ""))
            let first = list.hits.count
            UIControls.button(
                "", in: box, variant: .ghost, state: number == nil ? .disabled : (focused == key ? .focused : .normal),
                action: .choose, value: key, accessibilityLabel: label, into: &list)
            if !previous, !next, let number { list.commands.append(.centerText(box, String(number), 13, .text, false)) }
            if previous || next {
                list.commands.append(
                    .rotatedIcon(
                        Rect(box.x + (w - 12) / 2, box.y + 10, 12, 12), .chevronRight,
                        number == nil ? .muted.opacity(0.4) : .text, previous ? Double.pi : 0))
            }
            if list.hits.count > first, number == page, !previous, !next {
                list.hits[first].accessibility.checked = true
            }
        }
    }
}
public struct UIWizardStep: Sendable {
    public var label, description: String
    public init(_ label: String, _ description: String) {
        self.label = label
        self.description = description
    }
}
public struct UIWizardState: Sendable {
    public let steps: [UIWizardStep]
    public private(set) var current: Int
    public private(set) var previous: Int
    public private(set) var direction = 1
    private(set) var revision = 0
    private(set) var changedAt: Double?
    public var last: Bool { current == steps.count - 1 }
    public init(_ steps: [UIWizardStep], current: Int = 0) {
        self.steps = steps
        self.current = min(max(0, current), max(0, steps.count - 1))
        previous = self.current
    }
    public mutating func next(at time: Double? = nil) {
        guard !steps.isEmpty else { return }
        go(last ? 0 : current + 1, at: time)
    }
    public mutating func back(at time: Double? = nil) {
        guard current > 0, !last else { return }
        go(current - 1, at: time)
    }
    private mutating func go(_ index: Int, at time: Double?) {
        previous = current
        direction = index > current ? 1 : -1
        current = index
        revision += 1
        changedAt = time
    }
}
public enum UIWizard {
    public static func draw<List: ControlDrawing>(
        _ state: UIWizardState, id: String, in rect: Rect, focused: String? = nil, progress: Double? = nil,
        lines: [Int: Double] = [:], at time: Double = 0, reduceMotion: Bool = false, into list: inout List
    ) {
        guard !state.steps.isEmpty, rect.width >= 180, rect.height >= 140 else { return }
        let compact = rect.width < 300
        let labels = state.steps.map { navigationTextWidth($0.label) + 8 }
        let labelsWidth = compact ? labels[state.current] : labels.reduce(0, +)
        let gap = max(
            16, (rect.width - labelsWidth - Double(state.steps.count) * 22) / Double(max(1, state.steps.count - 1)))
        var x = rect.x
        for (index, step) in state.steps.enumerated() {
            let elapsed = state.changedAt.map { max(0, time - $0) } ?? 1
            let scale =
                index == state.current && !reduceMotion && elapsed < 0.3 ? 1 + 0.15 * sin(elapsed / 0.3 * Double.pi) : 1
            let circle = Rect(x + 11 - 11 * scale, rect.y + 11 - 11 * scale, 22 * scale, 22 * scale)
            if index < state.current {
                list.commands.append(.ellipse(circle, .text))
                list.commands.append(.icon(circle.inset(5), .check, .onPrimary))
            } else {
                list.commands.append(
                    .roundedStroke(
                        circle, 11 * scale, index == state.current ? 2 : 1, index == state.current ? .text : .line))
                list.commands.append(
                    .centerText(circle, String(index + 1), 11, index == state.current ? .text : .muted, false))
            }
            list.hits.append(
                ControlRegion(
                    Rect(x, rect.y, 22, 22), .choose, id + ".step.\(index)",
                    accessibility: .init(
                        label: step.label
                            + (index == state.current
                                ? ", current step" : (index < state.current ? ", completed" : ", pending")),
                        role: .staticText)))
            x += 22
            if !compact || index == state.current {
                list.text(
                    step.label, x + 6, rect.y + 3, labels[index], size: 12, ink: index <= state.current ? .text : .muted
                )
                x += labels[index]
            }
            if index < state.steps.count - 1 {
                list.fill(Rect(x + 4, rect.y + 10, max(0, gap - 8), 2), .line)
                list.fill(
                    Rect(
                        x + 4, rect.y + 10,
                        max(0, gap - 8) * min(1, max(0, lines[index] ?? (index < state.current ? 1 : 0))), 2), .text)
                x += gap
            }
        }
        let reveal = reduceMotion ? 1 : min(1, max(0, progress ?? 1))
        let desc = Rect(rect.x, rect.y + 46, rect.width, 40)
        list.commands.append(.clip(desc))
        if state.previous != state.current, let began = state.changedAt, !reduceMotion {
            let old = max(0, 1 - (time - began) / 0.12)
            list.text(
                state.steps[state.previous].description, desc.x - 12 * Double(state.direction) * (1 - old), desc.y,
                desc.width, size: 13, ink: .muted.opacity(old))
        }
        list.text(
            state.steps[state.current].description, desc.x + 12 * Double(state.direction) * (1 - reveal), desc.y,
            desc.width, size: 13, ink: .muted.opacity(reveal))
        list.commands.append(.unclip)
        list.hits.append(
            ControlRegion(
                desc, .choose, id + ".description",
                accessibility: .init(label: state.steps[state.current].description, role: .staticText)))
        if state.current > 0, !state.last {
            UIControls.button(
                UIStrings.Action.back, in: Rect(rect.x, rect.y + 100, 74, 32),
                state: focused == id + ".back" ? .focused : .normal, action: .choose, value: id + ".back", into: &list)
        }
        UIControls.button(
            state.last ? UIStrings.Action.startOver : UIStrings.Action.`continue`,
            in: Rect(rect.x + rect.width - 112, rect.y + 100, 112, 32), variant: .primary,
            state: focused == id + ".next" ? .focused : .normal, action: .choose, value: id + ".next", into: &list)
    }
}
