import Foundation

public enum UIChatMessage {
    /// Assistant name and the space reserved for host-rendered avatar content.
    /// Dimensions are points, clamped to 0...256; nonfinite values use the 8pt default.
    public struct Header: Sendable, Equatable {
        public static let maximumAvatarDimension = 256.0
        public let name: String, avatarWidth: Double, avatarHeight: Double
        public init(name: String = UIStrings.Accessibility.assistant, avatarWidth: Double = 8, avatarHeight: Double = 8)
        {
            self.name = name
            self.avatarWidth = Self.dimension(avatarWidth)
            self.avatarHeight = Self.dimension(avatarHeight)
        }
        private static func dimension(_ value: Double) -> Double {
            value.isFinite ? min(maximumAvatarDimension, max(0, value)) : 8
        }
        public var height: Double { max(17, avatarHeight) }
    }
    public struct Block: Sendable {
        public enum Kind: Sendable { case name, text, reasoning, tool, file, error, sources, actions, system, typing }
        public let kind: Kind, rect: Rect, partIndex: Int?, key: String
        public init(kind: Kind, rect: Rect, partIndex: Int? = nil, key: String = "") {
            self.kind = kind
            self.rect = rect
            self.partIndex = partIndex
            self.key = key
        }
    }
    public struct Layout: Sendable {
        public let bounds: Rect, blocks: [Block], height: Double
        public let header: Header
        public init(bounds: Rect, blocks: [Block], height: Double, header: Header = .init()) {
            self.bounds = bounds
            self.blocks = blocks
            self.height = height
            self.header = header
        }
    }
    public static func layout(
        _ message: UIAIMessage, in rect: Rect, expanded: Set<String> = [], collapsed: Set<String> = [],
        header: Header = .init(), measureText: ((String, Double) -> Double)? = nil
    ) -> Layout {
        let user = message.role == .user
        let width = max(1, rect.width * (user ? 0.85 : 0.94))
        let x = user ? rect.x + rect.width - width : rect.x
        var y = rect.y
        var blocks: [Block] = []
        func add(_ kind: Block.Kind, _ height: Double, _ index: Int? = nil, _ key: String = "") {
            blocks.append(.init(kind: kind, rect: Rect(x, y, width, max(0, height)), partIndex: index, key: key))
            y += height + 8
        }
        func textHeight(_ text: String, _ w: Double) -> Double {
            measureText?(text, w) ?? Double(
                max(1, TextTypography.chunks(text, width: max(1, w), size: 13, mono: false).count)) * 20
        }
        if message.role == .system {
            add(.system, textHeight(message.text, width))
            return .init(bounds: rect, blocks: blocks, height: max(20, y - rect.y))
        }
        if user { return userLayout(message, in: rect) }
        if !user { add(.name, header.height) }
        let visible = message.parts.contains {
            switch $0 {
            case .source, .data: return false
            default: return true
            }
        }
        if message.status == .streaming, !visible { add(.typing, UITypingDots.height) }
        for (i, part) in message.parts.enumerated() {
            let key = message.id + ".part.\(i)"
            switch part {
            case .text(let p):
                if !p.text.isEmpty {
                    add(
                        .text,
                        (user
                            ? Double(
                                max(
                                    1,
                                    TextTypography.chunks(p.text, width: max(1, width - 24), size: 13, mono: false)
                                        .count)) * 20 : textHeight(p.text, width)) + (user ? 16 : 0), i, key)
                }
            case .reasoning(let p):
                let open = !collapsed.contains(key) && (expanded.contains(key) || p.state == .streaming)
                add(.reasoning, 34 + (open ? textHeight(p.text, width - 24) + 16 : 0), i, key)
            case .tool(let p):
                let open = expanded.contains(key)
                var height = 34.0
                if open {
                    if p.args != nil || p.argsText != nil {
                        height += 22 + min(160, textHeight(p.args?.display() ?? p.argsText ?? "", width - 24))
                    }
                    if p.state == .done, p.approval?.approved != false {
                        height += 22 + min(160, textHeight(p.result?.display() ?? "null", width - 24))
                    }
                    if p.state == .denied || p.state == .error { height += 38 }
                }
                if p.state == .awaitingApproval {
                    height +=
                        106 + textHeight(p.approval?.summary ?? "Review and approve this action", width - 40) + Double(
                            UIChatApproval.rows(p.args).count) * 22
                }
                add(.tool, height, i, key)
            case .file: add(.file, 38, i, key)
            case .error(let s):
                add(
                    .error, max(42, textHeight(s.isEmpty ? UIStrings.Status.somethingWentWrong : s, width - 80) + 16),
                    i, key)
            case .source, .data: break
            }
        }
        if !user, !message.sources.isEmpty {
            add(.sources, 32 * ceil(Double(message.sources.count) / max(1, floor(width / 180))))
        }
        if !user, message.status != .streaming { add(.actions, 28) }
        return .init(
            bounds: Rect(rect.x, rect.y, rect.width, max(0, y - rect.y - 8)), blocks: blocks,
            height: max(24, y - rect.y - 8), header: header)
    }
    /// Message's user branch extracts files first and joins all nonempty text
    /// parts, regardless of their order in the stream's parts array.
    private static func userLayout(_ message: UIAIMessage, in rect: Rect) -> Layout {
        let width = max(0, rect.width * 0.85)
        let right = rect.x + rect.width
        guard width > 0 else { return .init(bounds: Rect(rect.x, rect.y, rect.width, 24), blocks: [], height: 24) }
        var blocks: [Block] = []
        var row: [(index: Int, width: Double)] = []
        var rowWidth = 0.0
        var y = rect.y
        func finishRow() {
            guard !row.isEmpty else { return }
            var x = right - rowWidth
            for file in row {
                blocks.append(
                    .init(
                        kind: .file, rect: Rect(x, y, file.width, 48), partIndex: file.index,
                        key: message.id + ".part.\(file.index)"))
                x += file.width + 6
            }
            y += 54
            row = []
            rowWidth = 0
        }
        for (index, part) in message.parts.enumerated() {
            guard case .file(let file) = part else { continue }
            let tileWidth = UIAttachmentChipDrawing.width(file, availableWidth: width)
            if !row.isEmpty, rowWidth + 6 + tileWidth > width { finishRow() }
            rowWidth += (row.isEmpty ? 0 : 6) + tileWidth
            row.append((index, tileWidth))
        }
        finishRow()
        let text = message.text
        if !text.isEmpty {
            let lines = TextTypography.chunks(text, width: max(1, width - 24), size: 13, mono: false)
            let bubbleWidth = min(
                width, max(24, (lines.map { UIToolbarDrawing.width($0.text, size: 13) }.max() ?? 0) + 24))
            let height = Double(max(1, lines.count)) * 20 + 16
            let firstText = message.parts.firstIndex {
                if case .text(let part) = $0 { return !part.text.isEmpty }
                return false
            }
            blocks.append(
                .init(
                    kind: .text, rect: Rect(right - bubbleWidth, y, bubbleWidth, height), partIndex: firstText,
                    key: firstText.map { message.id + ".part.\($0)" } ?? message.id + ".text"))
            y += height
        } else if !blocks.isEmpty {
            y -= 6
        }
        let height = max(24, y - rect.y)
        return .init(bounds: Rect(rect.x, rect.y, rect.width, height), blocks: blocks, height: height)
    }
    static func fileSize(_ count: Int) -> String { UIAttachmentChipDrawing.fileSize(count) }
}

public struct UIChatMessageActions: Sendable, Equatable {
    public var rating = 0, copied = false
    public init() {}
    public mutating func rate(_ rating: Int) {
        guard [-1, 1].contains(rating) else { return }
        self.rating = self.rating == rating ? 0 : rating
    }
}
public struct UIChatReasoning: Sendable, Equatable {
    public var userOpen: Bool?, startedAt: Double?, finishedSeconds: Double?
    public init(defaultOpen: Bool? = nil) { userOpen = defaultOpen }
    public func isOpen(streaming: Bool) -> Bool { userOpen ?? streaming }
    public mutating func synchronize(streaming: Bool, at time: Double) {
        guard time.isFinite else { return }
        if streaming, startedAt == nil { startedAt = time }
        if !streaming, let start = startedAt {
            finishedSeconds = max(1, (time - start).rounded())
            startedAt = nil
        }
    }
    public mutating func toggle(streaming: Bool) { userOpen = !isOpen(streaming: streaming) }
    public func label(streaming: Bool, at time: Double) -> String {
        streaming
            ? "Thinking… \(String(format:"%.1f",max(0,time-(startedAt ?? time))))s"
            : finishedSeconds.map { "Thought for \(Int($0))s" } ?? "Reasoning"
    }
}
public enum UIChatMessageDrawing {
    /// When overriding the header, supply geometry that matches the layout.
    /// Avatar commands and hits clip to the supplied avatar bounds.
    public static func draw<List: ControlDrawing>(
        _ message: UIAIMessage, layout: UIChatMessage.Layout, id: String = "chat", expanded: Set<String> = [],
        actions: UIChatMessageActions = .init(), busy: Bool = false, allowRetry: Bool = true, available: Bool = true,
        armedTools: Set<String>? = nil, reasoningLabels: [String: String] = [:], previewKeys: [String: String] = [:],
        attachmentPoses: [String: UIAttachmentChip.Pose] = [:], header: UIChatMessage.Header? = nil,
        avatarRenderer: ((Rect, inout List) -> Void)? = nil, typingTime: Double = 0, reducedMotion: Bool = false,
        textRenderer: ((String, Rect, Bool, inout List) -> Void)? = nil, into list: inout List
    ) {
        func button(_ title: String, _ rect: Rect, _ value: String, _ disabled: Bool = false) {
            UIControls.button(
                title, in: rect, variant: .ghost, state: disabled ? .disabled : .normal,
                action: available ? .choose : nil, value: value, into: &list)
        }
        for block in layout.blocks {
            let r = block.rect
            let key = id + "." + block.key
            switch block.kind {
            case .name:
                let header = header ?? layout.header
                let avatarWidth = min(max(0, r.width), header.avatarWidth)
                let avatarHeight = min(max(0, r.height), header.avatarHeight)
                let avatar = Rect(r.x, r.y + (r.height - avatarHeight) / 2, avatarWidth, avatarHeight)
                if avatarWidth > 0, avatarHeight > 0 {
                    if let avatarRenderer {
                        let firstHit = list.hits.count
                        list.commands.append(.clip(avatar))
                        avatarRenderer(avatar, &list)
                        list.commands.append(.unclip)
                        if list.hits.count > firstHit {
                            for index in firstHit..<list.hits.count {
                                let clipped = list.hits[index].rect.clipped(to: avatar)
                                list.hits[index].rect = clipped
                                if clipped.width <= 0 || clipped.height <= 0 {
                                    list.hits[index].accessibility.hidden = true
                                    list.hits[index].accessibility.enabled = false
                                }
                            }
                        }
                    } else {
                        list.commands.append(.ellipse(avatar, .accent))
                    }
                }
                let nameX = r.x + avatarWidth + 6
                let nameWidth = max(0, r.width - avatarWidth - 6)
                if nameWidth > 0 {
                    list.commands.append(
                        .text(Rect(nameX, r.y + (r.height - 17) / 2, nameWidth, 17), header.name, 12, .muted, false))
                }
            case .typing:
                UITypingDotsDrawing.draw(
                    in: r, id: id + ".typing." + message.id, time: typingTime, reducedMotion: reducedMotion, into: &list
                )
            case .system: list.text(message.text, r.x, r.y, r.width, size: 12, ink: .muted)
            case .text:
                if message.role == .user {
                    list.commands.append(.rounded(r, 14, .text))
                    list.commands.append(
                        .rounded(
                            Rect(
                                r.x + max(0, r.width - 28), r.y + max(0, r.height - 28), min(28, r.width),
                                min(28, r.height)), 4, .text))
                    drawLines(
                        message.text, in: Rect(r.x + 12, r.y + 8, max(0, r.width - 24), max(0, r.height - 16)),
                        ink: .onPrimary, into: &list)
                } else {
                    guard let i = block.partIndex, case .text(let p) = message.parts[i] else { continue }
                    if let textRenderer {
                        textRenderer(p.text, r, message.status == .streaming && p.state != .done, &list)
                    } else {
                        drawMarkdown(p.text, in: r, into: &list)
                    }
                }
            case .reasoning:
                guard let i = block.partIndex, case .reasoning(let p) = message.parts[i] else { continue }
                list.commands.append(.roundedStroke(r, 8, 1, .line))
                button(
                    reasoningLabels[block.key] ?? (p.state == .streaming ? UIStrings.Status.thinking : "Reasoning"),
                    Rect(r.x, r.y, r.width, 34), key + ".toggle")
                if r.height > 34 {
                    drawLines(
                        p.text, in: Rect(r.x + 12, r.y + 42, max(0, r.width - 24), r.height - 42), ink: .muted,
                        into: &list)
                }
            case .tool:
                guard let i = block.partIndex, case .tool(let p) = message.parts[i] else { continue }
                list.commands.append(.roundedStroke(r, 8, 1, .line))
                list.commands.append(.rounded(Rect(r.x, r.y, r.width, 34), 8, .raised))
                button(p.name, Rect(r.x + 4, r.y, max(0, r.width - 140), 34), key + ".toggle")
                list.text(
                    p.approval?.approved == false ? UIStrings.Status.denied : p.state.label, r.x + r.width - 130,
                    r.y + 8, 120, size: 11, ink: p.state == .awaitingApproval ? .warning : .muted)
                var y = r.y + 42
                if expanded.contains(block.key) {
                    if p.args != nil || p.argsText != nil {
                        list.text("Arguments", r.x + 12, y, r.width - 24, size: 11, ink: .muted)
                        y += 20
                        let h = min(
                            160,
                            Double(
                                TextTypography.chunks(
                                    p.args?.display() ?? p.argsText ?? "", width: r.width - 24, size: 12, mono: true
                                ).count) * 19)
                        drawLines(
                            p.args?.display() ?? p.argsText ?? "", in: Rect(r.x + 12, y, r.width - 24, h), mono: true,
                            into: &list)
                        y += h + 8
                    }
                    if p.state == .done, p.approval?.approved != false {
                        list.text("Result", r.x + 12, y, r.width - 24, size: 11, ink: .muted)
                        y += 20
                        drawLines(
                            p.result?.display() ?? "null",
                            in: Rect(r.x + 12, y, r.width - 24, min(160, r.y + r.height - y)), mono: true, into: &list)
                    }
                    if p.state == .denied {
                        list.text("Denied. The tool was not run.", r.x + 12, y, r.width - 24, size: 12, ink: .muted)
                    }
                    if p.state == .error {
                        list.text(p.error ?? "The tool failed.", r.x + 12, y, r.width - 24, size: 12, ink: .danger)
                    }
                }
                if p.state == .awaitingApproval {
                    let h =
                        106 + Double(
                            max(
                                1,
                                TextTypography.chunks(
                                    p.approval?.summary ?? "Review and approve this action", width: r.width - 40,
                                    size: 13, mono: false
                                ).count)) * 20 + Double(UIChatApproval.rows(p.args).count) * 22
                    let top = r.y + r.height - h
                    list.text("Approval required", r.x + 16, top + 8, r.width - 32, size: 12, ink: .warning)
                    drawLines(
                        p.approval?.summary ?? "Review and approve this action",
                        in: Rect(
                            r.x + 16, top + 30, r.width - 32,
                            max(20, h - 80 - Double(UIChatApproval.rows(p.args).count) * 22)), into: &list)
                    let rows = UIChatApproval.rows(p.args)
                    for (index, row) in rows.enumerated() {
                        list.text(
                            row.0 + ": " + row.1, r.x + 16, r.y + r.height - 48 - Double(rows.count - index) * 22,
                            r.width - 32, size: 11, ink: .muted, mono: true)
                    }
                    button(
                        UIStrings.Action.deny, Rect(r.x + r.width - 174, r.y + r.height - 40, 72, 30),
                        id + ".tool." + p.id + ".deny")
                    UIControls.button(
                        UIStrings.Action.approve, in: Rect(r.x + r.width - 98, r.y + r.height - 40, 86, 30),
                        variant: .primary, state: armedTools?.contains(p.id) == false ? .disabled : .normal,
                        action: available ? .choose : nil, value: id + ".tool." + p.id + ".approve", into: &list)
                }
            case .file:
                guard let i = block.partIndex, case .file(let p) = message.parts[i] else { continue }
                if message.role == .user {
                    UIAttachmentChipDrawing.draw(
                        .init(p, previewKey: p.mediaType.hasPrefix("image/") ? previewKeys[p.id] : nil), in: r,
                        id: id + "." + block.key, pose: attachmentPoses[p.id] ?? .init(), into: &list)
                } else {
                    list.commands.append(.roundedStroke(r, 7, 1, .line))
                    list.text("▤  " + p.name, r.x + 10, r.y + 9, r.width - 20, size: 12)
                }
            case .error:
                guard let i = block.partIndex, case .error(let s) = message.parts[i] else { continue }
                list.commands.append(.rounded(r, 8, .danger.opacity(0.08)))
                drawLines(
                    s.isEmpty ? UIStrings.Status.somethingWentWrong : s,
                    in: Rect(r.x + 12, r.y + 8, max(1, r.width - 90), r.height - 16), into: &list)
                if allowRetry {
                    button(UIStrings.Action.retry, Rect(r.x + r.width - 76, r.y + 6, 68, 30), id + ".retry", busy)
                }
            case .sources:
                var x = r.x
                var y = r.y
                for (n, p) in message.sources.enumerated() {
                    let w = min(
                        max(100, Double((p.title ?? URL(string: p.url)?.host ?? "Source").count) * 6 + 38),
                        min(220, r.width))
                    if x + w > r.x + r.width, x > r.x {
                        x = r.x
                        y += 32
                    }
                    button(
                        "[\(n+1)] " + (p.title ?? URL(string: p.url)?.host ?? "Source"), Rect(x, y, w, 28),
                        id + ".source." + message.id + ".\(n)")
                    x += w + 6
                }
            case .actions:
                var x = r.x
                if message.stopped {
                    list.text(UIStrings.Status.stopped, x, r.y + 7, 58, size: 11, ink: .muted)
                    x += 64
                }
                if !message.text.isEmpty {
                    button(
                        actions.copied ? UIStrings.Status.copied : UIStrings.Action.copy, Rect(x, r.y, 44, 28),
                        id + ".copy." + message.id)
                    x += 48
                }
                for (label, value) in [("↑", 1), ("↓", -1)] {
                    button(
                        actions.rating == value ? "● " + label : label, Rect(x, r.y, 30, 28),
                        id + ".rate." + message.id + ".\(value)")
                    x += 32
                }
                if allowRetry {
                    button(
                        message.stopped || message.status == .error ? UIStrings.Action.retry : "Regenerate",
                        Rect(x, r.y, 94, 28), id + ".retry", busy)
                }
            }
        }
    }
    public static func drawLines<List: ControlDrawing>(
        _ text: String, in rect: Rect, ink: Ink = .text, mono: Bool = false, into list: inout List
    ) {
        for (i, line) in TextTypography.chunks(text, width: max(1, rect.width), size: 13, mono: mono).enumerated() {
            guard Double(i) * 20 < rect.height else { break }
            list.text(line.text, rect.x, rect.y + Double(i) * 20, rect.width, size: 13, ink: ink, mono: mono)
        }
    }
    /// Portable fallback. Native hosts can override with their full Markdown/code/table renderer.
    public static func drawMarkdown<List: ControlDrawing>(_ text: String, in rect: Rect, into list: inout List) {
        var y = rect.y
        var code = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                code.toggle()
                continue
            }
            let heading = line.hasPrefix("#")
            let content = heading ? line.drop(while: { $0 == "#" || $0 == " " }).description : line
            let size = heading ? 15.0 : 13.0
            for chunk in TextTypography.chunks(content, width: max(1, rect.width), size: size, mono: code) {
                if y >= rect.y + rect.height { return }
                if code { list.fill(Rect(rect.x, y, rect.width, 20), .raised) }
                list.commands.append(
                    .styledText(
                        Rect(rect.x + (code ? 8 : 0), y, max(1, rect.width - (code ? 16 : 0)), 20),
                        [.init(chunk.text, .text, style: .init(bold: heading))], size, code))
                y += 20
            }
        }
    }
}

/// ApprovalCard's accidental-click guard and bounded argument rows. No action runs here.
public struct UIChatApproval: Sendable, Equatable {
    public let appearedAt: Double
    public init(at time: Double) { appearedAt = time }
    public func armed(at time: Double) -> Bool { time.isFinite && time >= appearedAt + 0.5 }
    public var deadline: Double { appearedAt + 0.5 }
    public static func rows(_ value: UIAIValue?) -> [(String, String)] {
        guard let value else { return [] }
        if case .object(let dictionary) = value {
            return dictionary.keys.sorted().prefix(8).map { ($0, dictionary[$0]!.display(maximum: 160, pretty: false)) }
        }
        return [("input", value.display(maximum: 160, pretty: false))]
    }
}
