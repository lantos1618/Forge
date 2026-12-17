import Foundation

#if canImport(CoreText)
    import CoreText
#endif

/// OneShot UI 0.13.0 Diff, src/lib/code.tsx at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Preparation computes the bounded
/// LCS, syntax and text widths once. The outer page owns vertical scrolling.
public struct UIDiff: Sendable {
    public enum Mode: String, CaseIterable, Sendable { case unified, split }
    public enum Pane: String, Sendable { case unified, before, after }
    public enum Key: Sendable { case previous, next, home, end }
    public enum Kind: String, Sendable { case equal, added, removed, hunk, blank }
    public enum Feedback: Equatable, Sendable { case idle, copied, failed }
    public enum Language: String, Sendable {
        case ts, js, py, sh, json
        public static func infer(filename: String?) -> Self? {
            guard let filename, let dot = filename.lastIndex(of: ".") else { return nil }
            switch filename[filename.index(after: dot)...].lowercased() {
            case "ts", "tsx", "typescript": return .ts
            case "js", "jsx", "javascript", "mjs", "cjs": return .js
            case "py", "python": return .py
            case "sh", "bash", "shell", "zsh", "console", "shell-session": return .sh
            case "json", "jsonc", "json5": return .json
            default: return nil
            }
        }
    }
    public struct Row: Equatable, Sendable {
        public let text: String
        public let kind: Kind
        public let beforeLine, afterLine: Int?
        public var number: Int? { kind == .removed ? beforeLine : afterLine }
    }
    public struct Pair: Equatable, Sendable { public let before, after: Row }
    public struct Layout: Sendable {
        public let bounds, header, title, stats, modes, copy: Rect
        public let mode: Mode
        public let panes: [PaneGeometry]
    }
    public struct PaneGeometry: Sendable {
        public let pane: Pane
        public let rect: Rect
        public let maximumScroll: Double
    }
    /// Called once for each whole side, not during drawing; preserves lexical
    /// context between lines. Invalid run payloads fall back to exact plain text.
    public typealias Highlighter = ([String], Language?) -> [[StyledTextRun]]
    private struct PreparedRow: Sendable {
        let row: Row
        let runs: [StyledTextRun]
        let width: Double
    }
    public static let lineHeight = 19.8
    public static let maximumLCSCells = 4_000_000
    public private(set) var before, after: String
    public private(set) var filename, hunk: String?
    public private(set) var language: Language?
    public private(set) var selectedMode: Mode
    private(set) var rows: [Row] = []
    private(set) var pairs: [Pair] = []
    public private(set) var additions = 0, deletions = 0
    private(set) var changedAt: Double?
    private(set) var feedbackDeadline: Double?
    private(set) var offsets: [Pane: Double] = [:]
    private var prepared: [Pane: [PreparedRow]] = [:]
    private var widths: [Pane: Double] = [:]
    private var accessibilityText: [Pane: String] = [:]
    private var copyFeedback: Feedback = .idle
    private var copyStartedAt: Double?

    public init(
        before: String, after: String, filename: String? = nil, language: Language? = nil,
        hunk: String? = nil, defaultMode: Mode = .unified, highlight: Highlighter? = nil
    ) {
        self.before = before
        self.after = after
        self.filename = filename
        self.hunk = hunk
        self.language = language ?? (filename == nil ? .ts : Language.infer(filename: filename))
        selectedMode = defaultMode
        prepare(highlight: highlight)
    }

    /// Matches source codeLines exactly: one trailing LF is removed, empty text
    /// has zero lines, CR bytes and further trailing blank lines are retained.
    public static func lines(of text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var scalars = text.unicodeScalars
        if scalars.last?.value == 10 { scalars.removeLast() }
        return String(scalars).components(separatedBy: "\n")
    }

    /// Deletion-first LCS, common prefix/suffix trimming and the source's bounded
    /// changed-middle fallback. UTF16 identity avoids Swift's canonical equality
    /// equating differently encoded source text.
    public static func lineDiff(before: [String], after: [String], maxCells: Int = maximumLCSCells) -> [Row] {
        var ids: [[UInt16]: Int] = [:]
        func identity(_ text: String) -> Int {
            let key = Array(text.utf16)
            if let id = ids[key] { return id }
            let id = ids.count
            ids[key] = id
            return id
        }
        var result: [Row] = []
        UISequenceDiff.forEachEdit(
            before: before.map(identity), after: after.map(identity), maxCells: maxCells, order: .removalsFirst
        ) {
            switch $0 {
            case .equal(let i, let j):
                result.append(.init(text: after[j], kind: .equal, beforeLine: i + 1, afterLine: j + 1))
            case .remove(let i):
                result.append(.init(text: before[i], kind: .removed, beforeLine: i + 1, afterLine: nil))
            case .add(let j):
                result.append(.init(text: after[j], kind: .added, beforeLine: nil, afterLine: j + 1))
            }
        }
        return result
    }

    private static func range(_ count: Int) -> String { "\(count>0 ? 1:0),\(count)" }
    private mutating func prepare(highlight: Highlighter?) {
        let a = Self.lines(of: before)
        let b = Self.lines(of: after)
        rows = Self.lineDiff(before: a, after: b)
        additions = rows.filter { $0.kind == .added }.count
        deletions = rows.filter { $0.kind == .removed }.count
        pairs = []
        let blank = Row(text: "", kind: .blank, beforeLine: nil, afterLine: nil)
        var index = 0
        while index < rows.count {
            if rows[index].kind == .equal {
                pairs.append(Pair(before: rows[index], after: rows[index]))
                index += 1
                continue
            }
            var del: [Row] = []
            var add: [Row] = []
            while index < rows.count && rows[index].kind == .removed {
                del.append(rows[index])
                index += 1
            }
            while index < rows.count && rows[index].kind == .added {
                add.append(rows[index])
                index += 1
            }
            for i in 0..<max(del.count, add.count) {
                pairs.append(Pair(before: i < del.count ? del[i] : blank, after: i < add.count ? add[i] : blank))
            }
        }
        let rawA = highlight?(a, language) ?? []
        let rawB = highlight?(b, language) ?? []
        func runs(_ line: Int?, side: [String], highlighted: [[StyledTextRun]]) -> [StyledTextRun]? {
            guard let line, line > 0, line <= side.count else { return nil }
            let text = side[line - 1]
            guard text.utf16.count <= 2000, line <= highlighted.count,
                highlighted[line - 1].flatMap({ $0.text.utf16 }).elementsEqual(text.utf16)
            else { return [StyledTextRun(text, .text)] }
            return highlighted[line - 1]
        }
        func row(_ value: Row, side: Pane) -> PreparedRow {
            let tokens: [StyledTextRun]
            if value.kind == .hunk {
                tokens = [StyledTextRun(value.text, .muted)]
            } else if value.kind == .blank {
                tokens = []
            } else if side == .before || value.kind == .removed {
                tokens = runs(value.beforeLine, side: a, highlighted: rawA) ?? []
            } else {
                tokens = runs(value.afterLine, side: b, highlighted: rawB) ?? []
            }
            return PreparedRow(row: value, runs: tokens, width: Self.measure(tokens))
        }
        let unifiedHead = Row(
            text: "@@ -\(Self.range(a.count)) +\(Self.range(b.count)) @@"
                + (hunk.map { $0.isEmpty ? "" : " " + $0 } ?? ""), kind: .hunk, beforeLine: nil, afterLine: nil)
        let oldHead = Row(text: "@@ -\(Self.range(a.count)) @@", kind: .hunk, beforeLine: nil, afterLine: nil)
        let newHead = Row(text: "@@ +\(Self.range(b.count)) @@", kind: .hunk, beforeLine: nil, afterLine: nil)
        prepared = [
            .unified: ([unifiedHead] + rows).map { row($0, side: .unified) },
            .before: ([oldHead] + pairs.map(\.before)).map { row($0, side: .before) },
            .after: ([newHead] + pairs.map(\.after)).map { row($0, side: .after) },
        ]
        widths = prepared.mapValues { ($0.map(\.width).max() ?? 0) + 58 }
        accessibilityText = Dictionary(
            uniqueKeysWithValues: prepared.map { pane, values in
                let label =
                    pane == .unified ? "Changes to \(filename ?? "the file")" : (pane == .before ? "Before" : "After")
                let content = values.map { value in
                    let row = value.row
                    let prefix = row.kind == .added ? "Added, " : (row.kind == .removed ? "Removed, " : "")
                    return prefix + row.text
                }.joined(separator: "\n")
                return (pane, label + "\n" + content)
            })
    }

    private static func measure(_ runs: [StyledTextRun]) -> Double {
        #if canImport(CoreText)
            return ceil(
                CTLineGetTypographicBounds(
                    CTLineCreateWithAttributedString(TextTypography.attributed(runs, size: 12, mono: true)), nil, nil,
                    nil))
        #else
            return Double(runs.reduce(0) { $0 + $1.text.count }) * 7.8
        #endif
    }

    public mutating func update(
        before: String, after: String, filename: String? = nil, language: Language? = nil,
        hunk: String? = nil, highlight: Highlighter? = nil
    ) {
        self.before = before
        self.after = after
        self.filename = filename
        self.hunk = hunk
        self.language = language ?? (filename == nil ? .ts : Language.infer(filename: filename))
        offsets = [:]
        changedAt = nil
        resetFeedback()
        prepare(highlight: highlight)
    }
    public func mode(forWidth width: Double) -> Mode { width > 0 && width < 560 ? .unified : selectedMode }
    public var maximumHeight: Double { 60 + Double(max(rows.count + 1, pairs.count + 1)) * Self.lineHeight }
    public func preferredHeight(width: Double) -> Double {
        60 + Double(mode(forWidth: width) == .unified ? rows.count + 1 : pairs.count + 1) * Self.lineHeight
    }
    @discardableResult public mutating func select(_ mode: Mode, at time: Double) -> Bool {
        guard selectedMode != mode else { return false }
        selectedMode = mode
        changedAt = time.isFinite ? time : nil
        return true
    }
    @discardableResult public mutating func moveMode(_ key: Key, at time: Double) -> Bool {
        switch key {
        case .home: return select(.unified, at: time)
        case .end: return select(.split, at: time)
        case .previous, .next: return select(selectedMode == .unified ? .split : .unified, at: time)
        }
    }
    public func transition(at time: Double, reducedMotion: Bool = false) -> Double {
        guard !reducedMotion, time.isFinite, let changedAt, time >= changedAt else { return 1 }
        return min(1, max(0, (time - changedAt) / 0.2))
    }
    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard !reducedMotion, time.isFinite, let changedAt else { return false }
        return time >= changedAt && time < changedAt + 0.2
    }
    private mutating func resetFeedback() {
        copyFeedback = .idle
        copyStartedAt = nil
        feedbackDeadline = nil
    }
    @discardableResult public mutating func copy(at time: Double, using write: (String) -> Bool) -> Bool {
        let result = write(after)
        resetFeedback()
        if time.isFinite {
            copyFeedback = result ? .copied : .failed
            copyStartedAt = time
            feedbackDeadline = time + 1.5
        }
        return result
    }
    public func feedback(at time: Double) -> Feedback {
        guard time.isFinite, let start = copyStartedAt, let end = feedbackDeadline, time >= start, time < end else {
            return .idle
        }
        return copyFeedback
    }
    public func layout(in rect: Rect) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            let zero = Rect(0, 0, 0, 0)
            return Layout(
                bounds: zero, header: zero, title: zero, stats: zero, modes: zero, copy: zero, mode: .unified, panes: []
            )
        }
        let mode = mode(forWidth: rect.width)
        let header = Rect(rect.x, rect.y, rect.width, min(40, rect.height))
        let copy = Rect(rect.x + max(0, rect.width - 36), rect.y + 6, min(28, rect.width), min(28, header.height))
        let modes = Rect(copy.x - 154, rect.y + 4, rect.width >= 560 ? 148 : 0, 32)
        let toolsX = modes.width > 0 ? modes.x : copy.x
        let statsWidth = min(72, max(0, toolsX - rect.x - 14))
        let stats = Rect(max(rect.x + 4, toolsX - statsWidth - 6), rect.y + 10, statsWidth, 20)
        let title = Rect(rect.x + 10, rect.y + 10, max(0, stats.x - rect.x - 18), 20)
        let body = Rect(rect.x, rect.y + header.height, rect.width, max(0, rect.height - header.height))
        func pane(_ name: Pane, _ frame: Rect) -> PaneGeometry {
            PaneGeometry(pane: name, rect: frame, maximumScroll: max(0, (widths[name] ?? 0) - frame.width))
        }
        let panes: [PaneGeometry] =
            mode == .unified
            ? [pane(.unified, body)]
            : [
                pane(.before, Rect(body.x, body.y, body.width / 2, body.height)),
                pane(.after, Rect(body.x + body.width / 2, body.y, body.width / 2, body.height)),
            ]
        return Layout(
            bounds: rect, header: header, title: title, stats: stats, modes: modes, copy: copy, mode: mode, panes: panes
        )
    }
    @discardableResult public mutating func scrollCode(by delta: Double, in rect: Rect, pane: Pane) -> Bool {
        guard let geometry = layout(in: rect).panes.first(where: { $0.pane == pane }) else { return false }
        let offset = UIScrollTransfer(delta: delta, offset: offsets[pane] ?? 0, maximum: geometry.maximumScroll).offset
        let changed = offset != (offsets[pane] ?? 0)
        offsets[pane] = offset
        return changed
    }

    /// Pass the outer page viewport to avoid emitting commands for hidden rows.
    /// Each pane has horizontal overflow only; no wheel-y handling is provided.
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, visible: Rect? = nil, at time: Double = 0,
        focused: String? = nil, reducedMotion: Bool = false, into list: inout L
    ) {
        let hitStart = list.hits.count
        let layout = layout(in: rect)
        let viewport = (visible ?? rect).clipped(to: layout.bounds)
        guard viewport.width > 0, viewport.height > 0 else { return }
        list.commands.append(.clipRounded(layout.bounds, 8))
        list.fill(layout.bounds, .panel)
        if layout.header.clipped(to: viewport).height > 0 {
            list.fill(layout.header, .raised.opacity(0.6))
            list.commands.append(.line(rect.x, rect.y + 40, rect.x + rect.width, rect.y + 40, 0.5, .line))
            if layout.title.width > 0 {
                list.commands.append(.icon(Rect(layout.title.x, layout.title.y + 2, 13, 13), .artifact, .muted))
                list.text(
                    filename ?? "changes", layout.title.x + 19, layout.title.y, max(0, layout.title.width - 19),
                    size: 12)
            }
            list.commands.append(
                .styledText(
                    layout.stats, [StyledTextRun("+\(additions)", .success), StyledTextRun(" −\(deletions)", .danger)],
                    11, true))
            if layout.modes.width > 0 {
                let values = [id + ".mode.unified", id + ".mode.split"]
                let first = list.hits.count
                UIControls.segments(
                    ["Unified", "Split"], selected: selectedMode == .unified ? 0 : 1, in: layout.modes,
                    values: values, focused: values.firstIndex(of: focused ?? ""), into: &list)
                for i in first..<list.hits.count {
                    list.hits[i].accessibility.role = .radio
                    list.hits[i].accessibility.checked = list.hits[i].value == id + ".mode." + selectedMode.rawValue
                    list.hits[i].accessibility.help =
                        "Diff view. Left and Right switch views; Home selects Unified; End selects Split."
                }
            }
            let state = feedback(at: time)
            let label =
                state == .copied
                ? "Copied new version" : (state == .failed ? "Couldn’t copy new version" : "Copy new version")
            UIControls.button(
                "", in: layout.copy, variant: .ghost, state: focused == id + ".copy" ? .focused : .normal,
                icon: state == .copied ? .check : (state == .failed ? .warning : .copy),
                action: .choose, value: id + ".copy", accessibilityLabel: label, into: &list)
            if let i = list.hits.indices.last, list.hits[i].value == id + ".copy", state == .failed {
                list.hits[i].accessibility.help = "The clipboard write failed. Activate Copy to retry."
            }
        }
        let alpha = transition(at: time, reducedMotion: reducedMotion)
        for geometry in layout.panes {
            drawPane(geometry, id: id, visible: viewport, alpha: alpha, focused: focused, into: &list)
        }
        if layout.mode == .split {
            list.commands.append(
                .line(rect.x + rect.width / 2, rect.y + 40, rect.x + rect.width / 2, rect.y + rect.height, 0.5, .line))
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(rect.inset(0.5), 8, 1, .line))
        // Partially visible headers must never leave offscreen targets focusable.
        for i in list.hits.indices.reversed() where i >= hitStart {
            list.hits[i].rect = list.hits[i].rect.clipped(to: viewport)
            if list.hits[i].rect.width <= 0 || list.hits[i].rect.height <= 0 { list.hits.remove(at: i) }
        }
    }

    private func drawPane<L: ControlDrawing>(
        _ geometry: PaneGeometry, id: String, visible: Rect, alpha: Double,
        focused: String?, into list: inout L
    ) {
        let rect = geometry.rect
        let viewport = rect.clipped(to: visible)
        let rows = prepared[geometry.pane] ?? []
        guard viewport.width > 0, viewport.height > 0 else { return }
        let offset = min(geometry.maximumScroll, max(0, offsets[geometry.pane] ?? 0))
        let contentY = rect.y + 10
        let lineHeight = Self.lineHeight
        let first = min(rows.count, max(0, Int(floor((viewport.y - contentY) / lineHeight))))
        let end = min(rows.count, max(first, Int(ceil((viewport.y + viewport.height - contentY) / lineHeight))))
        list.commands.append(.clip(viewport))
        if first < end {
            for i in first..<end {
                let value = rows[i]
                let row = value.row
                let y = contentY + Double(i) * lineHeight
                let frame = Rect(rect.x, y, rect.width, lineHeight)
                let ink: Ink
                switch row.kind {
                case .added:
                    list.fill(frame, .success.opacity(0.11 * alpha))
                    ink = .success
                case .removed:
                    list.fill(frame, .danger.opacity(0.10 * alpha))
                    ink = .danger
                case .hunk:
                    list.fill(frame, .raised.opacity(alpha))
                    ink = .muted
                case .blank:
                    list.fill(frame, .raised.opacity(0.6 * alpha))
                    ink = .muted
                case .equal: ink = .muted
                }
                let number =
                    geometry.pane == .before ? row.beforeLine : (geometry.pane == .after ? row.afterLine : row.number)
                if let number {
                    list.commands.append(
                        .rightText(
                            Rect(rect.x - offset + 2, y, 28, lineHeight), String(number), 12, .muted.opacity(alpha),
                            true))
                }
                if row.kind == .added || row.kind == .removed {
                    list.text(
                        row.kind == .added ? "+" : "−", rect.x - offset + 34, y, 10, size: 12, ink: ink.opacity(alpha),
                        mono: true)
                }
                list.commands.append(
                    .styledText(
                        Rect(rect.x - offset + 46, y, max(value.width, rect.width - 58), lineHeight),
                        alpha == 1
                            ? value.runs
                            : value.runs.map { StyledTextRun($0.text, $0.ink.opacity(alpha), style: $0.style) }, 12,
                        true))
            }
        }
        let key = id + ".pane." + geometry.pane.rawValue
        let content = accessibilityText[geometry.pane] ?? ""
        var region = ControlRegion<L.Action>(
            viewport, .choose, key,
            accessibility: .init(label: content, role: geometry.maximumScroll > 0 ? .group : .staticText))
        if geometry.maximumScroll > 0 {
            region.accessibility.help =
                "Scroll horizontally to read the code. Left and Right pan; Home and End jump. Vertical scrolling moves the page."
            let width = max(16, rect.width * rect.width / (rect.width + geometry.maximumScroll))
            list.commands.append(
                .rounded(
                    Rect(
                        rect.x + (rect.width - width) * offset / geometry.maximumScroll, rect.y + rect.height - 3,
                        width, 2), 1, .muted.opacity(0.45)))
            if focused == key { UIControls.focus(rect.inset(2), state: .focused, into: &list) }
        }
        list.hits.append(region)
        list.commands.append(.unclip)
    }
}
