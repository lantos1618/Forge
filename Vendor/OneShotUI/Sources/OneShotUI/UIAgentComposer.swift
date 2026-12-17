import Foundation

/// Native AgentComposer state. The host supplies time, file contents and all
/// provider/action results. Effects are requests, never I/O or permission grants.
public struct UIAgentComposer: Sendable {
    public struct Mode: Sendable, Equatable {
        public let id, label, description: String, icon: IconName, tone: UIControls.Tone
        public init(
            id: String, label: String, description: String, icon: IconName = .hand, tone: UIControls.Tone = .information
        ) {
            self.id = id
            self.label = label
            self.description = description
            self.icon = icon
            self.tone = tone
        }
    }
    public struct Model: Sendable, Equatable {
        public let name, vendor: String, speeds, efforts: [String], wordDelays: [String: Double]
        public init(
            name: String, vendor: String, speeds: [String] = ["Normal"], efforts: [String] = ["Medium"],
            wordDelays: [String: Double] = [:]
        ) {
            self.name = name
            self.vendor = vendor
            self.speeds = speeds.isEmpty ? ["Normal"] : speeds
            self.efforts = efforts.isEmpty ? ["Medium"] : efforts
            self.wordDelays = wordDelays
        }
    }
    public struct Connector: Sendable, Equatable {
        public let name, description, color: String
        public var on: Bool
        public init(name: String, description: String, color: String, on: Bool = false) {
            self.name = name
            self.description = description
            self.color = color
            self.on = on
        }
    }
    public struct WorkspaceItem: Sendable, Equatable {
        public let label, title, subtitle, icon: String
        public init(label: String, title: String, subtitle: String, icon: String) {
            self.label = label
            self.title = title
            self.subtitle = subtitle
            self.icon = icon
        }
    }
    public struct Attachment: Sendable, Equatable {
        public let id, name, mimeType: String, bytes: Int, url: String?
        public var previewKey: String?
        public init(
            id: String, name: String, mimeType: String = "application/octet-stream", bytes: Int = 0, url: String? = nil,
            previewKey: String? = nil
        ) {
            self.id = id
            self.name = name
            self.mimeType = mimeType
            self.bytes = max(0, bytes)
            self.url = url
            self.previewKey = previewKey
        }
    }
    public struct Sample: Sendable, Equatable {
        public let title, description: String, files: [Attachment]
        public init(title: String, description: String, files: [Attachment]) {
            self.title = title
            self.description = description
            self.files = files
        }
    }
    public struct Settings: Sendable, Equatable {
        public var model, speed, effort: String, temp: Double, memory, cites, web: Bool
        public init(
            model: String, speed: String, effort: String, temp: Double = 0.7, memory: Bool = true, cites: Bool = true,
            web: Bool = true
        ) {
            self.model = model
            self.speed = speed
            self.effort = effort
            self.temp = temp
            self.memory = memory
            self.cites = cites
            self.web = web
        }
    }
    public struct Draft: Sendable, Equatable {
        public let id: UInt64, text: String, files: [Attachment], context: [String]
    }
    public struct Request: Sendable, Equatable {
        public let generation: UInt64, messageID: UInt64, draft: Draft, mode: Mode, settings: Settings,
            connectors: [String]
    }
    public struct Action: Sendable, Equatable {
        public let tool, summary: String, args: [String: UIAIValue], recipients: [String]
        public init(tool: String, summary: String, args: [String: UIAIValue] = [:], recipients: [String] = []) {
            self.tool = tool
            self.summary = summary
            self.args = args
            self.recipients = recipients
        }
    }
    public struct Reply: Sendable, Equatable {
        public let text: String, needsApproval: Action?, demo: Bool
        public init(text: String = "", needsApproval: Action? = nil, demo: Bool = false) {
            self.text = text
            self.needsApproval = needsApproval
            self.demo = demo
        }
    }
    public struct ApprovalRequest: Sendable, Equatable {
        public let generation, messageID: UInt64, action: Action, approved: Bool
    }
    public struct Approval: Sendable, Equatable {
        public let approved, confirmed: Bool
        public var text: String {
            approved
                ? (confirmed ? "Approved. The action ran." : "Approved. The app hasn’t confirmed that the action ran.")
                : (confirmed
                    ? "Not approved. The action was not run."
                    : "Not approved. The app hasn’t confirmed whether anything ran.")
        }
    }
    public enum Phase: String, Sendable { case waiting, streaming, approval, done, error }
    public struct Message: Sendable, Equatable {
        public let id: UInt64, isUser: Bool, draft: Draft
        public internal(set) var text: String, model: String, mode: Mode, phase: Phase, shownWords: Int, error: String?,
            action: Action?, demo: Bool, approval: Approval?, deciding: Bool
        public var shownText: String {
            phase == .streaming ? text.components(separatedBy: " ").prefix(shownWords).joined(separator: " ") : text
        }
    }
    public enum Panel: String, Sendable { case add, mode, connectors, settings }
    public enum Effect: Sendable, Equatable {
        case send(Request)
        case approval(ApprovalRequest)
        case cancel(UInt64)
        case live(UIAIChatState.Effect)
        case focus(id: String, selectAll: Bool)
        case pickFiles(generation: UInt64, accept: String)
        case readClipboard(generation: UInt64)
        case addConnector
        case copy(generation: UInt64, text: String)
        case openURL(String)
        case announcement(String)
        case error(String)
    }
    public struct FieldDescriptor: Sendable, Equatable {
        public let id, text, label, placeholder: String, frame, contentFrame: Rect, generation: UInt64,
            selection: NSRange?, opacity: Double, multiline: Bool, fontSize: Double, enabled: Bool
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
    public static let defaultModes: [Mode] = [
        .init(
            id: "ask", label: "Ask for approval",
            description: "Pause before every tool call, edit or message, and ask you first.", icon: .hand,
            tone: .information),
        .init(
            id: "approve", label: "Approve for me",
            description: "Handle routine steps automatically; ask only for risky ones.", icon: .shield, tone: .success),
        .init(
            id: "yolo", label: "YOLO", description: "Full autonomy. Runs everything without asking.", icon: .rocket,
            tone: .warning),
    ]
    public let items: [WorkspaceItem], document: String, modes: [Mode], models: [Model], samples: [Sample], hero,
        hint: String, canAddConnector, canStop: Bool
    public internal(set) var connectors: [Connector], settings: Settings, modeID: String, draft = "",
        files: [Attachment] = [], context: [String] = [], messages: [Message] = [], queue: [Draft] = [], panel: Panel?,
        advanced = false, connectorQuery = "", workspaceOpen = false, selectionText = "", focusedID: String?
    public internal(set) var pending: Request?, pendingApproval: ApprovalRequest?
    var generation: UInt64 = 1, fileGeneration: UInt64 = 1, lastTime = 0.0, visible = false, reducedMotion = false,
        coarse = false, disposed = false, note = ""
    public internal(set) var conversationStarted = false
    public internal(set) var live: UIAIChatState?, liveConversation = UIConversation()
    var liveLayout: UIConversation.Layout?
    public internal(set) var liveExpanded: Set<String> = [], liveActions: [String: UIChatMessageActions] = [:]
    var layout: Layout?, logVertical = 0.0, logMaximum = 0.0
    public internal(set) var followLatest = true
    var panelVertical = 0.0, panelMaximum = 0.0
    public internal(set) var panelSelection = 0
    var hoveredID: String?, dockingStarted: Double?, modeStarted: Double?, panelStarted: Double?, dropActive = false
    var prefix = "ai.composer", effects: [Effect] = [], sequence: UInt64 = 0, requestSequence: UInt64 = 0,
        streamNext: Double?, noteDeadline: Double?, isComposing = false, settingsModelsOpen = false,
        panelSide: UIFloatingSide?, lastViewport = Rect(0, 0, 0, 0), inputSelection = NSRange(location: 0, length: 0),
        connectorSelection = NSRange(location: 0, length: 0), copySequence: UInt64 = 0, copyMessageID: String?,
        copyDeadline: Double?
    var logRows: [LogRow] = [], panelRows: [PanelRow] = [], panelContentHeight = 0.0
    var labelValues: [Panel: Double] = [:], labelTargets: [Panel: Bool] = [:], labelStarts: [Panel: Double] = [:],
        labelFrom: [Panel: Double] = [:], advancedStarted: Double?, advancedFromHeight = 0.0
    public init(
        items: [WorkspaceItem] = [], document: String = "", modes: [Mode] = UIAgentComposer.defaultModes,
        models: [Model] = [.init(name: "Default model", vendor: "Assistant")], connectors: [Connector] = [],
        samples: [Sample] = [], hero: String = "What should we work on?", hint: String = "",
        canAddConnector: Bool = false, canStop: Bool = false, live: UIAIChatState? = nil
    ) {
        self.items = items
        self.document = document
        self.modes = modes.isEmpty ? Self.defaultModes : modes
        self.models = models.isEmpty ? [.init(name: "Default model", vendor: "Assistant")] : models
        self.connectors = connectors
        self.samples = samples
        self.hero = hero
        self.hint = hint
        self.canAddConnector = canAddConnector
        self.canStop = canStop
        let model = self.models[0]
        settings = .init(
            model: model.name, speed: model.speeds[0], effort: model.efforts[min(1, model.efforts.count - 1)])
        modeID = self.modes[min(1, self.modes.count - 1)].id
        self.live = live
        conversationStarted = !(live?.messages.isEmpty ?? true)
    }
    public var mode: Mode { modes.first { $0.id == modeID } ?? modes[0] }
    public var model: Model { models.first { $0.name == settings.model } ?? models[0] }
    public var busy: Bool {
        if let live { return live.busy || waiting }
        return messages.contains { !$0.isUser && [.waiting, .streaming, .approval].contains($0.phase) }
    }
    public var waiting: Bool {
        if let live {
            return live.messages.contains {
                $0.parts.contains {
                    if case .tool(let tool) = $0 { return tool.state == .awaitingApproval }
                    return false
                }
            }
        }
        return messages.contains { $0.phase == .approval }
    }
    public var canSend: Bool {
        !waiting && (!UICommandPalette.sourceTrim(draft).isEmpty || !files.isEmpty || !context.isEmpty)
    }
    public var stopAvailable: Bool {
        (live?.busy ?? (canStop && busy)) && UICommandPalette.sourceTrim(draft).isEmpty && files.isEmpty
            && context.isEmpty
    }
    public var status: String {
        !note.isEmpty
            ? note : waiting ? "Needs your input" : busy ? (queue.isEmpty ? "Working" : "\(queue.count) queued") : ""
    }
    public var placeholder: String {
        waiting
            ? "Approve or deny above to continue"
            : busy
                ? "Working… type to queue a follow-up"
                : files.isEmpty && context.isEmpty ? "Ask anything, or drop files here" : "Add a message, or just send"
    }
    public var shownConnectors: [Connector] {
        connectors.filter {
            connectorQuery.isEmpty || ($0.name + " " + $0.description).localizedCaseInsensitiveContains(connectorQuery)
        }
    }
    public var fields: [FieldDescriptor] {
        guard visible, !disposed, let g = layout else { return [] }
        var result = [
            FieldDescriptor(
                id: inputID, text: draft, label: UIStrings.Accessibility.message, placeholder: placeholder,
                frame: g.input, contentFrame: g.input, generation: generation, selection: inputSelection, opacity: 1,
                multiline: true, fontSize: coarse ? 16 : 13, enabled: true)
        ]
        if panel == .connectors, let search = g.search {
            result.append(
                .init(
                    id: prefix + ".connectorSearch", text: connectorQuery, label: "Search connectors",
                    placeholder: "Search connectors and MCP servers", frame: search, contentFrame: search.inset(7),
                    generation: generation, selection: connectorSelection, opacity: panelProgress, multiline: false,
                    fontSize: coarse ? 16 : 12, enabled: true))
        }
        return result
    }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (dockingStarted != nil || modeStarted != nil || panelStarted != nil || advancedStarted != nil
                || !labelStarts.isEmpty || pending != nil || live?.status == .submitted)
    }
    public var nextDeadline: Double? {
        guard visible, !disposed else { return nil }
        return [isAnimating ? lastTime + 1 / (coarse ? 30 : 60) : nil, streamNext, noteDeadline, copyDeadline]
            .compactMap { $0 }.min()
    }
    public var overlayPanels: [Rect] { visible ? layout?.panel.map { [$0] } ?? [] : [] }
    var panelProgress: Double {
        guard !reducedMotion, let start = panelStarted else { return 1 }
        return min(1, max(0, (lastTime - start) / 0.2))
    }
    func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    mutating func tick(_ time: Double) { lastTime = time }
    mutating func flash(_ text: String, at time: Double) {
        note = text
        noteDeadline = time + 4
        effects.append(.announcement(text))
    }
    var inputID: String { prefix + ".input" }
    mutating func requestFocus(_ id: String) { if visible { effects.append(.focus(id: id, selectAll: false)) } }
    public mutating func takeEffects() -> [Effect] {
        if !visible {
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        return effects.drain(keepingCapacity: false)
    }
    public mutating func updateField(
        _ id: String, text: String, isComposing: Bool = false, generation: UInt64? = nil, selection: NSRange? = nil,
        at time: Double
    ) {
        guard accepts(time), generation == nil || generation == self.generation else { return }
        tick(time)
        if id == inputID {
            if draft != text {
                draft = text
                inputSelection = NSRange(location: text.utf16.count, length: 0)
            }
            if let selection { inputSelection = Self.clamp(selection, to: text) }
            self.isComposing = isComposing
        } else if id == prefix + ".connectorSearch" {
            if connectorQuery != text {
                connectorQuery = text
                panelVertical = 0
                panelSelection = 0
                connectorSelection = NSRange(location: text.utf16.count, length: 0)
            }
            if let selection { connectorSelection = Self.clamp(selection, to: text) }
        }
    }
    public mutating func blurField(_ id: String, at time: Double) {
        guard accepts(time) else { return }
        tick(time)
        if id == inputID { isComposing = false }
    }
    @discardableResult public mutating func commitField(_ id: String, at time: Double) -> Bool {
        guard id == inputID, !isComposing else { return false }
        return submit(at: time)
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        tick(time)
        focusedID = id
        if let id, let index = panelRows.firstIndex(where: { $0.id == id }) { panelSelection = index }
    }
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), visible else { return false }
        tick(time)
        focusedID = id
        requestFocus(id)
        return id.hasPrefix(prefix + ".")
    }
    public mutating func setDocumentSelection(_ text: String, at time: Double) {
        guard accepts(time), !document.isEmpty else { return }
        tick(time)
        selectionText = UICommandPalette.sourceTrim(text)
    }
    public mutating func addContext(_ text: String, at time: Double) {
        guard accepts(time), !text.isEmpty else { return }
        tick(time)
        if !context.contains(text) { context.append(text) }
        requestFocus(inputID)
    }
    public mutating func addFiles(_ incoming: [Attachment], generation: UInt64? = nil, at time: Double) {
        guard accepts(time), generation == nil || generation == fileGeneration else { return }
        tick(time)
        let oversized = incoming.filter { $0.bytes > 20 * 1024 * 1024 }
        let accepted = incoming.filter { $0.bytes <= 20 * 1024 * 1024 }
        let room = max(0, 20 - files.count)
        let extra = Array(accepted.dropFirst(room))
        if !oversized.isEmpty {
            flash(
                oversized.count == 1
                    ? "“\(oversized[0].name)” is over 20 MB" : "\(oversized.count) files are over 20 MB", at: time)
        }
        if !extra.isEmpty {
            flash(
                "Up to 20 files: "
                    + (extra.count == 1 ? "“\(extra[0].name)” wasn’t added" : "\(extra.count) weren’t added"), at: time)
        }
        files.append(contentsOf: accepted.prefix(room))
        requestFocus(inputID)
    }
    public mutating func requestPaste(at time: Double) {
        guard accepts(time), visible else { return }
        tick(time)
        effects.append(.readClipboard(generation: fileGeneration))
    }
    public mutating func setAttachmentPreview(id: String, key: String?, generation: UInt64, at time: Double) {
        guard accepts(time), generation == fileGeneration else { return }
        tick(time)
        for index in files.indices where files[index].id == id { files[index].previewKey = key }
    }
    public mutating func paste(text: String, files: [Attachment], generation: UInt64, at time: Double) {
        guard accepts(time), generation == fileGeneration, !isComposing else { return }
        tick(time)
        if !files.isEmpty {
            addFiles(files, generation: generation, at: time)
        } else {
            let range = Self.clamp(inputSelection, to: draft)
            draft = (draft as NSString).replacingCharacters(in: range, with: text)
            inputSelection = NSRange(location: range.location + text.utf16.count, length: 0)
        }
    }
    @discardableResult public mutating func setModel(_ name: String, at time: Double) -> Bool {
        guard accepts(time), let next = models.first(where: { $0.name == name }) else { return false }
        tick(time)
        let previous = model
        settings.speed = Self.nearest(next.speeds, settings.speed, previous.speeds)
        settings.effort = Self.nearest(next.efforts, settings.effort, previous.efforts)
        settings.model = name
        return true
    }
    public static func nearest(_ list: [String], _ value: String, _ previous: [String]) -> String {
        guard !list.isEmpty else { return "" }
        if list.contains(value) { return value }
        let position = Double(previous.firstIndex(of: value) ?? 0) / Double(max(1, previous.count - 1))
        return list[min(list.count - 1, max(0, Int((position * Double(list.count - 1)).rounded())))]
    }
    @discardableResult public mutating func submit(at time: Double) -> Bool {
        guard accepts(time), canSend, !isComposing else { return false }
        tick(time)
        if busy, queue.count >= 10 {
            flash("Queue is full", at: time)
            return false
        }
        sequence &+= 1
        let payload = Draft(id: sequence, text: UICommandPalette.sourceTrim(draft), files: files, context: context)
        draft = ""
        inputSelection = NSRange(location: 0, length: 0)
        files = []
        context = []
        generation &+= 1
        fileGeneration &+= 1
        if busy {
            queue.append(payload)
            effects.append(.announcement("Message queued"))
        } else {
            run(payload, at: time)
        }
        return true
    }
    mutating func append(_ message: Message) {
        messages.append(message)
        if messages.count > 200 { messages.removeFirst(messages.count - 200) }
    }
    mutating func run(_ payload: Draft, at time: Double) {
        if !conversationStarted {
            conversationStarted = true
            dockingStarted = visible && !reducedMotion ? time : nil
        }
        if var live {
            let metadata: [String: UIAIValue] = [
                "context": .array(payload.context.map { .string($0) }), "mode": .string(mode.id),
                "settings": .object([
                    "model": .string(settings.model), "speed": .string(settings.speed),
                    "effort": .string(settings.effort), "temp": .number(settings.temp),
                    "memory": .bool(settings.memory), "cites": .bool(settings.cites), "web": .bool(settings.web),
                ]), "connectors": .array(connectors.filter(\.on).map { .string($0.name) }),
            ]
            let accepted = live.submit(
                payload.text,
                files: payload.files.map {
                    .init(id: $0.id, name: $0.name, mediaType: $0.mimeType, url: $0.url, size: $0.bytes)
                }, metadata: metadata)
            self.live = live
            collectLive()
            if !accepted {
                if !payload.text.isEmpty || !payload.files.isEmpty {
                    queue.insert(payload, at: 0)
                } else {
                    flash("Add a message to send with the context", at: time)
                }
            }
            return
        }
        sequence &+= 1
        append(
            .init(
                id: sequence, isUser: true, draft: payload, text: payload.text, model: settings.model, mode: mode,
                phase: .done, shownWords: 0, error: nil, action: nil, demo: false, approval: nil, deciding: false))
        sequence &+= 1
        append(
            .init(
                id: sequence, isUser: false, draft: payload, text: "", model: settings.model, mode: mode,
                phase: .waiting, shownWords: 0, error: nil, action: nil, demo: false, approval: nil, deciding: false))
        begin(payload, messageID: sequence, at: time)
    }
    mutating func begin(_ payload: Draft, messageID: UInt64, at time: Double) {
        requestSequence &+= 1
        let request = Request(
            generation: requestSequence, messageID: messageID, draft: payload, mode: mode, settings: settings,
            connectors: connectors.filter(\.on).map(\.name))
        pending = request
        effects.append(.send(request))
        effects.append(.announcement("Assistant is working…"))
    }
    @discardableResult public mutating func complete(generation: UInt64, reply: Reply?, at time: Double) -> Bool {
        guard accepts(time), let request = pending, request.generation == generation,
            let i = messages.firstIndex(where: { $0.id == request.messageID })
        else { return false }
        tick(time)
        pending = nil
        let reply = reply ?? .init()
        messages[i].text = reply.text
        messages[i].action = reply.needsApproval
        messages[i].demo = reply.demo
        messages[i].shownWords = 0
        if !reply.text.isEmpty, !reducedMotion {
            messages[i].phase = .streaming
            streamNext = time + wordDelay
        } else {
            finishMessage(i, at: time)
        }
        return true
    }
    var wordDelay: Double {
        let ms = model.wordDelays[settings.speed] ?? 45
        return ms.isFinite ? max(0.008, ms * 0.85 / 1000) : 0.03825
    }
    mutating func finishMessage(_ index: Int, at time: Double) {
        messages[index].shownWords = messages[index].text.components(separatedBy: " ").count
        messages[index].phase = messages[index].action == nil ? .done : .approval
        streamNext = nil
        effects.append(
            .announcement(
                messages[index].text
                    + (messages[index].action.map { " Needs your approval: \($0.tool), \($0.summary)" } ?? "")))
        if messages[index].phase == .done { next(at: time) }
    }
    mutating func next(at time: Double) {
        guard !queue.isEmpty, !busy else { return }
        let next = queue.removeFirst()
        run(next, at: time)
    }
    @discardableResult public mutating func fail(generation: UInt64, message: String, at time: Double) -> Bool {
        guard accepts(time), let request = pending, request.generation == generation,
            let i = messages.firstIndex(where: { $0.id == request.messageID })
        else { return false }
        tick(time)
        pending = nil
        messages[i].phase = .error
        messages[i].error = message.isEmpty ? UIStrings.Status.somethingWentWrong : String(message.prefix(300))
        effects.append(.error(message))
        effects.append(.announcement("The reply failed"))
        next(at: time)
        return true
    }
    @discardableResult public mutating func retry(messageID: UInt64, at time: Double) -> Bool {
        guard accepts(time), !busy, let i = messages.firstIndex(where: { $0.id == messageID && $0.phase == .error })
        else { return false }
        tick(time)
        messages[i].phase = .waiting
        messages[i].error = nil
        messages[i].text = ""
        begin(messages[i].draft, messageID: messageID, at: time)
        return true
    }
    @discardableResult public mutating func decide(messageID: UInt64, approved: Bool, at time: Double) -> Bool {
        guard accepts(time), pendingApproval == nil,
            let i = messages.firstIndex(where: { $0.id == messageID && $0.phase == .approval }),
            let action = messages[i].action, !messages[i].deciding, messages[i].approval == nil
        else { return false }
        tick(time)
        messages[i].deciding = true
        if messages[i].demo {
            messages[i].deciding = false
            messages[i].approval = .init(approved: approved, confirmed: false)
            messages[i].phase = .done
            next(at: time)
        } else {
            requestSequence &+= 1
            let request = ApprovalRequest(
                generation: requestSequence, messageID: messageID, action: action, approved: approved)
            pendingApproval = request
            effects.append(.approval(request))
        }
        return true
    }
    @discardableResult public mutating func completeApproval(generation: UInt64, confirmed: Bool, at time: Double)
        -> Bool
    {
        guard accepts(time), let request = pendingApproval, request.generation == generation,
            let i = messages.firstIndex(where: { $0.id == request.messageID && $0.deciding })
        else { return false }
        tick(time)
        pendingApproval = nil
        let approval = Approval(approved: request.approved, confirmed: confirmed)
        messages[i].approval = approval
        messages[i].deciding = false
        messages[i].phase = .done
        effects.append(.announcement(approval.text))
        next(at: time)
        return true
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        tick(time)
        if live != nil {
            live?.stop()
            collectLive()
        }
        if let pending { effects.append(.cancel(pending.generation)) }
        if let pendingApproval { effects.append(.cancel(pendingApproval.generation)) }
        pending = nil
        pendingApproval = nil
        streamNext = nil
        requestSequence &+= 1
        for i in messages.indices
        where !messages[i].isUser && [.waiting, .streaming, .approval].contains(messages[i].phase) {
            messages[i].phase = .done
            messages[i].deciding = false
        }
        queue = []
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        effects = []
        cancel(at: time)
        live?.unmount()
        collectLive()
        disposed = true
        visible = false
        layout = nil
        panel = nil
        generation &+= 1
        fileGeneration &+= 1
        noteDeadline = nil
        dockingStarted = nil
        modeStarted = nil
        panelStarted = nil
    }
    static func clamp(_ range: NSRange, to text: String) -> NSRange {
        let length = text.utf16.count
        let start = min(length, max(0, range.location))
        return NSRange(location: start, length: min(length - start, max(0, range.length)))
    }
}
