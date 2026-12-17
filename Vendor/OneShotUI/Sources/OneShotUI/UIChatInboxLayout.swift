import Foundation

extension UIChatInbox {
    public enum Mode: Sendable { case threePanes, twoPanes, narrow }
    public struct Layout: Sendable {
        public let bounds: Rect, mode: Mode, list, thread, details, overlay: Rect?, search, header, log, composer,
            composerEditor, send: Rect
    }
    public struct Bubble: Sendable {
        public let id: String, from: UIInboxMessage.Sender, status: UIInboxMessage.Status?, text: String,
            lines: [String], width, height, textHeight, y: Double
    }
    public struct EditorDescription: Sendable {
        public let editor: Editor, id, text, placeholder: String, rect, clip: Rect, fontSize, opacity: Double
    }
    public var layout: Layout? { layoutCache }
    public var messageContentHeight: Double { threadHeight }
    public var typingIsVisible: Bool {
        guard threadIsShown, let g = layoutCache else { return false }
        let rect = Rect(g.log.x + 12, g.log.y + threadHeight - 42 - threadOffset, 52, 28).clipped(to: g.log).clipped(
            to: drawingViewport ?? g.bounds)
        return rect.width > 0 && rect.height > 0
    }
    public var maximumThreadScroll: Double { max(0, threadHeight - (layoutCache?.log.height ?? 0)) }
    public var maximumListScroll: Double {
        max(0, listHeight - (layoutCache?.list.map { $0.height - (coarse ? 64 : 52) } ?? 0))
    }
    public var maximumDetailsScroll: Double {
        max(0, detailsHeight - (layoutCache?.details?.height ?? layoutCache?.overlay.map { $0.height - 48 } ?? 0))
    }
    /// Pure geometry: fixed source480 height, width thresholds belong to the
    /// inbox itself, not the containing screen or the size of its thread pane.
    public func geometry(in bounds: Rect, coarse: Bool = false) -> Layout {
        let w = max(0, bounds.width)
        let h = 480.0
        let mode: Mode = w >= 860 ? .threePanes : (w >= 620 ? .twoPanes : .narrow)
        let listW = mode == .threePanes ? 260.0 : (mode == .twoPanes ? 220 : w)
        let showList = mode != .narrow || pane == .list
        let showThread = mode != .narrow || pane == .thread
        let list = showList ? Rect(bounds.x, bounds.y, listW, h) : nil
        let thread =
            showThread && current != nil
            ? Rect(
                bounds.x + (mode == .narrow ? 0 : listW), bounds.y,
                max(0, w - (mode == .narrow ? 0 : listW) - (mode == .threePanes ? 240 : 0)), h) : nil
        let detail = mode == .threePanes ? Rect(bounds.x + max(0, w - 240), bounds.y, 240, h) : nil
        let search =
            list.map { Rect($0.x + 10, $0.y + 10, max(0, $0.width - 20), coarse ? 44 : 32) } ?? Rect(0, 0, 0, 0)
        let header = thread.map { Rect($0.x, $0.y, $0.width, 54) } ?? Rect(0, 0, 0, 0)
        let formH = coarse ? 46.0 : 38.0
        let composer =
            thread.map { Rect($0.x + 10, $0.y + h - 10 - formH, max(0, $0.width - 20), formH) } ?? Rect(0, 0, 0, 0)
        let sendSide = coarse ? 36.0 : 28.0
        let send = Rect(composer.x + max(0, composer.width - sendSide - 4), composer.y + 4, sendSide, sendSide)
        let editor = Rect(composer.x + 16, composer.y + 4, max(0, composer.width - sendSide - 26), coarse ? 36 : 28)
        let log =
            thread.map { Rect($0.x, $0.y + 54, $0.width, max(0, composer.y - 10 - ($0.y + 54))) } ?? Rect(0, 0, 0, 0)
        let overlay: Rect? =
            mode != .threePanes && thread != nil && (details || detailMotion.isAnimating || detailMotion.value > 0)
            ? thread.map {
                let width = min(260, $0.width * 0.85)
                return Rect($0.x + $0.width - width + width * (1 - detailMotion.value), $0.y, width, $0.height)
            } : nil
        return .init(
            bounds: Rect(bounds.x, bounds.y, w, h), mode: mode, list: list, thread: thread, details: detail,
            overlay: overlay, search: search, header: header, log: log, composer: composer, composerEditor: editor,
            send: send)
    }
    /// Cached typography and scroll geometry only; no timestamp/visibility work.
    /// Actual placement may change every frame without reshaping any message.
    public mutating func prepare(in bounds: Rect, coarse: Bool = false, viewport: Rect? = nil) {
        guard [bounds.x, bounds.y, bounds.width].allSatisfy(\.isFinite), bounds.width > 0 else { return }
        preparedWidth = bounds.width
        self.coarse = coarse
        drawingViewport = viewport
        var g = geometry(in: bounds, coarse: coarse)
        if g.thread != nil, !hadThread, details, g.mode != .threePanes {
            detailMotion.reset(0)
            detailMotion.retarget(1, at: lastTime, duration: 0.35, curve: .spring, snap: !visible || reducedMotion)
            g = geometry(in: bounds, coarse: coarse)
        }
        if g.thread == nil {
            detailMotion.reset(details ? 1 : 0)
            threadMotion.reset(1)
            scrollMotion.reset(0)
            threadOffset = 0
            preparedConversationID = nil
            messageEntries = [:]
            typingEntry = nil
            typingExit = nil
        }
        hadThread = g.thread != nil
        layoutCache = g
        listHeight = Double(shown.count) * 57
        listOffset = min(maximumListScroll, max(0, listOffset))
        detailsHeight =
            16 + 64 + 10 + 20 + 6 + 18 + (allowsCall || allowsProfile ? 44 : 0) + 12 + 96 + 8 + Double(
                current?.files.count ?? 0) * 24 + 16
        detailsOffset = min(maximumDetailsScroll, max(0, detailsOffset))
        let c = current
        let typingNow = isTyping
        if typingNow != previousTyping {
            if g.thread != nil, visible, !reducedMotion {
                if typingNow {
                    typingEntry = lastTime
                    typingExit = nil
                } else {
                    typingExit = lastTime
                    typingEntry = nil
                }
            }
            previousTyping = typingNow
        }
        let key =
            "\(dataRevision)|\(c?.id ?? "")|\(g.log.width)|\(g.mode == .narrow)|\(coarse)|\(typingNow)|\(typingExit != nil)"
        if g.thread != nil, key != bubbleKey || preparedConversationID != c?.id {
            let oldIDs = Set(preparedMessages.keys)
            let messages = c?.messages ?? []
            let maxWidth = max(1, (g.log.width - 24) * (g.mode == .narrow ? 0.84 : 0.70))
            let sameThread = preparedConversationID == c?.id
            if !sameThread { messageEntries = [:] }
            preparedConversationID = c?.id
            var next: [String: Bubble] = [:]
            var known: [String: UIInboxMessage] = [:]
            var y = 48.0
            for message in messages {
                let lines: [String]
                let textHeight: Double
                let width: Double
                if let previous = bubbleCache[message.id], previous.text == message.text, bubbleMeasureWidth == maxWidth
                {
                    lines = previous.lines
                    textHeight = previous.textHeight
                    width = previous.width
                } else {
                    lines = UIFeedbackText.lines(message.text, width: max(1, maxWidth - 24), size: 13)
                    textHeight = Double(max(1, lines.count)) * 18.85
                    width = min(maxWidth, max(24, (lines.map { UIFeedbackText.width($0, size: 13) }.max() ?? 0) + 24))
                    textMetricRevision += 1
                }
                let height = textHeight + 16 + (message.status == .failed ? (coarse ? 34 : 22) : 0)
                next[message.id] = .init(
                    id: message.id, from: message.from, status: message.status, text: message.text, lines: lines,
                    width: width, height: height, textHeight: textHeight, y: y)
                known[message.id] = message
                y += height + 6
                if sameThread, mounted, visible, !reducedMotion, !oldIDs.contains(message.id) {
                    messageEntries[message.id] = lastTime
                }
            }
            bubbleCache = next
            preparedMessages = known
            threadHeight = y + (typingNow || typingExit != nil ? 30 : 0) + 12
            bubbleKey = key
            bubbleMeasureWidth = maxWidth
            mounted = true
        }
        let effectKey = "\(selectedID)|\(c?.id ?? "")|\(c?.messages.count ?? 0)|\(typingNow)"
        if effectKey != lastThreadKey {
            let changedConversation = lastThreadKey.components(separatedBy: "|").dropFirst().first != (c?.id ?? "")
            if changedConversation, direction != 0 {
                threadMotion.reset(0)
                threadMotion.retarget(1, at: lastTime, duration: 0.3, curve: .spring, snap: !visible || reducedMotion)
            }
            if g.thread != nil {
                scrollMotion.retarget(
                    maximumThreadScroll, at: lastTime, duration: 0.2, curve: .easeOut, snap: !visible || reducedMotion)
                threadOffset = scrollMotion.value
                effects.append(.revealThreadBottom)
            }
            lastThreadKey = effectKey
        }
        threadOffset = min(maximumThreadScroll, max(0, threadOffset))
        if !scrollMotion.isAnimating { scrollMotion.reset(threadOffset) }
    }
    public func editors(id: String = "chat.inbox", viewport: Rect? = nil) -> [EditorDescription] {
        guard let g = layoutCache else { return [] }
        let clip = viewport ?? g.bounds
        var result: [EditorDescription] = []
        if g.list != nil {
            result.append(
                .init(
                    editor: .search, id: id + ".search", text: query, placeholder: "Search",
                    rect: Rect(g.search.x + 10, g.search.y, max(0, g.search.width - 20), g.search.height),
                    clip: g.search.clipped(to: clip), fontSize: coarse ? 16 : 13, opacity: 1))
        }
        if g.thread != nil {
            result.append(
                .init(
                    editor: .composer, id: id + ".composer", text: draft, placeholder: "Write a message",
                    rect: g.composerEditor, clip: g.composerEditor.clipped(to: clip), fontSize: coarse ? 16 : 13,
                    opacity: 1))
        }
        return result
    }
    public func conversationRect(_ id: String) -> Rect? {
        guard let g = layoutCache, let list = g.list, let index = shown.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        return Rect(list.x, list.y + (coarse ? 64 : 52) + Double(index) * 57 - listOffset, list.width, 57)
    }
    public func bubbleRect(_ id: String) -> Rect? {
        guard let g = layoutCache, let b = bubbleCache[id], g.thread != nil else { return nil }
        let x = b.from == .me ? g.log.x + g.log.width - 12 - b.width : g.log.x + 12
        return Rect(x + threadX, g.log.y + b.y - threadOffset, b.width, b.height)
    }
    @discardableResult public mutating func scrollThread(by delta: Double) -> Bool {
        guard delta.isFinite else { return false }
        let next = min(maximumThreadScroll, max(0, threadOffset + delta))
        let changed = next != threadOffset
        threadOffset = next
        scrollMotion.reset(next)
        return changed
    }
    @discardableResult public mutating func scrollList(by delta: Double) -> Bool {
        guard delta.isFinite else { return false }
        let next = min(maximumListScroll, max(0, listOffset + delta))
        let changed = next != listOffset
        listOffset = next
        return changed
    }
    @discardableResult public mutating func scrollDetails(by delta: Double) -> Bool {
        guard delta.isFinite else { return false }
        let next = min(maximumDetailsScroll, max(0, detailsOffset + delta))
        let changed = next != detailsOffset
        detailsOffset = next
        return changed
    }
}
