import Foundation

/// Scripted AssistantChat from aichat.tsx:418–607. Clock advancement and host
/// effects are explicit. Streaming never contacts a provider or runs a tool.
public struct UIAssistantChat: Sendable {
    public struct Command: Sendable, Equatable {
        public let cmd, prompt, hint: String
        public init(_ cmd: String, prompt: String, hint: String) {
            self.cmd = cmd
            self.prompt = prompt
            self.hint = hint
        }
    }
    public enum RichPart: String, Sendable, Equatable { case chart, table, code, sources, checklist, approval }
    public struct Script: Sendable, Equatable {
        public let tool: [String], versions: [String], part: RichPart?, followUps: [String]
        public init(tool: [String] = [], versions: [String], part: RichPart? = nil, followUps: [String] = []) {
            self.tool = Array(tool.prefix(3))
            self.versions = versions.isEmpty ? [""] : versions
            self.part = part
            self.followUps = followUps
        }
    }
    public enum Phase: String, Sendable { case dots, tool, stream, done }
    public struct Turn: Sendable {
        public let id: Int, question: String, script: Script
        public internal(set) var phase: Phase
        var version = 0
        public internal(set) var run = 0, stopped = false, shown = "", rating = 0, toolOpen = false
        public var answer: String { script.versions[version] }
        public var text: String { stopped || phase == .stream ? shown : answer }
    }
    public struct CopyRequest: Sendable, Equatable { public let generation: UInt64, text: String }
    public enum Effect: Sendable, Equatable {
        case announcement(String)
        case clipboardWrite(CopyRequest)
        case cancelCopy(UInt64)
        case approval(turn: Int, approved: Bool)
        case openDataGrid
    }
    public private(set) var turns: [Turn], text = "", popupOpen = true, commandIndex = 0
    private(set) var lastTime = 0.0, revision: UInt64 = 0, visible = false, reducedMotion = false, disposed = false
    public let starters: [String], commands: [Command], placeholder: String
    public var busy: Bool { turns.contains { $0.phase != .done } }
    public var matches: [Command] {
        guard text.hasPrefix("/") else { return [] }
        let word = String(text.split(whereSeparator: { $0.isWhitespace }).first ?? "").lowercased()
        return commands.filter { $0.cmd.lowercased().hasPrefix(word) }
    }
    public var popup: Bool { popupOpen && !matches.isEmpty }
    public var activeCommand: Int { min(commandIndex, max(0, matches.count - 1)) }
    public var isAnimating: Bool { visible && !reducedMotion && (busy || motionEnds.contains { $0 > motionTime }) }
    public var nextDeadline: Double? {
        guard !disposed else { return nil }
        return [deadline, copyDeadline].compactMap { $0 }.min()
    }
    public var latestFollowUps: [String] {
        guard let last = turns.last, last.phase == .done, !last.stopped else { return [] }
        return last.script.followUps
    }
    private(set) var copyFeedback: [Int: Bool] = [:]
    public private(set) var approvalDecisions: [Int: Bool] = [:]
    private let respond: @Sendable (String) -> Script
    private var entered: [Int: Double] = [:], partEntered: [Int: Double] = [:]
    private var deadline: Double?, streamStart = 0.0, sequence = 0, effects: [Effect] = [], motionTime = 0.0,
        motionEnds: [Double] = [], copySequence: UInt64 = 0, pendingCopy: CopyRequest?, pendingCopyTurn: Int?,
        copyDeadline: Double?
    public init(
        starters: [String] = UIAssistantChat.demoStarters, commands: [Command] = UIAssistantChat.demoCommands,
        defaultTurns: [String] = ["Chart MRR this year"], placeholder: String = "Ask anything, or type / for commands",
        respond: @escaping @Sendable (String) -> Script = UIAssistantChat.demoResponse
    ) {
        self.starters = starters
        self.commands = commands
        self.placeholder = placeholder
        self.respond = respond
        turns = defaultTurns.enumerated().map {
            Turn(id: -1 - $0.offset, question: $0.element, script: respond($0.element), phase: .done)
        }
    }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    private mutating func changed() { revision &+= 1 }
    public mutating func updateText(_ value: String, open: Bool = true) {
        guard !disposed else { return }
        let value = String(value.prefix(65536))
        guard value != text else { return }
        commandIndex = 0
        text = value
        changed()
        popupOpen = open
    }
    public mutating func setPopup(_ open: Bool) {
        guard !disposed else { return }
        popupOpen = open
    }
    @discardableResult public mutating func submit(_ question: String, clearingInput: Bool = true, at now: Double)
        -> Bool
    {
        guard accepts(now), !busy else { return false }
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        sequence += 1
        entered[sequence] = motionTime
        turns.append(.init(id: sequence, question: question, script: respond(question), phase: .dots))
        if turns.count > 200 { turns.removeFirst(turns.count - 200) }
        if clearingInput {
            text = ""
            popupOpen = false
        }
        deadline = now + 0.65
        motionEnds.append(motionTime + 0.4)
        effects.append(.announcement("Assistant is thinking…"))
        changed()
        return true
    }
    @discardableResult public mutating func chooseCommand(_ index: Int, at now: Double) -> Bool {
        guard matches.indices.contains(index) else { return false }
        let command = matches[index]
        let argument = text.drop(while: { !$0.isWhitespace }).trimmingCharacters(in: .whitespacesAndNewlines)
        return submit(command.prompt + (argument.isEmpty ? "" : " " + argument), at: now)
    }
    @discardableResult public mutating func moveCommand(_ delta: Int) -> Bool {
        guard popup else { return false }
        commandIndex = (activeCommand + delta + matches.count) % matches.count
        return true
    }
    @discardableResult public mutating func stop(at now: Double) -> Bool {
        guard accepts(now), busy else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard let i = turns.firstIndex(where: { $0.phase != .done }) else { return false }
        turns[i].phase = .done
        turns[i].stopped = true
        deadline = nil
        effects.append(.announcement(UIStrings.Status.stopped))
        changed()
        return true
    }
    @discardableResult public mutating func restream(_ id: Int, version: Int? = nil, delta: Int = 1, at now: Double)
        -> Bool
    {
        guard accepts(now), !busy, let i = turns.firstIndex(where: { $0.id == id }) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let count = turns[i].script.versions.count
        let desired =
            version ?? (turns[i].stopped && turns[i].shown.isEmpty ? turns[i].version : turns[i].version + delta)
        if pendingCopyTurn == id, let pendingCopy {
            effects.append(.cancelCopy(pendingCopy.generation))
            self.pendingCopy = nil
            pendingCopyTurn = nil
        }
        copyFeedback[id] = nil
        if copyFeedback.isEmpty { copyDeadline = nil }
        turns[i].version = (desired % count + count) % count
        turns[i].run += 1
        turns[i].phase = .stream
        turns[i].stopped = false
        turns[i].shown = ""
        partEntered[id] = nil
        streamStart = now
        deadline = now
        changed()
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        return true
    }
    @discardableResult public mutating func rate(_ id: Int, rating: Int) -> Bool {
        guard !disposed, !busy, let i = turns.firstIndex(where: { $0.id == id }), turns[i].phase == .done else {
            return false
        }
        let value = min(1, max(-1, rating))
        turns[i].rating = turns[i].rating == value ? 0 : value
        changed()
        return true
    }
    @discardableResult public mutating func toggleTool(_ id: Int) -> Bool {
        guard !disposed, let i = turns.firstIndex(where: { $0.id == id }), !turns[i].script.tool.isEmpty else {
            return false
        }
        turns[i].toolOpen.toggle()
        changed()
        return true
    }
    @discardableResult public mutating func copy(_ id: Int, at now: Double) -> Bool {
        guard accepts(now), !busy, let turn = turns.first(where: { $0.id == id }), turn.phase == .done,
            !turn.text.isEmpty
        else { return false }
        lastTime = now
        if let pendingCopy { effects.append(.cancelCopy(pendingCopy.generation)) }
        copySequence &+= 1
        let request = CopyRequest(generation: copySequence, text: turn.text)
        pendingCopy = request
        pendingCopyTurn = id
        effects.append(.clipboardWrite(request))
        return true
    }
    @discardableResult public mutating func completeCopy(generation: UInt64, success: Bool, at now: Double) -> Bool {
        guard accepts(now), pendingCopy?.generation == generation, let id = pendingCopyTurn else { return false }
        lastTime = now
        pendingCopy = nil
        pendingCopyTurn = nil
        copyFeedback = [id: success]
        copyDeadline = now + 1.5
        effects.append(.announcement(success ? UIStrings.Status.copied : UIStrings.Status.copyFailed))
        changed()
        return true
    }
    @discardableResult public mutating func decide(_ id: Int, approved: Bool) -> Bool {
        guard !disposed,
            turns.contains(where: { $0.id == id && $0.script.part == .approval && $0.phase == .done && !$0.stopped }),
            approvalDecisions[id] == nil
        else { return false }
        approvalDecisions[id] = approved
        effects.append(.approval(turn: id, approved: approved))
        changed()
        return true
    }
    public mutating func openDataGrid() {
        guard !disposed else { return }
        effects.append(.openDataGrid)
    }
    public mutating func advance(at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        if self.visible && visible { motionTime += max(0, now - lastTime) }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible || reducedMotion {
            motionEnds = []
            entered = [:]
            partEntered = [:]
        }
        motionEnds.removeAll { $0 <= motionTime }
        if let until = copyDeadline, now >= until {
            copyFeedback = [:]
            copyDeadline = nil
            changed()
        }
        guard let i = turns.firstIndex(where: { $0.phase != .done }), let due = deadline, now >= due else { return }
        if turns[i].phase == .dots {
            if turns[i].script.tool.count == 3 {
                turns[i].phase = .tool
                deadline = due + 1
                effects.append(.announcement(turns[i].script.tool[0] + "…"))
            } else {
                turns[i].phase = .stream
                streamStart = due
                deadline = due
            }
            changed()
        }
        if turns[i].phase == .tool, let due = deadline, now >= due {
            turns[i].phase = .stream
            streamStart = due
            deadline = due
            changed()
        }
        if turns[i].phase == .stream {
            let words = turns[i].answer.split(separator: " ", omittingEmptySubsequences: false)
            let n = reducedMotion ? words.count : min(words.count, max(1, Int(floor((now - streamStart) / 0.045)) + 1))
            let shown = words.prefix(n).joined(separator: " ")
            if shown != turns[i].shown {
                turns[i].shown = shown
                changed()
            }
            if n >= words.count {
                turns[i].phase = .done
                deadline = nil
                effects.append(.announcement("Assistant: " + shown))
                if visible && !reducedMotion {
                    partEntered[turns[i].id] = motionTime
                    motionEnds.append(motionTime + 0.5)
                }
                changed()
            } else {
                deadline = streamStart + Double(n) * 0.045
            }
        }
    }
    public struct Presentation: Sendable { public let opacity, y, partOpacity, partY, followUpOpacity: Double }
    public func presentation(_ id: Int) -> Presentation {
        let entry = entered[id].map { UIFeedbackCurve.spring.value((motionTime - $0) / 0.4) } ?? 1
        let part = partEntered[id].map { UIFeedbackCurve.spring.value((motionTime - $0) / 0.35) } ?? 1
        let follow = partEntered[id].map { UIFeedbackCurve.easeInOut.value((motionTime - $0 - 0.2) / 0.3) } ?? 1
        return .init(
            opacity: min(1, max(0, entry)), y: 10 * (1 - entry), partOpacity: min(1, max(0, part)),
            partY: 6 * (1 - part), followUpOpacity: follow)
    }
    /// Visible elapsed time for shared typing-dot drawing; hidden time does not accumulate.
    public var typingTime: Double { motionTime }
    public var typingDots: [Double] {
        UITypingDots.samples(at: typingTime, reducedMotion: reducedMotion).map(\.opacity)
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if let pendingCopy { effects.append(.cancelCopy(pendingCopy.generation)) }
        pendingCopy = nil
        pendingCopyTurn = nil
        deadline = nil
        copyDeadline = nil
        motionEnds = []
        visible = false
        disposed = true
    }
}
