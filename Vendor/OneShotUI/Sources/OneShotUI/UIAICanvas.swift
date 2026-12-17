import Foundation

/// Native AICanvas (OneShot UI0.13.0 aiagent.tsx). Caller-owned time and
/// generation-checked effects replace browser promises and timers. The preview
/// document is rendered by a scriptless platform HTML/CSS provider; the chrome,
/// editor, chat and edit animation are native drawing commands.
public struct UIAICanvas: Sendable {
    public enum View: String, Sendable { case code, preview }
    public enum Role: String, Sendable { case user, assistant }
    public enum Phase: String, Sendable { case type, hold, collapse }
    public struct Context: Sendable, Equatable {
        public let line: Int?, lineText: String?
        public init(line: Int? = nil, lineText: String? = nil) {
            self.line = line
            self.lineText = lineText
        }
    }
    public struct Reply: Sendable, Equatable {
        public let reply: String, code: String?
        public init(_ reply: String = "", code: String? = nil) {
            self.reply = reply
            self.code = code
        }
    }
    public struct Request: Sendable, Equatable {
        public let generation: UInt64, prompt: String, latestCode: String, context: Context
    }
    public struct Tool: Sendable, Equatable { public let running: Bool, additions: Int, deletions: Int, version: Int }
    public struct Failure: Sendable, Equatable { public let prompt: String, context: Context }
    public struct Message: Sendable, Equatable {
        public let id: UInt64, role: Role
        public internal(set) var text: String, shownUTF16: Int
        var dots: Bool
        public internal(set) var streaming: Bool, tool: Tool?, failure: Failure?
        public var shownText: String { String(decoding: Array(text.utf16.prefix(shownUTF16)), as: UTF16.self) }
    }
    public struct Edit: Sendable {
        public let rows: [UIDiff.Row], target: String
        public internal(set) var typing: Int, characters: Double, phase: Phase, elapsed: Double
    }
    public enum Effect: Sendable, Equatable {
        case respond(Request)
        case explain(Request)
        case cancelRequest(UInt64)
        case focus(id: String, selectAll: Bool)
        case reveal(Rect)
        case announcement(String)
        case error(String)
        case copy(generation: UInt64, text: String)
    }
    public struct FieldDescriptor: Sendable, Equatable {
        public let id: String, text: String, placeholder: String, label: String, frame: Rect, contentFrame: Rect,
            fontSize: Double, generation: UInt64, enabled: Bool
    }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedVertical, consumedHorizontal, remainderVertical, remainderHorizontal: Double
        public var handled: Bool { consumedVertical != 0 || consumedHorizontal != 0 }
        public init(
            consumedVertical: Double = 0, consumedHorizontal: Double = 0, remainderVertical: Double = 0,
            remainderHorizontal: Double = 0
        ) {
            self.consumedVertical = consumedVertical
            self.consumedHorizontal = consumedHorizontal
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    public let file: String, canRespond: Bool, canExplain: Bool, allowRemote: Bool, suggestions: [String]
    public internal(set) var versions: [String], current = 0, view: View = .code, messages: [Message] = [],
        sent: [String] = []
    public internal(set) var busy = false, draft = "", selectedLine: Int?, activeLine = 0, edit: Edit?,
        pending: Request?
    var generation: UInt64 = 1, lastTime = 0.0, revision: UInt64 = 0, visible = false, reducedMotion = false,
        coarse = false
    var codeVertical = 0.0, codeHorizontal = 0.0, logVertical = 0.0
    public internal(set) var focusedID: String?
    var copyNote: String?
    var layout: Layout?
    public internal(set) var previewReady = false, previewError: String?
    public var fields: [FieldDescriptor] {
        guard visible, let g = layout else { return [] }
        return [
            .init(
                id: prefix + ".input", text: draft,
                placeholder: canRespond ? "Ask for a change" : "No assistant connected", label: "Ask for a change",
                frame: g.input, contentFrame: g.inputContent, fontSize: coarse ? 16 : 13, generation: generation,
                enabled: canRespond)
        ]
    }
    public var shownCode: String { versions[current] }
    public var shownLines: [String] { documentLines[current] }
    public var nextSuggestion: String? {
        canRespond && !busy ? suggestions.first { !sentUnits.contains(Array($0.utf16)) } : nil
    }
    public var isAnimating: Bool {
        visible && !reducedMotion && (edit != nil || streamingReplyID != nil || (busy && pending != nil))
    }
    public var nextDeadline: Double? {
        guard visible else { return nil }
        let frame =
            (edit != nil || busy && pending != nil) && !reducedMotion ? lastTime + 1.0 / (coarse ? 30 : 60) : nil
        return [frame, streamingReplyID == nil ? nil : nextReplyTick, copyDeadline].compactMap { $0 }.min()
    }
    public var previewDescriptor: UIAICanvasPreview.Document? {
        guard view == .preview, !shownCode.isEmpty, let g = layout, visible, var document = cachedPreview else {
            return nil
        }
        document.frame = g.documentBody
        return document
    }
    var prefix = "ai.canvas", disposed = false, requestSequence: UInt64 = 0, messageSequence: UInt64 = 0,
        copySequence: UInt64 = 0, previewGeneration: UInt64 = 1, sentUnits: Set<[UInt16]> = []
    var documentLines: [[String]], documentRuns: [[[StyledTextRun]]], documentWidths: [[Double]],
        documentMaxWidths: [Double]
    var diffRuns: [[StyledTextRun]] = [], diffWidths: [Double] = [], diffAllIndices: [Int] = [],
        diffKeptIndices: [Int] = [], diffRemovedPrefix: [Int] = [], diffMaxWidth = 0.0, effects: [Effect] = [],
        replyAfterEdit = "", answerMessage: UInt64?
    var streamingReplyID: UInt64?, nextReplyTick: Double?, copyDeadline: Double?, asked: (text: String, line: Int)?,
        lastAdvanced: Double = 0
    var previewTheme = UIAICanvasPreview.Theme(), logRows: [LogRow] = [], logContentHeight = 0.0, logWidth = -1.0,
        logCoarse: Bool?, logRevision: UInt64 = UInt64.max, messageRevision: UInt64 = 0
    var composition = false, lastViewport = Rect(0, 0, 0, 0), previewFingerprint: UInt64 = 0,
        previewDocumentVersion = -1, cachedPreview: UIAICanvasPreview.Document?

    public init(
        file: String = "untitled.html", initial: String = "", canRespond: Bool = false, canExplain: Bool = false,
        suggestions: [String] = [], intro: String? = nil, allowRemote: Bool = false
    ) {
        self.file = file
        self.canRespond = canRespond
        self.canExplain = canExplain
        self.suggestions = suggestions
        self.allowRemote = allowRemote
        versions = [initial]
        let lines = initial.components(separatedBy: "\n")
        let runs = lines.map(UIAICanvasHighlight.runs)
        documentLines = [lines]
        documentRuns = [runs]
        let widths = runs.map(Self.codeWidth)
        documentWidths = [widths]
        documentMaxWidths = [widths.max() ?? 0]
        if let intro {
            messages = [
                .init(
                    id: 0, role: .assistant, text: intro, shownUTF16: intro.utf16.count, dots: false, streaming: false,
                    tool: nil, failure: nil)
            ]
        }
    }
    func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    mutating func changed() { revision &+= 1 }
    @discardableResult mutating func push(_ role: Role, _ text: String, dots: Bool = false) -> UInt64 {
        messageSequence &+= 1
        messages.append(
            .init(
                id: messageSequence, role: role, text: text, shownUTF16: text.utf16.count, dots: dots, streaming: false,
                tool: nil, failure: nil))
        messageRevision &+= 1
        changed()
        return messageSequence
    }
    mutating func patch(_ id: UInt64, _ action: (inout Message) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        action(&messages[i])
        messageRevision &+= 1
        changed()
    }
    public mutating func takeEffects() -> [Effect] {
        if !visible { discardUnavailableFocus() }
        return effects.drain()
    }
    mutating func discardUnavailableFocus() {
        effects.removeAll { effect in
            switch effect {
            case .focus, .reveal: return true
            default: return false
            }
        }
    }
    public mutating func updateField(
        _ id: String, text: String, isComposing: Bool = false, generation: UInt64? = nil, at time: Double
    ) {
        guard accepts(time), id == prefix + ".input", canRespond, generation == nil || generation == self.generation
        else { return }
        lastTime = time
        draft = text
        composition = isComposing
        changed()
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        focusedID = id
        if let id, id.hasPrefix(prefix + ".line."), let n = Int(id.dropFirst((prefix + ".line.").count)),
            shownLines.indices.contains(n)
        {
            activeLine = n
        }
        changed()
    }
    @discardableResult public mutating func send(_ raw: String, line: Int? = nil, at time: Double) -> Bool {
        guard accepts(time), !busy else { return false }
        let q = UICommandPalette.sourceTrim(raw)
        guard !q.isEmpty else { return false }
        let exactAsked = asked.map { $0.text.utf16.elementsEqual(q.utf16) } ?? false
        let n = line ?? (exactAsked ? asked?.line : nil) ?? Self.lineQuestion(q)
        asked = nil
        guard n != nil ? (canRespond || canExplain) : canRespond else { return false }
        let ctx =
            n.map { Context(line: $0, lineText: shownLines.indices.contains($0 - 1) ? shownLines[$0 - 1] : "") }
            ?? Context()
        lastTime = time
        busy = true
        draft = ""
        composition = false
        if sentUnits.insert(Array(q.utf16)).inserted { sent.append(q) }
        _ = push(.user, q)
        answerMessage = push(.assistant, "", dots: true)
        begin(q, context: ctx, at: time)
        return true
    }
    mutating func begin(_ prompt: String, context: Context, at time: Double) {
        requestSequence &+= 1
        let request = Request(
            generation: requestSequence, prompt: prompt, latestCode: versions.last ?? "", context: context)
        pending = request
        effects.append(context.line != nil && canExplain ? .explain(request) : .respond(request))
        changed()
    }
    @discardableResult public mutating func complete(generation: UInt64, reply: Reply?, at time: Double) -> Bool {
        guard accepts(time), let request = pending, request.generation == generation, let message = answerMessage else {
            return false
        }
        lastTime = time
        lastAdvanced = time
        pending = nil
        let reply = reply ?? Reply()
        let text = reply.reply.isEmpty ? "No change." : reply.reply
        if let target = reply.code {
            let rows = UIDiff.lineDiff(
                before: (versions.last ?? "").components(separatedBy: "\n"), after: target.components(separatedBy: "\n")
            )
            edit = .init(
                rows: rows, target: target, typing: Self.nextAdd(rows, from: 0), characters: 0, phase: .type, elapsed: 0
            )
            diffRuns = rows.map { UIAICanvasHighlight.runs($0.text) }
            diffWidths = diffRuns.map(Self.codeWidth)
            diffAllIndices = Array(rows.indices)
            diffKeptIndices = rows.indices.filter { rows[$0].kind != .removed }
            diffMaxWidth = diffWidths.max() ?? 0
            var removed = 0
            diffRemovedPrefix = rows.map { row in
                defer { if row.kind == .removed { removed += 1 } }
                return removed
            }
            replyAfterEdit = text
            view = .code
            selectedLine = nil
            codeVertical = max(0, Double(rows.firstIndex(where: { $0.kind != .equal }) ?? 0) * lineHeight - 68)
            codeHorizontal = 0
            patch(message) {
                $0.dots = false
                $0.tool = .init(running: true, additions: 0, deletions: 0, version: 0)
            }
            if let g = layout, g.narrow { effects.append(.reveal(g.document)) }
            if reducedMotion { commitEdit(at: time) }
        } else {
            startReplyStream(text, message: message, at: time)
        }
        changed()
        return true
    }
    @discardableResult public mutating func fail(generation: UInt64, message: String, at time: Double) -> Bool {
        guard accepts(time), let request = pending, request.generation == generation, let id = answerMessage else {
            return false
        }
        lastTime = time
        pending = nil
        busy = false
        patch(id) {
            $0.dots = false
            $0.text = "Couldn’t get a reply."
            $0.shownUTF16 = $0.text.utf16.count
            $0.failure = .init(prompt: request.prompt, context: request.context)
        }
        effects.append(.error(message))
        return true
    }
    @discardableResult public mutating func retry(message: UInt64, at time: Double) -> Bool {
        guard accepts(time), !busy, let failed = messages.first(where: { $0.id == message })?.failure else {
            return false
        }
        lastTime = time
        busy = true
        answerMessage = message
        patch(message) {
            $0.failure = nil
            $0.text = ""
            $0.shownUTF16 = 0
            $0.dots = true
        }
        begin(failed.prompt, context: failed.context, at: time)
        return true
    }
    static func lineQuestion(_ text: String) -> Int? {
        let head = "explain line "
        guard text.lowercased().hasPrefix(head) else { return nil }
        let digits = text.dropFirst(head.count).prefix(while: { $0.isASCII && $0.isNumber })
        return Int(digits)
    }
    static func nextAdd(_ rows: [UIDiff.Row], from index: Int) -> Int {
        var i = index
        while i < rows.count && rows[i].kind != .added { i += 1 }
        return i
    }
    mutating func commitEdit(at time: Double) {
        guard let edit, let message = answerMessage else { return }
        let code = edit.target
        let lines = code.components(separatedBy: "\n")
        let runs = lines.map(UIAICanvasHighlight.runs)
        let widths = runs.map(Self.codeWidth)
        versions.append(code)
        documentLines.append(lines)
        documentRuns.append(runs)
        documentWidths.append(widths)
        documentMaxWidths.append(widths.max() ?? 0)
        current = versions.count - 1
        let stats = Tool(
            running: false, additions: edit.rows.filter { $0.kind == .added }.count,
            deletions: edit.rows.filter { $0.kind == .removed }.count, version: versions.count)
        patch(message) { $0.tool = stats }
        self.edit = nil
        diffRuns = []
        diffWidths = []
        diffAllIndices = []
        diffKeptIndices = []
        diffRemovedPrefix = []
        diffMaxWidth = 0
        invalidatePreview()
        startReplyStream(replyAfterEdit, message: message, at: time)
        replyAfterEdit = ""
        activeLine = min(activeLine, max(0, lines.count - 1))
        changed()
    }
    mutating func startReplyStream(_ text: String, message: UInt64, at time: Double) {
        let reduced = reducedMotion
        patch(message) {
            $0.dots = false
            $0.text = text
            $0.shownUTF16 = reduced ? text.utf16.count : 0
            $0.streaming = !reduced
        }
        if reduced {
            clearReplyStream()
        } else {
            streamingReplyID = message
            nextReplyTick = time + 0.017
        }
        changed()
    }
    private mutating func clearReplyStream() {
        streamingReplyID = nil
        nextReplyTick = nil
        busy = false
    }
    /// Advance at most one edit row per frame and discard excess typing time.
    /// A uniform sample in 0...1 drives reply playback.
    public mutating func advance(
        at time: Double, visible: Bool = true, reducedMotion: Bool = false, coarse: Bool = false,
        randomSample: () -> Double = { 0.5 }
    ) {
        guard accepts(time) else { return }
        let wasVisible = self.visible
        let dt = wasVisible && visible ? max(0, time - lastAdvanced) : 0
        lastTime = time
        lastAdvanced = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        if !visible { discardUnavailableFocus() }
        if let deadline = copyDeadline, time >= deadline {
            copyNote = nil
            copyDeadline = nil
            changed()
        }
        if reducedMotion, edit != nil {
            commitEdit(at: time)
        } else if visible, dt > 0, var e = edit {
            switch e.phase {
            case .type:
                let length = e.rows.indices.contains(e.typing) ? e.rows[e.typing].text.utf16.count : 0
                e.characters += dt * 900
                if e.characters >= Double(length) {
                    let next = Self.nextAdd(e.rows, from: e.typing + 1)
                    e.typing = min(next, e.rows.count)
                    e.characters = 0
                    if next >= e.rows.count {
                        e.phase = .hold
                        e.elapsed = 0
                    }
                }
                edit = e
                if let g = layout, Double(e.typing) * lineHeight > codeVertical + g.documentBody.height - 40 {
                    codeVertical = max(0, Double(e.typing) * lineHeight - g.documentBody.height / 2)
                }
            case .hold:
                e.elapsed += dt
                if e.elapsed >= 0.35 {
                    e.phase = .collapse
                    e.elapsed = 0
                }
                edit = e
            case .collapse:
                e.elapsed += dt
                edit = e
                if e.elapsed >= 0.3 { commitEdit(at: time) }
            }
            changed()
        }
        guard let id = streamingReplyID, let i = messages.firstIndex(where: { $0.id == id }) else { return }
        let total: Int
        let shown: Int
        if reducedMotion {
            total = messages[i].text.utf16.count
            shown = total
        } else {
            guard visible, let tick = nextReplyTick, time >= tick else { return }
            nextReplyTick = time + 0.017
            guard randomSample() >= 0.2 else { return }
            let units = Array(messages[i].text.utf16)
            total = units.count
            let from = min(total, messages[i].shownUTF16 + 1)
            shown = units[from...].firstIndex(of: 32) ?? total
        }
        messages[i].shownUTF16 = shown
        if shown >= total {
            messages[i].streaming = false
            clearReplyStream()
        }
        messageRevision &+= 1
        changed()
    }
    public mutating func setView(_ view: View, at time: Double) {
        guard accepts(time), self.view != view else { return }
        lastTime = time
        self.view = view
        selectedLine = nil
        invalidatePreview()
        changed()
    }
    public mutating func selectVersion(_ index: Int, at time: Double) {
        guard accepts(time), edit == nil, versions.indices.contains(index), index != current else { return }
        lastTime = time
        current = index
        selectedLine = nil
        activeLine = min(activeLine, max(0, shownLines.count - 1))
        codeVertical = 0
        codeHorizontal = 0
        invalidatePreview()
        changed()
    }
    public mutating func askLine(_ number: Int, at time: Double) {
        guard accepts(time), shownLines.indices.contains(number - 1), canRespond || canExplain else { return }
        lastTime = time
        selectedLine = nil
        let line = UICommandPalette.sourceTrim(shownLines[number - 1])
        let units = Array(line.utf16)
        let excerpt = String(decoding: units.prefix(40), as: UTF16.self) + (units.count > 40 ? "…" : "")
        let question = "Explain line \(number): \(excerpt)"
        if canRespond {
            asked = (question, number)
            draft = question
            effects.append(.focus(id: prefix + ".input", selectAll: false))
            changed()
        } else {
            _ = send(question, line: number, at: time)
        }
    }
    public mutating func acknowledgeCopy(_ generation: UInt64, success: Bool, at time: Double) {
        guard accepts(time), pendingCopy == generation else { return }
        lastTime = time
        pendingCopy = nil
        copyNote = success ? UIStrings.Status.copied : UIStrings.Status.copyFailed
        copyDeadline = time + 1.5
        effects.append(.announcement(success ? "Copied code" : "Couldn’t copy code"))
        changed()
    }
    var pendingCopy: UInt64?
    public mutating func acknowledgePreview(generation: UInt64, error: String? = nil, at time: Double) {
        guard accepts(time), generation == previewGeneration, view == .preview else { return }
        lastTime = time
        previewReady = error == nil
        previewError = error
        changed()
    }
    public mutating func setPreviewTheme(_ theme: UIAICanvasPreview.Theme, at time: Double) {
        guard accepts(time), theme != previewTheme else { return }
        lastTime = time
        previewTheme = theme
        invalidatePreview()
        changed()
    }
    mutating func invalidatePreview() {
        previewGeneration &+= 1
        previewReady = false
        previewError = nil
        cachedPreview = nil
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        selectedLine = nil
        composition = false
        changed()
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        effects.removeAll(keepingCapacity: true)
        if let pending { effects.append(.cancelRequest(pending.generation)) }
        pending = nil
        requestSequence &+= 1
        generation &+= 1
        copySequence &+= 1
        pendingCopy = nil
        invalidatePreview()
        clearReplyStream()
        edit = nil
        visible = false
        disposed = true
        changed()
    }
}
