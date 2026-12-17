import CoreText
import Foundation

/// Reusable input/listbox owner. All provider work is an explicit effect; the
/// caller owns cancellation, scheduling and external selection synchronization.
public struct UIAsyncOptions: Sendable {
    public enum Mode: Sendable { case single, multiple }
    public enum LoadStatus: Sendable { case idle, loading, done, error }
    public enum Key: Sendable { case up, down, enter, escape, tab, backspace, home, end, space, other }
    public struct Request: Sendable, Equatable {
        public let generation: Int
        public let query: String
        public init(generation: Int, query: String) {
            self.generation = generation
            self.query = query
        }
    }
    public enum Effect: Sendable, Equatable {
        case load(Request)
        case cancel(Int)
        case inputChanged(String)
        case selectionChanged([String])
        case created(UIChoice)
        case loadFailed(String)
    }
    public let mode: Mode
    public private(set) var options: [UIChoice]
    private(set) var defaultOptions: [UIChoice]
    public private(set) var selection: [String]
    private(set) var controlled: Bool, hasLoader: Bool, creatable: Bool, minChars: Int, debounce: Double
    public private(set) var disabled = false, readOnly = false, required = false, invalid = false
    public private(set) var open = false, mounted = false
    private(set) var visible = false, reducedMotion = false, lastTime = 0.0
    public private(set) var draft: String?, status: LoadStatus = .idle
    private(set) var loadedQuery = ""
    public private(set) var error: String?
    public private(set) var list: [UIChoice] = [], menu = UIChoiceMenu([])
    private(set) var revision = 0
    public private(set) var active = 0
    private(set) var scrollOffset = 0.0, viewportHeight = 0.0
    private(set) var generation = 0
    public private(set) var issuedRequest: Request?
    private let emptyMessage: (@Sendable (String) -> String)?, createLabel: (@Sendable (String) -> String)?
    private(set) var statusLines: [String] = [], statusHeight = 22.0, statusMetricRevision = 0
    private var statusKey = "", inlineMetricKey = ""
    private var inlineTitleWidths: [Int: Double] = [:]
    private(set) var inlineMetricRevision = 0
    public func inlineTitleWidth(at index: Int) -> Double? { inlineTitleWidths[index] }
    private var known: [String: UIChoice] = [:], created: [UIChoice] = [], remote: [UIChoice], effects: [Effect] = []
    private var cancellationGeneration: Int?
    private var pending: Request?, debounceAt: Double?, exitAt: Double?, pickAt: Double?, rowBirth: [Int: Double] = [:],
        checkboxFlights: [String: (Double, Double, Double)] = [:]
    private var exitFrom = 1.0, exitYFrom = 0.0, exitScaleFrom = 1.0, entryYFrom = -4.0, entryScaleFrom = 0.97
    private var popup = UIFeedbackValue(0), geometryKey: String?, rows: [Double] = [],
        groupRows: [(String, Double)] = [], contentExtent = 0.0, rowHeight = 34.0
    private(set) var metricRevision = 0
    public init(
        mode: Mode = .single, options: [UIChoice] = [], defaultOptions: [UIChoice] = [], value: [String] = [],
        controlled: Bool = false, hasLoader: Bool = true, creatable: Bool = false, minChars: Int = 0,
        debounce: Double = 0.2, emptyMessage: (@Sendable (String) -> String)? = nil,
        createLabel: (@Sendable (String) -> String)? = nil
    ) {
        self.emptyMessage = emptyMessage
        self.createLabel = createLabel
        self.mode = mode
        self.options = options
        self.defaultOptions = defaultOptions
        selection = mode == .single ? Array(value.prefix(1)) : value
        self.controlled = controlled
        self.hasLoader = hasLoader
        self.creatable = creatable
        self.minChars = max(0, minChars)
        self.debounce = debounce.isFinite ? max(0, debounce) : 0.2
        remote = defaultOptions
        for o in defaultOptions + options where known[o.value] == nil { known[o.value] = o }
        draft = mode == .multiple ? "" : nil
        rebuild(at: 0)
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var query: String { (draft ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    public var short: Bool { hasLoader && query.utf16.count < minChars }
    public var locked: Bool { disabled || readOnly }
    public var text: String { mode == .multiple ? draft ?? "" : draft ?? selection.first.map { label(of: $0) } ?? "" }
    public func option(of value: String) -> UIChoice? { known[value] }
    public func label(of value: String) -> String {
        known[value]?.title ?? (hasLoader || creatable || mode == .multiple ? value : "")
    }
    public var serializedValues: [String] {
        disabled
            ? []
            : (mode == .single
                ? [selection.first.flatMap { hasLoader || creatable || known[$0] != nil ? $0 : nil } ?? ""] : selection)
    }
    public var valid: Bool { !required || !selection.isEmpty && selection != [""] }
    public var statusMessage: String {
        if short { return "Type at least \(minChars) character" + (minChars == 1 ? "" : "s") }
        if status == .error { return UIStrings.Status.loadFailed }
        if status == .loading { return UIStrings.Status.loading }
        return emptyMessage?(query) ?? "No matches for “\(query)”"
    }
    public var announcement: String {
        guard open else { return "" }
        switch status {
        case .loading: return "Loading results"
        case .error: return "Couldn’t load results. Press Enter to retry."
        case .done:
            return list.isEmpty ? UIStrings.Status.noResults : "\(list.count) result" + (list.count == 1 ? "" : "s")
        case .idle: return ""
        }
    }
    public var busy: Bool { open && status == .loading }
    public var panelOpacity: Double {
        guard mounted else { return 0 }
        if let at = exitAt {
            return min(1, max(0, exitFrom * (1 - Self.easeIn((lastTime - at) / (reducedMotion ? 0.1 : 0.12)))))
        }
        return min(1, max(0, popup.value))
    }
    public var panelY: Double {
        if reducedMotion { return 0 }
        if let at = exitAt { return exitYFrom * (1 - Self.easeIn((lastTime - at) / 0.12)) }
        return entryYFrom * (1 - popup.value)
    }
    public var panelScale: Double {
        if reducedMotion { return 1 }
        if let at = exitAt { return exitScaleFrom + (0.97 - exitScaleFrom) * Self.easeIn((lastTime - at) / 0.12) }
        return entryScaleFrom + (1 - entryScaleFrom) * popup.value
    }
    public var fieldScale: Double {
        guard let at = pickAt, !reducedMotion else { return 1 }
        return 0.98 + 0.02 * Self.spring((lastTime - at) / 0.3, bounce: 0.4)
    }
    public var nextDeadline: Double? { debounceAt }
    /// A spinner runs only during a bounded provider request, never in the idle
    /// state; provider completion is event driven and is not manufactured here.
    public var isAnimating: Bool {
        visible
            && (popup.isAnimating || mounted && exitAt != nil || pickAt != nil || !rowBirth.isEmpty
                || !checkboxFlights.isEmpty || busy && !reducedMotion)
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func configure(
        disabled: Bool = false, readOnly: Bool = false, required: Bool = false, invalid: Bool = false, at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.disabled = disabled
        self.readOnly = readOnly
        self.required = required
        self.invalid = invalid
        if locked { setOpen(false, at: now) }
    }
    public mutating func synchronizeSelection(_ values: [String], at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let next = mode == .single ? Array(values.prefix(1)) : values
        guard next != selection else { return }
        let old = selection
        let previousQuery = query
        selection = next
        if mode == .single { draft = nil }
        if open, hasLoader, query != previousQuery {
            cancelLoad()
            schedule(at: now)
        }
        selectionMotion(from: old, at: now)
        rebuild(at: now)
    }
    public mutating func setOptions(_ options: [UIChoice], defaultOptions: [UIChoice]? = nil, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.options = options
        if let defaultOptions { self.defaultOptions = defaultOptions }
        for o in self.defaultOptions + options where known[o.value] == nil { known[o.value] = o }
        rebuild(at: now)
    }
    public mutating func focus(at now: Double) { setOpen(true, at: now) }
    public mutating func blur(at now: Double) {
        guard accepts(now) else { return }
        setOpen(false, at: now)
        if mode == .single { commit(at: now) }
    }
    public mutating func setOpen(_ requested: Bool, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let next = requested && !locked
        guard next != open else { return }
        let opacity = panelOpacity
        let scale = panelScale
        let y = panelY
        open = next
        if next {
            mounted = true
            exitAt = nil
            popup.reset(opacity)
            entryScaleFrom = opacity < 0.999 ? (scale - opacity) / (1 - opacity) : 0.97
            entryYFrom = opacity < 0.999 ? y / (1 - opacity) : -4
            if opacity == 0 {
                entryScaleFrom = 0.97
                entryYFrom = -4
            }
            popup.retarget(
                1, at: now, duration: reducedMotion ? 0.15 : 0.3, curve: reducedMotion ? .linear : .spring,
                snap: !visible)
            if hasLoader { schedule(at: now) }
            if visible { for i in list.indices where list.count <= 100 { rowBirth[i] = now } }
            reveal(center: true)
        } else {
            cancelLoad()
            exitFrom = opacity
            exitYFrom = y
            exitScaleFrom = scale
            exitAt = now
            popup.retarget(0, at: now, duration: reducedMotion ? 0.1 : 0.12, curve: .easeInOut, snap: !visible)
            rowBirth.removeAll()
            if !visible { mounted = false }
        }
    }
    /// Native text systems pass marked text here; loading/filtering may follow
    /// composition text, while Enter must never choose during IME composition.
    public mutating func input(_ text: String, isComposing: Bool = false, at now: Double) {
        guard accepts(now), !locked else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let old = query
        draft = text
        effects.append(.inputChanged(text))
        active = 0
        if !open {
            setOpen(true, at: now)
        } else if old != query {
            cancelLoad()
            if hasLoader { schedule(at: now) }
        }
        rebuild(at: now)
        reveal(center: false)
    }
    public mutating func retry(at now: Double) {
        guard accepts(now), !locked, hasLoader else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        cancelLoad()
        if !open { setOpen(true, at: now) } else { schedule(at: now) }
    }
    private mutating func schedule(at now: Double) {
        guard open, hasLoader, !short else { return }
        generation += 1
        let request = Request(generation: generation, query: query)
        pending = request
        debounceAt = now + debounce
        loadedQuery = query
        status = .loading
        error = nil
        rebuild(at: now)
    }
    private mutating func cancelLoad() {
        if let cancellationGeneration { effects.append(.cancel(cancellationGeneration)) }
        cancellationGeneration = nil
        issuedRequest = nil
        pending = nil
        debounceAt = nil
        if status == .loading { status = .idle }
    }
    /// Only the matching, issued generation may complete. Closing, replacing the
    /// query or unmounting revokes that generation before any late callback.
    @discardableResult public mutating func complete(
        _ request: Request, result: Result<[UIChoice], AsyncError>, at now: Double
    ) -> Bool {
        guard accepts(now), issuedRequest == request else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        issuedRequest = nil
        switch result {
        case .success(let options):
            remote = options
            for o in options { known[o.value] = o }
            status = .done
            error = nil
        case .failure(let failure):
            remote = []
            status = .error
            error = failure.message
            effects.append(.loadFailed(failure.message))
        }
        loadedQuery = request.query
        rebuild(at: now)
        return true
    }
    public struct AsyncError: Error, Sendable, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }
    private mutating func commit(at now: Double) {
        guard let draft else { return }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { changeSelection([], at: now) }
        self.draft = nil
        rebuild(at: now)
    }
    private mutating func changeSelection(_ values: [String], at now: Double) {
        effects.append(.selectionChanged(values))
        if !controlled {
            let old = selection
            selection = values
            selectionMotion(from: old, at: now)
            rebuild(at: now)
        }
    }
    private mutating func selectionMotion(from old: [String], at now: Double) {
        guard visible, !reducedMotion else {
            checkboxFlights.removeAll()
            return
        }
        for value in Set(old).symmetricDifference(Set(selection)) {
            checkboxFlights[value] = (old.contains(value) ? 1 : 0, selection.contains(value) ? 1 : 0, now)
        }
    }
    public func selectionProgress(_ value: String) -> Double {
        guard let (from, to, at) = checkboxFlights[value] else { return selection.contains(value) ? 1 : 0 }
        return from + (to - from) * UIFeedbackCurve.easeOut.value((lastTime - at) / 0.2)
    }
    @discardableResult public mutating func pick(_ index: Int, createdOption: UIChoice? = nil, at now: Double) -> Bool {
        guard accepts(now), !locked, list.indices.contains(index), list[index].enabled else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        var option = list[index]
        let creating = option.value == Self.createValue
        if creating {
            option = createdOption ?? UIChoice(title: query, value: query)
            known[option.value] = option
            created.removeAll { $0.value == option.value }
            created.append(option)
            effects.append(.created(option))
        }
        if mode == .single {
            changeSelection([option.value], at: now)
            draft = nil
            setOpen(false, at: now)
            pickAt = visible && !reducedMotion ? now : nil
        } else {
            if creating {
                if !selection.contains(option.value) { changeSelection(selection + [option.value], at: now) }
                draft = ""
                effects.append(.inputChanged(""))
                cancelLoad()
                schedule(at: now)
            } else {
                let values =
                    selection.contains(option.value)
                    ? selection.filter { $0 != option.value } : selection + [option.value]
                changeSelection(values, at: now)
            }
        }
        rebuild(at: now)
        return true
    }
    public mutating func remove(_ value: String, at now: Double) {
        guard accepts(now), !locked, selection.contains(value) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        changeSelection(selection.filter { $0 != value }, at: now)
    }
    public mutating func hover(_ index: Int) {
        guard open, !locked, list.indices.contains(index) else { return }
        active = index
        if list[index].enabled { menu.highlight(index) }
    }
    @discardableResult public mutating func key(_ key: Key, at now: Double, isComposing: Bool = false) -> Bool {
        guard accepts(now), !locked else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if key == .enter && isComposing { return false }
        if key == .enter && status == .error {
            retry(at: now)
            return true
        }
        if key == .escape {
            if open {
                setOpen(false, at: now)
                return true
            }
            if mode == .single, draft != nil {
                commit(at: now)
                return true
            }
            return false
        }
        if key == .tab {
            setOpen(false, at: now)
            return false
        }
        if key == .backspace, mode == .multiple, (draft ?? "").isEmpty, !selection.isEmpty {
            changeSelection(Array(selection.dropLast()), at: now)
            return true
        }
        if !open { setOpen(true, at: now) }
        guard !list.isEmpty else { return false }
        if key == .enter { return pick(active, at: now) }
        if key == .up || key == .down {
            let step = key == .up ? -1 : 1
            var index = min(active, list.count - 1) + step
            while list.indices.contains(index) {
                if list[index].enabled {
                    active = index
                    menu.highlight(index)
                    reveal(center: false)
                    break
                }
                index += step
            }
            return true
        }
        return false  // Home/End/Space and ordinary text stay with native caret.
    }
    public mutating func reset(to values: [String] = [], at now: Double) {
        guard accepts(now) else { return }
        setOpen(false, at: now)
        synchronizeSelection(values, at: now)
        draft = mode == .multiple ? "" : nil
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        setOpen(false, at: now)
        advance(at: now, visible: false, reducedMotion: reducedMotion)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        let becameReduced = reducedMotion && !self.reducedMotion
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if becameReduced { popup.advance(at: now, snap: true) } else { popup.advance(at: now, snap: !visible) }
        if !visible {
            if !open { mounted = false }
            pickAt = nil
            rowBirth.removeAll()
            checkboxFlights.removeAll()
        }
        if let exitAt, now - exitAt >= (reducedMotion ? 0.1 : 0.12) {
            mounted = false
            self.exitAt = nil
            checkboxFlights.removeAll()
            rowBirth.removeAll()
        }
        if let pickAt, now - pickAt >= 0.3 || reducedMotion { self.pickAt = nil }
        rowBirth = rowBirth.filter { now - $0.value < (reducedMotion ? 0.15 : 0.18) + min(Double($0.key), 8) * 0.018 }
        checkboxFlights = checkboxFlights.filter { now - $0.value.2 < 0.2 && !reducedMotion }
        if let deadline = debounceAt, now >= deadline, let pending {
            self.pending = nil
            debounceAt = nil
            issuedRequest = pending
            cancellationGeneration = pending.generation
            effects.append(.load(pending))
        }
    }
    private mutating func rebuild(at now: Double) {
        let query = self.query.lowercased()
        let oldCount = list.count
        let remote = hasLoader ? (status == .idle && query.isEmpty ? defaultOptions : self.remote) : []
        // An empty query must match every label, as in JavaScript includes.
        func matches(_ option: UIChoice) -> Bool { query.isEmpty || option.title.lowercased().contains(query) }
        var seen = Set<String>()
        var next = (remote + options.filter(matches) + created.filter(matches)).filter {
            seen.insert($0.value).inserted
        }
        let duplicate =
            next.contains { $0.title.lowercased() == query }
            || selection.contains { known[$0]?.title.lowercased() == query }
        if creatable, !query.isEmpty, !duplicate {
            next.append(
                UIChoice(
                    title: createLabel?(self.query) ?? "Create “\(self.query)”", value: Self.createValue, icon: .add))
        }
        if short { next = [] }
        next = next.map {
            var c = $0
            c.selected = c.value != Self.createValue && selection.contains(c.value)
            return c
        }
        guard next != list else { return }
        list = next
        active = max(0, min(active, max(0, list.count - 1)))
        menu = UIChoiceMenu(list)
        if list.indices.contains(active), list[active].enabled { menu.highlight(active) }
        revision += 1
        geometryKey = nil
        if visible, open, list.count <= 100 { for i in oldCount..<max(oldCount, list.count) { rowBirth[i] = now } }
        rowBirth = rowBirth.filter { $0.key < list.count }
    }
    public static let createValue = "\u{0}create"
    public struct ListGeometry: Sendable {
        public let rows: [Double]
        public let groups: [Group]
        public let contentHeight, rowHeight: Double
        public struct Group: Sendable {
            public let title: String
            public let y: Double
        }
    }
    public mutating func prepare(viewportHeight: Double, coarse: Bool = false, width: Double? = nil) {
        guard viewportHeight.isFinite, viewportHeight >= 0 else { return }
        if let width, width.isFinite, width >= 0 {
            let key = statusMessage + ":\(width)"
            if key != statusKey {
                statusKey = key
                statusLines = UIFeedbackText.lines(statusMessage, width: max(1, width - 24), size: 13)
                statusHeight = Double(max(1, statusLines.count)) * 20
                statusMetricRevision += 1
            }
        }
        let inlineKey = "\(revision):" + query
        if inlineMetricKey != inlineKey {
            inlineMetricKey = inlineKey
            inlineTitleWidths = [:]
            for (index, choice) in list.enumerated() where !choice.detail.isEmpty {
                let line = CTLineCreateWithAttributedString(
                    TextTypography.attributed(UIChoiceMenu.titleRuns(choice, query: query), size: 13))
                inlineTitleWidths[index] = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            }
            inlineMetricRevision += 1
        }
        let key = "\(revision):\(coarse):\(viewportHeight)"
        guard key != geometryKey else { return }
        geometryKey = key
        self.viewportHeight = viewportHeight
        rowHeight = coarse ? 40 : 34
        rows = []
        groupRows = []
        var y = 0.0
        var last: String?
        for (index, option) in list.enumerated() {
            if list.count <= 100, let group = option.group, index == 0 || group != last {
                groupRows.append((group, y))
                y += 28
            }
            rows.append(y)
            y += rowHeight
            last = option.group
        }
        contentExtent = y
        scrollOffset = min(maximumScroll, max(0, scrollOffset))
        metricRevision += 1
        reveal(center: false)
    }
    public var listGeometry: ListGeometry {
        .init(
            rows: rows, groups: groupRows.map { .init(title: $0.0, y: $0.1) }, contentHeight: contentExtent,
            rowHeight: rowHeight)
    }
    public var maximumScroll: Double { max(0, contentExtent - viewportHeight) }
    public var contentHeight: Double { contentExtent }
    public func renderedIndices(overscan: Int = 8) -> [Int] {
        guard !rows.isEmpty, viewportHeight > 0 else { return [] }
        let first = max(0, Int(scrollOffset / rowHeight) - max(0, overscan))
        let last = min(list.count, Int((scrollOffset + viewportHeight) / rowHeight) + max(0, overscan) + 1)
        if list.count <= 100 { return Array(list.indices) }
        var result = Array(first..<max(first, last))
        if list.indices.contains(active), !result.contains(active) {
            result.append(active)
            result.sort()
        }
        return result
    }
    public mutating func reveal(center: Bool) {
        guard rows.indices.contains(active), viewportHeight > 0 else { return }
        let top = rows[active]
        let bottom = top + rowHeight
        if center {
            scrollOffset = min(maximumScroll, max(0, top - (viewportHeight - rowHeight) / 2))
        } else if top < scrollOffset {
            scrollOffset = top
        } else if bottom > scrollOffset + viewportHeight {
            scrollOffset = min(maximumScroll, bottom - viewportHeight)
        }
    }
    @discardableResult public mutating func scroll(by delta: Double) -> Bool {
        guard delta.isFinite else { return false }
        let next = min(maximumScroll, max(0, scrollOffset + delta))
        defer { scrollOffset = next }
        return next != scrollOffset
    }
    public func rowPresentation(_ index: Int) -> (opacity: Double, y: Double) {
        guard let at = rowBirth[index], list.count <= 100 else { return (1, 0) }
        let p = max(0, min(1, (lastTime - at - min(Double(index), 8) * 0.018) / (reducedMotion ? 0.15 : 0.18)))
        let e = reducedMotion ? p : Self.easeOut(p)
        return (e, reducedMotion ? 0 : -3 * (1 - e))
    }
    static func easeOut(_ input: Double) -> Double { UIFeedbackCurve.cssEaseOut.value(input) }
    static func easeIn(_ input: Double) -> Double { UIFeedbackCurve.easeIn.value(input) }
    private static let springCoefficients: [Double: (Double, Double, Double)] = Dictionary(
        uniqueKeysWithValues: [0.3, 0.4].map { bounce in
            let z = 1 - bounce
            let w = UISpringCurve.frequency(damping: z)
            return (bounce, (z, w, w * sqrt(1 - z * z)))
        })
    static func spring(_ input: Double, bounce: Double) -> Double {
        let p = min(1, max(0, input))
        if p == 1 { return 1 }
        guard let (z, w, d) = springCoefficients[bounce] else { return p }
        return 1 - exp(-z * w * p) * (cos(d * p) + z * w / d * sin(d * p))
    }
}
