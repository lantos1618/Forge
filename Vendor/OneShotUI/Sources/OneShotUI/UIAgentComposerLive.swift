import Foundation

extension UIAgentComposer {
    /// Run `.live` effects through `UIAIChatExecution` or your own transport.
    /// Deliver each chunk with its request generation.
    @discardableResult public mutating func receive(_ chunk: UIAIChunk, generation: UInt64, at time: Double) -> Bool {
        guard accepts(time), live != nil else { return false }
        tick(time)
        let accepted = live?.receive(chunk, generation: generation) ?? false
        collectLive()
        return accepted
    }
    @discardableResult public mutating func finish(generation: UInt64, error: UIAIChatError? = nil, at time: Double)
        -> Bool
    {
        guard accepts(time), live != nil else { return false }
        tick(time)
        let accepted = live?.finish(generation: generation, failure: error) ?? false
        collectLive()
        if accepted, !busy { next(at: time) }
        return accepted
    }
    @discardableResult public mutating func completeToolApproval(
        _ request: UIAIChatState.ApprovalRequest, result: UIAIValue?, error: String? = nil, at time: Double
    ) -> Bool {
        guard accepts(time), live != nil else { return false }
        tick(time)
        let accepted = live?.completeApproval(request, result: result, error: error) ?? false
        collectLive()
        if accepted, !busy { next(at: time) }
        return accepted
    }
    @discardableResult public mutating func regenerate(at time: Double) -> Bool {
        guard accepts(time), live != nil, !busy else { return false }
        tick(time)
        live?.regenerate()
        collectLive()
        return true
    }
    public mutating func acknowledgeCopy(generation: UInt64, success: Bool, at time: Double) {
        guard accepts(time), generation == copySequence, let id = copyMessageID else { return }
        tick(time)
        var action = liveActions[id] ?? .init()
        action.copied = success
        liveActions[id] = action
        copyDeadline = success ? time + 2 : nil
    }
}

extension UIAgentComposer {
    mutating func collectLive() {
        guard live != nil else { return }
        for effect in live!.takeEffects() { effects.append(.live(effect)) }
    }
    mutating func activateLive(_ value: String, at time: Double) -> Bool {
        guard live != nil, value.hasPrefix(prefix + ".live.") else { return false }
        let part = String(value.dropFirst((prefix + ".live.").count))
        if part == "latest" {
            liveConversation.jump()
            return true
        }
        if part == "retry" { return regenerate(at: time) }
        if part.hasPrefix("tool."), let split = part.range(of: ".", options: .backwards),
            part.distance(from: part.startIndex, to: split.lowerBound) >= 5
        {
            let id = String(part[part.index(part.startIndex, offsetBy: 5)..<split.lowerBound])
            let answer = String(part[split.upperBound...])
            guard ["approve", "deny"].contains(answer) else { return false }
            let accepted = live?.decideTool(id, approved: answer == "approve") ?? false
            collectLive()
            return accepted
        }
        if part.hasSuffix(".toggle") {
            let key = String(part.dropLast(7))
            if liveExpanded.contains(key) { liveExpanded.remove(key) } else { liveExpanded.insert(key) }
            return true
        }
        if part.hasPrefix("copy.") {
            let id = String(part.dropFirst(5))
            guard let message = live?.messages.first(where: { $0.id == id }) else { return false }
            copySequence &+= 1
            copyMessageID = id
            effects.append(.copy(generation: copySequence, text: message.text))
            return true
        }
        if part.hasPrefix("sourceFor."), let split = part.range(of: ".", options: .backwards),
            part.distance(from: part.startIndex, to: split.lowerBound) >= 10,
            let index = Int(part[split.upperBound...]),
            let message = live?.messages.first(where: {
                $0.id == String(part[part.index(part.startIndex, offsetBy: 10)..<split.lowerBound])
            }), message.sources.indices.contains(index)
        {
            let url = message.sources[index].url
            guard let scheme = URL(string: url)?.scheme?.lowercased(), ["https", "http"].contains(scheme) else {
                return false
            }
            effects.append(.openURL(url))
            return true
        }
        return false
    }
    mutating func prepareLive(in rect: Rect) {
        guard let live else {
            liveLayout = nil
            return
        }
        var extra: [String: Double] = [:]
        for message in live.messages where message.role == .user {
            if case .array(let values)? = message.metadata?["context"] {
                extra[message.text] = max(extra[message.text] ?? 0, Double(values.count) * 24)
            }
        }
        let measure: (String, Double) -> Double = { text, width in
            Double(Self.wrap(text, width: width).count) * 20 + (extra[text] ?? 0)
        }
        liveConversation.synchronize(messages: live.messages, in: rect, expanded: liveExpanded, measureText: measure)
        liveLayout = liveConversation.layout(messages: live.messages, in: rect, measureText: measure)
        logVertical = liveConversation.offset
        logMaximum = max(0, liveConversation.contentHeight - rect.height)
        followLatest = liveConversation.pinned
    }
    func drawLive<L: ControlDrawing>(id: String, focused: String?, into list: inout L) {
        guard let live, let g = liveLayout else { return }
        let hitStart = list.hits.count
        list.commands.append(.clip(g.bounds))
        for item in g.items where live.messages.indices.contains(item.index) {
            let message = live.messages[item.index]
            if message.role == .user {
                // Source AcLiveMessage lists context and filenames above its
                // user bubble. Retain the shared row's height/scroll metrics.
                let context: [String]
                if case .array(let values)? = message.metadata?["context"] {
                    context = values.compactMap(\.string)
                } else {
                    context = []
                }
                let names = message.parts.compactMap {
                    if case .file(let file) = $0 { return file.name }
                    return nil
                }
                let labels = context + names
                var y = item.rect.y
                for label in labels {
                    let width = min(item.rect.width * 0.82, Self.textWidth(label, size: 11) + 16)
                    UIControls.badge(
                        label, tone: context.contains(label) ? .information : .neutral,
                        in: Rect(item.rect.x + item.rect.width - width, y, width, 20), into: &list)
                    y += 24
                }
                if !message.text.isEmpty {
                    let width = item.rect.width * 0.82
                    let textHeight = Double(Self.wrap(message.text, width: width - 24).count) * 20 + 16
                    let r = Rect(item.rect.x + item.rect.width - width, y, width, textHeight)
                    list.commands.append(.rounded(r, 14, .raised))
                    UIChatMessageDrawing.drawLines(message.text, in: r.inset(10), into: &list)
                }
            } else {
                var drawing = DrawingList<L.Action>(width: g.bounds.width, height: g.bounds.height)
                UIChatMessageDrawing.draw(
                    message, layout: item.message, id: id + ".live", expanded: liveExpanded,
                    actions: liveActions[message.id] ?? .init(), busy: busy,
                    allowRetry: message.id == live.messages.last?.id, into: &drawing)
                // Source composer messages hide feedback but retain copy and
                // retry controls. Draw the library's parts without name chrome.
                let actionValues = Set(drawing.hits.filter { $0.value.contains(".rate.") }.map(\.value))
                let actionRects = drawing.hits.filter { actionValues.contains($0.value) }.map(\.rect)
                for command in drawing.commands {
                    if case .text(_, let text, _, _, _) = command, text == "●  Assistant" { continue }
                    if case .centerText(let rect, _, _, _, _) = command, actionRects.contains(rect) { continue }
                    list.commands.append(command)
                }
                for var hit in drawing.hits where !actionValues.contains(hit.value) {
                    if hit.value.hasPrefix(id + ".live.source.") {
                        hit.value =
                            id + ".live.sourceFor." + message.id + "."
                            + String(hit.value.dropFirst((id + ".live.source.").count))
                    }
                    list.hits.append(hit)
                }
            }
        }
        list.commands.append(.unclip)
        for index in list.hits.indices.reversed() where index >= hitStart {
            list.hits[index].rect = list.hits[index].rect.clipped(to: g.bounds)
            if list.hits[index].rect.width <= 0 || list.hits[index].rect.height <= 0 { list.hits.remove(at: index) }
        }
        if !liveConversation.pinned, logMaximum > 0 {
            UIControls.button(
                "Jump to latest", in: g.jump, variant: .secondary, icon: .arrowDown, action: .choose,
                value: id + ".live.latest", into: &list)
        }
    }
}
