import CoreText
import Foundation

extension UIDateCalendar {
    public struct Cell: Sendable {
        public let date: UICalendarDate?, rect: Rect, outside, unavailable, selected, inRange, isStart, isEnd,
            isToday: Bool, label: String, numberWidth: Double
    }
    public struct Panel: Sendable {
        public let month: UICalendarDate, bounds, caption: Rect, weekdays: [Rect], cells: [Cell], title: String,
            titleWidth: Double
    }
    public struct Layout: Sendable {
        public let bounds, previous, next: Rect
        public let panels: [Panel]
        public let joined: Bool
    }
    private static let dayMetrics: [[Double]] = [(13.0, false), (13.0, true), (14.0, false), (14.0, true)].map {
        size, bold in
        (1...31).map { number in
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(
                    TextTypography.attributed(
                        [StyledTextRun(String(number), .text, style: bold ? TextStyle(bold: true) : nil)], size: size)),
                nil, nil, nil)
        }
    }
    private static func captionWidth(_ title: String) -> Double {
        ceil(
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(
                    TextTypography.attributed([StyledTextRun(title, .text, style: TextStyle(bold: true))], size: 13)),
                nil, nil, nil)) + 33
    }
    public mutating func prepare(width: Double, coarse: Bool = false, stacked: Bool = false, fillWidth: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        guard
            prepared == nil || preparedWidth != width || preparedCoarse != coarse || preparedStacked != stacked
                || preparedFillWidth != fillWidth || preparedRevision != revision
        else { return }
        let metrics = Dictionary(uniqueKeysWithValues: (prepared?.panels ?? []).map { ($0.title, $0.titleWidth) })
        preparedWidth = width
        preparedCoarse = coarse
        preparedStacked = stacked
        preparedFillWidth = fillWidth
        preparedRevision = revision
        let n = numberOfMonths
        let header = coarse ? 36.0 : 28
        let cellHeight = coarse ? 40.0 : 32
        let ideal = coarse ? 280.0 : 252
        let panelHeight = header + 8 + 24 + 6 * cellHeight + 12
        let panelWidth =
            n == 1
            ? (fillWidth ? width : min(width, ideal))
            : (stacked ? width : min(ideal, max(0, (width - Double(n - 1) * 20) / Double(n))))
        let totalWidth = stacked ? panelWidth : Double(n) * panelWidth + Double(n - 1) * 20
        let totalHeight = stacked ? Double(n) * panelHeight + Double(n - 1) * 16 : panelHeight
        var panels: [Panel] = []
        for index in 0..<n {
            guard let m = month.addingMonths(index) else { continue }
            let x = stacked ? 0 : Double(index) * (panelWidth + 20)
            let y = stacked ? Double(index) * (panelHeight + 16) : 0
            let title = Self.caption(m)
            let captionWidth = metrics[title] ?? Self.captionWidth(title)
            let caption = Rect(
                x + (panelWidth - min(panelWidth, captionWidth)) / 2, y, min(panelWidth, captionWidth), header)
            let weekdayY = y + header + 8
            let gridY = weekdayY + 26
            let cellWidth = panelWidth / 7
            var cells: [Cell] = []
            for position in 0..<42 {
                let date = UICalendarDate(ordinal: m.ordinal - m.weekdayMonday + position)
                let outside = date.map { $0.month != m.month || $0.year != m.year } ?? true
                let shown = date != nil && (!outside || n == 1)
                let off = shown ? (date.map { isUnavailable($0) } ?? true) : true
                let start = date != nil && date == range?.start
                let end = date != nil && date == previewEnd
                let selected = date != nil && (date == self.selected || start || end)
                let inside =
                    date.flatMap { date in range?.start.flatMap { a in previewEnd.map { b in date > a && date < b } } }
                    ?? false
                cells.append(
                    Cell(
                        date: shown ? date : nil,
                        rect: Rect(
                            x + Double(position % 7) * cellWidth, gridY + Double(position / 7) * (cellHeight + 2),
                            cellWidth, cellHeight), outside: outside, unavailable: off, selected: selected,
                        inRange: inside, isStart: start, isEnd: end, isToday: date == today,
                        label: date.map(Self.dayLabel) ?? "",
                        numberWidth: date.map {
                            Self.dayMetrics[(coarse ? 2 : 0) + (selected || $0 == today ? 1 : 0)][$0.day - 1]
                        } ?? 0))
            }
            panels.append(
                Panel(
                    month: m, bounds: Rect(x, y, panelWidth, panelHeight), caption: caption,
                    weekdays: (0..<7).map { Rect(x + Double($0) * cellWidth, weekdayY, cellWidth, 24) }, cells: cells,
                    title: title, titleWidth: captionWidth))
        }
        prepared = Layout(
            bounds: Rect(0, 0, totalWidth, totalHeight), previous: Rect(0, 0, header, header),
            next: Rect(max(0, totalWidth - header), 0, header, header), panels: panels,
            joined: range?.start != nil && previewEnd != nil && range?.start != previewEnd)
        layoutRevision += 1
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard let prepared, bounds.width == prepared.bounds.width else { return nil }
        return Self.shift(prepared, dx: bounds.x, dy: bounds.y)
    }
    private static func shift(_ layout: Layout, dx: Double, dy: Double) -> Layout {
        func r(_ a: Rect) -> Rect { Rect(a.x + dx, a.y + dy, a.width, a.height) }
        return Layout(
            bounds: r(layout.bounds), previous: r(layout.previous), next: r(layout.next),
            panels: layout.panels.map { p in
                Panel(
                    month: p.month, bounds: r(p.bounds), caption: r(p.caption), weekdays: p.weekdays.map(r),
                    cells: p.cells.map { c in
                        Cell(
                            date: c.date, rect: r(c.rect), outside: c.outside, unavailable: c.unavailable,
                            selected: c.selected, inRange: c.inRange, isStart: c.isStart, isEnd: c.isEnd,
                            isToday: c.isToday, label: c.label, numberWidth: c.numberWidth)
                    }, title: p.title, titleWidth: p.titleWidth)
            }, joined: layout.joined)
    }
    public func day(at x: Double, y: Double, in bounds: Rect) -> UICalendarDate? {
        layout(in: bounds)?.panels.flatMap(\.cells).first { $0.date != nil && $0.rect.contains(x, y) }?.date
    }
    public func rect(for control: Control, in bounds: Rect) -> Rect? {
        guard let g = layout(in: bounds) else { return nil }
        switch control {
        case .previous: return g.previous
        case .next: return g.next
        case .caption(let panel): return g.panels.indices.contains(panel) ? g.panels[panel].caption : nil
        case .day(let day):
            return g.panels.flatMap(\.cells).first { $0.date == day && !$0.outside }?.rect
                ?? g.panels.flatMap(\.cells).first { $0.date == day }?.rect
        case .quick(let control):
            guard let quick else { return nil }
            let area = quickBounds(g.bounds)
            let q = quick.panelLayout(in: area.inset(-12))
            switch control {
            case .previous: return q.previous
            case .title: return q.title
            case .next: return q.next
            case .tile(let number): return quick.tiles.firstIndex(where: { $0.value == number }).map { q.tiles[$0] }
            }
        }
    }
    private func quickBounds(_ bounds: Rect) -> Rect {
        let width = min(280, bounds.width)
        return Rect(bounds.x + (bounds.width - width) / 2, bounds.y, width, bounds.height)
    }
    public func draw<L: ControlDrawing>(
        id: String = "calendar", in bounds: Rect, focused: Control? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let g = layout(in: bounds) else { return }
        list.commands.append(.clip(g.bounds))
        if let quick {
            var local = DrawingList<L.Action>(width: g.bounds.width, height: g.bounds.height)
            let group = ControlRegion<L.Action>(
                quickBounds(g.bounds), .choose, id + ".quick.group",
                accessibility: .init(label: quick.headerTitle, role: .group, only: true))
            local.hits.append(group)
            quick.drawPanel(id: id + ".quick", in: quickBounds(g.bounds).inset(-12), hovered: hovered, into: &local)
            // Reuse the SDK quick-picker's controls/drawing, omitting its outer
            // popover chrome: Calendar embeds this grid over its reserved days.
            local.commands = Array(local.commands.dropFirst(2))
            if case .quick? = focused {
            } else {
                local.commands.removeAll {
                    if case .roundedStroke(_, _, let width, let ink) = $0 { return width == 2 && ink == .accent }
                    return false
                }
            }
            for i in local.hits.indices where local.hits[i].value.hasPrefix(id + ".quick.tile.") {
                local.hits[i].keyboardID = id + ".quick.tiles"
                local.hits[i].accessibility.parentID = id + ".quick.group"
            }
            let first = list.hits.count
            list.commands.append(contentsOf: local.commands)
            list.hits.append(contentsOf: local.hits)
            clipHits(from: first, to: g.bounds, into: &list)
        } else {
            if let outgoing, let began = outgoingAt {
                var old = DrawingList<L.Action>(width: g.bounds.width, height: g.bounds.height)
                paint(
                    Self.shift(outgoing, dx: bounds.x, dy: bounds.y), id: id, focused: nil, hovered: nil,
                    interactive: false, into: &old)
                let progress = min(1, max(0, (lastTime - began) / (reducedMotion ? 0.1 : 0.2)))
                UIFeedbackDrawing.append(
                    old, dx: reducedMotion ? 0 : -Double(direction) * 40 * progress, opacity: 1 - progress,
                    interactive: false, clip: g.bounds, into: &list)
            }
            var current = DrawingList<L.Action>(width: g.bounds.width, height: g.bounds.height)
            paint(g, id: id, focused: focused, hovered: hovered, interactive: true, into: &current)
            let first = list.hits.count
            UIFeedbackDrawing.append(
                current, dx: reducedMotion ? 0 : Double(direction) * 40 * (1 - slide.value),
                opacity: min(1, max(0, slide.value)), clip: g.bounds, into: &list)
            clipHits(from: first, to: g.bounds, into: &list)
            for (control, rect, enabled, label) in [
                (Control.previous, g.previous, canPrevious, "Previous month"),
                (Control.next, g.next, canNext, "Next month"),
            ] {
                let value = self.id(for: control, id: id)
                if hovered == value, enabled { list.commands.append(.rounded(rect, 6, .raised)) }
                list.commands.append(
                    .rotatedIcon(
                        rect.inset((rect.height - 15) / 2), .chevronRight, .muted.opacity(enabled ? 1 : 0.4),
                        control == .previous ? .pi : 0))
                if focused == control { UIControls.focus(rect, state: .focused, into: &list) }
                var hit = ControlRegion<L.Action>(
                    rect, .choose, value, accessibility: .init(label: label, enabled: enabled))
                if !enabled { hit.accessibility.only = true }
                list.hits.append(hit)
            }
        }
        list.commands.append(.unclip)
    }
    private func paint<L: ControlDrawing>(
        _ g: Layout, id: String, focused: Control?, hovered: String?, interactive: Bool, into list: inout L
    ) {
        for (index, panel) in g.panels.enumerated() {
            let captionID = self.id(for: .caption(index), id: id)
            if hovered == captionID { list.commands.append(.rounded(panel.caption, 6, .raised)) }
            list.commands.append(
                .styledText(
                    Rect(
                        panel.caption.x + 8, panel.caption.y + (panel.caption.height - 20) / 2,
                        max(0, panel.caption.width - 33), 20),
                    [StyledTextRun(panel.title, .text, style: TextStyle(bold: true))], 13, false))
            list.commands.append(
                .icon(
                    Rect(
                        panel.caption.x + panel.caption.width - 21, panel.caption.y + (panel.caption.height - 13) / 2,
                        13, 13), .chevronDown, .muted))
            if focused == .caption(index) { UIControls.focus(panel.caption, state: .focused, into: &list) }
            if interactive {
                list.hits.append(
                    ControlRegion(
                        panel.caption, .choose, captionID,
                        accessibility: .init(label: panel.title + ", choose month and year")))
                let group = ControlRegion<L.Action>(
                    panel.bounds, .choose, id + ".panel.\(index)",
                    accessibility: .init(label: panel.title, role: .group, only: true))
                list.hits.append(group)
            }
            for (day, rect) in panel.weekdays.enumerated() {
                list.commands.append(.centerText(rect, String(Self.weekdays[day].prefix(3)), 11, .muted, false))
            }
            for cell in panel.cells {
                guard let date = cell.date else { continue }
                let value = self.id(for: .day(date), id: id)
                let r = cell.rect
                let joined = g.joined
                var button = DrawingList<L.Action>(width: g.bounds.width, height: g.bounds.height)
                if cell.selected {
                    button.commands.append(.rounded(r, 6, .accent))
                    if joined {
                        if cell.isStart {
                            button.commands.append(.fill(Rect(r.x + r.width / 2, r.y, r.width / 2, r.height), .accent))
                        } else {
                            button.commands.append(.fill(Rect(r.x, r.y, r.width / 2, r.height), .accent))
                        }
                    }
                } else if cell.inRange {
                    button.commands.append(.fill(r, .raised))
                } else if hovered == value, !cell.unavailable {
                    button.commands.append(.rounded(r, 6, .raised))
                }
                let ink: Ink =
                    cell.selected
                    ? .onPrimary : (cell.isToday ? .accent : ((cell.outside || cell.unavailable) ? .muted : .text))
                let text = String(date.day)
                button.commands.append(
                    .styledText(
                        Rect(
                            r.x + (r.width - cell.numberWidth) / 2, r.y + (r.height - 20) / 2, cell.numberWidth + 1, 20),
                        [StyledTextRun(text, ink, style: cell.selected || cell.isToday ? TextStyle(bold: true) : nil)],
                        preparedCoarse ? 14 : 13, false))
                if cell.unavailable, !cell.selected {
                    let w = cell.numberWidth
                    button.commands.append(
                        .line(
                            r.x + (r.width - w) / 2, r.y + r.height / 2, r.x + (r.width + w) / 2, r.y + r.height / 2,
                            0.8, ink))
                }
                if cell.isToday {
                    button.commands.append(.ellipse(Rect(r.x + r.width / 2 - 2, r.y + r.height - 8, 4, 4), ink))
                }
                if focused == .day(date), !cell.outside {
                    button.commands.append(.roundedStroke(r.inset(1), 6, 1.5, .accent))
                }
                if interactive {
                    let hit = ControlRegion<L.Action>(
                        r, .choose, value,
                        accessibility: .init(
                            label: cell.label + (cell.unavailable ? ", unavailable" : "")
                                + (cell.isToday ? ", today" : ""), parentID: id + ".panel.\(index)",
                            help: (cell.unavailable ? "Unavailable. " : "")
                                + (cell.inRange ? "In selected range." : ""), role: .toggleButton,
                            checked: cell.selected || cell.inRange, pressed: cell.selected), keyboardID: id + ".days")
                    button.hits.append(hit)
                }
                let scale: Double
                if interactive, date == selected, let popAt, !reducedMotion {
                    scale = 0.8 + 0.2 * UIFeedbackCurve.pop.value((lastTime - popAt) / 0.3)
                } else {
                    scale = 1
                }
                let first = list.hits.count
                UIFeedbackDrawing.append(
                    button, scale: scale, anchor: .init(r.x + r.width / 2, r.y + r.height / 2), clip: g.bounds,
                    into: &list)
                if interactive, !cell.outside {
                    for i in first..<list.hits.count where list.hits[i].rect.width == 0 || list.hits[i].rect.height == 0
                    {
                        list.hits[i].accessibility.only = true
                        list.hits[i].accessibility.hidden = false
                    }
                }
            }
        }
    }
    private func clipHits<L: ControlDrawing>(from first: Int, to bounds: Rect, into list: inout L) {
        for index in first..<list.hits.count {
            var r = list.hits[index].rect.clipped(to: bounds)
            r.x = min(bounds.x + bounds.width, max(bounds.x, r.x))
            r.y = min(bounds.y + bounds.height, max(bounds.y, r.y))
            list.hits[index].rect = r
            if r.width == 0 || r.height == 0 {
                list.hits[index].accessibility.only = true
                list.hits[index].accessibility.hidden = false
            }
        }
    }
}
