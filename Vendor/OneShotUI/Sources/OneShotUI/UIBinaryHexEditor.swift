import Foundation

/// Reusable overwrite-only HexEditor from binary.tsx83a885a. Original bytes are
/// immutable; native fields, clipboard/menu/capture/focus are typed host effects.
public struct UIBinaryHexEditor: Sendable {
    public enum Pane: String, Sendable { case hex, text }
    public enum Coloring: String, Sendable, CaseIterable { case `class`, section, none }
    public enum Offsets: String, Sendable { case offset, virtualAddress }
    public enum Inspector: String, Sendable { case auto, side, bottom, none }
    public enum SearchMode: String, Sendable { case hex, text }
    public struct Edit: Sendable, Equatable { public let offset: Int, before, after: UInt8 }
    public struct CopyRequest: Sendable, Equatable {
        public let generation: UInt64, text: String, byteCount: Int, truncated: Bool
    }
    public enum Command: Sendable, Equatable {
        case copy(UIBinaryAlgorithms.CopyFormat)
        case selectAll
        case selectFromCursor(Int)
        case selectSection(Int)
        case goToU32, undo, redo, revert, find, goTo
    }
    public struct MenuItem: Sendable, Equatable {
        public let id, title: String, command: Command, enabled, destructive: Bool
    }
    public struct Menu: Sendable, Equatable { public let generation: UInt64, anchor: Rect, items: [MenuItem] }
    public struct FieldDescriptor: Sendable, Equatable {
        public let id, label, value, placeholder: String, frame: Rect, invalid: Bool, generation: UInt64
        public var fontSize: Double { frame.height >= 36 ? 16 : 12 }
        public var contentFrame: Rect {
            Rect(frame.x + 8, frame.y + (frame.height - fontSize * 1.6) / 2, max(0, frame.width - 16), fontSize * 1.6)
        }
    }
    public enum Effect: Sendable, Equatable {
        case prepareFixture(generation: UInt64, megabytes: Double)
        case cancelFixture(generation: UInt64)
        case focus(id: String, selectAll: Bool)
        case capturePointer(Bool)
        case clipboardWrite(CopyRequest)
        case contextMenu(Menu)
        case announcement(String)
        case change([Edit])
        case cursorChange(Int)
        case selectionChange(UIByteRange?)
        case offsetsChange(Offsets)
    }
    public struct Cell: Sendable {
        public let offset: Int, byte: UInt8, hex, text: String, kind: UIBinaryAlgorithms.ByteClass, edited: Bool
    }
    public struct Row: Sendable { public let index: Int, label: String, cells: [Cell], version: UInt64 }
    public struct Layout: Sendable {
        public let bounds, toolbar, grid, rows, inspector, status, search, goTo: Rect, contentWidth, gutter, ch,
            rowHeight, viewHeight, maximumTop, physicalExtent, scrollRatio: Double
        public let inspectorSide, inspectorShown, showText: Bool
    }
    public static let maximumUndo = 10_000, maximumCopy = 4 * 1024 * 1024, maximumPhysicalScroll = 8_000_000.0
    public internal(set) var buffer: UIBinaryBuffer, sections: [UIBinarySection], cursor: Int, selection: UIByteRange?,
        offsets: Offsets, pane = Pane.hex
    var nibble = 0
    public internal(set) var littleEndian = true, readOnly: Bool, coloring: Coloring, bytesPerRow: Int,
        inspector: Inspector
    var lastTime = 0.0, visible = false, reducedMotion = false, coarse = false, focused = false, disposed = false,
        generation: UInt64 = 1, revision: UInt64 = 0, logicalTop = 0.0, horizontal = 0.0
    var patch: [Int: UInt8] = [:], rowVersions: [Int: UInt64] = [:], preparedRows: [Row] = [], layout: Layout?
    public internal(set) var fields: [FieldDescriptor] = []
    var query = "", searchMode = SearchMode.hex, matches: [Int] = [], matchLength = 0, matchIndex = -1,
        badQuery = false, goToText = "", goToBad = false, copyNote: String?, menu: Menu?
    public var nextDeadline: Double? { [searchAt, copyNoteAt].compactMap { $0 }.min() }
    public var isAnimating: Bool { false }
    public var isCapturing: Bool { dragAnchor != nil || scrollbarDrag != nil }
    public var edits: [Edit] {
        patch.keys.sorted().map { .init(offset: $0, before: buffer.byte(at: $0)!, after: patch[$0]!) }
    }
    public var canUndo: Bool { !undoStack.isEmpty && !readOnly }
    public var canRedo: Bool { !redoStack.isEmpty && !readOnly }
    public var showText: Bool { textOverride ?? ((layout?.bounds.width ?? 0) >= 480) }
    public var inspectorOpen = false
    var scrollbarDrag: ScrollbarDrag?, readableViewport = Rect(0, 0, 0, 0)
    var ownCursor: Int, controlledCursor: Int?, ownSelection: UIByteRange?, selectionControlled: Bool,
        controlledOffsets: Offsets?, effects: [Effect] = [], undoStack: [[Edit]] = [], redoStack: [[Edit]] = [],
        rowSequence: UInt64 = 0, anchor = 0, searchAt: Double?, copyNoteAt: Double?, copySequence: UInt64 = 0,
        pendingCopy: CopyRequest?, menuSequence: UInt64 = 0, dragAnchor: Int?, textOverride: Bool?, gridHeight: Double,
        toolbarOn: Bool, prefix = "hex", rowCache: [Int: Row] = [:], rowCacheSignature = "", basePattern: [Int] = [],
        baseMatches: [Int] = [], searchedRevision: UInt64 = UInt64.max, inspectorRows: [(String, String)] = [],
        lastInspectorKey = "", statusText = "", matchLabel = ""
    public init(
        buffer: UIBinaryBuffer, sections: [UIBinarySection] = [], bytesPerRow: Int = 16, coloring: Coloring = .class,
        offsets: Offsets? = nil, defaultOffsets: Offsets = .offset, cursor: Int? = nil, defaultCursor: Int = 0,
        selection: UIByteRange? = nil, selectionControlled: Bool = false, defaultSelection: UIByteRange? = nil,
        readOnly: Bool = false, height: Double = 360, inspector: Inspector = .auto, toolbar: Bool = true
    ) {
        self.buffer = buffer
        self.sections = sections
        self.bytesPerRow = [8, 16, 32].contains(bytesPerRow) ? bytesPerRow : 16
        self.coloring = coloring
        controlledOffsets = offsets
        self.offsets = offsets ?? defaultOffsets
        controlledCursor = cursor
        ownCursor = defaultCursor
        self.cursor = min(max(0, cursor ?? defaultCursor), max(0, buffer.count - 1))
        self.selectionControlled = selectionControlled
        ownSelection = defaultSelection
        self.selection = (selectionControlled ? selection : defaultSelection)?.clipped(to: buffer.count)
        self.readOnly = readOnly
        gridHeight = height.isFinite ? min(4096, max(20, height)) : 360
        self.inspector = inspector
        toolbarOn = toolbar
        anchor = self.cursor
    }
    func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    public func byte(at offset: Int) -> UInt8? { patch[offset] ?? buffer.byte(at: offset) }
    public func getBytes(in range: UIByteRange? = nil) -> Data {
        let r = (range ?? .init(0, buffer.count)).clipped(to: buffer.count)
        var bytes = buffer.bytes(in: r)
        bytes.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt8.self)
            for (offset, value) in patch where r.contains(offset) { out[offset - r.start] = value }
        }
        return bytes
    }
    mutating func adoptGeneration(_ value: UInt64, at time: Double) {
        generation = value
        lastTime = time
        copySequence = value &* 1_000_000
        menuSequence = value &* 1_000_000
        pendingCopy = nil
        menu = nil
    }
    /// Replacing source clears sparse history and the old native request epoch,
    /// while preserving authored pane/search/endian/offset preferences.
    public mutating func replaceBuffer(_ buffer: UIBinaryBuffer, sections: [UIBinarySection]? = nil, at now: Double) {
        guard accepts(now) else { return }
        cancelPointer(at: now)
        lastTime = now
        self.buffer = buffer
        if let sections { self.sections = sections }
        patch = [:]
        rowVersions = [:]
        rowCache = [:]
        preparedRows = []
        undoStack = []
        redoStack = []
        revision &+= 1
        generation &+= 1
        copySequence &+= 1
        menuSequence &+= 1
        pendingCopy = nil
        menu = nil
        fields = []
        cursor = min(max(0, controlledCursor ?? ownCursor), max(0, buffer.count - 1))
        selection = selection?.clipped(to: buffer.count)
        basePattern = []
        baseMatches = []
        matches = []
        matchIndex = -1
        lastInspectorKey = ""
        searchAt = query.isEmpty ? nil : now + 0.16
        refreshInspector()
        refreshLabels()
    }
    public mutating func synchronize(
        cursor: Int?, selection: UIByteRange?, selectionControlled: Bool, offsets: Offsets? = nil, at now: Double
    ) {
        guard accepts(now) else { return }
        lastTime = now
        let previous = self.cursor
        controlledCursor = cursor
        self.cursor = min(max(0, cursor ?? ownCursor), max(0, buffer.count - 1))
        self.selectionControlled = selectionControlled
        self.selection = (selectionControlled ? selection : ownSelection)?.clipped(to: buffer.count)
        if let offsets {
            controlledOffsets = offsets
            self.offsets = offsets
        }
        if previous != self.cursor { reveal(self.cursor) }
    }
    mutating func cursorTo(_ next: Int) {
        let next = min(max(0, next), max(0, buffer.count - 1))
        if next != cursor {
            if controlledCursor == nil {
                ownCursor = next
                cursor = next
            }
            effects.append(.cursorChange(next))
        }
    }
    mutating func selectionTo(_ next: UIByteRange?) {
        let next = next?.clipped(to: buffer.count)
        guard next != selection else { return }
        if !selectionControlled {
            ownSelection = next
            selection = next
        }
        effects.append(.selectionChange(next))
    }
    public mutating func goTo(_ offset: Int, select: Int? = nil, extend: Bool = false, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        let next = min(max(0, offset), max(0, buffer.count - 1))
        if extend {
            selectionTo(.init(min(anchor, next), max(anchor, next) + 1))
        } else {
            anchor = next
            selectionTo(nil)
        }
        cursorTo(next)
        nibble = 0
        if let count = select, count > 0 { selectionTo(.init(next, next + min(count, buffer.count - next))) }
        reveal(next)
        refreshInspector()
    }
    public mutating func select(_ range: UIByteRange?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        selectionTo(range)
        if let range {
            anchor = range.start
            cursorTo(range.start)
            reveal(cursor)
        }
        refreshInspector()
    }
    mutating func write(_ operations: [Edit], reverse: Bool = false) {
        for edit in operations {
            let value = reverse ? edit.before : edit.after
            if value == buffer.byte(at: edit.offset) {
                patch.removeValue(forKey: edit.offset)
            } else {
                patch[edit.offset] = value
            }
            rowSequence &+= 1
            rowVersions[edit.offset / bytesPerRow] = rowSequence
            rowCache.removeValue(forKey: edit.offset / bytesPerRow)
        }
        revision &+= 1
        searchAt = lastTime + 0.16
        effects.append(.change(edits))
        refreshInspector()
    }
    @discardableResult public mutating func overwrite(_ values: [(offset: Int, value: UInt8)], at now: Double) -> Bool {
        guard accepts(now), !readOnly, values.allSatisfy({ $0.offset >= 0 && $0.offset < buffer.count }) else {
            return false
        }
        lastTime = now
        let edits = values.compactMap { value -> Edit? in
            let before = byte(at: value.offset)!
            return before == value.value ? nil : .init(offset: value.offset, before: before, after: value.value)
        }
        guard !edits.isEmpty else { return false }
        undoStack.append(edits)
        if undoStack.count > Self.maximumUndo { undoStack.removeFirst() }
        redoStack = []
        write(edits)
        return true
    }
    public mutating func undo(at now: Double) {
        guard accepts(now), canUndo, let group = undoStack.popLast() else { return }
        lastTime = now
        redoStack.append(group)
        write(Array(group.reversed()), reverse: true)
        goTo(group[0].offset, at: now)
    }
    public mutating func redo(at now: Double) {
        guard accepts(now), canRedo, let group = redoStack.popLast() else { return }
        lastTime = now
        undoStack.append(group)
        write(group)
        goTo(group.last!.offset, at: now)
    }
    public mutating func revert(at now: Double) {
        guard accepts(now), !readOnly, !patch.isEmpty else { return }
        lastTime = now
        let group = patch.keys.sorted().map { Edit(offset: $0, before: patch[$0]!, after: buffer.byte(at: $0)!) }
        undoStack.append(group)
        redoStack = []
        write(group)
    }
    public mutating func setQuery(_ text: String, mode: SearchMode? = nil, isComposing: Bool = false, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        query = text
        if let mode { searchMode = mode }
        searchAt = isComposing ? nil : now + 0.16
    }
    public mutating func searchNow(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        searchAt = nil
        searchedRevision = revision
        let p: [Int]? =
            query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : searchMode == .hex ? UIBinaryAlgorithms.parseHexPattern(query) : Array(query.utf8).map(Int.init)
        badQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && p == nil
        guard let p, !p.isEmpty else {
            matches = []
            matchLength = 0
            matchIndex = -1
            refreshLabels()
            return
        }
        if p != basePattern {
            basePattern = p
            baseMatches = UIBinaryAlgorithms.search(buffer, pattern: p)
        }
        var found = Set(baseMatches.filter { matchesPattern(p, at: $0) })
        for offset in patch.keys {
            let a = max(0, offset - p.count + 1)
            let z = min(offset, max(0, buffer.count - p.count))
            if a <= z { for o in a...z where matchesPattern(p, at: o) { found.insert(o) } }
        }
        matches = found.sorted()
        matchLength = p.count
        matchIndex = -1
        refreshLabels()
    }
    func matchesPattern(_ p: [Int], at offset: Int) -> Bool {
        guard offset >= 0, offset <= buffer.count - p.count else { return false }
        for i in p.indices where p[i] >= 0 { if byte(at: offset + i) != UInt8(p[i]) { return false } }
        return true
    }
    public mutating func jumpMatch(backward: Bool = false, at now: Double) {
        guard accepts(now) else { return }
        if searchAt != nil || searchedRevision != revision { searchNow(at: now) }
        guard !matches.isEmpty else { return }
        lastTime = now
        var i: Int
        if backward {
            i = (matches.firstIndex(where: { $0 >= cursor }) ?? matches.count) - 1
            if i < 0 { i = matches.count - 1 }
        } else {
            let target = cursor + (matchIndex >= 0 && matches[matchIndex] == cursor ? 1 : 0)
            i = matches.firstIndex(where: { $0 >= target }) ?? 0
        }
        matchIndex = i
        anchor = matches[i]
        selectionTo(.init(matches[i], min(buffer.count, matches[i] + matchLength)))
        cursorTo(matches[i])
        nibble = 0
        reveal(matches[i])
        effects.append(.announcement("\(i+1) of \(matches.count), 0x" + UIBinaryAlgorithms.hex(matches[i])))
        refreshLabels()
    }
    public mutating func copy(_ format: UIBinaryAlgorithms.CopyFormat = .hex, at now: Double) {
        guard accepts(now), copySequence < UInt64.max else { return }
        lastTime = now
        let r = (selection ?? .init(cursor, min(buffer.count, cursor + 1))).clipped(to: buffer.count)
        let count = min(r.count, Self.maximumCopy)
        copySequence += 1
        let request = CopyRequest(
            generation: copySequence,
            text: UIBinaryAlgorithms.format(getBytes(in: .init(r.start, r.start + count)), as: format),
            byteCount: count, truncated: count < r.count)
        pendingCopy = request
        effects.append(.clipboardWrite(request))
    }
    public mutating func acknowledgeCopy(_ generation: UInt64, success: Bool, at now: Double) {
        guard accepts(now), let request = pendingCopy, request.generation == generation else { return }
        lastTime = now
        pendingCopy = nil
        copyNote =
            success
            ? request.truncated
                ? "Copied the first " + UIBinaryAlgorithms.byteCount(request.byteCount) + " (truncated)"
                : "Copied " + UIBinaryAlgorithms.byteCount(request.byteCount) : UIStrings.Status.copyFailed
        copyNoteAt = now + 1.5
        effects.append(.announcement(copyNote!))
    }
    public mutating func setGoToText(_ text: String, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        goToText = text
        goToBad = false
    }
    @discardableResult public mutating func commitGoTo(at now: Double) -> Bool {
        guard accepts(now) else { return false }
        guard
            let offset = UIBinaryAlgorithms.parseOffset(
                goToText, size: buffer.count, cursor: cursor, sections: sections)
        else {
            lastTime = now
            goToBad = true
            effects.append(.announcement("Not an offset or address in this file"))
            return false
        }
        goTo(offset, at: now)
        effects.append(.focus(id: prefix + ".grid", selectAll: false))
        return true
    }
    public mutating func focus(_ value: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        focused = value == prefix + ".grid"
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible { cancelPointer(at: now) }
        if let deadline = searchAt, now >= deadline { searchNow(at: now) }
        if let deadline = copyNoteAt, now >= deadline {
            copyNoteAt = nil
            copyNote = nil
        }
        refreshLabels()
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        cancelPointer(at: now)
        lastTime = now
        disposed = true
        generation &+= 1
        searchAt = nil
        copyNoteAt = nil
        pendingCopy = nil
        menu = nil
        fields = []
        effects = []
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    mutating func refreshLabels() {
        matchLabel =
            badQuery
            ? "Use hex pairs such as 7F 45, ?? for any byte"
            : query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ""
                : matches.isEmpty
                    ? UIStrings.Status.noMatches
                    : matches.count >= 10000
                        ? "10,000+ matches"
                        : matchIndex >= 0 ? "\(matchIndex+1) of \(matches.count)" : "\(matches.count)"
        let section = UIBinaryAlgorithms.section(at: cursor, in: sections)
        statusText =
            "0x" + UIBinaryAlgorithms.hex(cursor, width: 8) + (section.map { " · " + $0.name } ?? "")
            + (selection.map {
                $0.count > 1
                    ? " · 0x" + UIBinaryAlgorithms.hex($0.start) + "–0x"
                        + UIBinaryAlgorithms.hex(max($0.start, $0.end - 1)) + ", \($0.count) B" : ""
            } ?? "") + (patch.isEmpty ? "" : " · \(patch.count) edits") + " · "
            + (readOnly ? UIStrings.Status.readOnly : "OVR")
    }
    mutating func refreshInspector() {
        let key = "\(cursor).\(revision).\(littleEndian)"
        guard lastInspectorKey != key else { return }
        lastInspectorKey = key
        let d = UIBinaryAlgorithms.decode(
            UIBinaryBuffer(getBytes(in: .init(cursor, min(buffer.count, cursor + 16)))), at: 0,
            littleEndian: littleEndian)
        inspectorRows = [
            ("Bits", d.binary ?? "—"),
            (
                "Char",
                d.u8.map {
                    UIBinaryAlgorithms.printable($0)
                        ? "'\(Character(UnicodeScalar($0)))'"
                        : "\\x" + UIBinaryAlgorithms.hexBytes[Int($0)].lowercased()
                } ?? "—"
            ), ("u8", d.u8.map(String.init) ?? "—"), ("i8", d.i8.map(String.init) ?? "—"),
            ("u16", d.u16.map(String.init) ?? "—"), ("i16", d.i16.map(String.init) ?? "—"),
            ("u32", d.u32.map(String.init) ?? "—"), ("i32", d.i32.map(String.init) ?? "—"),
            ("u64", d.u64.map(String.init) ?? "—"), ("i64", d.i64.map(String.init) ?? "—"),
            ("f32", UIBinaryAlgorithms.floatText(d.f32.map(Double.init), single: true)),
            ("f64", UIBinaryAlgorithms.floatText(d.f64)), ("Unix time", d.unix32 ?? "—"),
            ("Varint", d.varint.map { $0.decimal + " (\(d.varintLength!) B)" } ?? "—"), ("Zigzag", d.zigzag ?? "—"),
        ]
    }
}
