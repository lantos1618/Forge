import Foundation

public struct UIGitRef: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable { case branch, remote, tag, head, stash }
    public var name: String, kind: Kind
    public init(_ name: String, _ kind: Kind) {
        self.name = name
        self.kind = kind
    }
    public var branch: String? {
        switch kind {
        case .branch: return name
        case .head: return name == "HEAD" ? nil : name
        case .remote: return name.firstIndex(of: "/").map { String(name[name.index(after: $0)...]) } ?? name
        default: return nil
        }
    }
}
public struct UIGitCommit: UILaneNode, Sendable, Equatable {
    public struct Author: Sendable, Equatable {
        public var name: String, email: String?
        public init(_ name: String, email: String? = nil) {
            self.name = name
            self.email = email
        }
    }
    public var hash: String, parents: [String], subject: String, body: String?, author: Author, date: Double,
        refs: [UIGitRef]
    public init(
        hash: String, parents: [String] = [], subject: String, body: String? = nil, author: Author, date: Double,
        refs: [UIGitRef] = []
    ) {
        self.hash = hash
        self.parents = parents
        self.subject = subject
        self.body = body
        self.author = author
        self.date = date
        self.refs = refs
    }
    public var id: String { hash }
    public var time: Double? { date }
    public var group: String? {
        refs.first { $0.kind == .branch || ($0.kind == .head && $0.name != "HEAD") }?.name
            ?? refs.first { $0.kind == .remote }?.branch
    }
    public var shortHash: String { String(hash.prefix(7)) }
}
public enum UIGitHistory {
    public struct Filter: Sendable, Equatable {
        public var branches: [String], firstParent, hideMerged: Bool
        public init(branches: [String] = [], firstParent: Bool = false, hideMerged: Bool = false) {
            self.branches = branches
            self.firstParent = firstParent
            self.hideMerged = hideMerged
        }
    }
    public static let logCommand =
        "git log --all --date-order --pretty=format:'%H%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%s%x1e'"
    public static func filter(_ commits: [UIGitCommit], _ filter: Filter) -> [UIGitCommit] {
        if filter.branches.isEmpty && !filter.firstParent && !filter.hideMerged { return commits }
        var by: [String: UIGitCommit] = [:]
        var order: [String] = []
        for commit in commits where by[commit.hash] == nil {
            by[commit.hash] = commit
            order.append(commit.hash)
        }
        let hasChild = Set(commits.flatMap(\.parents))
        let pick = Set(filter.branches)
        var tips: [String] = []
        for id in order {
            let c = by[id]!
            if !pick.isEmpty {
                if c.refs.contains(where: { pick.contains($0.name) || $0.branch.map(pick.contains) == true }) {
                    tips.append(id)
                }
            } else if filter.hideMerged {
                if !hasChild.contains(id) { tips.append(id) }
            } else if !hasChild.contains(id) || c.refs.contains(where: { $0.kind != .tag }) {
                tips.append(id)
            }
        }
        var keep = Set<String>()
        var stack = tips
        while let id = stack.popLast() {
            guard let c = by[id], keep.insert(id).inserted else { continue }
            stack.append(contentsOf: filter.firstParent || filter.hideMerged ? Array(c.parents.prefix(1)) : c.parents)
        }
        return order.compactMap { id in
            guard keep.contains(id), var c = by[id] else { return nil }
            if filter.firstParent { c.parents = Array(c.parents.prefix(1)) }
            return c
        }
    }
    public static func layout(
        _ commits: [UIGitCommit], order: UILaneLayout<UIGitCommit>.Order = .time, pin: [String]? = nil
    ) -> UILaneLayout<UIGitCommit> {
        let branches = Set(commits.flatMap { $0.refs.compactMap(\.branch) })
        let pins = pin ?? ["main", "master", "trunk"].first(where: branches.contains).map { [$0] } ?? []
        let options = UILaneLayout<UIGitCommit>.Options(
            order: order, pin: pins,
            pinStart: { name, nodes in
                var remote: String?
                for c in nodes {
                    for ref in c.refs {
                        if ref.kind == .branch || ref.kind == .head, ref.name == name { return c.hash }
                        if remote == nil, ref.kind == .remote, ref.branch == name { remote = c.hash }
                    }
                }
                return remote
            },
            color: { group, pinned in
                if !pinned.isEmpty { return UILanes.color(group, pinned: pinned) }
                return ["main", "master", "trunk"].contains(group) ? 0 : 1 + Int(UILanes.hash(group) % 7)
            }, laneGroup: { child, index, _ in mergeNames(child.subject).dropFirst(max(0, index - 1)).first })
        return UILaneLayout(commits, options: options)
    }
    private static let pullMerge = try! NSRegularExpression(pattern: #"^Merge pull request #\d+ from [^/\s]+/(\S+)"#)
    private static let quote = try! NSRegularExpression(pattern: "'([^']+)'")
    private static let timestamp = try! NSRegularExpression(pattern: #"^-?\d+$"#)
    public static func mergeNames(_ subject: String) -> [String] {
        guard subject.hasPrefix("Merge") else { return [] }
        let full = NSRange(subject.startIndex..., in: subject)
        if let match = pullMerge.firstMatch(in: subject, range: full), let r = Range(match.range(at: 1), in: subject) {
            return [String(subject[r])]
        }
        return quote.matches(in: subject, range: full).compactMap { match in
            Range(match.range(at: 1), in: subject).map {
                let name = String(subject[$0])
                return name.hasPrefix("origin/") ? String(name.dropFirst(7)) : name
            }
        }
    }
    public static func range(_ layout: UILaneLayout<UIGitCommit>, from: Int, to: Int) -> Set<Int> {
        guard layout.rows.indices.contains(from), layout.rows.indices.contains(to) else { return [] }
        func walk(_ start: Int, stop: Set<Int> = []) -> Set<Int> {
            var marks = Set<Int>()
            var stack = [start]
            while let row = stack.popLast() {
                guard row >= 0, !stop.contains(row), marks.insert(row).inserted else { continue }
                stack.append(contentsOf: layout.rows[row].parents.filter { $0 >= 0 })
            }
            return marks
        }
        let excluded = walk(max(from, to))
        return walk(min(from, to), stop: excluded)
    }
    /// Parses text supplied by the host. This command string is documentation;
    /// no subprocess, repository, clipboard or filesystem operation is run.
    public static func parseLog(_ text: String, remotes: Set<String> = ["origin", "upstream"]) -> [UIGitCommit] {
        var out: [UIGitCommit] = []
        for record in text.components(separatedBy: "\u{1e}") {
            let f = String(record.drop(while: { $0 == "\r" || $0 == "\n" })).components(separatedBy: "\u{1f}")
            guard f.count >= 7 else { continue }
            let hash = f[0].trimmingCharacters(in: .whitespaces)
            let stamp = f[4].trimmingCharacters(in: .whitespaces)
            guard (4...64).contains(hash.utf8.count),
                hash.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
                let seconds = Double(stamp), seconds.isFinite, abs(seconds * 1000) <= 8.64e15,
                timestamp.firstMatch(in: stamp, range: NSRange(location: 0, length: stamp.utf16.count)) != nil
            else { continue }
            var refs: [UIGitRef] = []
            for raw in f[5].components(separatedBy: ",") {
                let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !s.isEmpty else { continue }
                func strip(_ prefix: String) -> String { String(s.dropFirst(prefix.count)) }
                if s.hasPrefix("HEAD -> ") {
                    let n = strip("HEAD -> ")
                    refs.append(.init(n.hasPrefix("refs/heads/") ? String(n.dropFirst(11)) : n, .head))
                } else if s == "HEAD" {
                    refs.append(.init("HEAD", .head))
                } else if s.hasPrefix("tag: ") {
                    let n = strip("tag: ")
                    refs.append(.init(n.hasPrefix("refs/tags/") ? String(n.dropFirst(10)) : n, .tag))
                } else if s == "stash" || s == "refs/stash" {
                    refs.append(.init("stash", .stash))
                } else if s.hasPrefix("refs/heads/") {
                    refs.append(.init(strip("refs/heads/"), .branch))
                } else if s.hasPrefix("refs/tags/") {
                    refs.append(.init(strip("refs/tags/"), .tag))
                } else if s.hasPrefix("refs/remotes/") {
                    let n = strip("refs/remotes/")
                    if !n.hasSuffix("/HEAD") { refs.append(.init(n, .remote)) }
                } else if let slash = s.firstIndex(of: "/"), remotes.contains(String(s[..<slash])) {
                    if !s.hasSuffix("/HEAD") { refs.append(.init(s, .remote)) }
                } else {
                    refs.append(.init(s, .branch))
                }
            }
            let body = f.count > 7 ? f[7].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let subject = f[6].hasSuffix("\r") ? String(f[6].dropLast()) : f[6]
            out.append(
                .init(
                    hash: hash, parents: f[1].split(whereSeparator: { $0.isWhitespace }).map(String.init),
                    subject: subject, body: body.isEmpty ? nil : body,
                    author: .init(f[2], email: f[3].isEmpty ? nil : f[3]), date: seconds * 1000, refs: refs))
        }
        return out
    }
}

public struct UIGitFileChange: Sendable, Equatable {
    public enum Status: String, Sendable { case added, modified, deleted, renamed }
    public let path: String, status: Status, oldPath, before, after: String?
    public init(path: String, status: Status, oldPath: String? = nil, before: String? = nil, after: String? = nil) {
        self.path = path
        self.status = status
        self.oldPath = oldPath
        self.before = before
        self.after = after
    }
}
public struct UIGitGraph: Sendable {
    public struct Actions: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let checkout = Self(rawValue: 1), createBranch = Self(rawValue: 2),
            cherryPick = Self(rawValue: 4), revert = Self(rawValue: 8),
            all: Self = [.checkout, .createBranch, .cherryPick, .revert]
    }
    public enum ContextAction: String, CaseIterable, Sendable {
        case checkout, createBranch, cherryPick, revert, copyHash, compare
    }
    public struct ContextItem: Sendable { public let action: ContextAction, label: String, enabled: Bool }
    public struct Request: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case commit(String)
            case compare(String, String)
        }
        public let generation: Int, key: String, kind: Kind
    }
    public struct Failure: Error, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }
    public enum LoadState: Sendable {
        case idle, loading
        case loaded([UIGitFileChange])
        case failed(String)
    }
    public enum Effect: Sendable {
        case selectionChanged(String?)
        case branchesChanged([String])
        case checkout(String, branch: String?)
        case createBranch(String)
        case cherryPick(String)
        case revert(String)
        case copyHash(String)
        case compared(String, String)
        case focusSearch(selectAll: Bool)
        case focusRow(String)
        case announce(String)
        case contextMenu(String)
        case load(Request)
        case cancel(Int)
    }
    public private(set) var commits: [UIGitCommit], graph: UILaneGraph<UIGitCommit>, filter: UIGitHistory.Filter,
        query = "", matches: [Int] = [], matchHash: String?, selectedHash: String?,
        comparison: (older: String, newer: String)?, range = Set<Int>(), detailsOpen = false
    public private(set) var loadState: LoadState = .idle, request: Request?, pickedFile = 0, copiedHash: String?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    public let controlledSelection, controlledBranches: Bool, actions: Actions, loadsCommit, loadsDiff: Bool,
        pin: [String]?
    private(set) var now: Double
    private(set) var allLanes = false, dataRevision = 0, detailRevision = 0, matchSet = Set<Int>()
    private var generation = 0, effects: [Effect] = [], copyUntil: Double?, searchText: [String] = [],
        detailLoadKey: String?, headIndex: Int?
    public init(
        commits: [UIGitCommit], pin: [String]? = nil, selected: String? = nil, controlledSelection: Bool = false,
        branches: [String] = [], controlledBranches: Bool = false, firstParent: Bool = false, hideMerged: Bool = false,
        actions: Actions = [], loadsCommit: Bool = false, loadsDiff: Bool = false, now: Double
    ) {
        self.commits = commits
        self.pin = pin
        selectedHash = selected
        self.controlledSelection = controlledSelection
        self.controlledBranches = controlledBranches
        filter = .init(branches: branches, firstParent: firstParent, hideMerged: hideMerged)
        self.actions = actions
        self.loadsCommit = loadsCommit
        self.loadsDiff = loadsDiff
        self.now = now
        graph = UILaneGraph(
            layout: UIGitHistory.layout(UIGitHistory.filter(commits, filter), pin: pin),
            selected: selected.map { Set([$0]) } ?? [], activation: .intent)
        rebuildSearch()
    }
    private func accepts(_ t: Double) -> Bool { t.isFinite && t >= lastTime }
    public var isAnimating: Bool { graph.isAnimating || copyUntil != nil || (visible && request != nil) }
    public var nextDeadline: Double? { [graph.nextDeadline, copyUntil].compactMap { $0 }.min() }
    public var effectiveComparison: (older: Int, newer: Int)? {
        guard let c = comparison, let a = graph.layout.index[c.older], let b = graph.layout.index[c.newer] else {
            return nil
        }
        return (max(a, b), min(a, b))
    }
    public var showsDetails: Bool { detailsOpen && (effectiveComparison != nil || selectedRow >= 0) }
    public var displayedFile: UIGitFileChange? {
        guard case .loaded(let files) = loadState, !files.isEmpty else { return nil }
        return files[min(pickedFile, files.count - 1)]
    }
    public var selectedRow: Int { selectedHash.flatMap { graph.layout.index[$0] } ?? -1 }
    public var matchPosition: Int? {
        matchHash.flatMap { graph.layout.index[$0] }.flatMap { matches.firstIndex(of: $0) }
    }
    public var headRow: Int? { headIndex }
    public mutating func takeEffects() -> [Effect] {
        defer { effects.removeAll(keepingCapacity: true) }
        consumeGraph()
        return effects
    }
    private mutating func consumeGraph() {
        for effect in graph.takeEffects() {
            switch effect {
            case .activated(let id, let shift):
                if let row = graph.layout.index[id] { activate(row, shift: shift, at: lastTime) }
            case .selected(let id):
                if !controlledSelection { selectedHash = id }
                effects.append(.selectionChanged(id))
            case .focusRow(let id): effects.append(.focusRow(id))
            case .contextMenu(let id): effects.append(.contextMenu(id))
            case .fresh(let ids): effects.append(.announce("\(ids.count) new commit" + (ids.count == 1 ? "" : "s")))
            default: break
            }
        }
    }
    private mutating func rebuildSearch() {
        headIndex = graph.layout.rows.firstIndex { $0.node.refs.contains { $0.kind == .head } }
        searchText = graph.layout.rows.map {
            ([$0.node.subject, $0.node.author.name, $0.node.author.email ?? "", $0.node.body ?? ""]
                + $0.node.refs.map(\.name)).joined(separator: "\u{0}").lowercased()
        }
        updateMatches()
    }
    private mutating func updateMatches() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else {
            matches = []
            matchSet = []
            return
        }
        let hex = q.count >= 3 && q.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        matches = graph.layout.rows.indices.filter {
            (hex && graph.layout.rows[$0].node.hash.hasPrefix(q)) || searchText[$0].contains(q)
        }
        matchSet = Set(matches)
    }
    private mutating func updateMarks() {
        if let c = comparison, let a = graph.layout.index[c.older], let b = graph.layout.index[c.newer] {
            range = UIGitHistory.range(graph.layout, from: a, to: b)
            graph.synchronizeSelection([c.older, c.newer])
        } else {
            range = []
            graph.synchronizeSelection(selectedHash.map { Set([$0]) } ?? [])
        }
    }
    public mutating func synchronizeSelection(_ hash: String?) {
        selectedHash = hash
        updateMarks()
        if detailsOpen { beginLoad() }
    }
    public mutating func synchronizeBranches(_ branches: [String], at t: Double) {
        guard accepts(t) else { return }
        lastTime = t
        filter.branches = branches
        rebuild(at: t)
    }
    public mutating func setQuery(_ query: String) {
        self.query = query
        matchHash = nil
        updateMatches()
    }
    public mutating func setBranches(_ branches: [String], at t: Double) {
        guard accepts(t) else { return }
        lastTime = t
        if !controlledBranches {
            filter.branches = branches
            rebuild(at: t)
        }
        effects.append(.branchesChanged(branches))
    }
    public mutating func setFilters(firstParent: Bool, hideMerged: Bool, at t: Double) {
        guard accepts(t) else { return }
        lastTime = t
        filter.firstParent = firstParent
        filter.hideMerged = hideMerged
        rebuild(at: t)
    }
    public mutating func replaceCommits(_ commits: [UIGitCommit], at t: Double) {
        guard accepts(t) else { return }
        lastTime = t
        self.commits = commits
        rebuild(at: t)
    }
    public mutating func setReferenceNow(_ now: Double) {
        guard now.isFinite, now != self.now else { return }
        self.now = now
        dataRevision += 1
    }
    private mutating func rebuild(at t: Double) {
        dataRevision += 1
        graph.replace(layout: UIGitHistory.layout(UIGitHistory.filter(commits, filter), pin: pin), at: t)
        rebuildSearch()
        updateMarks()
        if detailsOpen { beginLoad() }
    }
    public mutating func clearFilters(at t: Double) {
        guard accepts(t) else { return }
        lastTime = t
        if !controlledBranches { filter.branches = [] }
        filter.firstParent = false
        filter.hideMerged = false
        effects.append(.branchesChanged([]))
        rebuild(at: t)
    }
    public mutating func toggleAllLanes() { allLanes.toggle() }
    public mutating func jumpMatch(_ direction: Int, focus: Bool = true) {
        guard !matches.isEmpty else { return }
        let d = direction < 0 ? -1 : 1
        let k: Int
        if let current = matchPosition, matches[current] == graph.active {
            k = (current + d + matches.count) % matches.count
        } else if d > 0 {
            k = matches.firstIndex { $0 >= graph.active } ?? 0
        } else {
            k = matches.lastIndex { $0 <= graph.active } ?? matches.count - 1
        }
        let row = matches[k]
        matchHash = graph.layout.rows[row].node.hash
        graph.goTo(row, focus: focus, align: .center)
    }
    public mutating func activate(_ row: Int, shift: Bool = false, at t: Double) {
        guard accepts(t), graph.layout.rows.indices.contains(row) else { return }
        lastTime = t
        if shift, selectedRow >= 0, selectedRow != row {
            compare(selectedRow, row, at: t)
            return
        }
        let hash = graph.layout.rows[row].node.hash
        if !controlledSelection { selectedHash = hash }
        effects.append(.selectionChanged(hash))
        comparison = nil
        detailsOpen = true
        graph.synchronizeActive(row)
        updateMarks()
        beginLoad()
    }
    public mutating func compare(_ a: Int, _ b: Int, at t: Double) {
        guard accepts(t), graph.layout.rows.indices.contains(a), graph.layout.rows.indices.contains(b) else { return }
        lastTime = t
        let old = graph.layout.rows[max(a, b)].node.hash
        let new = graph.layout.rows[min(a, b)].node.hash
        comparison = (old, new)
        detailsOpen = true
        graph.synchronizeActive(b)
        updateMarks()
        effects.append(.compared(old, new))
        beginLoad()
    }
    public mutating func exitCompare() {
        comparison = nil
        updateMarks()
        if detailsOpen { beginLoad() }
    }
    public mutating func closeDetails(returnFocus: Bool = false) {
        detailsOpen = false
        comparison = nil
        updateMarks()
        cancelLoad()
        if returnFocus, let id = graph.activeID { effects.append(.focusRow(id)) }
    }
    public mutating func focusSearch() { effects.append(.focusSearch(selectAll: true)) }
    @discardableResult public mutating func shortcut(_ character: String, shift: Bool = false) -> Bool {
        if character == "/" {
            focusSearch()
            return true
        }
        if character == "n" || character == "N", !matches.isEmpty {
            jumpMatch(character == "N" || shift ? -1 : 1)
            return true
        }
        return false
    }
    @discardableResult public mutating func key(
        _ key: UILaneGraph<UIGitCommit>.Key, shift: Bool = false, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard !isEditing, !isComposing, !modifiers.reservesNavigation else { return false }
        if key == .escape {
            if comparison != nil {
                exitCompare()
                return true
            }
            if detailsOpen {
                closeDetails()
                return true
            }
        }
        let handled = graph.key(key, shift: shift, modifiers: modifiers)
        consumeGraph()
        return handled
    }
    public mutating func hover(_ row: Int?) { graph.hover(row) }
    public mutating func focus(_ on: Bool) { graph.focus(on) }
    @discardableResult public mutating func scroll(by delta: Double, horizontal: Double = 0) -> Bool {
        graph.scroll(by: delta, horizontal: horizontal)
    }
    public mutating func goTo(_ row: Int, focus: Bool = true, align: UILaneGraph<UIGitCommit>.Align = .center) {
        graph.goTo(row, focus: focus, align: align)
    }
    public mutating func jumpToHead() {
        if let row = headRow {
            let id = graph.layout.rows[row].node.hash
            if !controlledSelection { selectedHash = id }
            effects.append(.selectionChanged(id))
            comparison = nil
            updateMarks()
            graph.goTo(row, align: .center)
            if detailsOpen { beginLoad() }
        }
    }
    public enum SearchKey: Sendable { case enter, escape, down }
    public mutating func searchKey(_ key: SearchKey, shift: Bool = false, isComposing: Bool = false) {
        guard !isComposing else { return }
        switch key {
        case .enter: jumpMatch(shift ? -1 : 1, focus: false)
        case .escape: if query.isEmpty { graph.goTo(graph.active) } else { setQuery("") }
        case .down:
            graph.goTo(matches.indices.contains(matchPosition ?? 0) ? matches[matchPosition ?? 0] : graph.active)
        }
    }
    private mutating func cancelLoad() {
        if let request { effects.append(.cancel(request.generation)) }
        request = nil
        detailLoadKey = nil
        loadState = .idle
        generation += 1
        detailRevision += 1
    }
    private mutating func beginLoad(force: Bool = false) {
        guard showsDetails else {
            cancelLoad()
            return
        }
        let kind: Request.Kind
        let key: String
        if let c = comparison, effectiveComparison != nil {
            guard loadsDiff else {
                cancelLoad()
                return
            }
            kind = .compare(c.older, c.newer)
            key = c.older + ".." + c.newer
        } else {
            guard loadsCommit, let hash = selectedHash, graph.layout.index[hash] != nil else {
                cancelLoad()
                return
            }
            kind = .commit(hash)
            key = hash
        }
        guard force || key != detailLoadKey else { return }
        let changed = key != detailLoadKey
        cancelLoad()
        detailLoadKey = key
        if changed { pickedFile = 0 }
        let next = Request(generation: generation, key: key, kind: kind)
        request = next
        loadState = .loading
        effects.append(.load(next))
    }
    @discardableResult public mutating func complete(
        _ request: Request, result: Result<[UIGitFileChange], Failure>, at t: Double
    ) -> Bool {
        guard accepts(t), self.request == request, detailsOpen else { return false }
        lastTime = t
        self.request = nil
        detailRevision += 1
        switch result {
        case .success(let files): loadState = .loaded(files)
        case .failure(let failure): loadState = .failed(failure.message)
        }
        return true
    }
    public mutating func retryDetails() { beginLoad(force: true) }
    public mutating func selectFile(_ index: Int) {
        if case .loaded(let files) = loadState, files.indices.contains(index), pickedFile != index {
            pickedFile = index
            detailRevision += 1
        }
    }
    public func contextItems(hash: String) -> [ContextItem] {
        guard let row = graph.layout.index[hash] else { return [] }
        let c = graph.layout.rows[row].node
        let branch = c.refs.first { $0.kind == .branch || ($0.kind == .head && $0.name != "HEAD") }?.name
        return [
            .init(
                action: .checkout, label: branch.map { "Checkout " + $0 } ?? "Checkout",
                enabled: actions.contains(.checkout)),
            .init(action: .createBranch, label: "Create branch here…", enabled: actions.contains(.createBranch)),
            .init(action: .cherryPick, label: "Cherry-pick", enabled: actions.contains(.cherryPick)),
            .init(action: .revert, label: "Revert", enabled: actions.contains(.revert)),
            .init(action: .copyHash, label: "Copy hash", enabled: true),
            .init(
                action: .compare,
                label: selectedHash != nil && selectedHash != hash
                    ? "Compare with " + String(selectedHash!.prefix(7)) : "Shift+click another commit to compare",
                enabled: selectedRow >= 0 && selectedHash != hash),
        ]
    }
    public mutating func context(_ action: ContextAction, hash: String) {
        guard let item = contextItems(hash: hash).first(where: { $0.action == action }), item.enabled,
            let row = graph.layout.index[hash]
        else { return }
        switch action {
        case .checkout:
            effects.append(
                .checkout(
                    hash,
                    branch: graph.layout.rows[row].node.refs.first {
                        $0.kind == .branch || ($0.kind == .head && $0.name != "HEAD")
                    }?.name))
        case .createBranch: effects.append(.createBranch(hash))
        case .cherryPick: effects.append(.cherryPick(hash))
        case .revert: effects.append(.revert(hash))
        case .copyHash: effects.append(.copyHash(hash))
        case .compare: compare(selectedRow, row, at: lastTime)
        }
    }
    public mutating func reportCopy(hash: String, success: Bool, at t: Double) {
        guard accepts(t) else { return }
        lastTime = t
        copiedHash = success ? hash : nil
        copyUntil = success ? t + 1.5 : nil
        effects.append(.announce((success ? "Copied: " : "Couldn’t copy: ") + String(hash.prefix(7))))
    }
    public mutating func advance(at t: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(t) else { return }
        lastTime = t
        self.visible = visible
        self.reducedMotion = reducedMotion
        graph.advance(at: t, visible: visible, reducedMotion: reducedMotion)
        if !visible || copyUntil.map({ t >= $0 }) == true {
            copyUntil = nil
            copiedHash = nil
        }
    }
    public mutating func unmount(at t: Double) {
        guard accepts(t) else { return }
        closeDetails()
        advance(at: t, visible: false, reducedMotion: reducedMotion)
    }
    public mutating func prepare(width: Double, height: Double = 480, coarse: Bool = false) {
        let narrow = width < 640
        let capBase = narrow ? 6 : 12
        let foldable = graph.layout.laneCount > capBase + 1
        let cap = allLanes || !foldable ? graph.layout.laneCount : capBase
        let lw = narrow ? 12.0 : 14.0
        let minWidth =
            allLanes && foldable
            ? UILanes.gutterWidth(laneCount: graph.layout.laneCount, laneWidth: lw, cap: cap) + (narrow ? 220 : 520) : 0
        graph.prepare(
            width: width, height: height, rowHeight: narrow ? 52 : (coarse ? 44 : 32), headerHeight: 32, laneWidth: lw,
            maxLanes: cap, contentMinimumWidth: minWidth)
    }
    /// Preserve root responsive row rules beside the wide details panel.
    public mutating func prepareViewport(width: Double) {
        graph.prepare(
            width: width, height: 480, rowHeight: graph.rowHeight, headerHeight: 32, laneWidth: graph.laneWidth,
            maxLanes: graph.maxLanes, contentMinimumWidth: graph.contentMinimumWidth)
    }
}
