import Foundation

extension UIDateSegments {
    struct Prepared: Sendable {
        var width, font, height, contentWidth, totalWidth, trailingWidth: Double
        var coarse: Bool, icon: IconName?, suffix: String?
        var widths: [Segment: Double], literalWidths: [String: Double]
        var signature: String
    }
    public struct Literal: Sendable { public let text: String, frame: Rect }
    public struct Layout: Sendable {
        public let bounds, content: Rect
        public let segments: [Segment: Rect], literals: [Literal]
        public let icon, suffix: Rect?
    }
    public struct EditorPresentation: Sendable {
        public let segment: Segment, id: String, frame: Rect, fontSize: Double, text: String, placeholder: String,
            selection: NSRange, label: String, minimum: Int, maximum: Int, value: Int?, valueText: String,
            disabled: Bool, readOnly: Bool, required: Bool, invalid: Bool
    }
    private var metricSignature: String {
        shown.map { $0.rawValue + ":" + ($0 == .dayPeriod ? "period" : displayText($0).isEmpty ? "empty" : "filled") }
            .joined(separator: "|")
    }
    mutating func refreshMetricsIfNeeded() {
        guard let p = prepared, p.signature != metricSignature else { return }
        prepare(width: p.width, coarse: p.coarse, icon: p.icon, suffix: p.suffix, trailingWidth: p.trailingWidth)
    }
    /// Measurement occurs only when width/configuration/coarse/font/placeholder state changes.
    public mutating func prepare(
        width: Double, coarse: Bool = false, icon: IconName? = nil, suffix: String? = nil, trailingWidth: Double = 0
    ) {
        let width = max(0, width.isFinite ? width : 0)
        let font = coarse ? 16.0 : 13.0
        let signature = metricSignature
        if let p = prepared, p.width == width, p.coarse == coarse, p.icon == icon, p.suffix == suffix,
            p.trailingWidth == trailingWidth, p.signature == signature
        {
            return
        }
        var widths: [Segment: Double] = [:]
        var literalWidths: [String: Double] = [:]
        let digitWidth = configuration.presentation.digits.map { UIFeedbackText.width($0, size: font) }.max() ?? 0
        for t in shown {
            if t == .dayPeriod {
                widths[t] = max(
                    24,
                    (configuration.presentation.dayPeriods + [placeholder(t)]).map {
                        UIFeedbackText.width($0, size: font)
                    }.max()! + 4)
            } else {
                let text = displayText(t).isEmpty ? placeholder(t) : displayText(t)
                let numericWidth = digitWidth * Double(t == .year ? 4 : 2)
                widths[t] = max(24, max(UIFeedbackText.width(text, size: font), numericWidth) + 4)
            }
        }
        for (_, s) in template() where !s.isEmpty { literalWidths[s] = UIFeedbackText.width(s, size: font) }
        let suffixWidth = suffix.map { UIFeedbackText.width($0, size: 12) } ?? 0
        let available = max(
            0, width - 20 - (icon == nil ? 0 : 23) - (suffix == nil ? 0 : suffixWidth + 8) - max(0, trailingWidth))
        let total = template().reduce(0.0) { sum, part in
            sum + (part.0.flatMap { widths[$0] } ?? literalWidths[part.1] ?? 0)
        }
        prepared = .init(
            width: width, font: font, height: coarse ? 40 : 36, contentWidth: available, totalWidth: total,
            trailingWidth: max(0, trailingWidth), coarse: coarse, icon: icon, suffix: suffix, widths: widths,
            literalWidths: literalWidths, signature: signature)
        layoutRevision += 1
        scrollOffset = min(max(0, total - available), max(0, scrollOffset))
        revealFocused()
    }
    public var height: Double { prepared?.height ?? 36 }
    public var fontSize: Double { prepared?.font ?? 13 }
    private func template() -> [(Segment?, String)] {
        var a: [(Segment?, String)] = []
        if configuration.showDate {
            a = configuration.presentation.dateParts.map {
                switch $0 {
                case .segment(let segment): (segment, "")
                case .literal(let text): (nil, text)
                }
            }
        }
        if let g = configuration.granularity, g != .day {
            if configuration.showDate { a.append((nil, ", ")) }
            a.append((.hour, ""))
            if g != .hour { a += [(nil, ":"), (.minute, "")] }
            if g == .second { a += [(nil, ":"), (.second, "")] }
            if configuration.hourCycle == 12 { a += [(nil, " "), (.dayPeriod, "")] }
        }
        return a
    }
    mutating func revealFocused() {
        guard let p = prepared, let focused else { return }
        var x = 0.0
        for (t, s) in template() {
            let w = t.flatMap { p.widths[$0] } ?? p.literalWidths[s] ?? 0
            if t == focused {
                if x < scrollOffset { scrollOffset = x }
                if x + w > scrollOffset + p.contentWidth { scrollOffset = x + w - p.contentWidth }
                scrollOffset = min(max(0, p.totalWidth - p.contentWidth), max(0, scrollOffset))
                return
            }
            x += w
        }
    }
    public mutating func scroll(by delta: Double) -> Bool {
        guard delta.isFinite, let p = prepared else { return false }
        let n = min(max(0, p.totalWidth - p.contentWidth), max(0, scrollOffset + delta))
        guard n != scrollOffset else { return false }
        scrollOffset = n
        return true
    }
    public func geometry(in rect: Rect) -> Layout? {
        guard let p = prepared else { return nil }
        let dx = shakeOffset
        let x = rect.x + 12 + dx + (p.icon == nil ? 0 : 23)
        let content = Rect(x, rect.y + (rect.height - 24) / 2, p.contentWidth, 24)
        var cursor = x - scrollOffset
        var segments: [Segment: Rect] = [:]
        var literals: [Literal] = []
        for (t, s) in template() {
            let w = t.flatMap { p.widths[$0] } ?? p.literalWidths[s] ?? 0
            let r = Rect(cursor, content.y, w, 24)
            if let t { segments[t] = r } else { literals.append(.init(text: s, frame: r)) }
            cursor += w
        }
        let icon = p.icon.map { _ in Rect(rect.x + 12 + dx, rect.y + (rect.height - 15) / 2, 15, 15) }
        let suffix = p.suffix.map { _ in
            Rect(
                x + p.contentWidth + 8, rect.y + (rect.height - 20) / 2,
                max(0, rect.x + rect.width - 8 - p.trailingWidth - (x + p.contentWidth + 8)), 20)
        }
        return .init(
            bounds: Rect(rect.x + dx, rect.y, rect.width, rect.height), content: content, segments: segments,
            literals: literals, icon: icon, suffix: suffix)
    }
    public func nativeEditors(id: String, in rect: Rect) -> [EditorPresentation] {
        guard let g = geometry(in: rect) else { return [] }
        return shown.compactMap { t in
            guard let frame = g.segments[t] else { return nil }
            let text = displayText(t)
            let r = range(for: t)
            return .init(
                segment: t, id: id + "." + t.rawValue, frame: frame, fontSize: fontSize, text: text,
                placeholder: placeholder(t), selection: NSRange(location: 0, length: text.utf16.count),
                label: label(for: t), minimum: r.lowerBound, maximum: r.upperBound, value: values[t],
                valueText: text.isEmpty ? "Empty" : text, disabled: disabled, readOnly: readOnly, required: required,
                invalid: invalid)
        }
    }
    public func draw<L: ControlDrawing>(
        id: String, label: String, in rect: Rect, nativeEditors: Bool = false, into list: inout L
    ) {
        guard let p = prepared, let g = geometry(in: rect) else { return }
        let state: UIControls.State = disabled ? .disabled : focused == nil ? .normal : .focused
        if readOnly { list.commands.append(.rounded(g.bounds, 6, .raised)) }
        UIControls.field(in: g.bounds, state: state, invalid: invalid, fillsBackground: !readOnly, into: &list)
        let group = ControlRegion<L.Action>(
            g.bounds, .choose, id + ".padding",
            accessibility: .init(label: label, role: .group, enabled: !disabled, hidden: nativeEditors))
        list.hits.append(group)
        if let r = g.icon, let icon = p.icon { list.commands.append(.icon(r, icon, .muted)) }
        list.commands.append(.clip(g.content))
        for literal in g.literals {
            list.commands.append(
                .centerText(
                    literal.frame, literal.text, p.font, shown.allSatisfy { values[$0] == nil } ? .muted : .text, false)
            )
        }
        for e in self.nativeEditors(id: id, in: rect) {
            let focused = focused == e.segment
            let text = e.text.isEmpty ? e.placeholder : e.text
            let ink: Ink = focused ? .onPrimary : (e.text.isEmpty || disabled ? .muted : .text)
            if focused { list.commands.append(.rounded(e.frame, 3, .accent)) }
            if !nativeEditors || e.text.isEmpty { list.commands.append(.centerText(e.frame, text, p.font, ink, false)) }
            let hit = ControlRegion<L.Action>(
                e.frame.clipped(to: g.content), .choose, e.id,
                accessibility: .init(
                    label: label + " " + e.label, parentID: id + ".padding",
                    help: (readOnly ? UIStrings.Accessibility.readOnly + " " : "")
                        + "\(e.valueText). \(e.minimum) to \(e.maximum).", role: .spinbutton, enabled: !disabled,
                    hidden: nativeEditors), keyboardID: e.id,
                slider: .init(Double(e.value ?? e.minimum), range: Double(e.minimum)...Double(e.maximum), step: 1))
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
        if let suffix = p.suffix, let r = g.suffix { list.text(suffix, r.x, r.y, r.width, size: 12, ink: .muted) }
    }
}
