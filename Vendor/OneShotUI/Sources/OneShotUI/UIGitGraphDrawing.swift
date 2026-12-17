import CoreText
import Foundation

/// Portable rendering and geometry for the Git preset. Native search/menu and
/// modal focus are host adapters; row/diff drawing is the same SDK path there.
public struct UIGitGraphView: Sendable {
    public struct Chip: Sendable { public let ref: UIGitRef, alsoRemote: String?, width: Double, text: String }
    public struct RowText: Sendable { public let when, absolute, label: String, chips: [Chip] }
    public struct Button: Sendable { public let value, title: String, rect: Rect, pressed: Bool }
    public struct Layout: Sendable {
        public let bounds, search, graph, details, compare: Rect, buttons: [Button], height: Double
    }
    public var model: UIGitGraph
    /// Optional prepared rich-body extent. A host can supply its own Markdown
    /// renderer without adding that renderer as a dependency of this SDK view.
    public var bodyHeightOverride: Double?
    private(set) var layout: Layout?
    public private(set) var rows: [String: RowText] = [:]
    private(set) var branchChoices: [String] = [], detailLines: [String] = [], detailBody: [String] = [],
        detailHeight = 0.0
    public private(set) var diff: UIDiff?
    private(set) var detailOffset = 0.0
    private var preparedDataRevision = -1, detailKey = "", detailWidth = -1.0, coarse = false, detailDiffY = 0.0
    /// Reference cache preserves pure geometry callers while sharing measured
    /// immutable title widths across value snapshots. Mutable state is locked.
    private final class ToolbarMetrics: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Double] = [:], revision = 0
        func width(_ title: String) -> Double {
            lock.withLock {
                if let width = values[title] { return width }
                if values.count >= 1024 { values.removeAll(keepingCapacity: true) }
                let width = UIGitGraphView.width(title)
                values[title] = width
                revision += 1
                return width
            }
        }
        var metricRevision: Int { lock.withLock { revision } }
    }
    private let toolbarMetrics = ToolbarMetrics()
    public var toolbarMetricRevision: Int { toolbarMetrics.metricRevision }
    public init(_ model: UIGitGraph) { self.model = model }
    private static func width(_ string: String, size: Double = 12, mono: Bool = false) -> Double {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([.init(string, .text)], size: size, mono: mono))
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
    public static func chips(_ refs: [UIGitRef]) -> [Chip] {
        let order: [UIGitRef.Kind: Int] = [.head: 0, .branch: 1, .tag: 2, .remote: 3, .stash: 4]
        let sorted = refs.enumerated().sorted { a, b in
            let x = order[a.element.kind]!
            let y = order[b.element.kind]!
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
        let local = Set(refs.filter { $0.kind == .branch || $0.kind == .head }.map(\.name))
        var folded: [(UIGitRef, String?)] = []
        for ref in sorted {
            if ref.kind == .remote, let branch = ref.branch, local.contains(branch),
                let index = folded.firstIndex(where: { $0.0.name == branch })
            {
                folded[index].1 = ref.name
            } else {
                folded.append((ref, nil))
            }
        }
        return folded.map { ref, remote in
            let text = ref.kind == .head ? (ref.name == "HEAD" ? "HEAD" : "HEAD " + ref.name) : ref.name
            return .init(
                ref: ref, alsoRemote: remote,
                width: min(
                    Self.width("0000000000000000", size: 11),
                    Self.width(text, size: 11) + 16 + (ref.name == "HEAD" && ref.kind == .head ? 0 : 15)
                        + (remote == nil ? 0 : 14)), text: text)
        }
    }
    public static func drawChip<L: ControlDrawing>(_ chip: Chip, in rect: Rect, into list: inout L) {
        let head = chip.ref.kind == .head
        let ink: Ink = head ? .accent : .muted
        list.commands.append(.rounded(rect, rect.height / 2, ink.opacity(0.1)))
        list.commands.append(.roundedStroke(rect, rect.height / 2, 1, head ? .accent.opacity(0.35) : .line))
        list.commands.append(.clipRounded(rect, rect.height / 2))
        var x = rect.x + 6
        if head {
            list.text("HEAD", x, rect.y + (rect.height - 14) / 2, 30, size: 11, ink: ink)
            x += 32
        }
        if !(head && chip.ref.name == "HEAD") {
            let icon: IconName =
                chip.ref.kind == .tag
                ? .tag : (chip.ref.kind == .remote ? .cloud : (chip.ref.kind == .stash ? .stash : .branch))
            list.commands.append(.icon(Rect(x, rect.y + (rect.height - 11) / 2, 11, 11), icon, ink))
            x += 15
            list.text(
                chip.ref.name, x, rect.y + (rect.height - 14) / 2,
                max(0, rect.x + rect.width - x - 6 - (chip.alsoRemote == nil ? 0 : 14)), size: 11, ink: ink)
        }
        if chip.alsoRemote != nil {
            list.commands.append(
                .icon(Rect(rect.x + rect.width - 17, rect.y + (rect.height - 11) / 2, 11, 11), .cloud, ink))
        }
        list.commands.append(.unclip)
    }
    public static func marked(_ text: String, query: String, ink: Ink = .text) -> [StyledTextRun] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [.init(text, ink)] }
        var result: [StyledTextRun] = []
        var start = text.startIndex
        while start < text.endIndex,
            let range = text.range(of: needle, options: .caseInsensitive, range: start..<text.endIndex)
        {
            if range.lowerBound > start { result.append(.init(String(text[start..<range.lowerBound]), ink)) }
            result.append(.init(String(text[range]), .warning, style: TextStyle(bold: true)))
            start = range.upperBound
        }
        if start < text.endIndex { result.append(.init(String(text[start...]), ink)) }
        return result
    }
    /// Pure intrinsic geometry, no clock or visibility mutation. Frames are
    /// local to this bounds; hosts translate only once when preparing/drawing.
    public func geometry(in bounds: Rect, coarse: Bool = false) -> Layout {
        let width = max(0, bounds.width)
        let narrow = width < 640
        let h = coarse ? 40.0 : 32.0
        let gap = 8.0
        let x0 = bounds.x + 8
        let available = max(0, width - 16)
        var x = x0
        var y = bounds.y + 8
        var buttons: [Button] = []
        let searchWidth = narrow ? available : min(320, available)
        let search = Rect(x, y, searchWidth, h)
        x += searchWidth + gap
        func add(_ value: String, _ title: String, _ pressed: Bool = false) {
            let w = min(available, toolbarMetrics.width(title) + 24)
            if x > x0, x + w > bounds.x + width - 8 {
                x = x0
                y += h + gap
            }
            buttons.append(.init(value: value, title: title, rect: Rect(x, y, w, h), pressed: pressed))
            x += w + gap
        }
        if narrow {
            x = x0
            y += h + gap
        }
        if !model.query.isEmpty {
            add("previous", "↑")
            add("next", "↓")
        }
        add("branches", model.filter.branches.isEmpty ? "All branches" : "\(model.filter.branches.count) branches")
        add("firstParent", "First parent only", model.filter.firstParent)
        add("hideMerged", "Hide merged", model.filter.hideMerged)
        if model.headRow != nil { add("head", "HEAD") }
        for branch in model.filter.branches {
            add("branch." + branch, branch)
            add("remove." + branch, "×")
        }
        let toolbarHeight = y - bounds.y + h + 8
        let compareHeight = model.effectiveComparison == nil ? 0.0 : (narrow ? 64.0 : 40.0)
        let listY = bounds.y + toolbarHeight + compareHeight
        let detailWidth = width >= 900 && model.showsDetails ? min(400, width * 0.42) : 0
        let graph = Rect(bounds.x, listY, max(0, width - detailWidth), 480)
        let details = Rect(graph.x + graph.width, listY, detailWidth, 480)
        let comparison = Rect(bounds.x, bounds.y + toolbarHeight, width, compareHeight)
        return .init(
            bounds: Rect(bounds.x, bounds.y, width, toolbarHeight + compareHeight + 480), search: search, graph: graph,
            details: details, compare: comparison, buttons: buttons, height: toolbarHeight + compareHeight + 480)
    }
    public func measure(width: Double, coarse: Bool = false) -> Double {
        geometry(in: Rect(0, 0, width, 0), coarse: coarse).height
    }
    public mutating func prepare(in bounds: Rect, coarse: Bool = false) {
        self.coarse = coarse
        let next = geometry(in: bounds, coarse: coarse)
        layout = next
        // Responsive narrow/coarse rules are based on the preset's root width,
        // not the remaining list width beside an open details panel.
        model.prepare(width: bounds.width, height: 480, coarse: coarse)
        model.prepareViewport(width: next.graph.width)
        if model.dataRevision != preparedDataRevision {
            preparedDataRevision = model.dataRevision
            rows.removeAll(keepingCapacity: true)
            var seen = Set<String>()
            var choices: [(name: String, time: Double, order: Int)] = []
            for commit in model.commits {
                for ref in commit.refs {
                    let name: String? =
                        ref.kind == .tag || ref.kind == .stash ? nil : (ref.kind == .remote ? ref.name : ref.branch)
                    if let name, !name.isEmpty, seen.insert(name).inserted {
                        choices.append((name, commit.date.isFinite ? commit.date : 0, choices.count))
                    }
                }
            }
            choices.sort { $0.time == $1.time ? $0.order < $1.order : $0.time > $1.time }
            branchChoices = choices.map(\.name)
        }
        let formatter = Self.dateFormatter
        let indices = Set(
            model.graph.renderedIndices() + [model.selectedRow]
                + (model.effectiveComparison.map { [$0.older, $0.newer] } ?? []))
        var keep = Set<String>()
        for index in indices where model.graph.layout.rows.indices.contains(index) {
            let commit = model.graph.layout.rows[index].node
            keep.insert(commit.hash)
            guard rows[commit.hash] == nil else { continue }
            let valid = commit.date.isFinite && abs(commit.date) <= 8.64e15
            let seconds = (commit.date - model.now) / 1000
            let absolute =
                valid ? formatter.string(from: Date(timeIntervalSince1970: commit.date / 1000)) : "Unknown date"
            let when = valid ? Self.relative(seconds) : "Unknown date"
            rows[commit.hash] = .init(
                when: when, absolute: absolute,
                label: "\(commit.subject), \(commit.author.name), \(absolute), \(commit.shortHash)",
                chips: Self.chips(commit.refs))
        }
        if rows.count > 128 { rows = rows.filter { keep.contains($0.key) } }
        if next.details.width > 0 { prepareDetails(width: next.details.width - 24, height: next.details.height - 40) }
        if !model.showsDetails {
            diff = nil
            detailLines = []
            detailBody = []
            detailKey = ""
            detailOffset = 0
            detailHeight = 0
        }
    }
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "d MMM yyyy, HH:mm 'UTC'"
        return f
    }()
    public static func relative(_ seconds: Double) -> String {
        guard seconds.isFinite, abs(seconds) < Double(Int.max) else { return "Unknown date" }
        let v = abs(seconds)
        let amount: Int
        let unit: String
        if v < 60 {
            amount = Int(v)
            unit = "s"
        } else if v < 3600 {
            amount = Int(v / 60)
            unit = "m"
        } else if v < 86400 {
            amount = Int(v / 3600)
            unit = "h"
        } else if v < 2_592_000 {
            amount = Int(v / 86400)
            unit = "d"
        } else if v < 31_536_000 {
            amount = Int(v / 2_592_000)
            unit = "mo"
        } else {
            amount = Int(v / 31_536_000)
            unit = "y"
        }
        return seconds > 0 ? "in \(amount)\(unit)" : "\(amount)\(unit) ago"
    }
    public var panelTitle: String {
        if let c = model.comparison, model.effectiveComparison != nil {
            return "Comparing \(c.older.prefix(7))…\(c.newer.prefix(7))"
        }
        return model.selectedHash.map { "Commit " + String($0.prefix(7)) } ?? "Commit"
    }
    public var searchText: String { model.query }
    public func searchEditor(in bounds: Rect? = nil) -> Rect? {
        guard let r = (bounds.map { geometry(in: $0, coarse: coarse) } ?? layout)?.search else { return nil }
        return Rect(r.x + 32, r.y, max(0, r.width - 96), r.height)
    }
    /// Call for the external narrow-screen sheet before drawing its overlay.
    public mutating func prepareDetails(width: Double, height: Double) {
        let file = model.displayedFile
        let key = panelTitle + "|" + (file?.path ?? "") + "|\(model.detailRevision)"
        if detailKey != key || detailWidth != width {
            detailKey = key
            detailWidth = width
            if model.selectedRow >= 0, model.effectiveComparison == nil {
                let c = model.graph.layout.rows[model.selectedRow].node
                detailLines = TextTypography.chunks(c.subject, width: max(1, width), size: 16, mono: false).map(\.text)
                detailBody = TextTypography.chunks(c.body ?? "", width: max(1, width), size: 13, mono: false).map(
                    \.text)
            } else {
                detailLines = []
                detailBody = []
            }
            diff = file.flatMap { f in
                f.before != nil || f.after != nil
                    ? UIDiff(before: f.before ?? "", after: f.after ?? "", filename: f.path) : nil
            }
        }
        let fileCount: Int
        if case .loaded(let files) = model.loadState { fileCount = files.count } else { fileCount = 0 }
        var y = 12.0
        if model.effectiveComparison != nil {
            y += 24 + 64 + 16
        } else if model.selectedRow >= 0 {
            let row = model.graph.layout.rows[model.selectedRow]
            let bodyHeight =
                bodyHeightOverride.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? Double(detailBody.count) * 18
            y += Double(detailLines.count) * 22 + 8 + 20 + 20 + 38 + bodyHeight + (bodyHeight > 0 ? 16 : 0)
            if !row.parents.isEmpty { y += 22 + Double(row.parents.count) * 32 + 12 }
            if !row.children.isEmpty { y += 22 + Double(min(6, row.children.count)) * 32 + 12 }
        }
        y += 24 + Double(fileCount) * (coarse ? 44 : 32)
        detailDiffY = y + 8
        let tail: Double
        switch model.loadState {
        case .failed: tail = 56
        case .loading: tail = 20
        case .loaded(let files): tail = files.isEmpty ? 20 : 0
        case .idle: tail = 0
        }
        detailHeight = y + tail + (diff.map { 8 + $0.preferredHeight(width: width) } ?? 0) + 12
        detailOffset = min(max(0, detailHeight - height), detailOffset)
    }
    public func diffRect(in details: Rect) -> Rect? {
        diff.map {
            Rect(
                details.x + 12, details.y + 40 + detailDiffY - detailOffset, max(0, details.width - 24),
                $0.preferredHeight(width: max(0, details.width - 24)))
        }
    }
    @discardableResult public mutating func scrollDiff(by delta: Double, in details: Rect, pane: UIDiff.Pane = .unified)
        -> Bool
    {
        guard let rect = diffRect(in: details) else { return false }
        return diff?.scrollCode(by: delta, in: rect, pane: pane) ?? false
    }
    public mutating func reportDiffCopy(success: Bool, at now: Double) {
        _ = diff?.copy(at: now, using: { _ in success })
    }
    @discardableResult public mutating func scrollDetails(by delta: Double, viewportHeight: Double) -> Bool {
        guard delta.isFinite else { return false }
        let next = min(max(0, detailHeight - viewportHeight), max(0, detailOffset + delta))
        let changed = next != detailOffset
        detailOffset = next
        return changed
    }
    @discardableResult public mutating func activate(_ value: String, at t: Double, shift: Bool = false) -> Bool {
        if let row = model.graph.rowIndex(for: value, id: "graphs.git") {
            model.activate(row, shift: shift, at: t)
            return true
        }
        let p = "graphs.git."
        guard value.hasPrefix(p) else { return false }
        let action = String(value.dropFirst(p.count))
        switch action {
        case "previous": model.jumpMatch(-1, focus: false)
        case "next": model.jumpMatch(1, focus: false)
        case "firstParent":
            model.setFilters(firstParent: !model.filter.firstParent, hideMerged: model.filter.hideMerged, at: t)
        case "hideMerged":
            model.setFilters(firstParent: model.filter.firstParent, hideMerged: !model.filter.hideMerged, at: t)
        case "head": model.jumpToHead()
        case "lanes": model.toggleAllLanes()
        case "exitCompare": model.exitCompare()
        case "close": model.closeDetails(returnFocus: true)
        case "retry": model.retryDetails()
        case "clearFilters": model.clearFilters(at: t)
        case "diff.mode.unified": _ = diff?.select(.unified, at: t)
        case "diff.mode.split": _ = diff?.select(.split, at: t)
        default:
            if action.hasPrefix("file."), let index = Int(action.dropFirst(5)) {
                model.selectFile(index)
            } else if action.hasPrefix("jump."), let index = Int(action.dropFirst(5)) {
                model.activate(index, at: t)
                model.goTo(index, focus: false)
            } else if action.hasPrefix("copy.") {
                model.context(.copyHash, hash: String(action.dropFirst(5)))
            } else if action.hasPrefix("remove.") {
                model.setBranches(model.filter.branches.filter { $0 != String(action.dropFirst(7)) }, at: t)
            } else if action.hasPrefix("branch."),
                let index = model.graph.layout.rows.firstIndex(where: {
                    $0.node.refs.contains {
                        $0.name == String(action.dropFirst(7)) || $0.branch == String(action.dropFirst(7))
                    }
                })
            {
                model.goTo(index, focus: false)
            } else {
                return false
            }
        }
        return true
    }
    public func draw<L: ControlDrawing>(
        id: String = "graphs.git", nativeSearch: Bool = false, focused: String? = nil, hovered: String? = nil,
        renderBody: ((Rect, inout L) -> Void)? = nil, into list: inout L
    ) {
        guard let layout else { return }
        let b = layout.bounds
        let narrow = b.width < 640
        list.commands.append(.rounded(b, 8, .panel))
        list.commands.append(.roundedStroke(b, 8, 1, .line))
        UIControls.field(in: layout.search, state: focused == id + ".search" ? .focused : .normal, into: &list)
        list.commands.append(
            .icon(
                Rect(layout.search.x + 10, layout.search.y + (layout.search.height - 14) / 2, 14, 14), .search, .muted))
        if !nativeSearch {
            list.text(
                model.query.isEmpty ? "Message, author, hash" : model.query, layout.search.x + 32,
                layout.search.y + (layout.search.height - 18) / 2, max(0, layout.search.width - 96), size: 13,
                ink: model.query.isEmpty ? .muted : .text)
        }
        let search = ControlRegion<L.Action>(
            searchEditor() ?? layout.search, .choose, id + ".search",
            accessibility: .init(label: "Search commits", role: .combobox, hidden: nativeSearch))
        list.hits.append(search)
        let match =
            model.query.isEmpty
            ? "/"
            : model.matchPosition.map { "\($0+1) of \(model.matches.count)" }
                ?? (model.matches.isEmpty ? UIStrings.Status.noMatches : "\(model.matches.count) matches")
        list.commands.append(
            .rightText(
                Rect(
                    layout.search.x + layout.search.width - 90, layout.search.y + (layout.search.height - 14) / 2, 82,
                    14), match, 11, .muted, false))
        for button in layout.buttons {
            UIControls.button(
                button.title, in: button.rect, variant: button.pressed ? .primary : .secondary,
                state: focused == id + "." + button.value
                    ? .focused : (hovered == id + "." + button.value ? .hovered : .normal), action: .choose,
                value: id + "." + button.value, into: &list)
        }
        if layout.compare.height > 0 {
            list.fill(layout.compare, .selected)
            list.text(
                panelTitle, layout.compare.x + 12, layout.compare.y + 8, max(0, layout.compare.width - 124), size: 12,
                mono: true)
            UIControls.button(
                "Exit compare",
                in: Rect(layout.compare.x + max(0, layout.compare.width - 112), layout.compare.y + 6, 104, 28),
                variant: .ghost, action: .choose, value: id + ".exitCompare", into: &list)
        }
        model.graph.draw(
            id: id, label: "Commit history", in: layout.graph, emphasis: { $0.node.refs.contains { $0.kind == .head } },
            rowLabel: { r in
                (rows[r.node.hash]?.label ?? r.node.subject) + (model.range.contains(r.index) ? ", In range" : "")
            },
            header: { rect, out in
                out.fill(rect, .raised)
                let gw = model.graph.gutterWidth
                if model.graph.layout.laneCount > (narrow ? 7 : 13) {
                    UIControls.button(
                        model.allLanes ? "−" : "+\(model.graph.layout.laneCount-model.graph.maxLanes)",
                        in: Rect(rect.x + 4, rect.y + 5, max(24, gw - 8), 22), variant: .ghost, action: .choose,
                        value: id + ".lanes",
                        accessibilityLabel: model.allLanes ? "Fold lanes" : "Show all graph lanes", into: &out)
                }
                out.text(
                    narrow ? "Commit" : "Description", rect.x + gw, rect.y + 9, max(0, rect.width - gw - 210), size: 11,
                    ink: .muted)
                if !narrow, layout.graph.width >= 760 {
                    out.text("Author", rect.x + rect.width - 346, rect.y + 9, 142, size: 11, ink: .muted)
                }
                if !narrow {
                    out.text("Date", rect.x + rect.width - 196, rect.y + 9, 100, size: 11, ink: .muted)
                    out.text("Commit", rect.x + rect.width - 88, rect.y + 9, 80, size: 11, ink: .muted)
                }
            },
            renderRow: { row, state, rect, out in
                let c = row.node
                let text = rows[c.hash]
                let showAuthor = !narrow && layout.graph.width >= 760
                let authorWidth = showAuthor ? 150.0 : 0
                let tail = narrow ? 0 : 196 + authorWidth
                let mainWidth = max(0, rect.width - tail - 8)
                let allChips = text?.chips ?? []
                let chips = Array(allChips.prefix(narrow ? 2 : 3))
                let more = max(0, allChips.count - chips.count)
                let chipWidth = chips.reduce(0) { $0 + $1.width + 4 } + (more > 0 ? 30 : 0)
                if model.range.contains(row.index), !state.selected { out.fill(rect, .accent.opacity(0.09)) }
                var x = rect.x
                for chip in chips where x < rect.x + mainWidth {
                    let width = min(chip.width, max(0, rect.x + mainWidth - x))
                    if width > 8 {
                        Self.drawChip(
                            chip, in: Rect(x, rect.y + (narrow ? 5 : (rect.height - 20) / 2), width, 20), into: &out)
                    }
                    x += width + 4
                }
                if more > 0, x < rect.x + mainWidth {
                    UIControls.badge(
                        "+\(more)",
                        in: Rect(
                            x, rect.y + (narrow ? 5 : (rect.height - 20) / 2), min(26, max(0, rect.x + mainWidth - x)),
                            20), into: &out)
                }
                let subjectX = rect.x + min(mainWidth, chipWidth)
                let firstY = rect.y + (narrow ? 5 : (rect.height - 18) / 2)
                if model.matchSet.contains(row.index) {
                    out.commands.append(.rounded(Rect(rect.x, rect.y + 4, 3, max(0, rect.height - 8)), 1.5, .warning))
                }
                out.commands.append(
                    .styledText(
                        Rect(subjectX, firstY, max(0, mainWidth - (subjectX - rect.x)), 18),
                        Self.marked(c.subject, query: model.query, ink: row.parents.count > 1 ? .muted : .text), 13,
                        false))
                if narrow {
                    UIAvatar.draw(
                        .init(c.author.name), id: id + ".avatar." + c.hash, in: Rect(rect.x, rect.y + 28, 16, 16),
                        into: &out)
                    out.text(
                        c.author.name + " · " + (text?.when ?? "") + " · " + c.shortHash, rect.x + 22, rect.y + 28,
                        max(0, rect.width - 34), size: 11, ink: .muted)
                } else {
                    if showAuthor {
                        let x = rect.x + rect.width - 196 - authorWidth
                        UIAvatar.draw(
                            .init(c.author.name), id: id + ".avatar." + c.hash,
                            in: Rect(x, rect.y + (rect.height - 20) / 2, 20, 20), into: &out)
                        out.commands.append(
                            .styledText(
                                Rect(x + 26, rect.y + (rect.height - 18) / 2, 116, 18),
                                Self.marked(c.author.name, query: model.query, ink: .muted), 12, false))
                    }
                    out.text(
                        text?.when ?? "", rect.x + rect.width - 196, rect.y + (rect.height - 18) / 2, 100, size: 12,
                        ink: .muted)
                    UIControls.button(
                        model.copiedHash == c.hash ? UIStrings.Status.copied : c.shortHash,
                        in: Rect(rect.x + rect.width - 88, rect.y, 88, rect.height), variant: .ghost, action: .choose,
                        value: id + ".copy." + c.hash, accessibilityLabel: "Copy hash " + c.hash, into: &out)
                }
            }, into: &list)
        if model.graph.layout.rows.isEmpty {
            list.commands.append(
                .centerText(
                    layout.graph, model.commits.isEmpty ? "No commits" : "No commits match these filters", 13, .muted,
                    false))
            if !model.commits.isEmpty {
                UIControls.button(
                    "Clear filters",
                    in: Rect(layout.graph.x + max(0, (layout.graph.width - 120) / 2), layout.graph.y + 260, 120, 32),
                    action: .choose, value: id + ".clearFilters", into: &list)
            }
        }
        if layout.details.width > 0 {
            drawDetails(id: id, in: layout.details, focused: focused, renderBody: renderBody, into: &list)
        }
    }
    public func drawDetails<L: ControlDrawing>(
        id: String = "graphs.git", in bounds: Rect, focused: String? = nil,
        renderBody: ((Rect, inout L) -> Void)? = nil, into list: inout L
    ) {
        list.fill(bounds, .panel)
        list.commands.append(.roundedStroke(bounds, 8, 1, .line))
        list.text(panelTitle, bounds.x + 12, bounds.y + 12, max(0, bounds.width - 52), size: 12, mono: true)
        UIControls.button(
            "", in: Rect(bounds.x + bounds.width - 36, bounds.y + 4, 32, 32), variant: .ghost, icon: .close,
            action: .choose, value: id + ".close", accessibilityLabel: "Close details", into: &list)
        let viewport = Rect(bounds.x + 12, bounds.y + 40, max(0, bounds.width - 24), max(0, bounds.height - 40))
        let x = viewport.x
        let w = viewport.width
        let bodyHitStart = list.hits.count
        list.commands.append(.clip(viewport))
        var y = viewport.y + 12 - detailOffset
        func link(_ index: Int) {
            guard model.graph.layout.rows.indices.contains(index) else {
                list.text("Not loaded (shallow history)", x, y, w, size: 12, ink: .muted)
                y += 32
                return
            }
            let c = model.graph.layout.rows[index].node
            UIControls.button(
                c.shortHash + " " + c.subject, in: Rect(x, y, w, 32), variant: .ghost, action: .choose,
                value: id + ".jump.\(index)", into: &list)
            y += 32
        }
        if let compare = model.effectiveComparison {
            list.text("\(model.range.count) commits · RANGE", x, y, w, size: 12, ink: .muted)
            y += 24
            link(compare.newer)
            link(compare.older)
            y += 16
        } else if model.selectedRow >= 0 {
            let row = model.graph.layout.rows[model.selectedRow]
            let c = row.node
            for line in detailLines {
                list.text(line, x, y, w, size: 16)
                y += 22
            }
            y += 8
            list.text(c.author.name, x, y, w, size: 13)
            y += 20
            list.text(rows[c.hash]?.absolute ?? "Unknown date", x, y, w, size: 11, ink: .muted)
            y += 20
            UIControls.button(
                c.shortHash + " · Copy hash", in: Rect(x, y, w, 30), variant: .ghost, action: .choose,
                value: id + ".copy." + c.hash, into: &list)
            y += 38
            if let renderBody, let height = bodyHeightOverride, height.isFinite, height > 0 {
                renderBody(Rect(x, y, w, height), &list)
                y += height + 16
            } else {
                for line in detailBody {
                    list.text(line, x, y, w, size: 13, ink: .muted)
                    y += 18
                }
                if !detailBody.isEmpty { y += 16 }
            }
            if !row.parents.isEmpty {
                list.text(row.parents.count > 1 ? "PARENTS · MERGE" : "PARENTS", x, y, w, size: 11, ink: .muted)
                y += 22
                for parent in row.parents { link(parent) }
                y += 12
            }
            if !row.children.isEmpty {
                list.text("CHILDREN", x, y, w, size: 11, ink: .muted)
                y += 22
                for child in row.children.prefix(6) { link(child) }
                y += 12
            }
        }
        list.text("FILES CHANGED", x, y, w, size: 11, ink: .muted)
        y += 24
        switch model.loadState {
        case .idle: break
        case .loading:
            list.commands.append(
                .rotatedIcon(Rect(x, y, 13, 13), .spinner, .muted, model.reducedMotion ? 0 : model.lastTime * 5))
            list.text("Loading changes…", x + 20, y, w - 20, size: 13, ink: .muted)
        case .failed:
            list.text("Couldn’t load the changes", x, y, w, size: 13, ink: .danger)
            y += 26
            UIControls.button(
                UIStrings.Action.retry, in: Rect(x, y, min(w, 80), 30), action: .choose, value: id + ".retry",
                into: &list)
        case .loaded(let files):
            if files.isEmpty { list.text("No file changes", x, y, w, size: 13, ink: .muted) }
            for (index, file) in files.enumerated() {
                let title = (file.status == .renamed ? (file.oldPath ?? "") + " → " : "") + file.path
                UIControls.button(
                    file.status.rawValue.prefix(1).uppercased() + " " + title, in: Rect(x, y, w, coarse ? 44 : 32),
                    variant: index == model.pickedFile ? .primary : .ghost, action: .choose,
                    value: id + ".file.\(index)", accessibilityLabel: file.status.rawValue + " " + title, into: &list)
                y += coarse ? 44 : 32
            }
            if let diff {
                y += 8
                diff.draw(
                    id: id + ".diff", in: Rect(x, y, w, diff.preferredHeight(width: w)), visible: viewport,
                    at: model.lastTime, focused: focused, reducedMotion: model.reducedMotion, into: &list)
            }
        }
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: bodyHitStart, to: viewport, into: &list)
    }
}
