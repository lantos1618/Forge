import Foundation

/// Native CommandPalette from oneshot-ui 83a885a overlay.tsx 1399–1635.
/// The host supplies clocks, native text input, modal focus/scroll ownership and
/// providers. Actions and persistence are data effects, never executable closures.
public struct UICommandPalette: Sendable {
    public struct Command: Sendable, Equatable {
        public var id, label: String
        public var group: String?, icon: IconName?, shortcut: String?, keywords: [String], hint: String?,
            action: String?, children: [Command]?, loader: String?, placeholder: String?
        public init(
            id: String, label: String, group: String? = nil, icon: IconName? = nil, shortcut: String? = nil,
            keywords: [String] = [], hint: String? = nil, action: String? = nil, children: [Command]? = nil,
            loader: String? = nil, placeholder: String? = nil
        ) {
            self.id = id
            self.label = label
            self.group = group
            self.icon = icon
            self.shortcut = shortcut
            self.keywords = keywords.filter { !$0.isEmpty }
            self.hint = hint
            self.action = action
            self.children = children
            self.loader = loader
            self.placeholder = placeholder
        }
        /// Source string keywords split on comma or pipe, trimming separator spaces.
        public static func keywordTerms(_ string: String) -> [String] {
            let source = string as NSString
            guard
                let regex = try? NSRegularExpression(
                    pattern: "[" + UICommandPalette.sourceWhitespacePattern + "]*[|,]["
                        + UICommandPalette.sourceWhitespacePattern + "]*")
            else { return string.isEmpty ? [] : [string] }
            var at = 0
            var terms: [String] = []
            for match in regex.matches(in: string, range: NSRange(location: 0, length: source.length)) {
                let term = source.substring(with: NSRange(location: at, length: match.range.location - at))
                if !term.isEmpty { terms.append(term) }
                at = match.range.location + match.range.length
            }
            let term = source.substring(from: at)
            if !term.isEmpty { terms.append(term) }
            return terms
        }
        public var nested: Bool { children != nil || loader != nil }
    }
    public struct Hit: Sendable, Equatable {
        public let command: Command
        public let labelHit: Bool
        public let tags: [String]
        public let recent: Bool
    }
    public struct Page: Sendable, Equatable {
        public let command: Command
        public let query: String
    }
    public struct Request: Sendable, Equatable {
        public let generation: Int, loader: String, page: [String], query: String
        public init(generation: Int, loader: String, page: [String], query: String) {
            self.generation = generation
            self.loader = loader
            self.page = page
            self.query = query
        }
    }
    public struct Failure: Error, Sendable, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message.isEmpty ? UIStrings.Status.loadFailed : message }
    }
    public enum Key: Sendable { case up, down, enter, escape, backspace, tab, home, end, other }
    public enum Effect: Sendable, Equatable {
        case openChanged(Bool)
        case load(Request)
        case cancel(Request)
        case persistRecents(key: String, ids: [String])
        case modalChanged(Bool)
        case focusSearch
        case restoreFocus(token: Int)
        case run(String)
        case exitComplete
    }
    public private(set) var commands: [Command], open = false, mounted = false
    private(set) var controlled: Bool
    public private(set) var query = "", pages: [Page] = [], list: [Hit] = [], active = 0, recentIDs: [String]
    public private(set) var loading = false, error: String?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    private(set) var generation = 0
    public private(set) var issuedRequest: Request?
    private(set) var layout: UICommandPaletteLayout?
    /// Full geometry plans, text-measurement operations, and published scroll windows.
    /// Animation samples and unchanged prepare/draw calls do not increment them.
    private(set) var layoutRevision = 0, measurementRevision = 0, windowRevision = 0
    public var placeholder: String?, suggestion: String?
    public let rootLoader: String?, debounce: Double, recents: Int, recentKey: String?
    private var effects: [Effect] = [], pending: Request?, debounceAt: Double?, cancellable: Request?,
        found: [Command] = []
    private var foundPage: [String] = [], foundQuery = "", errorPage: [String] = []
    private var began: Double?, closing: Double?, entryFrom = 0.0, exitFrom = 1.0
    private var exitScaleFrom = 1.0, exitYFrom = 0.0, entryScaleFrom = 0.96, entryYFrom = -8.0
    private var titleWidthCache: [Int: Double]?, needsInitialOpen = false
    private var contentRevision = 0, commandRevision = 0, pageRevision = 0
    private var preparedViewport: Rect?, preparedSafeAreaTop = 0.0, cachedGeometryKey: GeometryKey?
    private struct GeometryKey: Sendable, Equatable {
        let viewport: Rect, coarse: Bool, safeAreaTop: Double
        let contentRevision, commandRevision, pageRevision: Int
        let query: String, loading: Bool, error: String?, suggestion: String?
    }
    private var scrollOffset = 0.0, focusToken = 0, pendingAction: (Int, String?)?, coarse = false
    private var indicator = UIFeedbackValue(6), indicatorTarget = 6.0, snapIndicator = true
    public init(
        commands: [Command], open: Bool? = nil, defaultOpen: Bool = false, placeholder: String? = nil,
        suggestion: String? = nil, loader: String? = nil, debounce: Double = 0.15, recents: Int = 0,
        recentKey: String? = nil, recentIDs: [String] = []
    ) {
        self.commands = commands
        controlled = open != nil
        self.open = open ?? defaultOpen
        mounted = self.open
        self.placeholder = placeholder
        self.suggestion = suggestion
        rootLoader = loader
        self.debounce = debounce.isFinite ? max(0, debounce) : 0.15
        self.recents = max(0, recents)
        self.recentKey = recentKey
        self.recentIDs = recentIDs
        rebuild()
        if self.open { needsInitialOpen = true }
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var pageIDs: [String] { pages.map { $0.command.id } }
    public var loader: String? { pages.last.map { $0.command.loader } ?? rootLoader }
    public var pageName: String? {
        pages.last.map {
            $0.command.label.replacingOccurrences(of: "(…|\\.{3})$", with: "", options: .regularExpression)
        }
    }
    public var searchPlaceholder: String {
        pages.last?.command.placeholder ?? pageName.flatMap { $0.isEmpty ? nil : "Search " + $0.lowercased() + "…" }
            ?? placeholder ?? "Type a command or search…"
    }
    public var searchLabel: String { pageName.flatMap { $0.isEmpty ? nil : "Search " + $0 } ?? "Search commands" }
    public var virtualized: Bool { list.count > 60 }
    public var suggestedQuery: String {
        if let suggestion { return suggestion }
        return
            (commands.first(where: { !$0.keywords.isEmpty })?.keywords.first ?? commands.first?.label.components(
                separatedBy: " "
            ).first ?? "").lowercased()
    }
    public var currentError: String? { loader != nil && errorPage == pageIDs ? error : nil }
    private static let sourceLocale = Locale(identifier: "en_GB")
    public var resultAnnouncement: String {
        loading
            ? ""
            : list.isEmpty
                ? UIStrings.Status.noResults
                : list.count.formatted(.number.locale(Self.sourceLocale)) + " "
                    + (list.count == 1 ? "result" : "results")
    }
    public var emptyMessage: String {
        loading ? "Searching…" : currentError != nil ? "" : "Nothing matches “\(query)”."
    }
    public var nextLoadDeadline: Double? { debounceAt }
    public var nextDeadline: Double? {
        ([
            debounceAt, closing.map { $0 + (reducedMotion ? 0.1 : 0.2) },
            began.map { $0 + (reducedMotion ? 0.15 : 0.35) },
        ].compactMap { $0 }).min()
    }
    public var isAnimating: Bool {
        visible && mounted
            && (began != nil || closing != nil || (!virtualized && indicator.isAnimating) || loading && !reducedMotion)
    }
    public var panelOpacity: Double {
        guard mounted else { return 0 }
        if let closing { return exitFrom * (1 - Self.easeIn((lastTime - closing) / (reducedMotion ? 0.1 : 0.12))) }
        guard let began else { return 1 }
        let p = reducedMotion ? (lastTime - began) / 0.15 : UIFeedbackCurve.spring.value((lastTime - began) / 0.35)
        return min(1, max(0, entryFrom + (1 - entryFrom) * p))
    }
    public var panelScale: Double {
        if reducedMotion { return 1 }
        if let closing { return exitScaleFrom + (0.98 - exitScaleFrom) * Self.easeIn((lastTime - closing) / 0.12) }
        guard let began else { return 1 }
        return entryScaleFrom + (1 - entryScaleFrom) * UIFeedbackCurve.spring.value((lastTime - began) / 0.35)
    }
    public var panelY: Double {
        if reducedMotion { return 0 }
        if let closing { return exitYFrom * (1 - Self.easeIn((lastTime - closing) / 0.12)) }
        guard let began else { return 0 }
        return entryYFrom * (1 - UIFeedbackCurve.spring.value((lastTime - began) / 0.35))
    }
    public var backdropOpacity: Double {
        guard mounted else { return 0 }
        if let closing { return max(0, 1 - (lastTime - closing) / (reducedMotion ? 0.1 : 0.2)) }
        guard let began else { return 1 }
        return min(1, max(0, (lastTime - began) / (reducedMotion ? 0.15 : 0.2)))
    }
    public var activeIndicatorY: Double { virtualized ? indicatorTarget : indicator.value }
    private static func easeIn(_ t: Double) -> Double { UIFeedbackCurve.easeIn.value(t) }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    /// Controlled requests do not mutate open. The owner acknowledges via synchronizeOpen.
    public mutating func setOpen(_ value: Bool, at now: Double) {
        guard accepts(now), value != open else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        effects.append(.openChanged(value))
        if !controlled { synchronizeOpen(value, at: now) }
    }
    public mutating func synchronizeOpen(_ value: Bool, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard value != open else { return }
        let opacity = panelOpacity
        let scale = panelScale
        let y = panelY
        open = value
        if value {
            pendingAction = nil
            snapIndicator = true
            titleWidthCache = nil
            pageRevision += 1
            query = ""
            pages = []
            active = 0
            scrollOffset = 0
            mounted = true
            closing = nil
            entryFrom = opacity
            entryScaleFrom = opacity == 0 ? 0.96 : scale
            entryYFrom = opacity == 0 ? -8 : y
            began = visible ? now : nil
            effects += [.modalChanged(true), .focusSearch]
            cancelLoad()
            schedule(at: now)
        } else {
            cancelLoad()
            began = nil
            exitFrom = opacity
            exitScaleFrom = scale
            exitYFrom = y
            closing = visible ? now : nil
            effects.append(.modalChanged(false))
            focusToken += 1
            let token = focusToken
            if let action = pendingAction { pendingAction = (token, action.1) }
            effects.append(.restoreFocus(token: token))
            if !visible {
                mounted = false
                effects.append(.exitComplete)
            }
        }
        rebuild()
        refreshLayout(reveal: value)
    }
    /// A native host calls this only after restoring the pre-modal responder.
    /// A synchronous close acknowledgment releases the action before the separate
    /// exitComplete effect; delayed host acknowledgments do not delay visual exit.
    public mutating func didRestoreFocus(token: Int, at now: Double) {
        guard accepts(now), !open, let pendingAction, pendingAction.0 == token else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.pendingAction = nil
        if let action = pendingAction.1 { effects.append(.run(action)) }
    }
    public mutating func synchronizeCommands(_ commands: [Command], at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if self.commands != commands { commandRevision += 1 }
        self.commands = commands
        rebuild()
        refreshLayout()
    }
    public mutating func synchronizeRecentIDs(_ ids: [String], at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        recentIDs = ids
        rebuild()
        refreshLayout()
    }
    public mutating func input(_ text: String, at now: Double) {
        guard accepts(now), open, query != text else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        query = text
        titleWidthCache = nil
        active = 0
        cancelLoad()
        schedule(at: now)
        rebuild()
        refreshLayout(reveal: true)
    }
    public mutating func back(to index: Int? = nil, at now: Double) {
        guard accepts(now), open else { return }
        let i = index ?? pages.count - 1
        guard pages.indices.contains(i) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        query = pages[i].query
        titleWidthCache = nil
        pageRevision += 1
        pages = Array(pages.prefix(i))
        active = 0
        cancelLoad()
        schedule(at: now)
        rebuild()
        effects.append(.focusSearch)
        refreshLayout(reveal: true)
    }
    @discardableResult public mutating func choose(_ index: Int, at now: Double) -> Bool {
        guard accepts(now), open, list.indices.contains(index) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let c = list[index].command
        if c.nested {
            pages.append(Page(command: c, query: query))
            pageRevision += 1
            titleWidthCache = nil
            query = ""
            active = 0
            cancelLoad()
            schedule(at: now)
            rebuild()
            effects.append(.focusSearch)
            refreshLayout(reveal: true)
        } else {
            if recents > 0 {
                recentIDs = Array(([c.id] + recentIDs.filter { $0 != c.id }).prefix(recents))
                if let recentKey, !recentKey.isEmpty { effects.append(.persistRecents(key: recentKey, ids: recentIDs)) }
            }
            pendingAction = (focusToken + 1, c.action)
            setOpen(false, at: now)
        }
        return true
    }
    @discardableResult public mutating func key(_ key: Key, at now: Double, isComposing: Bool = false) -> Bool {
        guard accepts(now), open else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if key == .escape {
            setOpen(false, at: now)
            return true
        }
        if key == .backspace, query.isEmpty, !pages.isEmpty {
            back(at: now)
            return true
        }
        if key == .enter { return !isComposing && choose(active, at: now) }
        if key == .up || key == .down, !list.isEmpty {
            active = (active + (key == .up ? -1 : 1) + list.count) % list.count
            refreshLayout(reveal: true)
            return true
        }
        // Tab stays in the native modal focus scope; Home/End stay with the text caret.
        return false
    }
    public mutating func hover(_ index: Int, at now: Double) {
        guard accepts(now), open, list.indices.contains(index), index != active else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        active = index
        refreshLayout(reveal: true)
    }
    @discardableResult public mutating func scroll(by pixels: Double) -> Bool {
        guard open, pixels.isFinite, let layout else { return false }
        let old = scrollOffset
        scrollOffset = min(max(0, scrollOffset + pixels), layout.maximumScroll)
        refreshLayout()
        return scrollOffset != old
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if needsInitialOpen {
            needsInitialOpen = false
            effects += [.modalChanged(true), .focusSearch]
            began = visible ? now : nil
            schedule(at: now)
        }
        indicator.advance(at: now, snap: !visible || reducedMotion || virtualized)
        if let began, !visible || now - began >= (reducedMotion ? 0.15 : 0.35) { self.began = nil }
        if let closing, !visible || now - closing >= (reducedMotion ? 0.1 : 0.2) {
            self.closing = nil
            mounted = false
            effects.append(.exitComplete)
        }
        if let due = debounceAt, due <= now, let pending, open {
            debounceAt = nil
            self.pending = nil
            issuedRequest = pending
            cancellable = pending
            effects.append(.load(pending))
        }
    }
    private mutating func cancelLoad() {
        if let cancellable { effects.append(.cancel(cancellable)) }
        cancellable = nil
        issuedRequest = nil
        pending = nil
        debounceAt = nil
        loading = false
    }
    private mutating func schedule(at now: Double) {
        guard open, let loader else { return }
        generation += 1
        pending = Request(generation: generation, loader: loader, page: pageIDs, query: query)
        debounceAt = now + debounce
        loading = true
        error = nil
    }
    @discardableResult public mutating func complete(
        _ request: Request, result: Result<[Command], Failure>, at now: Double
    ) -> Bool {
        guard accepts(now), open, issuedRequest == request, request.page == pageIDs, request.query == query else {
            return false
        }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        issuedRequest = nil
        foundPage = request.page
        foundQuery = request.query
        loading = false
        switch result {
        case .success(let commands):
            found = commands
            error = nil
        case .failure(let failure):
            found = []
            error = failure.message
            errorPage = request.page
        }
        rebuild()
        refreshLayout()
        return true
    }
    /// Cancels an owner regardless of visibility. No late result can resurrect it.
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        synchronizeOpen(false, at: now)
        cancelLoad()
        pendingAction = nil
        advance(at: now, visible: false, reducedMotion: reducedMotion)
        layout = nil
        preparedViewport = nil
        cachedGeometryKey = nil
    }
    private static func flatten(_ commands: [Command]) -> [Command] {
        commands.flatMap { [$0] + flatten($0.children ?? []) }
    }
    // ECMAScript WhiteSpace + LineTerminator, deliberately excluding NEL U+0085.
    public static let sourceWhitespacePattern =
        "\\u0009-\\u000D\\u0020\\u00A0\\u1680\\u2000-\\u200A\\u2028\\u2029\\u202F\\u205F\\u3000\\uFEFF"
    private static let sourceWhitespace = CharacterSet(
        charactersIn:
            "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
    )
    public static func sourceTrim(_ text: String) -> String { text.trimmingCharacters(in: sourceWhitespace) }
    public static func sourceWords(_ text: String) -> [String] {
        text.components(separatedBy: sourceWhitespace).filter { !$0.isEmpty }
    }
    public static func filter(_ commands: [Command], query: String) -> [Hit] {
        let q = sourceTrim(query.lowercased())
        let words = sourceWords(q)
        guard !words.isEmpty else { return commands.map { Hit(command: $0, labelHit: false, tags: [], recent: false) } }
        let hits = commands.compactMap { c -> Hit? in
            let label = c.label.lowercased()
            let hay = ([label] + c.keywords.map { $0.lowercased() } + [(c.hint ?? "").lowercased()]).joined(
                separator: " \u{0} ")
            guard words.allSatisfy({ hay.contains($0) }) else { return nil }
            let missing = words.filter { !label.contains($0) }
            let tags =
                missing.isEmpty
                ? [] : Array(c.keywords.filter { k in missing.contains { k.lowercased().contains($0) } }.prefix(2))
            return Hit(command: c, labelHit: label.contains(q), tags: tags, recent: false)
        }
        let ranked = hits.enumerated().sorted {
            $0.element.labelHit == $1.element.labelHit ? $0.offset < $1.offset : $0.element.labelHit
        }.map(\.element)
        var groups: [String] = []
        for h in ranked {
            let g = h.command.group ?? ""
            if !groups.contains(g) { groups.append(g) }
        }
        return groups.flatMap { g in ranked.filter { ($0.command.group ?? "") == g } }
    }
    private mutating func rebuild() {
        var known: [String: Command] = [:]
        for c in Self.flatten(commands) { known[c.id] = c }
        let recent =
            pages.isEmpty && Self.sourceTrim(query).isEmpty && recents > 0
            ? Array(recentIDs.compactMap { known[$0] }.prefix(recents)).map {
                Hit(command: $0, labelHit: false, tags: [], recent: true)
            } : []
        let local = pages.last?.command.children ?? (pages.isEmpty ? commands : [])
        let remote = loader != nil && foundPage == pageIDs && foundQuery == query ? found : []
        let next =
            recent + Self.filter(local, query: query)
            + remote.map { Hit(command: $0, labelHit: false, tags: [], recent: false) }
        if next != list {
            titleWidthCache = nil
            contentRevision += 1
        }
        list = next
        active = max(0, min(active, max(0, list.count - 1)))
    }
    public mutating func prepare(viewport: Rect, coarse: Bool = false, safeAreaTop: Double = 0) {
        guard [viewport.x, viewport.y, viewport.width, viewport.height, safeAreaTop].allSatisfy(\.isFinite),
            viewport.width >= 0, viewport.height >= 0
        else { return }
        let moved = preparedViewport != viewport || self.coarse != coarse || preparedSafeAreaTop != safeAreaTop
        preparedViewport = viewport
        self.coarse = coarse
        preparedSafeAreaTop = safeAreaTop
        // Closed owners retain placement inputs without constructing hidden rows.
        refreshLayout(reveal: moved)
    }
    private mutating func refreshLayout(reveal: Bool = false) {
        guard mounted, let viewport = preparedViewport else { return }
        let key = GeometryKey(
            viewport: viewport, coarse: coarse, safeAreaTop: preparedSafeAreaTop, contentRevision: contentRevision,
            commandRevision: commandRevision, pageRevision: pageRevision, query: query, loading: loading,
            error: currentError, suggestion: suggestion)
        let needsPlan = layout == nil || cachedGeometryKey != key
        var next: UICommandPaletteLayout
        if needsPlan {
            next = UICommandPaletteLayout(
                self, viewport: viewport, coarse: coarse, safeAreaTop: preparedSafeAreaTop, scrollOffset: scrollOffset,
                titleWidths: titleWidthCache)
            titleWidthCache = next.titleWidths
            cachedGeometryKey = key
            layoutRevision += 1
            measurementRevision += next.measurementCount
        } else if let prepared = layout {
            next = prepared
        } else {
            return
        }
        // Revealing or scrolling changes only the existing prefix-sum window;
        // it does not reconstruct rows or remeasure labels/breadcrumbs/status.
        let windowChanged = next.updateWindow(
            scrollOffset: scrollOffset, active: active, virtualized: virtualized, reveal: reveal)
        scrollOffset = next.scrollOffset
        if needsPlan || windowChanged {
            layout = next
            windowRevision += 1
        }
        let target = next.optionRows[active].map { next.rows[$0].y } ?? 6
        if snapIndicator {
            indicatorTarget = target
            indicator.reset(target)
            snapIndicator = false
        } else if target != indicatorTarget {
            indicatorTarget = target
            indicator.retarget(
                target, at: lastTime, duration: 0.15, curve: .spring, snap: !visible || reducedMotion || virtualized)
        }
    }
}
