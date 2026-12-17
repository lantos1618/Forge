import Foundation

extension UICalendarScheduler {
    mutating func cacheDrawing() {
        guard let layout = prepared else { return }
        var list = DrawingList<ControlAction>(width: width, height: layout.bounds.height)
        var body = DrawingList<ControlAction>(width: width, height: layout.card.height)
        guard visible else {
            preparedCommands = []
            preparedHits = []
            return
        }
        list.commands.append(.clip(layout.bounds.clipped(to: lastViewport)))
        let views = availableViews
        let viewRects = views.compactMap { layout.controls[.view($0)] }
        if let first = viewRects.first, let last = viewRects.last {
            let group = Rect(first.x, first.y, last.x + last.width - first.x, 36)
            list.commands.append(.rounded(group, 6, .raised))
            let hit = ControlRegion<ControlAction>(
                group, .choose, id + ".views",
                accessibility: .init(label: "Calendar view", role: .radioGroup, only: true))
            list.hits.append(hit)
        }
        for v in views {
            guard let rect = layout.controls[.view(v)] else { continue }
            if view == v { list.commands.append(.rounded(rect.inset(3), 4, .panel)) }
            list.commands.append(.centerText(rect, v.label, 12, view == v ? .text : .muted, false))
            let hit = ControlRegion<ControlAction>(
                rect, .choose, value(for: .view(v), id: id),
                accessibility: .init(label: v.label, parentID: id + ".views", role: .radio, checked: view == v),
                keyboardID: id + ".views")
            list.hits.append(hit)
        }
        for (control, label) in [(Control.today, UIStrings.Action.today), (.previous, ""), (.next, "")] {
            if let rect = layout.controls[control] {
                let icon: IconName? = control == .previous ? .chevronLeft : control == .next ? .chevronRight : nil
                UIControls.button(
                    label, in: rect, icon: icon, action: .choose, value: value(for: control, id: id),
                    accessibilityLabel: control == .previous
                        ? UIStrings.Action.previous : control == .next ? UIStrings.Action.next : UIStrings.Action.today,
                    into: &list)
            }
        }
        if let previous = layout.controls[.previous], let next = layout.controls[.next] {
            list.commands.append(
                .centerText(
                    Rect(previous.x + 32, previous.y, max(0, next.x - previous.x - 32), 36), titleText, 13, .text, false
                ))
        }
        if let picked, let event = events.first(where: { $0.id == picked }), layout.details.height > 0 {
            list.commands.append(.rounded(layout.details, 6, event.color.opacity(0.08)))
            list.commands.append(.roundedStroke(layout.details, 6, 1, event.color.opacity(0.35)))
            let count = min(3, event.attendees.count) + (event.attendees.count > 3 ? 1 : 0)
            let avatarWidth = count > 0 ? 26 + Double(count - 1) * 18 : 0
            let textWidth = max(1, layout.details.width - 52 - (avatarWidth > 0 ? avatarWidth + 10 : 0))
            let lines = TextTypography.chunks(event.title, width: textWidth, size: 13, mono: false).map(\.text)
            for (i, line) in lines.enumerated() {
                list.commands.append(
                    .styledText(
                        Rect(layout.details.x + 12, layout.details.y + 6 + Double(i) * 17, textWidth, 21),
                        [StyledTextRun(line, .text, style: TextStyle(bold: true))], 13, false))
            }
            list.text(
                Self.dayText(event.date) + " · " + Self.clock(event.start) + " – "
                    + Self.clock(event.start + event.duration), layout.details.x + 12,
                layout.details.y + 9 + Double(lines.count) * 17, textWidth, size: 11, ink: .muted)
            if count > 0 {
                drawAvatars(
                    event.attendees, x: layout.details.x + layout.details.width - 42 - avatarWidth,
                    y: layout.details.y + (layout.details.height - 26) / 2, size: 26, into: &list)
            }
            if let close = layout.controls[.closeDetails] {
                UIControls.button(
                    "×", in: close, variant: .ghost, action: .choose, value: value(for: .closeDetails, id: id),
                    accessibilityLabel: "Close event details", into: &list)
            }
        }
        body.commands.append(.clip(layout.card))
        body.commands.append(.rounded(layout.card, 8, .panel))
        body.commands.append(.roundedStroke(layout.card.inset(0.5), 8, 1, .line))
        let group = ControlRegion<ControlAction>(
            layout.card, .choose, id + ".calendar",
            accessibility: .init(
                label: "Calendar, " + titleText + ". Left and right arrows change the dates",
                help: narrow && view == .week
                    ? "Swipe horizontally for more days; scroll vertically for times"
                    : "Drag empty time to create; drag events to move or resize", role: .group))
        body.hits.append(group)
        if view.isGrid {
            drawTimeGrid(layout, into: &body)
        } else if view == .month {
            drawMonth(layout, into: &body)
        } else {
            drawYear(layout, into: &body)
        }
        body.commands.append(.unclip)
        bodyCommands = body.commands
        if let began = transitionAt, !reducedMotion {
            let elapsed = lastTime - began
            let enter = elapsed >= 0.12
            let p = enter ? UIFeedbackCurve.soft.value((elapsed - 0.12) / 0.32) : min(1, max(0, elapsed / 0.12))
            let alpha = enter ? min(1, max(0, p)) : 1 - p
            var frame = body
            if !enter {
                frame.commands = oldCommands
                frame.hits = []
            }
            let scale = transitionZoom == 0 ? 1 : 1 + Double(transitionZoom) * 0.02 * (enter ? 1 - p : -p)
            let dx = Double(transitionDirection) * 16 * (enter ? 1 - p : -p)
            UIFeedbackDrawing.append(
                frame, dx: dx, scale: scale,
                anchor: .init(layout.card.x + layout.card.width / 2, layout.card.y + layout.card.height / 2),
                opacity: alpha, interactive: enter, clip: layout.card.clipped(to: lastViewport), into: &list)
        } else {
            list.commands.append(contentsOf: body.commands)
            list.hits.append(contentsOf: body.hits)
        }
        if coarse, view.isGrid {
            for (i, line) in touchHintLines.enumerated() {
                list.text(
                    line, layout.bounds.x, layout.card.y + layout.card.height + 12 + Double(i) * 16,
                    layout.bounds.width, size: 11, ink: .muted)
            }
        }
        if let g = gesture, let deadline = g.deadline {
            let p =
                reducedMotion
                ? 1 : UIFeedbackCurve.easeOut.value((lastTime - (deadline - Self.holdDuration)) / Self.holdDuration)
            let radius = 24 * (0.3 + 0.7 * p)
            list.commands.append(
                .arc(
                    Rect(g.sx - radius, g.sy - radius, radius * 2, radius * 2), 0, Double.pi * 2, 2,
                    .accent.opacity(p * 0.7)))
        }
        list.commands.append(.unclip)
        preparedCommands = list.commands
        let clip = layout.bounds.clipped(to: lastViewport)
        preparedHits = list.hits.map {
            var h = $0
            h.rect = h.rect.clipped(to: clip)
            if h.rect.width == 0 || h.rect.height == 0 { h.accessibility.only = true }
            return h
        }
    }
    func drawTimeGrid(_ layout: Layout, into list: inout DrawingList<ControlAction>) {
        let card = layout.card
        let gutter = layout.gutter
        list.commands.append(.clip(layout.timeViewport))
        for (i, day) in layout.days.enumerated() {
            let column = layout.columns[i]
            if day.weekdayMonday >= 5 { list.commands.append(.fill(column, .raised.opacity(0.5))) }
            for hour in 0...Int(ceil(endHour - startHour)) {
                let y = column.y + Double(hour) * hourHeight
                list.commands.append(.line(column.x, y, column.x + column.width, y, 0.5, .line))
            }
            list.commands.append(.line(column.x, column.y, column.x, column.y + column.height, 0.5, .line))
            let hit = ControlRegion<ControlAction>(
                column.clipped(to: layout.timeViewport), .choose, id + ".grid." + day.id,
                accessibility: .init(label: "Add event on " + Self.dayText(day, long: true), role: .group, hidden: true)
            )
            list.hits.append(hit)
            if day == nowDay, let nowHour, nowHour > startHour, nowHour < endHour {
                let y = column.y + (nowHour - startHour) * hourHeight
                list.commands.append(.line(column.x, y, column.x + column.width, y, 2, .danger))
                list.commands.append(.ellipse(Rect(column.x - 4, y - 4, 8, 8), .danger))
            }
        }
        let frames = layout.eventFrames.filter { $0.rect.clipped(to: layout.timeViewport).height > 0 }
        let painted = frames.enumerated().sorted { a, b in
            func priority(_ frame: EventFrame) -> Int {
                picked == frame.event.id || (gesture?.armed == true && gesture?.draft?.id == frame.event.id) ? 1 : 0
            }
            let pa = priority(a.element)
            let pb = priority(b.element)
            return pa == pb ? a.offset < b.offset : pa < pb
        }.map(\.element)
        for frame in painted { drawEvent(frame, into: &list) }
        // Source DOM/Tab order remains chronological; source z-index5 brings
        // picked/live blocks above ordinary overlapping blocks. Pointer-only
        // records follow paint order without duplicating accessibility nodes.
        for frame in frames {
            var hit = ControlRegion<ControlAction>(
                frame.rect.clipped(to: layout.timeViewport), .choose, value(for: .event(frame.event.id), id: id),
                accessibility: .init(label: eventLabel(frame.event), role: .button, pressed: picked == frame.event.id))
            hit.keyboardID = hit.value
            hit.accessibility.help = "Arrows move it; Shift with up or down changes its length"
            list.hits.append(hit)
        }
        for frame in painted {
            list.hits.append(
                .init(
                    frame.rect.clipped(to: layout.timeViewport), .choose, value(for: .event(frame.event.id), id: id),
                    accessibility: .init(hidden: true)))
            let resize = frame.resize.clipped(to: layout.timeViewport)
            if resize.height > 0 {
                list.hits.append(
                    .init(
                        resize, .choose, id + ".resize." + frame.event.id,
                        accessibility: .init(label: "Resize " + frame.event.title, hidden: true)))
            }
        }
        list.commands.append(.unclip)
        list.commands.append(.fill(Rect(card.x, card.y, gutter, card.height), .panel))
        for i in 1..<max(1, Int(ceil(endHour - startHour))) {
            let y = card.y + layout.headerHeight - vertical + Double(i) * hourHeight - 8
            if y >= card.y + layout.headerHeight, y < card.y + card.height {
                list.commands.append(
                    .rightText(
                        Rect(card.x + 2, y, gutter - 10, 18), Self.clock(startHour + Double(i)), 11, .muted, true))
            }
        }
        list.commands.append(.fill(Rect(card.x, card.y, card.width, layout.headerHeight), .panel))
        for day in layout.days {
            guard let rect = layout.controls[.day(day)], rect.width > 0 else { continue }
            let today = day == self.today
            list.commands.append(
                .centerText(
                    Rect(rect.x, rect.y + 8, rect.width, 16), Self.weekdays[day.weekdayMonday], 11, .muted, false))
            let number = Rect(rect.x + (rect.width - 30) / 2, rect.y + (today ? 26 : 24), 30, today ? 30 : 20)
            if today { list.commands.append(.ellipse(number, .danger)) }
            list.commands.append(.centerText(number, String(day.day), 16, today ? .onPrimary : .text, true))
            list.hits.append(
                .init(
                    rect, .choose, value(for: .day(day), id: id),
                    accessibility: .init(
                        label: Self.weekdays[day.weekdayMonday] + " \(day.day), " + Self.dayText(day, long: true),
                        role: .button)))
        }
        list.commands.append(
            .line(card.x, card.y + layout.headerHeight, card.x + card.width, card.y + layout.headerHeight, 1, .line))
    }
    func drawEvent(_ frame: EventFrame, into list: inout DrawingList<ControlAction>) {
        let event = frame.event
        let box = frame.rect
        let selected = picked == event.id
        let live = gesture?.draft?.id == event.id && gesture?.armed == true
        let text = eventText[event.id]
        list.commands.append(.rounded(box, 6, event.color.opacity(live ? 0.18 : 0.13)))
        list.commands.append(
            .roundedStroke(
                box.inset(0.5), 6, selected ? 2 : live ? 1.5 : 1, event.color.opacity(selected || live ? 1 : 0.3)))
        list.commands.append(.clip(box))
        if editor?.id != event.id {
            let title = text?.title ?? [event.title]
            let titleHeight = Double(title.count) * 15
            let timeHeight = 14.0
            let peopleHeight = event.attendees.isEmpty ? 0 : (coarse ? 28.0 : 24.0)
            let available = max(0, box.height - 8)
            let fit =
                titleHeight + timeHeight + peopleHeight <= available
                ? 0 : titleHeight + timeHeight <= available ? 1 : titleHeight <= available ? 2 : 3
            let lines = fit == 3 ? Array(title.prefix(1)) : title
            list.commands.append(.ellipse(Rect(box.x + 6, box.y + 8, 6, 6), event.color))
            for (i, line) in lines.enumerated() {
                let inset = i == 0 ? 18.0 : 6.0
                list.commands.append(
                    .styledText(
                        Rect(box.x + inset, box.y + 4 + Double(i) * 15, max(0, box.width - inset - 6), 19),
                        [StyledTextRun(line, event.color, style: TextStyle(bold: true))], 12, false))
            }
            if fit < 2 {
                list.text(
                    text?.time ?? "", box.x + 6, box.y + 4 + Double(lines.count) * 15, box.width - 12, size: 11,
                    ink: .muted)
            }
            if fit < 1 {
                drawAvatars(
                    event.attendees, x: box.x + 6, y: box.y + 8 + titleHeight + timeHeight, size: coarse ? 24 : 20,
                    into: &list)
            }
        }
        list.commands.append(.unclip)
        if selected {
            let r = Rect(box.x + (box.width - 32) / 2, box.y + box.height - 3, 32, 6)
            list.commands.append(.rounded(r, 3, event.color))
        }
    }
    func drawMonth(_ layout: Layout, into list: inout DrawingList<ControlAction>) {
        for i in 0..<7 {
            list.commands.append(
                .centerText(
                    Rect(layout.card.x + Double(i) * layout.card.width / 7, layout.card.y, layout.card.width / 7, 32),
                    narrow ? String(Self.weekdays[i].prefix(1)) : Self.weekdays[i], 11, .muted, false))
        }
        for cell in layout.cells {
            let box = cell.rect
            let events = events(on: cell.date)
            let isToday = cell.date == today
            if cell.outside || cell.date.weekdayMonday >= 5 { list.commands.append(.fill(box, .raised.opacity(0.45))) }
            if gesture?.cell == cell.date {
                list.commands.append(.fill(box, .accent.opacity(0.1)))
                list.commands.append(.roundedStroke(box.inset(1), 0, 2, .accent))
            }
            list.commands.append(.line(box.x + box.width, box.y, box.x + box.width, box.y + box.height, 0.5, .line))
            list.commands.append(.line(box.x, box.y + box.height, box.x + box.width, box.y + box.height, 0.5, .line))
            let number = Rect(narrow ? box.x + (box.width - 26) / 2 : box.x + box.width - 30, box.y + 4, 26, 26)
            if isToday { list.commands.append(.ellipse(number, .danger)) }
            list.commands.append(
                .centerText(
                    number, String(cell.date.day), 12, isToday ? .onPrimary : cell.outside ? .muted : .text, false))
            if narrow {
                for (i, event) in events.prefix(3).enumerated() {
                    list.commands.append(
                        .ellipse(Rect(box.x + box.width / 2 - 10 + Double(i) * 9, box.y + 36, 6, 6), event.color))
                }
                if events.count > 3 {
                    list.text("+", box.x + box.width / 2 + 15, box.y + 31, 10, size: 11, ink: .muted)
                }
            }
            if let hit = layout.controls[.day(cell.date)] {
                list.hits.append(
                    .init(
                        hit, .choose, value(for: .day(cell.date), id: id),
                        accessibility: .init(
                            label: Self.dayText(cell.date, long: true) + ", " + Self.eventCount(events.count),
                            role: .button)))
            }
            if !narrow, events.count > 3 {
                let r = Rect(box.x + 4, box.y + box.height - 22, box.width - 8, 22)
                list.text("+\(events.count-3) more", r.x, r.y, r.width, size: 11, ink: .muted)
                list.hits.append(
                    .init(
                        r, .choose, value(for: .day(cell.date), id: id),
                        accessibility: .init(label: "Open all events on " + Self.dayText(cell.date), role: .button)))
            }
        }
        for frame in layout.eventFrames {
            let event = frame.event
            let rect = frame.rect
            let dragged = gesture?.draft?.id == event.id && gesture?.started == true
            if dragged { list.commands.append(.rounded(rect, 4, .raised.opacity(0.3))) }
            list.commands.append(.ellipse(Rect(rect.x + 3, rect.y + 7, 6, 6), event.color.opacity(dragged ? 0.3 : 1)))
            list.text(
                Self.clock(event.start) + " " + event.title, rect.x + 14, rect.y + 3, max(0, rect.width - 16), size: 11,
                ink: dragged ? .muted : .text)
            list.hits.append(
                .init(
                    rect, .choose, value(for: .event(event.id), id: id),
                    accessibility: .init(label: eventLabel(event), role: .button)))
        }
    }
    func drawYear(_ layout: Layout, into list: inout DrawingList<ControlAction>) {
        for month in 1...12 {
            guard let date = UICalendarDate(year: current.year, month: month, day: 1),
                let rect = layout.controls[.month(date)]
            else { continue }
            list.text(Self.months[month - 1], rect.x, rect.y, max(0, rect.width), size: 13)
            list.hits.append(
                .init(
                    rect, .choose, value(for: .month(date), id: id),
                    accessibility: .init(label: "Open " + Self.months[month - 1] + " \(date.year)", role: .button)))
            let monthCells = layout.cells.filter { $0.date.month == month }
            let size = monthCells.first?.rect.width ?? 10
            for i in 0..<7 {
                list.commands.append(
                    .centerText(
                        Rect(rect.x + Double(i) * size, rect.y + 26, size, 16), String(Self.weekdays[i].prefix(1)), 10,
                        .muted, false))
            }
        }
        for cell in layout.cells {
            let count = events(on: cell.date).count
            let rect = cell.rect
            let td = cell.date == today
            if td {
                list.commands.append(.rounded(rect, 3, .danger))
            } else if count > 0 {
                list.commands.append(.rounded(rect, 3, .accent.opacity(min(1, Double(count) / 4) * 0.55)))
            }
            list.commands.append(.centerText(rect, String(cell.date.day), 11, td ? .onPrimary : .text, false))
            if !narrow {
                list.hits.append(
                    .init(
                        rect, .choose, value(for: .day(cell.date), id: id),
                        accessibility: .init(
                            label: Self.dayText(cell.date) + " \(cell.date.year), " + Self.eventCount(count),
                            role: .button)))
            }
        }
    }
    func eventLabel(_ event: Event) -> String {
        event.title + " " + Self.clock(event.start) + " – " + Self.clock(event.start + event.duration)
            + (event.attendees.isEmpty ? "" : ", with " + event.attendees.joined(separator: ", "))
    }
    static func eventCount(_ count: Int) -> String {
        count == 0 ? "no events" : count == 1 ? "1 event" : "\(count) events"
    }
    func drawAvatars(_ names: [String], x: Double, y: Double, size: Double, into list: inout DrawingList<ControlAction>)
    {
        let shown = Array(names.prefix(3))
        let count = shown.count + (names.count > 3 ? 1 : 0)
        let palette: [Ink] = [.accent, .success, .warning, .danger, .syntaxNumber, .muted]
        for i in (0..<count).reversed() {
            let name = i < shown.count ? shown[i] : ""
            let tone = name.isEmpty ? Ink.muted : palette[name.utf16.reduce(0) { $0 + Int($1) } % 6]
            let rect = Rect(x + Double(i) * (size - 8), y, size, size)
            let initials =
                name.isEmpty
                ? "+\(names.count-3)"
                : name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
            list.commands.append(.ellipse(rect, tone.opacity(0.14)))
            list.commands.append(.arc(rect, 0, Double.pi * 2, 1.5, .panel))
            list.commands.append(.centerText(rect, initials, 9, tone, true))
        }
    }
}

extension UICalendarScheduler {
    public func draw<L: ControlDrawing>(
        focused: String? = nil, hovered: String? = nil, nativeEditor: Bool = false, into list: inout L
    ) {
        list.commands.append(contentsOf: preparedCommands)
        if !nativeEditor, visible, let editor, let field = editorFieldRect, field.width > 0, field.height > 0 {
            list.commands.append(.clip(field))
            list.text(
                editor.text.isEmpty ? "Event title" : editor.text, field.x, field.y, field.width, size: 12,
                ink: editor.text.isEmpty ? .muted : .text)
            list.commands.append(.unclip)
        }
        list.hits.append(contentsOf: preparedHits.lazy.map { $0.replacingAction(L.Action.choose) })
        let focus = focused == id + ".views" ? value(for: .view(view), id: id) : focused
        if let focus, let hit = preparedHits.first(where: { $0.value == focus }), hit.rect.width > 0,
            hit.rect.height > 0
        {
            list.commands.append(.roundedStroke(hit.rect.inset(1), 5, 2, .accent))
        }
    }
    public func drawOverlays<L: ControlDrawing>(viewport: Rect, into list: inout L) {
        guard visible, let g = gesture, g.started, case .chip = g.target, let event = g.draft,
            let frame = prepared?.eventFrames.first(where: { $0.event.id == event.id })
        else { return }
        let ghost = Rect(g.x - (g.sx - frame.rect.x), g.y - (g.sy - frame.rect.y), frame.rect.width, frame.rect.height)
        list.commands.append(.clip(viewport))
        list.commands.append(.rounded(ghost, 6, .panel))
        list.commands.append(.roundedStroke(ghost, 6, 1, event.color))
        list.text(
            (eventText[event.id]?.start ?? "") + " " + event.title, ghost.x + 6, ghost.y + 3, ghost.width - 12, size: 11
        )
        list.commands.append(.unclip)
    }
}
