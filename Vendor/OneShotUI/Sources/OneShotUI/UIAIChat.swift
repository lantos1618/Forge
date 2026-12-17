import Foundation

public enum UIAIChatError: Error, Sendable, Equatable, LocalizedError {
    case truncated, unreadable
    case provider(String)
    public var errorDescription: String? {
        switch self {
        case .truncated: return "The reply was cut off before it finished."
        case .unreadable: return "The reply could not be read."
        case .provider(let text): return text.isEmpty ? UIStrings.Status.somethingWentWrong : text
        }
    }
}
public enum UIAIChatStatus: String, Sendable { case ready, submitted, streaming, error }
/// Value state used by native render hosts and deterministic fixtures. The backend owns effects.
public struct UIAIChatState: Sendable {
    public struct Request: Sendable, Equatable { public let generation: UInt64, messages: [UIAIMessage], resume: Bool }
    public struct ApprovalRequest: Sendable, Equatable {
        public let generation: UInt64, messageID: String, tool: UIAIToolPart, approved: Bool
    }
    public enum Effect: Sendable, Equatable {
        case send(Request)
        case cancel(UInt64)
        case approval(ApprovalRequest)
        case finished(UIAIMessage)
        case error(String)
    }
    public private(set) var messages: [UIAIMessage], status: UIAIChatStatus = .ready, error: String?
    private(set) var generation: UInt64 = 0
    public private(set) var mounted = true
    public var input = "", continueAfterApproval = true
    private var effects: [Effect] = [], deciding: Set<String> = []
    public init(messages: [UIAIMessage] = []) { self.messages = Array(messages.suffix(UIAIStream.messagesLimit)) }
    public var busy: Bool { status == .submitted || status == .streaming }
    public mutating func setMessages(_ messages: [UIAIMessage]) {
        guard mounted else { return }
        self.messages = Array(messages.suffix(UIAIStream.messagesLimit))
        if status == .error {
            status = .ready
            error = nil
        }
    }
    private mutating func run(resume: Bool = false) {
        generation &+= 1
        error = nil
        status = .submitted
        if resume, messages.last?.role == .assistant { messages[messages.count - 1].status = .streaming }
        effects.append(.send(.init(generation: generation, messages: messages, resume: resume)))
    }
    @discardableResult public mutating func submit(
        _ text: String, files: [UIAIFilePart] = [], metadata: [String: UIAIValue]? = nil
    ) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mounted, !busy, !text.isEmpty || !files.isEmpty else { return false }
        var parts = files.prefix(20).map { UIAIPart.file($0) }
        if !text.isEmpty { parts.append(.text(.init(text: UIAIStream.cap(text, UIAIStream.partChars)))) }
        messages.append(.init(role: .user, parts: parts, status: .done, metadata: metadata))
        messages = Array(messages.suffix(UIAIStream.messagesLimit))
        input = ""
        run()
        return true
    }
    @discardableResult public mutating func receive(_ chunk: UIAIChunk, generation: UInt64) -> Bool {
        guard mounted, busy, generation == self.generation else { return false }
        status = .streaming
        messages = UIAIStream.apply(chunk, to: messages)
        if case .error(let text) = chunk { error = text }
        return true
    }
    @discardableResult public mutating func finish(generation: UInt64, failure: UIAIChatError? = nil) -> Bool {
        guard mounted, generation == self.generation, busy else { return false }
        if let failure {
            messages = UIAIStream.apply(.error(failure.localizedDescription), to: messages)
            if failure == .truncated { messages[messages.count - 1].truncated = true }
        }
        if messages.last?.role == .assistant {
            if messages.last?.status == .streaming { messages[messages.count - 1].settle(.done) }
            let last = messages[messages.count - 1]
            if last.status == .error {
                status = .error
                error =
                    last.parts.compactMap {
                        if case .error(let s) = $0 { return s.isEmpty ? UIStrings.Status.somethingWentWrong : s }
                        return nil
                    }.first
                effects.append(.error(error ?? UIStrings.Status.somethingWentWrong))
            } else {
                status = .ready
                error = nil
            }
            effects.append(.finished(last))
        } else {
            status = .ready
            error = nil
        }
        return true
    }
    public mutating func stop() {
        guard mounted, busy else { return }
        effects.append(.cancel(generation))
        generation &+= 1
        if messages.last?.role == .assistant, messages.last?.status == .streaming {
            messages[messages.count - 1].settle(.done)
            messages[messages.count - 1].stopped = true
        } else if messages.last?.role == .user {
            messages.append(.init(role: .assistant, parts: [], status: .done, stopped: true))
        }
        status = .ready
        error = nil
        if let last = messages.last, last.role == .assistant { effects.append(.finished(last)) }
    }
    public mutating func regenerate() {
        guard mounted, let index = messages.lastIndex(where: { $0.role == .user }) else { return }
        if busy { effects.append(.cancel(generation)) }
        messages = Array(messages.prefix(index + 1))
        deciding = []
        run()
    }
    @discardableResult public mutating func decideTool(_ id: String, approved: Bool, hostHandles: Bool = true) -> Bool {
        guard mounted, !deciding.contains(id),
            let mi = messages.lastIndex(where: {
                $0.parts.contains {
                    if case .tool(let t) = $0 { return t.id == id }
                    return false
                }
            }),
            let pi = messages[mi].parts.firstIndex(where: {
                if case .tool(let t) = $0 { return t.id == id && t.state == .awaitingApproval }
                return false
            }), case .tool(var tool) = messages[mi].parts[pi]
        else { return false }
        deciding.insert(id)
        tool.approval = .init(summary: tool.approval?.summary, approved: approved)
        tool.state = approved ? (hostHandles ? .running : .approved) : .denied
        messages[mi].parts[pi] = .tool(tool)
        let request = ApprovalRequest(
            generation: generation, messageID: messages[mi].id, tool: tool, approved: approved)
        if hostHandles { effects.append(.approval(request)) } else { _ = completeApproval(request, result: nil) }
        return true
    }
    @discardableResult public mutating func completeApproval(
        _ request: ApprovalRequest, result: UIAIValue?, error: String? = nil
    ) -> Bool {
        guard mounted, request.generation == generation, deciding.contains(request.tool.id),
            let mi = messages.firstIndex(where: { $0.id == request.messageID }),
            let pi = messages[mi].parts.firstIndex(where: {
                if case .tool(let t) = $0 { return t.id == request.tool.id }
                return false
            }), case .tool(var tool) = messages[mi].parts[pi]
        else { return false }
        deciding.remove(tool.id)
        if let error {
            tool.state = .error
            tool.error = UIAIStream.cap(error, UIAIStream.errorChars)
        } else if request.approved, let result {
            tool.state = .done
            tool.result = result
        }
        messages[mi].parts[pi] = .tool(tool)
        let waiting = messages[mi].parts.contains {
            if case .tool(let t) = $0 { return t.state == .awaitingApproval || deciding.contains(t.id) }
            return false
        }
        if !waiting, continueAfterApproval, !busy, mi == messages.count - 1 { run(resume: true) }
        return true
    }
    public mutating func unmount() {
        guard mounted else { return }
        if busy { effects.append(.cancel(generation)) }
        generation &+= 1
        mounted = false
        deciding = []
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
}

/// Executes an actual AsyncSequence, separate from drawing clocks. Task cancellation and
/// generation checks protect against late providers and late approval completions.
public actor UIAIChatCoordinator {
    public typealias Send = @Sendable ([UIAIMessage]) async throws -> AsyncThrowingStream<UIAIChunk, any Error>
    public typealias Approval = @Sendable (UIAIToolPart, Bool) async throws -> UIAIValue?
    public typealias Change = @Sendable (UIAIChatState) async -> Void
    private var state: UIAIChatState, tasks = UIAIChatTasks()
    private let send: Send, approval: Approval?, change: Change?
    public init(messages: [UIAIMessage] = [], send: @escaping Send, approval: Approval? = nil, onChange: Change? = nil)
    {
        state = .init(messages: messages)
        self.send = send
        self.approval = approval
        change = onChange
    }
    public func snapshot() -> UIAIChatState { state }
    public var pendingApprovalCount: Int { tasks.pendingApprovalCount }
    @discardableResult public func submit(
        _ text: String, files: [UIAIFilePart] = [], metadata: [String: UIAIValue]? = nil
    ) async -> Bool {
        let accepted = state.submit(text, files: files, metadata: metadata)
        await drain()
        return accepted
    }
    public func stop() async {
        state.stop()
        await drain()
    }
    public func regenerate() async {
        state.regenerate()
        await drain()
    }
    public func setMessages(_ messages: [UIAIMessage]) async {
        state.setMessages(messages)
        await drain()
    }
    public func decideTool(_ id: String, approved: Bool) async {
        _ = state.decideTool(id, approved: approved, hostHandles: approval != nil)
        await drain()
    }
    public func unmount() async {
        state.unmount()
        tasks.unmount()
        await drain()
    }
    private func receive(_ key: UIAIChatTasks.Key, lease: UInt64, event: UIAIChatExecution.Event?) async -> Bool {
        guard tasks.accept(key, lease: lease, event: event) else { return false }
        switch event {
        case .chunk(let generation, let chunk):
            if state.receive(chunk, generation: generation) { await change?(state) }
        case .end(let generation, let error):
            _ = state.finish(generation: generation, failure: error)
            await drain()
        case .approval(let request, let result, let error):
            if state.completeApproval(request, result: result, error: error) { await drain() }
        case nil: break
        }
        return true
    }
    private func drain() async {
        let report: UIAIChatTasks.Report = { [weak self] key, lease, event in
            await self?.receive(key, lease: lease, event: event) ?? false
        }
        for effect in state.takeEffects() {
            switch effect {
            case .cancel(let generation):
                tasks.cancel(generation: generation)
            case .send(let request):
                tasks.execute(request, send: send, report: report)
            case .approval(let request):
                if let approval { tasks.executeApproval(request, handler: approval, report: report) }
            default: break
            }
        }
        await change?(state)
    }
}

/// Host execution adapter for an authoritative UIAIChatState in a render owner.
/// It emits generation-tagged values, so delivery can safely cross a main queue.
public actor UIAIChatExecution {
    public enum Event: Sendable {
        case chunk(generation: UInt64, UIAIChunk)
        case end(generation: UInt64, error: UIAIChatError?)
        case approval(UIAIChatState.ApprovalRequest, result: UIAIValue?, error: String?)
    }
    public typealias Deliver = @Sendable (Event) async -> Void
    private var tasks = UIAIChatTasks()
    public var pendingApprovalCount: Int { tasks.pendingApprovalCount }
    public init() {}
    public func execute(
        _ request: UIAIChatState.Request, send: @escaping UIAIChatCoordinator.Send, deliver: @escaping Deliver
    ) {
        tasks.execute(request, send: send, report: report(to: deliver))
    }
    public func executeApproval(
        _ request: UIAIChatState.ApprovalRequest, handler: @escaping UIAIChatCoordinator.Approval,
        deliver: @escaping Deliver
    ) {
        tasks.executeApproval(request, handler: handler, report: report(to: deliver))
    }
    private func report(to deliver: @escaping Deliver) -> UIAIChatTasks.Report {
        { [weak self] key, lease, event in
            await self?.receive(key, lease: lease, event: event, deliver: deliver) ?? false
        }
    }
    private func receive(_ key: UIAIChatTasks.Key, lease: UInt64, event: Event?, deliver: Deliver) async -> Bool {
        guard tasks.accept(key, lease: lease, event: event) else { return false }
        if let event { await deliver(event) }
        return true
    }
    /// A delayed cancellation may cancel only work at or below its generation.
    public func cancel(generation: UInt64) { tasks.cancel(generation: generation) }
    /// Convenience for owners whose calls are already serialized. Cross-task hosts
    /// must use cancel(generation:) so an old cancellation cannot stop new work.
    public func cancel() { if let generation = tasks.highWater { tasks.cancel(generation: generation) } }
    public func unmount() { tasks.unmount() }
}

private struct UIAIChatTasks {
    enum Key: Hashable, Sendable {
        case stream
        case approval(String)
    }
    typealias Event = UIAIChatExecution.Event
    /// A nil event releases a cancelled job without notifying the owner.
    typealias Report = @Sendable (Key, UInt64, Event?) async -> Bool
    private struct Job { let generation: UInt64, lease: UInt64, task: Task<Void, Never> }
    private var jobs: [Key: Job] = [:], mounted = true
    private(set) var highWater: UInt64?
    private var cancelledThrough: UInt64?, executedGeneration: UInt64?, lease: UInt64 = 0
    var pendingApprovalCount: Int { jobs.count - (jobs[.stream] == nil ? 0 : 1) }

    private func eligible(_ generation: UInt64) -> Bool {
        mounted && (highWater.map { generation >= $0 } ?? true) && (cancelledThrough.map { generation > $0 } ?? true)
    }
    private mutating func advance(to generation: UInt64) {
        guard highWater.map({ generation > $0 }) ?? true else { return }
        highWater = generation
        cancelJobs { $0 < generation }
    }
    private mutating func start(_ key: Key, generation: UInt64, work: @escaping @Sendable (UInt64) async -> Void) {
        advance(to: generation)
        jobs[key]?.task.cancel()
        lease &+= 1
        let token = lease
        jobs[key] = Job(generation: generation, lease: token, task: Task { await work(token) })
    }
    mutating func execute(
        _ request: UIAIChatState.Request, send: @escaping UIAIChatCoordinator.Send, report: @escaping Report
    ) {
        let generation = request.generation
        guard eligible(generation), executedGeneration != generation else { return }
        executedGeneration = generation
        start(.stream, generation: generation) { lease in
            let event: Event?
            do {
                try Task.checkCancellation()
                let sequence = try await send(request.messages)
                try Task.checkCancellation()
                for try await chunk in sequence {
                    try Task.checkCancellation()
                    guard await report(.stream, lease, .chunk(generation: generation, chunk)) else { return }
                    if case .error = chunk { break }
                }
                try Task.checkCancellation()
                event = .end(generation: generation, error: nil)
            } catch is CancellationError {
                event = nil
            } catch {
                event =
                    Task.isCancelled
                    ? nil
                    : .end(
                        generation: generation,
                        error: (error as? UIAIChatError) ?? .provider(error.localizedDescription))
            }
            _ = await report(.stream, lease, event)
        }
    }
    mutating func executeApproval(
        _ request: UIAIChatState.ApprovalRequest, handler: @escaping UIAIChatCoordinator.Approval,
        report: @escaping Report
    ) {
        guard eligible(request.generation) else { return }
        let key = Key.approval(request.tool.id)
        start(key, generation: request.generation) { lease in
            let event: Event?
            do {
                try Task.checkCancellation()
                let result = try await handler(request.tool, request.approved)
                try Task.checkCancellation()
                event = .approval(request, result: result, error: nil)
            } catch is CancellationError {
                event = nil
            } catch {
                event = Task.isCancelled ? nil : .approval(request, result: nil, error: error.localizedDescription)
            }
            _ = await report(key, lease, event)
        }
    }
    mutating func accept(_ key: Key, lease: UInt64, event: Event?) -> Bool {
        guard let job = jobs[key], job.lease == lease, eligible(job.generation) else { return false }
        if case .chunk? = event { return true }
        jobs[key] = nil
        return true
    }
    private mutating func cancelJobs(where predicate: (UInt64) -> Bool) {
        for (key, job) in jobs where predicate(job.generation) {
            job.task.cancel()
            jobs[key] = nil
        }
    }
    mutating func cancel(generation: UInt64) {
        if highWater.map({ generation > $0 }) ?? true { highWater = generation }
        if cancelledThrough.map({ generation > $0 }) ?? true { cancelledThrough = generation }
        cancelJobs { $0 <= generation }
    }
    mutating func unmount() {
        mounted = false
        cancelJobs { _ in true }
    }
}
