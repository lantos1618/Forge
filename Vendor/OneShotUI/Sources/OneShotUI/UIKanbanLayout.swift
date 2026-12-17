import Foundation

extension UIKanban {
    static let cardSpring = UIFeedbackCurve.sampledSpring(UISpringCurve(0.18))
    private static let progressSpring = UIFeedbackCurve.sampledSpring(UISpringCurve(0.2))
    struct ChecklistLayout {
        let rows: [(lines: [String], height: Double)]
        var height: Double { rows.reduce(0) { $0 + $1.height } + 6 }
    }
    struct CardMetrics: Sendable {
        var height: Double, title: [String], waiting: [String], footerRows: Int, accessibilityLabel: String
    }
    public struct CardLayout: Sendable { public let id: String, rect: Rect }
    public struct ColumnLayout: Sendable {
        public let id: String, rect, header, list, add: Rect, cards: [CardLayout], editor: Rect?
    }
    public struct Layout: Sendable {
        public let bounds, summary, board: Rect, columns: [ColumnLayout], contentWidth, maximumScroll: Double
        public var leftEdge: Bool { maximumScroll > 0 && columns.first.map { $0.rect.x < board.x - 2 } == true }
        public var rightEdge: Bool {
            columns.last.map { $0.rect.x + $0.rect.width > board.x + board.width + 2 } == true
        }
    }
    public var contentSize: (width: Double, height: Double) { (preparedWidth, measuredHeight) }
    public var layout: Layout? {
        guard preparedWidth >= 0, bounds.width == preparedWidth else { return nil }
        let dx = bounds.x - horizontalScroll
        let dy = bounds.y + 24
        func r(_ rect: Rect) -> Rect { Rect(rect.x + dx, rect.y + dy, rect.width, rect.height) }
        let columns = columnLayouts.map { col in
            ColumnLayout(
                id: col.id, rect: r(col.rect), header: r(col.header), list: r(col.list), add: r(col.add),
                cards: col.cards.map { .init(id: $0.id, rect: r($0.rect)) }, editor: col.editor.map(r))
        }
        let content = columnLayouts.last.map { $0.rect.x + $0.rect.width } ?? preparedWidth
        return Layout(
            bounds: Rect(bounds.x, bounds.y, bounds.width, measuredHeight),
            summary: Rect(bounds.x, bounds.y, bounds.width, 16),
            board: Rect(bounds.x, bounds.y + 24, bounds.width, max(0, measuredHeight - 28)), columns: columns,
            contentWidth: content, maximumScroll: max(0, content - preparedWidth))
    }
    var maximumScroll: Double {
        max(0, (columnLayouts.last.map { $0.rect.x + $0.rect.width } ?? 0) - max(0, preparedWidth))
    }
    @discardableResult public mutating func measure(width: Double, viewportWidth: Double, coarse: Bool = false)
        -> Double
    {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, viewportWidth >= 0 else { return 0 }
        if preparedWidth == width, preparedViewportWidth == viewportWidth, preparedCoarse == coarse,
            cacheRevision == revision
        {
            return measuredHeight
        }
        preparedWidth = width
        preparedViewportWidth = viewportWidth
        preparedCoarse = coarse
        self.coarse = coarse
        let count = max(1, columns.count)
        let gaps = Double(max(0, columns.count - 1)) * 12
        let columnWidth = max(220, (width - gaps) / Double(count))
        let cardWidth = max(0, columnWidth - 20)
        guard columnWidth.isFinite, (columnWidth * Double(count) + gaps).isFinite else {
            columnLayouts = []
            cardMetrics = [:]
            measuredHeight = 0
            return 0
        }
        let headerHeight = coarse ? 36.0 : 30.0
        func footerHeight(for columnID: String) -> Double {
            if editor?.columnID == columnID { return coarse ? 70 : 62 }
            return coarse ? 40 : 28
        }
        var metrics: [String: CardMetrics] = [:]
        var natural: [Double] = []
        for column in columns {
            var cardHeight = 0.0
            for card in column.cards {
                let m = metricsFor(card, width: cardWidth, coarse: coarse)
                metrics[card.id] = m
                cardHeight += m.height
            }
            cardHeight += Double(max(0, column.cards.count - 1)) * 8
            natural.append(20 + headerHeight + 8 + max(40, cardHeight) + 8 + footerHeight(for: column.id))
        }
        let height = max(320, natural.max() ?? 320)
        var result: [ColumnLayout] = []
        for (ci, column) in columns.enumerated() {
            let x = Double(ci) * (columnWidth + 12)
            let rect = Rect(x, 0, columnWidth, height)
            let header = Rect(x + 10, 10, cardWidth, headerHeight)
            let footerSize = footerHeight(for: column.id)
            let footer = Rect(x + 10, height - 10 - footerSize, cardWidth, footerSize)
            let list = Rect(
                x + 10, header.y + header.height + 8, cardWidth, max(40, footer.y - 8 - header.y - header.height - 8))
            var y = list.y
            var cards: [CardLayout] = []
            for card in column.cards {
                let h = metrics[card.id]?.height ?? 80
                cards.append(.init(id: card.id, rect: Rect(list.x, y, cardWidth, h)))
                y += h + 8
            }
            result.append(
                .init(
                    id: column.id, rect: rect, header: header, list: list, add: footer, cards: cards,
                    editor: editor?.columnID == column.id ? footer : nil))
        }
        cardMetrics = metrics
        columnLayouts = result
        measuredHeight = 24 + height + 4
        horizontalScroll = min(maximumScroll, max(0, horizontalScroll))
        cacheRevision = revision
        geometryRevision += 1
        metricRevision += 1
        retargetGeometry(at: lastTime)
        return measuredHeight
    }
    func metricsFor(_ card: Card, width: Double, coarse: Bool) -> CardMetrics {
        let inside = max(1, width - 24)
        let title = UIFeedbackText.lines(card.title, width: inside, size: 13)
        let waiting =
            card.blocked.flatMap {
                $0.isEmpty ? nil : UIFeedbackText.lines("Waiting on " + $0, width: inside, size: 12)
            } ?? []
        var height = 20.0
        if card.cover != nil { height += 64 + 8 - 4 }
        height += 24 + 6 + Double(max(1, title.count)) * 18 + 8
        if !waiting.isEmpty { height += Double(waiting.count) * 17 + 4 }
        if card.metric != nil { height += 56 + 8 }
        if let pr = card.pr {
            let textWidth =
                UIFeedbackText.width(pr.number, size: 11) + 28
                + pr.checks.reduce(0) { $0 + UIFeedbackText.width($1.name, size: 11) + 25 }
            height += Double(max(1, Int(ceil(textWidth / inside)))) * 22 + 8
        }
        if let checklist = card.checklist {
            height += (coarse ? 32 : 24) + 2
            let expansion = checklistExpansion(for: card.id)
            if expansion > 0 {
                height += checklistLayout(checklist, width: inside, coarse: coarse).height * expansion
            }
        }
        let people = card.people
        let avatarSize = coarse ? 26.0 : 22.0
        let avatarWidth =
            people.isEmpty
            ? 0 : avatarSize + Double(max(0, min(3, people.count) + (people.count > 3 ? 1 : 0) - 1)) * (avatarSize - 8)
        var footerWidth = card.priority == nil ? 0.0 : 15.0
        if let due = card.due, !due.isEmpty { footerWidth += UIFeedbackText.width(due, size: 11) + 19 }
        if let comments = card.comments, comments != 0 {
            footerWidth += UIFeedbackText.width(String(comments), size: 11) + 19
        }
        if let attachments = card.attachments, attachments != 0 {
            footerWidth += UIFeedbackText.width(String(attachments), size: 11) + 19
        }
        let rows = avatarWidth > 0 && footerWidth + avatarWidth > inside ? 2 : 1
        let hasFooter =
            card.priority != nil || card.due?.isEmpty == false || (card.comments ?? 0) != 0
            || (card.attachments ?? 0) != 0 || !people.isEmpty
        if hasFooter { height += Double(rows) * max(16, people.isEmpty ? 16 : avatarSize) + (rows > 1 ? 4 : 0) }
        var labels = [card.title]
        if let tag = card.tag { labels.append(tag.label) }
        if let blocked = card.blocked, !blocked.isEmpty { labels.append("Blocked. Waiting on " + blocked) }
        if let metric = card.metric {
            let delta =
                UIDeltaBadge(
                    metric.delta, lowerIsBetter: metric.lowerIsBetter,
                    digits: metric.delta.rounded(.towardZero) == metric.delta ? 0 : 1
                ).label(locale: Locale(identifier: "en_US")) ?? ""
            labels.append(metric.label + ", " + metric.value + ", " + delta)
        }
        if let pr = card.pr {
            labels.append(
                "Pull request " + pr.number + ", "
                    + pr.checks.map { $0.name + ": " + $0.status.label }.joined(separator: ", "))
        }
        if let checklist = card.checklist {
            labels.append("Checklist \(checklist.filter(\.done).count)/\(checklist.count) done")
        }
        if let priority = card.priority { labels.append(priority.label) }
        if let due = card.due, !due.isEmpty { labels.append("Due " + due) }
        if let comments = card.comments, comments != 0 {
            labels.append("\(comments) " + (comments == 1 ? "comment" : "comments"))
        }
        if let attachments = card.attachments, attachments != 0 {
            labels.append("\(attachments) " + (attachments == 1 ? "attachment" : "attachments"))
        }
        if !people.isEmpty { labels.append(people.joined(separator: ", ")) }
        return CardMetrics(
            height: height, title: title, waiting: waiting, footerRows: rows,
            accessibilityLabel: labels.joined(separator: ". "))
    }
    func checklistExpansion(for id: String) -> Double {
        max(0, checkMotion[id]?.value ?? (openChecklists.contains(id) ? 1 : 0))
    }
    func checklistLayout(_ checklist: [Check], width: Double, coarse: Bool) -> ChecklistLayout {
        ChecklistLayout(
            rows: checklist.map {
                let lines = UIFeedbackText.lines($0.text, width: max(1, width - 25), size: coarse ? 13 : 12)
                return (lines, max(coarse ? 36 : 25, Double(max(1, lines.count)) * 17 + 8))
            })
    }
    mutating func invalidateMetrics(at time: Double) {
        cacheRevision = -1
        if preparedWidth >= 0 {
            _ = measure(width: preparedWidth, viewportWidth: preparedViewportWidth, coarse: coarse)
        }
    }
    mutating func retargetGeometry(at time: Double) {
        guard let layout else { return }
        var keep = Set<String>()
        var columnsKeep = Set<String>()
        let cardsByID = Dictionary(columns.flatMap(\.cards).map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for column in layout.columns {
            columnsKeep.insert(column.id)
            if var motion = columnMotion[column.id] {
                motion.retarget(column.rect, at: time, snap: !visible || reducedMotion)
                columnMotion[column.id] = motion
            } else {
                columnMotion[column.id] = .init(column.rect)
            }
            let count = Double(columns.first { $0.id == column.id }?.cards.count ?? 0)
            if countTargets[column.id] != count {
                countTargets[column.id] = count
                countMotion[column.id] = UIFeedbackValue(1.3)
                countMotion[column.id]?.retarget(
                    1, at: time, duration: 0.3, curve: .pop, snap: !visible || reducedMotion)
            }
            for card in column.cards {
                keep.insert(card.id)
                if let value = cardsByID[card.id], let checklist = value.checklist {
                    let fraction =
                        checklist.isEmpty ? 0 : Double(checklist.filter(\.done).count) / Double(checklist.count)
                    if progressMotion[card.id] == nil {
                        progressMotion[card.id] = UIFeedbackValue(fraction)
                    } else {
                        progressMotion[card.id]?.retarget(
                            fraction, at: time, duration: 0.4, curve: Self.progressSpring,
                            snap: !visible || reducedMotion)
                    }
                }
                if var motion = cardMotion[card.id] {
                    motion.retarget(card.rect, at: time, snap: !visible || reducedMotion)
                    cardMotion[card.id] = motion
                } else {
                    cardMotion[card.id] = .init(card.rect)
                    if visible && !reducedMotion { birth[card.id] = time }
                }
            }
        }
        cardMotion = cardMotion.filter { keep.contains($0.key) }
        columnMotion = columnMotion.filter { columnsKeep.contains($0.key) }
        birth = birth.filter { keep.contains($0.key) }
    }
    public mutating func prepare(
        in rect: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard accepts(time),
            [rect.x, rect.y, rect.width, rect.height, viewport.x, viewport.y, viewport.width, viewport.height]
                .allSatisfy(\.isFinite), rect.width >= 0, rect.height >= 0, viewport.width >= 0, viewport.height >= 0
        else { return }
        if controlled { workingColumns = columns }
        let shiftX = rect.x - bounds.x
        let shiftY = rect.y - bounds.y
        if bounds.width == rect.width { translateMotion(dx: shiftX, dy: shiftY) }
        self.bounds = rect
        self.viewport = viewport
        advance(
            at: time,
            visible: available && rect.clipped(to: viewport).width > 0 && rect.clipped(to: viewport).height > 0,
            reducedMotion: reducedMotion)
        _ = measure(width: rect.width, viewportWidth: viewport.width, coarse: coarse)
        retargetGeometry(at: time)
        if shiftX != 0 || shiftY != 0, session?.started == true { track(at: time) }
    }
    public mutating func advance(at time: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible { cancelPointer(at: time) }
        for id in cardMotion.keys { cardMotion[id]?.advance(at: time, snap: !visible || reducedMotion) }
        for id in columnMotion.keys { columnMotion[id]?.advance(at: time, snap: !visible || reducedMotion) }
        var heightChanged = false
        for id in checkMotion.keys {
            let old = checkMotion[id]!.value
            checkMotion[id]?.advance(at: time, snap: !visible || reducedMotion)
            heightChanged = heightChanged || old != checkMotion[id]!.value
        }
        for id in progressMotion.keys { progressMotion[id]?.advance(at: time, snap: !visible || reducedMotion) }
        for id in countMotion.keys { countMotion[id]?.advance(at: time, snap: !visible || reducedMotion) }
        birth = birth.filter { visible && !reducedMotion && time - $0.value < 0.4 }
        if heightChanged { invalidateMetrics(at: time) }
        if let s = session, !s.armed, time >= s.pressedAt + 0.35 { beginDrag(at: time, fromHold: true) }
        if let landing, time >= landing.at + 0.2 || reducedMotion || !visible { finishLanding() }
        if let deadline = nextEdgeAt, time >= deadline, session?.started == true, visible { edgeScroll(at: time) }
    }
    @discardableResult public mutating func scroll(by vertical: Double, horizontal: Double, at time: Double)
        -> ScrollResult
    {
        guard accepts(time), vertical.isFinite, horizontal.isFinite else {
            return .init(
                consumedHorizontal: 0, remainderHorizontal: horizontal.isFinite ? horizontal : 0,
                remainderVertical: vertical.isFinite ? vertical : 0)
        }
        lastTime = time
        let old = horizontalScroll
        horizontalScroll = min(maximumScroll, max(0, old + horizontal))
        if horizontalScroll > 2 { scrollTouched = true }
        if horizontalScroll != old { translateMotion(dx: old - horizontalScroll, dy: 0) }
        // Source overscroll-x-contain contains the horizontal remainder.
        return .init(
            consumedHorizontal: horizontalScroll - old, remainderHorizontal: horizontal - (horizontalScroll - old),
            remainderVertical: vertical)
    }
    /// Browser focus scrolls its overflow ancestors. Native hosts call this
    /// before revealing the returned rect through their outer page scroller.
    @discardableResult public mutating func reveal(_ control: Control, at time: Double) -> Rect? {
        guard accepts(time), let layout else { return nil }
        let rect: Rect?
        switch control {
        case .card, .cardSurface, .column: rect = targetRect(control)
        case .add(let id): rect = layout.columns.first { $0.id == id }?.add
        case .checklist(let id), .item(let id, _): rect = targetRect(.card(id))
        }
        guard let rect else { return nil }
        let shift =
            rect.x < layout.board.x
            ? rect.x - layout.board.x
            : rect.x + rect.width > layout.board.x + layout.board.width
                ? rect.x + rect.width - layout.board.x - layout.board.width : 0
        let result = scroll(by: 0, horizontal: shift, at: time)
        return Rect(rect.x - result.consumedHorizontal, rect.y, rect.width, rect.height)
    }
    mutating func translateMotion(dx: Double, dy: Double) {
        for id in cardMotion.keys { cardMotion[id]?.translate(dx: dx, dy: dy) }
        for id in columnMotion.keys { columnMotion[id]?.translate(dx: dx, dy: dy) }
    }
}

struct KanbanRectMotion: Sendable {
    var x, y, width, height: UIFeedbackValue
    init(_ r: Rect) {
        x = .init(r.x)
        y = .init(r.y)
        width = .init(r.width)
        height = .init(r.height)
    }
    var rect: Rect { Rect(x.value, y.value, max(0, width.value), max(0, height.value)) }
    var isAnimating: Bool { x.isAnimating || y.isAnimating || width.isAnimating || height.isAnimating }
    mutating func retarget(_ r: Rect, at time: Double, snap: Bool) {
        func retarget(_ value: inout UIFeedbackValue, to target: Double) {
            value.retarget(target, at: time, duration: 0.4, curve: UIKanban.cardSpring, snap: snap)
        }
        retarget(&x, to: r.x)
        retarget(&y, to: r.y)
        retarget(&width, to: r.width)
        retarget(&height, to: r.height)
    }
    mutating func advance(at time: Double, snap: Bool) {
        x.advance(at: time, snap: snap)
        y.advance(at: time, snap: snap)
        width.advance(at: time, snap: snap)
        height.advance(at: time, snap: snap)
    }
    mutating func translate(dx: Double, dy: Double) {
        x.value += dx
        x.from += dx
        x.target += dx
        y.value += dy
        y.from += dy
        y.target += dy
    }
}
