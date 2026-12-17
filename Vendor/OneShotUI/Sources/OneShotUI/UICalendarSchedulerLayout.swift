import Foundation

extension UICalendarScheduler {
    // Source Button size="sm" uses an intrinsic12pt label plus px-3. Cache
    // that metric once, outside drawing, and share it with adjacent navigation.
    private static let todayControlWidth = max(
        56, UIFeedbackText.width(UIStrings.Action.today, size: UIControls.fontSize) + 24)
    public struct DayCell: Sendable { public let date: UICalendarDate, rect: Rect, outside: Bool, month: Bool }
    public struct EventFrame: Sendable { public let event: Event, rect, resize: Rect, layer, overlaps: Int, chip: Bool }
    public struct Layout: Sendable {
        public let bounds, toolbar, details, card, gridViewport, timeViewport: Rect
        public let controls: [Control: Rect], days: [UICalendarDate], columns: [Rect], cells: [DayCell],
            eventFrames: [EventFrame]
        public let contentHeight, contentWidth, gutter, headerHeight, maximumVertical, maximumHorizontal: Double
    }
    public var contentHeight: Double { prepared?.bounds.height ?? 0 }
    public var layout: Layout? { prepared }
    /// Width cache and civil-day layout only; never samples a clock or starts a
    /// gesture. Narrow default changes once unless the user has chosen a view.
    public mutating func measure(
        width: Double, viewportWidth: Double? = nil, viewportHeight: Double, coarse: Bool = false
    ) -> Double {
        let screen = viewportWidth ?? width
        guard width.isFinite, screen.isFinite, viewportHeight.isFinite, width >= 0, screen >= 0, viewportHeight >= 0
        else { return 0 }
        let narrow = width > 0 && width < 640
        if narrow, !chosen, view == .week {
            view = .threeDay
            revision += 1
            lastPeriod = ""
        }
        if self.width != width || self.viewportWidth != screen || self.viewportHeight != viewportHeight
            || self.coarse != coarse
        {
            metricRevision += 1
        }
        self.width = width
        self.viewportWidth = screen
        self.viewportHeight = viewportHeight
        self.narrow = narrow
        self.coarse = coarse
        if coarse, touchHintWidth != width {
            touchHintWidth = width
            touchHintLines = TextTypography.chunks(Self.touchHint, width: max(1, width), size: 11, mono: false).map(
                \.text)
        }
        return recommendedHeight(width: width, viewportHeight: viewportHeight)
    }
    public func recommendedHeight(width: Double, viewportHeight: Double) -> Double {
        guard width.isFinite, viewportHeight.isFinite, width >= 0, viewportHeight >= 0 else { return 0 }
        let narrow = width < 640
        let toolbar = narrow ? 80.0 : 36.0
        let detail = detailHeight(width: width) > 0 ? detailHeight(width: width) + 12 : 0
        let body: Double
        switch view {
        case .day, .threeDay, .week:
            body = min(460, max(0, viewportHeight * 0.75), (endHour - startHour) * hourHeight + gridHeaderHeight)
        case .month: body = 32 + monthRowHeights(narrow: narrow, coarse: coarse).reduce(0, +)
        case .year:
            let screen = self.viewportWidth > 0 ? self.viewportWidth : width
            let columns = screen >= 1024 ? 4 : screen >= 640 ? 3 : 2
            let w = max(0, (width - 32 - Double(columns - 1) * (narrow ? 12 : 20)) / Double(columns))
            body =
                32 + Double((12 + columns - 1) / columns) * (42 + 6 * (max(1, (w - 12) / 7) + 2)) + Double(
                    (12 + columns - 1) / columns - 1) * 20
        }
        return toolbar + 12 + detail + body + touchFooterHeight(width: width)
    }
    public mutating func prepare(
        id: String = "scheduler", in bounds: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), Self.validRect(bounds), Self.validRect(viewport) else { return }
        _ = measure(
            width: bounds.width, viewportWidth: viewport.width, viewportHeight: max(0, viewport.y + viewport.height),
            coarse: coarse)
        let readable = bounds.clipped(to: viewport)
        advance(at: now, visible: available && readable.height > 0 && readable.width > 0, reducedMotion: reducedMotion)
        self.id = id
        lastBounds = bounds
        lastViewport = viewport
        let period =
            view.rawValue + ":"
            + (view == .month
                ? current.startOfMonth.id
                : view == .year
                    ? String(current.year)
                    : view == .week ? (current.addingDays(-current.weekdayMonday) ?? current).id : current.id)
        let periodChanged = period != lastPeriod
        if periodChanged {
            lastPeriod = period
            vertical = hourHeight * 0.5
            horizontal = 0
        }
        let layout = makeLayout(in: bounds)
        vertical = min(layout.maximumVertical, max(0, vertical))
        horizontal = min(layout.maximumHorizontal, max(0, horizontal))
        prepared = makeLayout(in: bounds)
        if narrow, view == .week, periodChanged, let i = gridDays.firstIndex(of: today) {
            horizontal = min(layout.maximumHorizontal, Double(i) * max(92, (width - 44) / 7))
            prepared = makeLayout(in: bounds)
        }
        lastPreparedRevision = revision
        editorFieldRect = editor.flatMap { editor in
            prepared?.eventFrames.first { $0.event.id == editor.id }.map {
                Rect($0.rect.x + 6, $0.rect.y + 4, max(0, $0.rect.width - 12), min(20, max(0, $0.rect.height - 8)))
                    .clipped(to: prepared!.timeViewport).clipped(to: viewport)
            }
        }
        titleText = title(narrow: narrow)
        eventText = [:]
        for frame in prepared?.eventFrames ?? [] {
            let event = frame.event
            eventText[event.id] = (
                TextTypography.chunks(event.title, width: max(1, frame.rect.width - 18), size: 12, mono: false).map(
                    \.text), Self.clock(event.start) + " – " + Self.clock(event.start + event.duration),
                Self.clock(event.start), event.attendees.joined(separator: ", ")
            )
        }
        cacheDrawing()
    }
    public static func validRect(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, rect.x + rect.width, rect.y + rect.height].allSatisfy(\.isFinite)
            && rect.width >= 0 && rect.height >= 0
    }
    public var gridHeaderHeight: Double { gridDays.contains(today) ? 64 : 52 }
    public func touchFooterHeight(width: Double) -> Double {
        guard coarse, view.isGrid else { return 0 }
        let count =
            touchHintWidth == width
            ? touchHintLines.count
            : TextTypography.chunks(Self.touchHint, width: max(1, width), size: 11, mono: false).count
        return 12 + Double(max(1, count)) * 16
    }
    public func detailHeight(width: Double) -> Double {
        guard view.isGrid, let picked, let event = events.first(where: { $0.id == picked }) else { return 0 }
        let count = min(3, event.attendees.count) + (event.attendees.count > 3 ? 1 : 0)
        let avatars = count > 0 ? 26 + Double(count - 1) * 18 + 10 : 0
        let w = max(1, width - 52 - avatars)
        let lines = TextTypography.chunks(event.title, width: w, size: 13, mono: false).count
        return max(58, Double(lines) * 17 + 30)
    }
    public func monthRowHeights(narrow: Bool, coarse: Bool) -> [Double] {
        if narrow { return Array(repeating: 56, count: 6) }
        let first = current.startOfMonth
        let start = first.addingDays(-first.weekdayMonday) ?? .minimum
        var result: [Double] = []
        for row in 0..<6 {
            var height = 104.0
            for column in 0..<7 {
                guard let date = start.addingDays(row * 7 + column) else { continue }
                let count = events(on: date).count
                let children = min(3, count) + (count > 3 ? 1 : 0)
                let chips = Double(min(3, count)) * (coarse ? 32.0 : 20.0)
                let more = count > 3 ? (coarse ? 32.0 : 18.0) : 0.0
                height = max(height, 8 + (coarse ? 32.0 : 26.0) + chips + more + Double(children) * 2)
            }
            result.append(height)
        }
        return result
    }
    public func title(narrow: Bool) -> String {
        if view == .year { return String(current.year) }
        if view == .month { return Self.months[current.month - 1] + " \(current.year)" }
        if view == .day { return Self.dayText(current, long: !narrow) + " \(current.year)" }
        let days = gridDays
        let a = days.first ?? current
        let b = days.last ?? current
        if a.month == b.month && a.year == b.year {
            return "\(a.day) – \(b.day) " + String(Self.months[b.month - 1].prefix(3)) + " \(b.year)"
        }
        return "\(a.day) " + String(Self.months[a.month - 1].prefix(3)) + " – \(b.day) "
            + String(Self.months[b.month - 1].prefix(3)) + " \(b.year)"
    }
    public func makeLayout(in bounds: Rect) -> Layout {
        let toolbar = Rect(bounds.x, bounds.y, bounds.width, narrow ? 80 : 36)
        let detailHeight = self.detailHeight(width: bounds.width)
        let details = Rect(bounds.x, toolbar.y + toolbar.height + 12, bounds.width, detailHeight)
        let card = Rect(
            bounds.x, details.y + (detailHeight > 0 ? detailHeight + 12 : 0), bounds.width,
            max(
                0,
                bounds.height - toolbar.height - 12 - (detailHeight > 0 ? detailHeight + 12 : 0)
                    - touchFooterHeight(width: bounds.width)))
        var controls: [Control: Rect] = [:]
        let views = availableViews
        let viewWidth = narrow ? bounds.width : min(320, bounds.width * 0.46)
        let cell = viewWidth / Double(max(1, views.count))
        let buttonHeight = coarse ? 36.0 : 32
        for (i, v) in views.enumerated() { controls[.view(v)] = Rect(bounds.x + Double(i) * cell, bounds.y, cell, 36) }
        let rowY = bounds.y + (narrow ? 44 : 0)
        let todayWidth = min(Self.todayControlWidth, bounds.width)
        controls[.today] = Rect(narrow ? bounds.x : bounds.x + viewWidth + 8, rowY, todayWidth, buttonHeight)
        controls[.previous] = Rect(
            narrow ? bounds.x + todayWidth + 8 : max(bounds.x, bounds.x + bounds.width - 252), rowY, 32, buttonHeight)
        controls[.next] = Rect(bounds.x + max(0, bounds.width - 32), rowY, 32, buttonHeight)
        if detailHeight > 0 {
            controls[.closeDetails] = Rect(details.x + max(0, details.width - 36), details.y + 10, 32, 36)
        }
        var cells: [DayCell] = []
        var columns: [Rect] = []
        var frames: [EventFrame] = []
        var days: [UICalendarDate] = []
        let gutter = narrow ? 44.0 : 52.0
        let header = gridHeaderHeight
        let contentHeight = (endHour - startHour) * hourHeight + header
        let contentWidth = view == .week && narrow ? max(bounds.width, gutter + 7 * 92) : bounds.width
        var timeViewport = Rect(card.x, card.y, card.width, card.height)
        if view.isGrid {
            days = gridDays
            let cw = max(0, (contentWidth - gutter) / Double(max(1, days.count)))
            timeViewport = Rect(
                card.x + gutter, card.y + header, max(0, card.width - gutter), max(0, card.height - header))
            for (i, day) in days.enumerated() {
                let column = Rect(
                    card.x + gutter + Double(i) * cw - horizontal, card.y + header - vertical, cw,
                    (endHour - startHour) * hourHeight)
                columns.append(column)
                controls[.day(day)] = Rect(column.x, card.y, cw, header).clipped(
                    to: Rect(card.x + gutter, card.y, max(0, card.width - gutter), header))
                var source = events(on: day)
                if let draft = gesture?.draft, gesture?.armed == true {
                    source.removeAll { $0.id == draft.id }
                    if draft.date == day { source.append(draft) }
                }
                for (layer, event) in source.enumerated() {
                    let target = Rect(
                        column.x + 3, column.y + (event.start - startHour) * hourHeight + 1, max(0, cw - 6),
                        max(coarse ? 32 : 18, event.duration * hourHeight - 2))
                    guard Self.validRect(target) else { continue }
                    let animated = gesture?.draft?.id != event.id && eventMotionAt != nil
                    let box =
                        animated
                        ? eventRectsBefore[event.id].map {
                            Rect.mix(
                                $0, target,
                                min(1, max(0, UIFeedbackCurve.soft.value((lastTime - eventMotionAt!) / 0.4))))
                        } ?? target : target
                    let resize = Rect(
                        box.x, box.y + box.height - (picked == event.id ? 12 : 8), box.width,
                        picked == event.id ? 24 : 8)
                    let overlaps = source.filter {
                        $0.start < event.start + event.duration && $0.start + $0.duration > event.start
                    }.count
                    frames.append(
                        .init(event: event, rect: box, resize: resize, layer: layer, overlaps: overlaps, chip: false))
                }
            }
        } else if view == .month {
            let first = current.startOfMonth
            let start = first.addingDays(-first.weekdayMonday) ?? .minimum
            let cw = card.width / 7
            let heights = monthRowHeights(narrow: narrow, coarse: coarse)
            for i in 0..<42 {
                guard let day = start.addingDays(i) else { continue }
                let rh = heights[i / 7]
                let top = heights.prefix(i / 7).reduce(0, +)
                let cell = Rect(card.x + Double(i % 7) * cw, card.y + 32 + top, cw, rh)
                cells.append(.init(date: day, rect: cell, outside: day.month != current.month, month: false))
                controls[.day(day)] =
                    narrow ? cell : Rect(cell.x + max(0, cw - 30), cell.y + 2, coarse ? 32 : 28, coarse ? 32 : 26)
                if !narrow {
                    for (row, event) in events(on: day).prefix(3).enumerated() {
                        frames.append(
                            .init(
                                event: event,
                                rect: Rect(
                                    cell.x + 4, cell.y + 32 + Double(row) * (coarse ? 32 : 22), max(0, cw - 8),
                                    coarse ? 32 : 22), resize: Rect(0, 0, 0, 0), layer: row, overlaps: 1, chip: true))
                    }
                }
            }
        } else {
            let count = viewportWidth >= 1024 ? 4 : viewportWidth >= 640 ? 3 : 2
            let gap = narrow ? 12.0 : 20.0
            let cw = max(0, (card.width - 32 - Double(count - 1) * gap) / Double(count))
            let ch = max(
                80, (card.height - 32 - Double((12 + count - 1) / count - 1) * 20) / Double((12 + count - 1) / count))
            for m in 1...12 {
                guard let first = UICalendarDate(year: current.year, month: m, day: 1) else { continue }
                let box = Rect(
                    card.x + 16 + Double((m - 1) % count) * (cw + gap),
                    card.y + 16 + Double((m - 1) / count) * (ch + 20), cw, ch)
                let daySize = max(1, (cw - 12) / 7)
                controls[.month(first)] = narrow ? box : Rect(box.x, box.y, cw, 26)
                for d in 1...UICalendarDate.daysInMonth(year: current.year, month: m) {
                    let day = UICalendarDate(year: current.year, month: m, day: d)!
                    let i = first.weekdayMonday + d - 1
                    let rect = Rect(
                        box.x + Double(i % 7) * (daySize + 2), box.y + 42 + Double(i / 7) * (daySize + 2), daySize,
                        daySize)
                    cells.append(.init(date: day, rect: rect, outside: false, month: true))
                    if !narrow { controls[.day(day)] = rect }
                }
            }
        }
        return Layout(
            bounds: bounds, toolbar: toolbar, details: details, card: card, gridViewport: card,
            timeViewport: timeViewport, controls: controls, days: days, columns: columns, cells: cells,
            eventFrames: frames, contentHeight: contentHeight, contentWidth: contentWidth, gutter: gutter,
            headerHeight: header, maximumVertical: view.isGrid ? max(0, contentHeight - card.height) : 0,
            maximumHorizontal: view.isGrid ? max(0, contentWidth - card.width) : 0)
    }
    public mutating func scrollResult(by delta: Double, horizontal dx: Double = 0, at now: Double) -> ScrollResult {
        guard accepts(now), delta.isFinite, dx.isFinite, let layout = prepared, view.isGrid, visible else {
            return .init(
                consumedVertical: 0, consumedHorizontal: 0, remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: dx.isFinite ? dx : 0)
        }
        lastTime = now
        let y = min(layout.maximumVertical, max(0, vertical + delta))
        let x = min(layout.maximumHorizontal, max(0, horizontal + dx))
        let cy = y - vertical
        let cx = x - horizontal
        vertical = y
        horizontal = x
        revision += 1
        return .init(
            consumedVertical: cy, consumedHorizontal: cx, remainderVertical: delta - cy, remainderHorizontal: dx - cx)
    }
    public mutating func finishHorizontalSwipe(at now: Double) {
        guard accepts(now), narrow, view == .week, let l = prepared else { return }
        let cell = max(92, (l.contentWidth - l.gutter) / 7)
        horizontal = min(l.maximumHorizontal, max(0, (horizontal / cell).rounded() * cell))
        lastTime = now
        revision += 1
    }
    @discardableResult public mutating func pointerDown(
        _ target: Target, x: Double, y: Double, pointer: Pointer = .mouse, at now: Double
    ) -> Bool {
        guard accepts(now), x.isFinite, y.isFinite, visible, editor == nil, let layout = prepared,
            layout.card.contains(x, y)
        else { return false }
        let original: Event?
        let hold: Bool
        switch target {
        case .grid(let day):
            guard view.isGrid, layout.days.contains(day) else { return false }
            original = nil
            hold = pointer != .mouse
            picked = nil
        case .event(let id), .resize(let id):
            guard let event = events.first(where: { $0.id == id }), view.isGrid else { return false }
            original = event
            hold = pointer != .mouse && picked != id
        case .chip(let id):
            guard let event = events.first(where: { $0.id == id }), view == .month, !narrow else { return false }
            original = event
            hold = pointer != .mouse
        }
        if hold, !(now + Self.holdDuration).isFinite || now + Self.holdDuration <= now { return false }
        lastTime = now
        gesture = Gesture(
            target: target, original: original, draft: original, sx: x, sy: y, x: x, y: y,
            deadline: hold ? now + Self.holdDuration : nil, armed: false, pointer: pointer)
        if !hold { armGesture(at: now) }
        revision += 1
        return true
    }
    public mutating func armGesture(at now: Double) {
        guard var g = gesture, let layout = prepared else { return }
        g.armed = true
        g.deadline = nil
        if case .grid(let day) = g.target, let i = layout.days.firstIndex(of: day) {
            let at = min(
                endHour - Self.snap,
                max(startHour, floor(((g.sy - layout.columns[i].y) / hourHeight + startHour) / Self.snap) * Self.snap))
            g.anchor = at
            var identifier = "event-\(sequence)"
            while events.contains(where: { $0.id == identifier }) {
                sequence &+= 1
                identifier = "event-\(sequence)"
            }
            sequence &+= 1
            let draft = Event(id: identifier, date: day, start: at, duration: Self.snap * 2, title: "New event")
            let custom = newEvent?(draft) ?? draft
            let candidate = Event(
                id: custom.id, date: day, start: at, duration: draft.duration, title: custom.title, color: custom.color,
                attendees: custom.attendees)
            g.draft =
                Self.validated([candidate]).isEmpty || events.contains(where: { $0.id == candidate.id })
                ? draft : candidate
        }
        if case .chip = g.target { g.started = g.pointer != .mouse }
        gesture = g
        effects.append(.capturePointer(true))
        revision += 1
        _ = pointerMove(x: g.x, y: g.y, at: now)
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at now: Double) -> Bool {
        guard accepts(now), x.isFinite, y.isFinite, var g = gesture, let layout = prepared else { return false }
        lastTime = now
        g.x = x
        g.y = y
        let distance = hypot(x - g.sx, y - g.sy)
        if !g.armed {
            if distance > Self.moveSlop {
                cancelPointer(at: now)
                return false
            }
            gesture = g
            return false
        }
        guard var draft = g.draft else { return false }
        switch g.target {
        case .grid(let day):
            guard let i = layout.days.firstIndex(of: day) else { return false }
            let t = min(
                endHour,
                max(startHour, (((y - layout.columns[i].y) / hourHeight + startHour) / Self.snap).rounded() * Self.snap)
            )
            let a = min(g.anchor, t)
            let b = max(g.anchor + Self.snap, t)
            draft.start = a
            draft.duration = max(Self.snap, b - a)
        case .resize:
            g.moved = g.moved || abs(y - g.sy) > Self.dragThreshold
            draft.duration = max(
                Self.snap,
                min(
                    endHour - draft.start,
                    (((g.original!.duration + (y - g.sy) / hourHeight)) / Self.snap).rounded() * Self.snap))
        case .event:
            g.moved = g.moved || distance > Self.dragThreshold
            draft.start = max(
                startHour,
                min(
                    endHour - draft.duration,
                    ((g.original!.start + (y - g.sy) / hourHeight) / Self.snap).rounded() * Self.snap))
            if let i = layout.columns.firstIndex(where: { x >= $0.x && x < $0.x + $0.width }) {
                draft.date = layout.days[i]
            }
        case .chip:
            if distance > Self.dragThreshold { g.started = true }
            g.cell = layout.cells.first { $0.rect.contains(x, y) }?.date
        }
        g.draft = draft
        gesture = g
        revision += 1
        return true
    }
    public mutating func pointerUp(x: Double, y: Double, at now: Double, cancelled: Bool = false) {
        guard accepts(now), x.isFinite, y.isFinite, let g = gesture else { return }
        lastTime = now
        gesture = nil
        revision += 1
        if g.armed { effects.append(.capturePointer(false)) }
        guard !cancelled else { return }
        if !g.armed {
            if hypot(x - g.sx, y - g.sy) <= Self.moveSlop {
                switch g.target {
                case .event(let id), .resize(let id): picked = picked == id ? nil : id
                case .chip: if let event = g.original { go(.day, date: event.date, userChosen: false, at: now) }
                case .grid: break
                }
            }
            return
        }
        guard var draft = g.draft else { return }
        switch g.target {
        case .grid:
            newDraftIDs.insert(draft.id)
            publish(events + [draft])
            _ = begin(eventID: draft.id, at: now)
        case .chip:
            if !g.started {
                go(.day, date: draft.date, userChosen: false, at: now)
            } else if let day = g.cell, day != draft.date {
                draft.date = day
                publish(events.map { $0.id == draft.id ? draft : $0 })
                effects.append(.toast(title: "Event moved", description: draft.title + " → " + Self.dayText(day)))
            }
        case .event, .resize:
            if !g.moved {
                if g.pointer != .mouse || narrow { picked = picked == draft.id ? nil : draft.id }
            } else if draft != g.original {
                publish(events.map { $0.id == draft.id ? draft : $0 })
            }
        }
    }
    public mutating func cancelPointer(at now: Double) {
        guard accepts(now) else { return }
        if gesture?.armed == true { effects.append(.capturePointer(false)) }
        gesture = nil
        lastTime = now
        revision += 1
    }
}
