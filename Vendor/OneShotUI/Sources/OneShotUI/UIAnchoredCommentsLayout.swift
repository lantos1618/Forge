import CoreText
import Foundation

extension UIAnchoredComments {
    public struct Fragment: Sendable {
        public let range: NSRange, text: String, thread: String?, run: Int, x, width: Double
    }
    public struct DocumentLine: Sendable {
        public let paragraph: Int, range: NSRange, text: String, frame: Rect, fragments: [Fragment]
    }
    public struct Anchor: Sendable {
        public let control: Control, thread, text: String, range: NSRange, fragments: [Rect]
    }
    public struct MessageLayout: Sendable {
        public let id, author, time: String, frame, avatar, header: Rect, authorWidth: Double, lines: [String],
            body: Rect
    }
    public struct ThreadLayout: Sendable {
        public let id: String, frame: Rect, messages: [MessageLayout], controls: [Control: Rect], input, editor: Rect?
    }
    public struct Layout: Sendable {
        public let bounds, document: Rect, stacked: Bool, lines: [DocumentLine], anchors: [Anchor],
            threads: [ThreadLayout], height: Double
    }
    public struct NativeInput: Sendable {
        public let thread, id, label, placeholder, text: String, frame: Rect, fontSize, alpha: Double
    }
    public var contentHeight: Double { prepared?.height ?? 0 }
    /// Intrinsic measurement changes caches only; it never advances a clock or
    /// probes visibility. The component's own width620 controls its column switch.
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        guard metricsInvalid || preparedRevision != dataRevision || measuredWidth != width || measuredCoarse != coarse
        else { return }
        let previous = prepared
        measuredWidth = width
        measuredCoarse = coarse
        preparedRevision = dataRevision
        metricsInvalid = false
        let stacked = width < 620
        let threadWidth = stacked ? width : 300
        let documentWidth = stacked ? width : max(0, width - 316)
        let inner = max(1, documentWidth - 32)
        var lines: [DocumentLine] = []
        var anchors: [Anchor] = []
        var docY = 16.0
        for (paragraph, runs) in doc.enumerated() {
            let text = runs.map(\.text).joined()
            let source = text as NSString
            var ranges: [NSRange] = []
            var at = 0
            for run in runs {
                let n = run.text.utf16.count
                ranges.append(NSRange(location: at, length: n))
                at += n
            }
            let chunks = TextTypography.chunks(text, width: inner, size: 14, mono: false)
            var fragmentRects = [Int: [Rect]]()
            for chunk in chunks {
                let range = NSRange(location: chunk.start, length: chunk.text.utf16.count)
                let ct = CTLineCreateWithAttributedString(
                    TextTypography.attributed([.init(chunk.text, .text)], size: 14))
                var fragments: [Fragment] = []
                for (runIndex, runRange) in ranges.enumerated() {
                    let overlap = NSIntersectionRange(range, runRange)
                    guard overlap.length > 0 else { continue }
                    let a = overlap.location - range.location
                    let b = NSMaxRange(overlap) - range.location
                    let x = Double(CTLineGetOffsetForStringIndex(ct, a, nil))
                    let end = Double(CTLineGetOffsetForStringIndex(ct, b, nil))
                    let left = min(x, end)
                    let span = abs(end - x)
                    let fragment = Fragment(
                        range: overlap, text: source.substring(with: overlap), thread: runs[runIndex].thread,
                        run: runIndex, x: left, width: span)
                    fragments.append(fragment)
                    if runs[runIndex].thread != nil {
                        fragmentRects[runIndex, default: []].append(Rect(16 + left, docY, max(1, span), 25.2))
                    }
                }
                lines.append(
                    .init(
                        paragraph: paragraph, range: range, text: chunk.text,
                        frame: Rect(16, docY, max(0, documentWidth - 32), 25.2), fragments: fragments))
                docY += 25.2
            }
            for (r, run) in runs.enumerated() {
                if let id = run.thread {
                    anchors.append(
                        .init(
                            control: .anchor(paragraph: paragraph, run: r), thread: id, text: run.text,
                            range: ranges[r], fragments: fragmentRects[r] ?? []))
                }
            }
            if paragraph + 1 < doc.count { docY += 10 }
        }
        let document = Rect(0, 0, documentWidth, docY + 16)
        let stackX = stacked ? 0 : documentWidth + 16
        var threadY = stacked ? document.height + 16 : 0
        var threadLayouts: [ThreadLayout] = []
        var messageY: [MessageKey: UIFeedbackValue] = [:]
        let replyWidth = Self.measure("Reply", size: 12) + 24
        let resolveWidth = Self.measure("Resolve", size: coarse ? 13 : 12) + (coarse ? 35 : 31)
        let reopenWidth = Self.measure("Reopen", size: 12) + (coarse ? 30 : 18)
        let avatar = coarse ? 30.0 : 26.0
        let fieldHeight = coarse ? 40.0 : 30.0
        let reactionHeight = coarse ? 36.0 : 24.0
        for thread in threads {
            var messages: [MessageLayout] = []
            var controls: [Control: Rect] = [:]
            var y = threadY
            let contentWidth = max(1, threadWidth - 24 - avatar - 8)
            for entry in entries[thread.id] ?? [] {
                let m = entry.message
                let key = MessageKey(thread: thread.id, message: m.id)
                let bodyLines = TextTypography.chunks(m.text, width: contentWidth, size: 13, mono: false).map(\.text)
                let time = Self.time(m, reference: referenceTime)
                let authorWidth = Self.measure(m.author, size: 12, bold: true)
                let timeWidth = Self.measure(time, size: 11)
                let headerHeight = authorWidth + 6 + timeWidth > contentWidth && !time.isEmpty ? 36.0 : 18.0
                let h = 20 + headerHeight + 2 + Double(bodyLines.count) * 19.5
                let targetY = y - threadY
                var position = previous?.messageY[key] ?? UIFeedbackValue(targetY)
                position.retarget(
                    targetY, at: lastTime, duration: 0.4, curve: .spring,
                    snap: !visible || reducedMotion || (entries[thread.id]?.count ?? 0) > 200)
                messageY[key] = position
                messages.append(
                    .init(
                        id: m.id, author: m.author, time: time, frame: Rect(stackX, y, threadWidth, h),
                        avatar: Rect(stackX + 12, y + 10, avatar, avatar),
                        header: Rect(stackX + 12 + avatar + 8, y + 10, contentWidth, headerHeight),
                        authorWidth: authorWidth, lines: bodyLines,
                        body: Rect(
                            stackX + 12 + avatar + 8, y + 10 + headerHeight + 2, contentWidth,
                            Double(bodyLines.count) * 19.5)))
                y += h
            }
            var input: Rect?
            var editor: Rect?
            if thread.resolved {
                let h = coarse ? 36.0 : 22.0
                controls[.reopen(thread.id)] = Rect(stackX + max(0, threadWidth - 12 - reopenWidth), y, reopenWidth, h)
                y += h + 10
            } else {
                let left = stackX + 48
                let right = stackX + max(48, threadWidth - 12)
                let available = max(0, right - left)
                var x = left
                var rowY = y
                for emoji in reactions {
                    let n = thread.reactions[emoji] ?? 0
                    let label = emoji + (n > 0 ? " \(Self.number(n))" : "")
                    let w = min(
                        available,
                        max(coarse ? 44 : 0, Self.measure(label, size: coarse ? 14 : 12) + (coarse ? 22 : 18)))
                    if x > left, x + w > right {
                        x = left
                        rowY += reactionHeight + 4
                    }
                    controls[.reaction(thread: thread.id, emoji: emoji)] = Rect(x, rowY, w, reactionHeight)
                    x += w + 4
                }
                if x > left, x + resolveWidth > right { rowY += reactionHeight + 4 }
                controls[.resolve(thread.id)] = Rect(
                    max(left, right - resolveWidth), rowY, min(available, resolveWidth), reactionHeight)
                y = rowY + reactionHeight + 8
                let field = Rect(stackX + 8, y + 8, max(0, threadWidth - 16 - replyWidth - 6), fieldHeight)
                let button = Rect(field.x + field.width + 6, field.y, replyWidth, coarse ? 40 : 32)
                input = field
                editor = Rect(
                    field.x + 8, field.y + (field.height - (coarse ? 16 : 13) * 1.6) / 2, max(0, field.width - 16),
                    (coarse ? 16 : 13) * 1.6)
                controls[.input(thread.id)] = field
                controls[.reply(thread.id)] = button
                y += 16 + max(fieldHeight, button.height)
            }
            threadLayouts.append(
                .init(
                    id: thread.id, frame: Rect(stackX, threadY, threadWidth, max(0, y - threadY)), messages: messages,
                    controls: controls, input: input, editor: editor))
            threadY = y + 10
        }
        let threadsBottom = threads.isEmpty ? (stacked ? document.height : 0) : threadY - 10
        let height = max(document.height, threadsBottom)
        prepared = Prepared(
            document: document, stacked: stacked, lines: lines, anchors: anchors, threads: threadLayouts,
            height: height, messageY: messageY)
        metricRevision += 1
        layoutRevision += 1
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard bounds.width == measuredWidth, let p = prepared else { return nil }
        func move(_ r: Rect, _ dx: Double = 0) -> Rect { Rect(r.x + bounds.x + dx, r.y + bounds.y, r.width, r.height) }
        let cards = p.threads.map { card -> ThreadLayout in
            let dx = nudge(thread: card.id)
            return .init(
                id: card.id, frame: move(card.frame, dx),
                messages: card.messages.map { m in
                    let key = MessageKey(thread: card.id, message: m.id)
                    let dy = (p.messageY[key]?.value ?? m.frame.y - card.frame.y) - (m.frame.y - card.frame.y)
                    func messageRect(_ r: Rect) -> Rect {
                        let r = move(r, dx)
                        return Rect(r.x, r.y + dy, r.width, r.height)
                    }
                    return .init(
                        id: m.id, author: m.author, time: m.time, frame: messageRect(m.frame),
                        avatar: messageRect(m.avatar), header: messageRect(m.header), authorWidth: m.authorWidth,
                        lines: m.lines, body: messageRect(m.body))
                }, controls: card.controls.mapValues { move($0, dx) }, input: card.input.map { move($0, dx) },
                editor: card.editor.map { move($0, dx) })
        }
        return .init(
            bounds: Rect(bounds.x, bounds.y, bounds.width, p.height), document: move(p.document), stacked: p.stacked,
            lines: p.lines.map {
                .init(
                    paragraph: $0.paragraph, range: $0.range, text: $0.text, frame: move($0.frame),
                    fragments: $0.fragments)
            },
            anchors: p.anchors.map {
                .init(
                    control: $0.control, thread: $0.thread, text: $0.text, range: $0.range,
                    fragments: $0.fragments.map { move($0) })
            }, threads: cards, height: p.height)
    }
    public func nativeInputs(in bounds: Rect, id: String = "collab.comments") -> [NativeInput] {
        guard let layout = layout(in: bounds) else { return [] }
        return layout.threads.compactMap { card in
            guard let frame = card.editor else { return nil }
            return .init(
                thread: card.id, id: self.id(for: .input(card.id), prefix: id), label: "Reply", placeholder: "Reply…",
                text: drafts[card.id] ?? "", frame: frame, fontSize: measuredCoarse ? 16 : 13,
                alpha: cardAlpha[card.id]?.value ?? 1)
        }
    }
    public func id(for control: Control, prefix: String = "collab.comments") -> String {
        switch control {
        case .anchor(let p, let r): return prefix + ".anchor.\(p).\(r)"
        case .input(let t): return prefix + ".thread." + t + ".input"
        case .reply(let t): return prefix + ".thread." + t + ".reply"
        case .reaction(let t, let e): return prefix + ".thread." + t + ".reaction." + e
        case .resolve(let t): return prefix + ".thread." + t + ".resolve"
        case .reopen(let t): return prefix + ".thread." + t + ".reopen"
        }
    }
    public func control(for value: String, prefix: String = "collab.comments") -> Control? {
        if let anchor = prepared?.anchors.first(where: { id(for: $0.control, prefix: prefix) == value }) {
            return anchor.control
        }
        for t in threads {
            let options: [Control] =
                [.input(t.id), .reply(t.id), .resolve(t.id), .reopen(t.id)]
                + reactions.map { .reaction(thread: t.id, emoji: $0) }
            if let control = options.first(where: { id(for: $0, prefix: prefix) == value }) { return control }
        }
        return nil
    }
    public static func time(_ message: Message, reference: Double) -> String {
        if let time = message.time { return time }
        guard let created = message.createdAt, created.isFinite else { return "" }
        let seconds = (created - reference) / 1000
        let absolute = abs(seconds)
        let values: [(Double, String, Double)] = [
            (45, "second", 1), (2700, "minute", 60), (79200, "hour", 3600), (518400, "day", 86400),
            (2_246_400, "week", 604800), (27_648_000, "month", 2_629_800), (.infinity, "year", 31_557_600),
        ]
        guard let unit = values.first(where: { absolute < $0.0 }), abs(seconds / unit.2) < Double(Int.max) else {
            return ""
        }
        let count = Int(floor(seconds / unit.2 + 0.5))
        if count == 0 {
            switch unit.1 {
            case "second": return "now"
            case "day": return "today"
            default: return "this " + unit.1
            }
        }
        if count == -1, unit.1 == "day" { return "yesterday" }
        if count == 1, unit.1 == "day" { return "tomorrow" }
        if abs(count) == 1, ["week", "month", "year"].contains(unit.1) {
            return (count < 0 ? "last " : "next ") + unit.1
        }
        let text = "\(abs(count)) " + unit.1 + (abs(count) == 1 ? "" : "s")
        return count < 0 ? text + " ago" : "in " + text
    }
    public static func number(_ n: Int) -> String {
        let digits = Array(String(n))
        let start = digits.first == "-" ? 1 : 0
        return digits.enumerated().map { index, c in
            (index > start && (digits.count - index) % 3 == 0 ? "," : "") + String(c)
        }.joined()
    }
    private static func measure(_ text: String, size: Double, bold: Bool = false) -> Double {
        let ct = CTLineCreateWithAttributedString(
            TextTypography.attributed([.init(text, .text, style: bold ? TextStyle(bold: true) : nil)], size: size))
        return ceil(CTLineGetTypographicBounds(ct, nil, nil, nil))
    }
}
extension UIAnchoredComments {
    struct MessageKey: Sendable, Hashable { let thread, message: String }
    struct Prepared: Sendable {
        let document: Rect, stacked: Bool, lines: [DocumentLine], anchors: [Anchor], threads: [ThreadLayout],
            height: Double
        var messageY: [MessageKey: UIFeedbackValue]
    }
}
