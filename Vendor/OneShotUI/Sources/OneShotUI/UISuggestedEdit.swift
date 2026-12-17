import CoreText
import Foundation

/// SuggestedEdit, OneShot UI 0.13.0 ai.tsx:809–882. Async work is supplied by
/// the host; request tokens reject stale outcomes. This model performs no I/O.
public struct UISuggestedEdit: Sendable {
    public enum Phase: String, Sendable { case idle, rewriting, review, applied, failed }
    public enum Kind: Sendable { case equal, removed, added }
    public struct Segment: Sendable, Equatable {
        public let kind: Kind
        public let text: String
        public init(_ kind: Kind, _ text: String) {
            self.kind = kind
            self.text = text
        }
    }
    public struct Request: Sendable, Equatable {
        fileprivate let scope: UUID
        public let generation: UInt64
    }
    public enum Outcome: Sendable {
        case success(String)
        case failure
    }
    public enum Resolution: Sendable { case accepted, rejected }
    public enum Action: String, Sendable { case request, retry, accept, reject, undo }
    public let actionTitle: String
    public let supportsRequest: Bool
    public private(set) var before: String
    public private(set) var after: String?
    public private(set) var phase: Phase
    public private(set) var segments: [Segment] = []
    public var removedCount: Int { segments.filter { $0.kind == .removed }.count }
    public var addedCount: Int { segments.filter { $0.kind == .added }.count }
    private let initialAfter: String?
    private let scope = UUID()
    private var generation: UInt64 = 0
    private var pending: Request?
    private var elapsed = 0.0
    private var lastTime: Double?
    private var lastVisible: Double?
    private var visible = false
    private var reduced = false
    private var preparedWidth: Double?
    private var prepared: [Phase: Paragraph] = [:]
    private var footerItems: [Phase: [FooterItem]] = [:]

    private struct Run: Sendable {
        let rect: Rect
        let text: String
        let kind: Kind
        let change: Int?
    }
    private struct Paragraph: Sendable {
        let runs: [Run]
        let height: Double
        let text: String
    }
    private struct FooterItem: Sendable {
        let action: Action?
        let title: String
        let width: Double
    }
    public init(before: String, after: String? = nil, supportsRequest: Bool = false, action: String = "Suggest an edit")
    {
        self.before = before
        self.after = after
        initialAfter = after
        self.supportsRequest = supportsRequest
        actionTitle = action
        phase = after == nil ? .idle : .review
        if let after { segments = Self.wordDiff(before, after) }
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    private mutating func change(_ phase: Phase, at time: Double) {
        self.phase = phase
        elapsed = 0
        lastTime = time
        lastVisible = nil
    }
    public mutating func synchronize(before: String) {
        self.before = before
        if let after { segments = Self.wordDiff(before, after) }
        invalidatePreparation()
    }
    public mutating func beginRequest(at time: Double) -> Request? {
        guard supportsRequest, phase == .idle || phase == .failed, accepts(time) else { return nil }
        generation &+= 1
        let request = Request(scope: scope, generation: generation)
        pending = request
        change(.rewriting, at: time)
        return request
    }
    @discardableResult public mutating func resolve(_ request: Request, outcome: Outcome, at time: Double) -> Bool {
        guard accepts(time), pending == request, request.scope == scope, request.generation == generation,
            phase == .rewriting
        else { return false }
        pending = nil
        switch outcome {
        case .failure: change(.failed, at: time)
        case .success(let text):
            after = text
            segments = Self.wordDiff(before, text)
            invalidatePreparation()
            change(.review, at: time)
        }
        return true
    }
    /// Return a resolution only for a real review decision. Undo does not call
    /// onResolve in the reference, and returns to the same proposed diff.
    public mutating func decide(accept: Bool, at time: Double) -> Resolution? {
        guard phase == .review, accepts(time) else { return nil }
        change(accept ? .applied : (supportsRequest ? .idle : .review), at: time)
        return accept ? .accepted : .rejected
    }
    @discardableResult public mutating func undo(at time: Double) -> Bool {
        guard phase == .applied, accepts(time) else { return false }
        change(.review, at: time)
        return true
    }
    public mutating func reset(at time: Double) {
        guard accepts(time) else { return }
        generation &+= 1
        pending = nil
        after = initialAfter
        segments = initialAfter.map { Self.wordDiff(before, $0) } ?? []
        invalidatePreparation()
        change(initialAfter == nil ? .idle : .review, at: time)
    }
    public mutating func cancelRequests() {
        generation &+= 1
        pending = nil
        lastVisible = nil
        visible = false
        // Cancellation must leave a reusable model able to request again.
        if phase == .rewriting {
            phase = .idle
            elapsed = 0
        }
    }
    public mutating func advance(at time: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        self.visible = visible
        reduced = reducedMotion
        lastTime = time
        if visible {
            if let lastVisible { elapsed += max(0, time - lastVisible) }
            lastVisible = time
        } else {
            lastVisible = nil
        }
        // Settle finite effects, rather than merely masking their intermediate
        // values until the preference is turned off again.
        if reducedMotion {
            switch phase {
            case .review: elapsed = max(elapsed, max(0, Double(removedCount + addedCount - 1)) * 0.12 + 0.25)
            case .applied: elapsed = max(elapsed, 1)
            default: break
            }
        }
    }
    public var isAnimating: Bool {
        guard visible, !reduced else { return false }
        switch phase {
        case .rewriting: return true
        case .review:
            return removedCount + addedCount > 0
                && elapsed < max(0, Double(removedCount + addedCount - 1)) * 0.12 + 0.25
        case .applied: return elapsed < 1
        default: return false
        }
    }
    private static func spring(from initial: Double, response: Double, at time: Double) -> Double {
        var spring = ControlSpring(initial, style: .init(response: response, damping: 0.7))
        spring.retarget(1, at: 0)
        spring.advance(to: time)
        return spring.value
    }
    public var paragraphScale: Double {
        phase == .applied && !reduced ? Self.spring(from: 0.98, response: 0.4, at: elapsed) : 1
    }
    public func changeOpacity(_ ordinal: Int) -> Double {
        reduced ? 1 : min(1, max(0, (elapsed - Double(ordinal) * 0.12) / 0.25))
    }

    private static let space =
        "\\u0009-\\u000D\\u0020\\u00A0\\u1680\\u2000-\\u200A\\u2028\\u2029\\u202F\\u205F\\u3000\\uFEFF"
    private static let whitespace = CharacterSet(
        charactersIn:
            "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
    )
    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: whitespace) }
    /// Exact tokenization, insert-preferred bounded LCS, grouping and short
    /// unchanged-island folding used by ai.tsx wordDiff/code.tsx lcsDiff.
    public static func wordDiff(_ before: String, _ after: String, maxCells: Int = 4_000_000) -> [Segment] {
        let regex = try! NSRegularExpression(
            pattern: "[^" + space + ".,!?;:]+[" + space + "]*|[.,!?;:][" + space + "]*")
        func tokens(_ text: String) -> [String] {
            let string = text as NSString
            return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).map {
                string.substring(with: $0.range)
            }
        }
        let a = tokens(before)
        let b = tokens(after)
        let normA = a.map { Array(trim($0).lowercased().utf16) }
        let normB = b.map { Array(trim($0).lowercased().utf16) }
        var raw: [Segment] = []
        UISequenceDiff.forEachEdit(before: normA, after: normB, maxCells: maxCells, order: .additionsFirst) {
            switch $0 {
            case .equal(_, let j): raw.append(.init(.equal, b[j]))
            case .remove(let i): raw.append(.init(.removed, a[i]))
            case .add(let j): raw.append(.init(.added, b[j]))
            }
        }
        var grouped: [Segment] = []
        for segment in raw {
            if let last = grouped.last, last.kind == segment.kind {
                grouped[grouped.count - 1] = .init(last.kind, last.text + segment.text)
            } else {
                grouped.append(segment)
            }
        }
        var folded: [Segment] = []
        for (index, segment) in grouped.enumerated() {
            if segment.kind == .equal, index > 0, index < grouped.count - 1, trim(segment.text).utf16.count <= 3 {
                folded += [.init(.removed, segment.text), .init(.added, segment.text)]
            } else {
                folded.append(segment)
            }
        }
        var merged: [Segment] = []
        var index = 0
        while index < folded.count {
            if folded[index].kind == .equal {
                merged.append(folded[index])
                index += 1
                continue
            }
            var removed = ""
            var added = ""
            while index < folded.count, folded[index].kind != .equal {
                if folded[index].kind == .removed { removed += folded[index].text } else { added += folded[index].text }
                index += 1
            }
            if !removed.isEmpty {
                var scalars = removed.unicodeScalars
                let count = scalars.count
                while let last = scalars.last, whitespace.contains(last) { scalars.removeLast() }
                if scalars.count < count { removed = String(scalars) + (added.isEmpty ? " " : "") }
                merged.append(.init(.removed, removed))
            }
            if !added.isEmpty { merged.append(.init(.added, added)) }
        }
        return merged
    }

    private mutating func invalidatePreparation() {
        let width = preparedWidth
        preparedWidth = nil
        if let width { prepare(width: width) }
    }
    public mutating func prepare(width: Double) {
        guard width.isFinite, width > 0, preparedWidth != width else { return }
        preparedWidth = width
        let normal = Self.paragraph([.init(.equal, before)], width: max(1, width - 24))
        prepared[.idle] = normal
        prepared[.rewriting] = normal
        prepared[.failed] = normal
        prepared[.review] = Self.paragraph(segments, width: max(1, width - 24))
        prepared[.applied] = Self.paragraph([.init(.equal, after ?? "")], width: max(1, width - 24))
        for phase in [Phase.idle, .rewriting, .review, .applied, .failed] {
            footerItems[phase] = footer(for: phase).map { action, title in
                let size = action == nil ? 12.0 : 13
                let textWidth = CTLineGetTypographicBounds(
                    CTLineCreateWithAttributedString(
                        TextTypography.attributed([StyledTextRun(title, .text)], size: size)), nil, nil, nil)
                return FooterItem(
                    action: action, title: title, width: textWidth + (action == nil ? (phase == .applied ? 26 : 0) : 24)
                )
            }
        }
    }
    private static func paragraph(_ segments: [Segment], width: Double) -> Paragraph {
        let attributed = NSMutableAttributedString()
        let key = NSAttributedString.Key("OneShot.SuggestedEdit.segment")
        var ordinal = 0
        var changes: [Int: Int] = [:]
        for (index, segment) in segments.enumerated() {
            if segment.kind != .equal {
                changes[index] = ordinal
                ordinal += 1
            }
            let text = NSMutableAttributedString(
                attributedString: TextTypography.attributed([StyledTextRun(segment.text, .text)], size: 13))
            text.addAttribute(key, value: index, range: NSRange(location: 0, length: text.length))
            attributed.append(text)
        }
        let string = attributed.string as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var result: [Run] = []
        var offset = 0
        var y = 0.0
        while offset < string.length {
            let suggested = CTTypesetterSuggestLineBreak(typesetter, offset, width)
            let count = suggested > 0 ? suggested : string.rangeOfComposedCharacterSequence(at: offset).length
            let end = min(string.length, offset + count)
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: end - offset))
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let range = CTRunGetStringRange(run)
                let count = CTRunGetGlyphCount(run)
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard count > 0, range.length > 0, let index = attributes[key] as? Int, index < segments.count else {
                    continue
                }
                var positions = [CGPoint](repeating: .zero, count: count)
                var advances = [CGSize](repeating: .zero, count: count)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
                var left = Double.infinity
                var right = -Double.infinity
                for glyph in 0..<count {
                    let x = Double(positions[glyph].x)
                    let end = x + Double(advances[glyph].width)
                    left = min(left, x, end)
                    right = max(right, x, end)
                }
                result.append(
                    .init(
                        rect: Rect(left, y, max(0, right - left) + 1, 22.75),
                        text: string.substring(with: NSRange(location: range.location, length: range.length)),
                        kind: segments[index].kind, change: changes[index]))
            }
            offset = end
            y += 22.75
        }
        return Paragraph(runs: result, height: max(22.75, y) + 20, text: attributed.string)
    }

    public struct Button: Sendable {
        public let action: Action
        public let title: String
        public let bounds: Rect
    }
    public struct Layout: Sendable {
        public let bounds, paragraph, status: Rect
        public let buttons: [Button]
    }
    private func footer(for phase: Phase) -> [(Action?, String)] {
        switch phase {
        case .idle: return supportsRequest ? [(.request, actionTitle)] : []
        case .rewriting: return [(nil, "Rewriting…")]
        case .failed: return [(nil, "The rewrite failed."), (.retry, "Try again")]
        case .review:
            return [(.accept, "Accept"), (.reject, "Reject"), (nil, "\(removedCount) removed, \(addedCount) added")]
        case .applied: return [(nil, "Applied"), (.undo, UIStrings.Action.undo)]
        }
    }
    private func layout(_ phase: Phase, in bounds: Rect) -> Layout {
        let paragraph = Rect(bounds.x, bounds.y, bounds.width, prepared[phase]?.height ?? 42.75)
        var x = bounds.x
        var y = paragraph.y + paragraph.height + 10
        var status = Rect(0, 0, 0, 0)
        var buttons: [Button] = []
        for item in footerItems[phase] ?? [] {
            let action = item.action
            let title = item.title
            let width = min(bounds.width, item.width)
            if x > bounds.x, x + width > bounds.x + bounds.width {
                x = bounds.x
                y += 38
            }
            let frame = Rect(x, y, max(0, width), 30)
            if let action { buttons.append(.init(action: action, title: title, bounds: frame)) } else { status = frame }
            x += width + 8
        }
        return .init(
            bounds: Rect(bounds.x, bounds.y, bounds.width, y + 30 - bounds.y), paragraph: paragraph, status: status,
            buttons: buttons)
    }
    public func layout(in bounds: Rect) -> Layout { layout(phase, in: bounds) }
    public func maximumHeight(width: Double) -> Double {
        [Phase.idle, .rewriting, .review, .applied, .failed].map { layout($0, in: Rect(0, 0, width, 0)).bounds.height }
            .max() ?? 0
    }
    public func draw<L: ControlDrawing>(
        id: String = "suggested.edit", in bounds: Rect, focused: String? = nil, hovered: String? = nil,
        into list: inout L
    ) {
        let geometry = layout(in: bounds)
        let scale = paragraphScale
        let base = geometry.paragraph
        let box = Rect(
            base.x + base.width * (1 - scale) / 2, base.y + base.height * (1 - scale) / 2, base.width * scale,
            base.height * scale)
        list.commands.append(.rounded(box, 7, .raised))
        if let paragraph = prepared[phase] {
            for run in paragraph.runs {
                let rect = Rect(
                    box.x + (12 + run.rect.x) * scale, box.y + (10 + run.rect.y) * scale, run.rect.width * scale,
                    run.rect.height * scale)
                let opacity = run.change.map { changeOpacity($0) } ?? 1
                let ink: Ink = run.kind == .removed ? .danger : (run.kind == .added ? .success : .text)
                if run.kind != .equal {
                    list.commands.append(
                        .fill(Rect(rect.x, rect.y + 2 * scale, rect.width, 17 * scale), ink.opacity(0.12 * opacity)))
                }
                list.commands.append(.text(rect, run.text, 13 * scale, ink.opacity(opacity), false))
                if run.kind == .removed {
                    list.commands.append(
                        .line(
                            rect.x, rect.y + 10 * scale, rect.x + rect.width, rect.y + 10 * scale, 0.8,
                            ink.opacity(opacity)))
                }
            }
            list.hits.append(
                ControlRegion(
                    base, .choose, id + ".content", accessibility: .init(label: paragraph.text, role: .staticText)))
        }
        for button in geometry.buttons {
            let value = id + "." + button.action.rawValue
            UIControls.button(
                button.title, in: button.bounds,
                variant: button.action == .request || button.action == .accept
                    ? .primary : (button.action == .undo ? .ghost : .secondary),
                state: focused == value ? .focused : (hovered == value ? .hovered : .normal), action: .choose,
                value: value, into: &list)
        }
        let status = geometry.status
        switch phase {
        case .rewriting:
            list.commands.append(.text(status, "Rewriting…", 12, .muted, false))
            if !reduced, visible {
                let x = status.x + (elapsed.truncatingRemainder(dividingBy: 1.6) / 1.6) * (status.width + 36) - 36
                list.commands.append(.clip(Rect(x, status.y, 36, status.height)))
                list.commands.append(.text(status, "Rewriting…", 12, .text, false))
                list.commands.append(.unclip)
            }
        case .failed: list.commands.append(.text(status, "The rewrite failed.", 12, .danger, false))
        case .review:
            list.commands.append(.text(status, "\(removedCount) removed, \(addedCount) added", 12, .muted, false))
        case .applied:
            let size = reduced ? 1 : Self.spring(from: 0.6, response: 0.5, at: elapsed)
            let badge = Rect(
                status.x + status.width * (1 - size) / 2, status.y + (status.height - 24 * size) / 2,
                status.width * size, 24 * size)
            list.commands.append(.rounded(badge, 5, .success.opacity(0.12)))
            list.commands.append(
                .icon(Rect(badge.x + 6 * size, badge.y + 6 * size, 12 * size, 12 * size), .check, .success))
            list.commands.append(
                .text(
                    Rect(badge.x + 22 * size, badge.y + 3 * size, max(0, badge.width - 26 * size), 18 * size),
                    "Applied", 12 * size, .success, false))
        default: break
        }
        if status.width > 0 {
            list.hits.append(
                ControlRegion(
                    status, .choose, id + ".status",
                    accessibility: .init(label: footer(for: phase).first(where: { $0.0 == nil })?.1, role: .staticText))
            )
        }
    }
}
