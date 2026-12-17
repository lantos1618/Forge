import Foundation

/// Native value owner for kanban.tsx/useDragSort, pinned v0.13. The caller owns
/// time, unique IDs, native text editing, responder changes and outer scrolling.
public struct UIKanban: Sendable {
    public enum Tone: String, Sendable, Codable {
        case neutral, accent, ok, warn, bad, danger
        var ink: Ink {
            switch self {
            case .neutral: return .muted
            case .accent: return .accent
            case .ok: return .success
            case .warn: return .warning
            case .bad, .danger: return .danger
            }
        }
    }
    public enum Priority: String, Sendable, Codable {
        case high = "High"
        case medium = "Med"
        case low = "Low"
        var ink: Ink { self == .high ? .danger : self == .medium ? .warning : .muted }
        public var label: String {
            self == .high ? "High priority" : self == .medium ? "Medium priority" : "Low priority"
        }
    }
    public enum CheckStatus: String, Sendable, Codable {
        case ok, bad, running
        public var label: String { self == .ok ? "passed" : self == .bad ? "failed" : "running" }
    }
    public struct Tag: Sendable, Equatable, Codable {
        public var label: String, tone: Tone
        public init(_ label: String, tone: Tone) {
            self.label = label
            self.tone = tone
        }
    }
    public struct Check: Sendable, Equatable, Codable {
        public var text: String, done: Bool
        public init(_ text: String, done: Bool = false) {
            self.text = text
            self.done = done
        }
    }
    public struct PRCheck: Sendable, Equatable, Codable {
        public var name: String, status: CheckStatus
        public init(_ name: String, _ status: CheckStatus) {
            self.name = name
            self.status = status
        }
    }
    public struct PullRequest: Sendable, Equatable, Codable {
        public var number: String, checks: [PRCheck]
        public init(_ number: String, checks: [PRCheck]) {
            self.number = number
            self.checks = checks
        }
    }
    public struct Cover: Sendable, Equatable, Codable {
        public var from, to: Ink
        public init(_ from: Ink, _ to: Ink) {
            self.from = from
            self.to = to
        }
    }
    public struct Metric: Sendable, Equatable, Codable {
        public var label, value: String, delta: Double, trend: [Double], lowerIsBetter: Bool
        public init(_ label: String, value: String, delta: Double, trend: [Double] = [], lowerIsBetter: Bool = false) {
            self.label = label
            self.value = value
            self.delta = delta.isFinite ? delta : 0
            self.trend = trend.filter(\.isFinite)
            self.lowerIsBetter = lowerIsBetter
        }
    }
    public struct Card: Sendable, Equatable, Codable {
        public var id, title: String, tag: Tag?, priority: Priority?, due: String?, assignees: [String]?,
            assignee: String?, cover: Cover?, checklist: [Check]?, comments: Int?, attachments: Int?, blocked: String?,
            pr: PullRequest?, metric: Metric?
        public init(
            id: String, title: String, tag: Tag? = nil, priority: Priority? = nil, due: String? = nil,
            assignees: [String]? = nil, assignee: String? = nil, cover: Cover? = nil, checklist: [Check]? = nil,
            comments: Int? = nil, attachments: Int? = nil, blocked: String? = nil, pr: PullRequest? = nil,
            metric: Metric? = nil
        ) {
            self.id = id
            self.title = title
            self.tag = tag
            self.priority = priority
            self.due = due
            self.assignees = assignees
            self.assignee = assignee
            self.cover = cover
            self.checklist = checklist
            self.comments = comments
            self.attachments = attachments
            self.blocked = blocked
            self.pr = pr
            self.metric = metric
        }
        public var people: [String] { assignees ?? (assignee?.isEmpty == false ? [assignee!] : []) }
    }
    public struct Column: Sendable, Equatable, Codable {
        public var id, title: String, color: Ink?, limit: Int?, cards: [Card]
        public init(id: String, title: String, color: Ink? = nil, limit: Int? = nil, cards: [Card] = []) {
            self.id = id
            self.title = title
            self.color = color
            self.limit = limit
            self.cards = cards
        }
        public var overLimit: Bool { limit.map { $0 != 0 && cards.count > $0 } ?? false }
    }
    public enum Control: Sendable, Hashable {
        case column(String)
        case cardSurface(String)
        case card(String)
        case add(String)
        case checklist(String)
        case item(String, Int)
    }
    public enum Key: Sendable { case left, right, up, down, enter, space, escape }
    public enum PointerKind: Sendable { case mouse, pen, touch }
    public struct Editor: Sendable, Equatable {
        public let generation: UInt64, columnID: String, label: String
        public var text: String
    }
    public struct Toast: Sendable, Equatable {
        public let title, description: String, tone: Tone
        public var duration: Double { 4.2 }
    }
    public enum Effect: Sendable, Equatable {
        case change([Column])
        case focus(Control)
        case editor(Editor?)
        case capturePointer(Bool)
        case haptic
        case toast(Toast)
        case scrollParent(Double)
        case preventClick(until: Double)
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedHorizontal, remainderHorizontal, remainderVertical: Double
        public var handled: Bool { consumedHorizontal != 0 }
    }
    /// generation counts captures; contentRevision identifies the immutable
    /// local pixels across model resets and stays fixed during pointer frames.
    public struct DragPreview: Sendable {
        public let commands: [DrawCommand], sourceBounds, destinationRect: Rect, angle, opacity: Double, generation,
            contentRevision: UInt64
    }
    public struct Ghost: Sendable, Equatable {
        public let control: Control, rect: Rect, scale, rotationRadians, opacity: Double
    }
    public internal(set) var columns: [Column]
    var controlled: Bool
    public internal(set) var doneColumn: String?, openChecklists = Set<String>(), editor: Editor?, focused: Control?
    var hovered: Control?
    var scrollTouched = false
    var horizontalScroll = 0.0, lastTime = 0.0, visible = false, reducedMotion = false, coarse = false, revision = 0,
        geometryRevision = 0, metricRevision = 0
    public var newCard: (@Sendable (String) -> Card)?
    var workingColumns: [Column], inner: [Column], effects: [Effect] = [], editorGeneration: UInt64 = 0
    var cacheRevision = -1, countTargets: [String: Double] = [:]
    var preparedWidth = -1.0, preparedViewportWidth = -1.0, preparedCoarse = false, measuredHeight = 0.0
    var bounds = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), cardMetrics: [String: CardMetrics] = [:],
        columnLayouts: [ColumnLayout] = []
    var progressMotion: [String: UIFeedbackValue] = [:]
    var cardMotion: [String: KanbanRectMotion] = [:], columnMotion: [String: KanbanRectMotion] = [:],
        checkMotion: [String: UIFeedbackValue] = [:], countMotion: [String: UIFeedbackValue] = [:],
        birth: [String: Double] = [:]
    struct Session: Sendable {
        var control: Control, kind: PointerKind, start, last: UIChartVertex, pressedAt: Double, armed, started: Bool,
            over: String?, offset: UIChartVertex, ghostSize: Rect
        var ghostRect: Rect { Rect(last.x - offset.x, last.y - offset.y, ghostSize.width, ghostSize.height) }
    }
    struct Landing: Sendable { var control: Control, from, to: Rect, at: Double, over: String? }
    var previewCommands: [DrawCommand] = [], previewSize = Rect(0, 0, 0, 0), previewGeneration: UInt64 = 0,
        previewContentRevision: UInt64 = 0
    var session: Session?, landing: Landing?, clickGuard: Double?, nextEdgeAt: Double?, lastPointerTime = 0.0
    public init(
        defaultValue: [Column] = [], value: [Column]? = nil, doneColumn: String? = nil,
        newCard: (@Sendable (String) -> Card)? = nil
    ) {
        let defaults = Self.unique(defaultValue)
        inner = defaults
        columns = Self.unique(value ?? defaults)
        workingColumns = columns
        controlled = value != nil
        self.doneColumn = doneColumn
        self.newCard = newCard
    }
    static func unique(_ input: [Column]) -> [Column] {
        var cols = Set<String>()
        var cards = Set<String>()
        return input.filter { cols.insert($0.id).inserted }.map {
            var c = $0
            c.cards = c.cards.filter { cards.insert($0.id).inserted }
            return c
        }
    }
    func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public var total: Int { columns.reduce(0) { $0 + $1.cards.count } }
    public var done: Int { columns.first { $0.id == (doneColumn ?? columns.last?.id) }?.cards.count ?? 0 }
    public var summary: String { "\(total) " + (total == 1 ? "card" : "cards") + " · \(done) done" }
    public var isDragging: Bool { session?.started == true || landing != nil }
    public var dragging: Control? { session?.started == true ? session?.control : landing?.control }
    public var overColumn: String? { session?.over ?? landing?.over }
    public var editorBounds: Rect? {
        editor.flatMap { edit in layout?.columns.first { $0.id == edit.columnID }?.editor }
    }
    public var nextDeadline: Double? {
        let hold = session.flatMap { !$0.armed ? $0.pressedAt + 0.35 : nil }
        return [hold, nextEdgeAt, landing.map { $0.at + 0.2 }, isAnimating ? lastTime + 1 / 60 : nil].compactMap { $0 }
            .min()
    }
    public var isAnimating: Bool {
        visible
            && ((!reducedMotion
                && columns.contains { $0.cards.contains { $0.pr?.checks.contains { $0.status == .running } == true } })
                || landing != nil || session?.started == true || cardMotion.values.contains(where: \.isAnimating)
                || columnMotion.values.contains(where: \.isAnimating)
                || checkMotion.values.contains(where: \.isAnimating)
                || progressMotion.values.contains(where: \.isAnimating)
                || countMotion.values.contains(where: \.isAnimating)
                || !birth.isEmpty)
    }
    public mutating func takeEffects() -> [Effect] {
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public func id(for control: Control, prefix: String = "kanban") -> String {
        switch control {
        case .column(let id): return prefix + ".column." + id
        case .cardSurface(let id): return prefix + ".surface." + id
        case .card(let id): return prefix + ".card." + id
        case .add(let id): return prefix + ".add." + id
        case .checklist(let id): return prefix + ".checklist." + id
        case .item(let id, let i): return prefix + ".item.\(i)." + id
        }
    }
    public func control(for value: String, prefix: String = "kanban") -> Control? {
        for c in columns {
            for control in ([.column(c.id), .add(c.id)] as [Control]) where id(for: control, prefix: prefix) == value {
                return control
            }
            for card in c.cards {
                for control in ([.cardSurface(card.id), .card(card.id), .checklist(card.id)] as [Control])
                where id(for: control, prefix: prefix) == value {
                    if case .checklist = control, card.checklist == nil { continue }
                    return control
                }
                for i in card.checklist?.indices ?? (0..<0) {
                    let control = Control.item(card.id, i)
                    if id(for: control, prefix: prefix) == value { return control }
                }
            }
        }
        return nil
    }
    public mutating func synchronize(value: [Column]?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        controlled = value != nil
        columns = Self.unique(value ?? inner)
        workingColumns = columns
        let ids = Set(columns.flatMap { $0.cards.map(\.id) })
        openChecklists.formIntersection(ids)
        if let editor, !columns.contains(where: { $0.id == editor.columnID }) {
            self.editor = nil
            effects.append(.editor(nil))
        }
        if let drag = session, !exists(drag.control) { cancelPointer(at: time) }
        revision += 1
        invalidateMetrics(at: time)
    }
    func exists(_ c: Control) -> Bool {
        switch c {
        case .column(let id), .add(let id): return columns.contains { $0.id == id }
        case .card(let id), .cardSurface(let id): return columns.contains { $0.cards.contains { $0.id == id } }
        case .checklist(let id): return columns.contains { $0.cards.contains { $0.id == id && $0.checklist != nil } }
        case .item(let id, let i):
            return columns.contains {
                $0.cards.contains { $0.id == id && ($0.checklist?.indices.contains(i) ?? false) }
            }
        }
    }
    mutating func publish(_ proposed: [Column], at time: Double) {
        workingColumns = proposed
        effects.append(.change(proposed))
        revision += 1
        if !controlled {
            columns = proposed
            inner = proposed
            invalidateMetrics(at: time)
        }
    }
    @discardableResult public mutating func moveCard(_ id: String, to columnID: String, index: Int, at time: Double)
        -> Bool
    {
        guard accepts(time), let from = workingColumns.firstIndex(where: { $0.cards.contains { $0.id == id } }),
            workingColumns.contains(where: { $0.id == columnID }),
            let card = workingColumns[from].cards.first(where: { $0.id == id })
        else { return false }
        var next = workingColumns
        next[from].cards.removeAll { $0.id == id }
        let to = next.firstIndex { $0.id == columnID }!
        let at = min(max(0, index), next[to].cards.count)
        next[to].cards.insert(card, at: at)
        lastTime = time
        // Source emits even an explicit move to the same index; pointer track
        // avoids that update when the current slot already occupies the index.
        publish(next, at: time)
        return true
    }
    @discardableResult public mutating func moveColumn(_ id: String, index: Int, at time: Double) -> Bool {
        guard accepts(time), let from = workingColumns.firstIndex(where: { $0.id == id }) else { return false }
        var next = workingColumns
        let col = next.remove(at: from)
        next.insert(col, at: min(max(0, index), next.count))
        lastTime = time
        publish(next, at: time)
        return true
    }
    mutating func checkLimit(_ id: String) {
        guard let c = workingColumns.first(where: { $0.id == id }), c.overLimit, let limit = c.limit else { return }
        effects.append(
            .toast(
                .init(
                    title: "WIP limit exceeded",
                    description: "\(c.title) has more than \(limit) " + (limit == 1 ? "card" : "cards"), tone: .bad)))
    }
    @discardableResult public mutating func toggleItem(cardID: String, index: Int, at time: Double) -> Bool {
        guard accepts(time), let ci = workingColumns.firstIndex(where: { $0.cards.contains { $0.id == cardID } }),
            let ri = workingColumns[ci].cards.firstIndex(where: { $0.id == cardID }),
            var checks = workingColumns[ci].cards[ri].checklist, checks.indices.contains(index)
        else { return false }
        checks[index].done.toggle()
        var next = workingColumns
        next[ci].cards[ri].checklist = checks
        if checks.allSatisfy(\.done) {
            effects.append(.toast(.init(title: "Checklist complete", description: next[ci].cards[ri].title, tone: .ok)))
        }
        lastTime = time
        publish(next, at: time)
        return true
    }
    @discardableResult public mutating func activate(_ control: Control, at time: Double) -> Bool {
        guard accepts(time), exists(control) else { return false }
        lastTime = time
        switch control {
        case .add(let id):
            editorGeneration &+= 1
            editor = .init(
                generation: editorGeneration, columnID: id,
                label: "New card in " + (columns.first { $0.id == id }?.title ?? ""), text: "")
            effects.append(.editor(editor))
            invalidateMetrics(at: time)
            return true
        case .checklist(let id):
            let old = openChecklists.contains(id)
            if old { openChecklists.remove(id) } else { openChecklists.insert(id) }
            if checkMotion[id] == nil { checkMotion[id] = UIFeedbackValue(old ? 1 : 0) }
            checkMotion[id]?.retarget(
                old ? 0 : 1, at: time, duration: 0.32, curve: .soft, snap: !visible || reducedMotion)
            invalidateMetrics(at: time)
            return true
        case .item(let id, let index): return toggleItem(cardID: id, index: index, at: time)
        default: return false
        }
    }
    public mutating func updateEditor(text: String, generation: UInt64, at time: Double) {
        guard accepts(time), editor?.generation == generation else { return }
        lastTime = time
        editor?.text = text
    }
    @discardableResult public mutating func commitEditor(
        id: String, generation: UInt64, at time: Double, shift: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), let editor, editor.generation == generation, !shift, !isComposing else { return false }
        lastTime = time
        let title = editor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            cancelEditor(generation: generation, at: time)
            return true
        }
        guard !id.isEmpty, !workingColumns.contains(where: { $0.cards.contains { $0.id == id } }),
            let ci = workingColumns.firstIndex(where: { $0.id == editor.columnID })
        else { return false }
        var card = newCard?(title) ?? Card(id: id, title: title)
        card.id = id
        card.title = title
        var next = workingColumns
        next[ci].cards.append(card)
        publish(next, at: time)
        checkLimit(editor.columnID)
        self.editor?.text = ""
        effects.append(.editor(self.editor))
        return true
    }
    public mutating func cancelEditor(generation: UInt64, at time: Double) {
        guard accepts(time), editor?.generation == generation else { return }
        lastTime = time
        editor = nil
        effects.append(.editor(nil))
        invalidateMetrics(at: time)
    }
    public mutating func focus(_ control: Control?, at time: Double) {
        guard accepts(time), control == nil || exists(control!) else { return }
        lastTime = time
        focused = control
    }
    public mutating func hover(_ control: Control?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        hovered = control
    }
    @discardableResult public mutating func key(
        _ key: Key, from control: Control, at time: Double, alt: Bool = false, shift: Bool = false,
        control modifierControl: Bool = false, meta: Bool = false, isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), !isEditing, !isComposing, !modifierControl, !meta, exists(control) else { return false }
        if key == .enter || key == .space { return activate(control, at: time) }
        // Escape only belongs to a native add textarea. Source board/card keys
        // do not cancel or roll back an in-flight drag.
        guard [.left, .right, .up, .down].contains(key), case .card(let id) = control,
            let ci = columns.firstIndex(where: { $0.cards.contains { $0.id == id } }),
            let ri = columns[ci].cards.firstIndex(where: { $0.id == id })
        else { return false }
        lastTime = time
        let dx = key == .left ? -1 : key == .right ? 1 : 0
        let dy = key == .up ? -1 : key == .down ? 1 : 0
        if alt && shift {
            if dx != 0, columns.indices.contains(ci + dx) {
                _ = moveColumn(columns[ci].id, index: ci + dx, at: time)
                effects.append(.focus(.card(id)))
            }
            return true
        }
        if alt {
            if dx != 0, columns.indices.contains(ci + dx) {
                let target = columns[ci + dx]
                _ = moveCard(id, to: target.id, index: min(ri, target.cards.count), at: time)
                checkLimit(target.id)
            }
            if dy != 0, columns[ci].cards.indices.contains(ri + dy) {
                _ = moveCard(id, to: columns[ci].id, index: ri + dy, at: time)
            }
            effects.append(.focus(.card(id)))
            return true
        }
        if dy != 0, columns[ci].cards.indices.contains(ri + dy) {
            effects.append(.focus(.card(columns[ci].cards[ri + dy].id)))
        }
        if dx != 0, columns.indices.contains(ci + dx), !columns[ci + dx].cards.isEmpty {
            let cards = columns[ci + dx].cards
            effects.append(.focus(.card(cards[min(ri, cards.count - 1)].id)))
        }
        return true
    }
}
