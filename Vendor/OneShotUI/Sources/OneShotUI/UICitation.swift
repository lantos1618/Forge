import Foundation

/// The source metadata used by Citation in OneShot UI 0.13.0, src/lib/ai.tsx.
public struct UICitationSource: Sendable {
    public let title: String
    public let url, domain, snippet, letter: String?
    public let color: Ink

    public init(
        title: String, url: String? = nil, domain: String? = nil, snippet: String? = nil,
        letter: String? = nil, color: Ink = .accent
    ) {
        self.title = title
        self.url = url
        self.domain = domain
        self.snippet = snippet
        self.letter = letter
        self.color = color
    }

    public var domainLabel: String {
        if let domain { return domain }
        guard let url else { return "" }
        guard let components = URLComponents(string: url), components.scheme != nil,
            let host = components.host, !host.isEmpty
        else { return url }
        return host.lowercased()
    }

    public var description: String {
        [domainLabel, title, snippet ?? ""].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// Inline citation from OneShot UI 0.13.0 at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. The host supplies pointer,
/// focus, outside-click and Escape events, and advances pending deadlines.
/// The preview displays source metadata and pins on activation.
public struct UICitation: Sendable {
    public let number: Int
    public let source: UICitationSource
    public let numberLabel: String
    public let triggerWidth: Double
    public private(set) var intent = UIHoverIntent(openDelay: 0.3, closeDelay: 0.15)
    public var isOpen: Bool { intent.isOpen }
    public var pinned: Bool { intent.pinned }
    public var deadline: Double? { intent.deadline }
    public var triggerLabel: String { "Source " + numberLabel + ": " + source.title }
    private var shown = false
    private var changedAt = 0.0
    private var closingFrom = 0.0
    private var opening = ControlSpring(0, style: .init(response: 0.25, damping: 0.7))
    private var lastTime: Double?
    private var preparedWidth: Double?
    private var preparedTitle: [String] = []
    private var preparedSnippet: [String] = []

    public init(number: Int, source: UICitationSource) {
        self.number = number
        self.source = source
        numberLabel = number.formatted(.number.precision(.fractionLength(0)))
        triggerWidth = max(16, UIBadge.width(numberLabel, size: .small) - 4)
    }

    private func accepts(_ time: Double) -> Bool {
        time.isFinite && (lastTime.map { time >= $0 } ?? true)
    }

    /// hovered includes the trigger and its preview, matching the source's
    /// single wrapper. Focus keeps the preview open when the pointer leaves.
    public mutating func update(hovered: Bool, focused: Bool, at time: Double) {
        guard accepts(time) else { return }
        let deadline = intent.deadline
        _ = intent.update(active: hovered || focused, at: time)
        synchronize(at: deadline.map { $0 <= time ? $0 : time } ?? time)
        lastTime = time
    }

    @discardableResult public mutating func advance(at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let deadline = intent.deadline
        let changed = intent.advance(at: time)
        synchronize(at: deadline.map { $0 <= time ? $0 : time } ?? time)
        lastTime = time
        return changed
    }

    public mutating func activate(at time: Double) {
        guard accepts(time) else { return }
        _ = advance(at: time)
        intent.togglePin(at: time)
        synchronize(at: time)
        lastTime = time
    }

    public mutating func dismiss(at time: Double) {
        guard accepts(time) else { return }
        intent.dismiss(at: time)
        synchronize(at: time)
        lastTime = time
    }

    private func progress(at time: Double) -> Double {
        if shown {
            var spring = opening
            spring.advance(to: time)
            return min(1, max(0, spring.value))
        }
        let elapsed = max(0, time - changedAt)
        let fraction = min(1, elapsed / 0.12)
        return closingFrom * pow(1 - fraction, 3)
    }

    private mutating func synchronize(at time: Double) {
        guard shown != intent.isOpen else { return }
        let current = progress(at: time)
        changedAt = time
        shown = intent.isOpen
        if shown {
            opening = ControlSpring(current, time: time, style: .init(response: 0.25, damping: 0.7))
            opening.retarget(1, at: time)
        } else {
            closingFrom = current
        }
    }

    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard !reducedMotion, time.isFinite, time >= changedAt else { return false }
        if shown {
            var spring = opening
            spring.advance(to: time)
            return spring.isAnimating
        }
        return closingFrom > 0 && time - changedAt < 0.12
    }

    public struct Presentation: Sendable {
        public let opacity, scale, offset: Double
    }

    public func presentation(at time: Double, side: UIFloatingSide, reducedMotion: Bool = false) -> Presentation {
        let fraction = reducedMotion ? (isOpen ? 1.0 : 0) : (time.isFinite ? progress(at: time) : (isOpen ? 1 : 0))
        let distance = 4 * (1 - fraction)
        return Presentation(
            opacity: fraction, scale: 0.97 + 0.03 * fraction, offset: side == .top ? distance : -distance)
    }

    /// Call after the viewport width changes to cache title/snippet wrapping.
    public mutating func preparePreview(viewportWidth: Double) {
        guard viewportWidth.isFinite else { return }
        let width = min(250, max(0, viewportWidth - 16))
        guard width > 0, preparedWidth != width else { return }
        preparedWidth = width
        (preparedTitle, preparedSnippet) = measure(width: width)
    }

    private func measure(width: Double) -> ([String], [String]) {
        let available = max(1, width - 24)
        let title = TextTypography.chunks(
            runs: [StyledTextRun(source.title, .text, style: TextStyle(bold: true))],
            width: available, size: 13, mono: false
        ).map(\.text)
        let snippet =
            source.snippet.flatMap { $0.isEmpty ? nil : $0 }
            .map { TextTypography.chunks($0, width: available, size: 12, mono: false).map(\.text) } ?? []
        return (title, snippet)
    }

    public struct PreviewLayout: Sendable {
        public let bounds: Rect
        public let side: UIFloatingSide
        public let titleLines, snippetLines: [String]
        public let contentHeight: Double
    }

    public func previewLayout(anchor: Rect, viewport: Rect) -> PreviewLayout {
        let valid = [
            anchor.x, anchor.y, anchor.width, anchor.height, viewport.x, viewport.y, viewport.width, viewport.height,
        ].allSatisfy(\.isFinite)
        guard valid, viewport.width > 16, viewport.height > 16 else {
            return PreviewLayout(
                bounds: Rect(0, 0, 0, 0), side: .bottom, titleLines: [], snippetLines: [], contentHeight: 0)
        }
        let width = min(250, viewport.width - 16)
        let (title, snippet) = preparedWidth == width ? (preparedTitle, preparedSnippet) : measure(width: width)
        let contentHeight = 24 + 18 + Double(title.count) * 18 + (snippet.isEmpty ? 0 : 4 + Double(snippet.count) * 17)
        let side: UIFloatingSide = anchor.y - viewport.y > contentHeight + 16 ? .top : .bottom
        let layout = UIFloatingLayout(
            anchor: anchor, width: width, height: contentHeight, viewport: viewport,
            side: side, alignStart: true, gap: 6)
        return PreviewLayout(
            bounds: layout.rect, side: layout.side, titleLines: title, snippetLines: snippet,
            contentHeight: contentHeight)
    }

    public func drawTrigger<L: ControlDrawing>(
        id: String, in rect: Rect, focused: Bool = false, hovered: Bool = false, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let emphasized = isOpen || hovered
        list.commands.append(.rounded(rect, 3, emphasized ? .accent.opacity(0.12) : .raised))
        list.commands.append(.centerText(rect, numberLabel, 11, emphasized ? .accent : .muted, false))
        UIControls.focus(rect, state: focused ? .focused : .normal, into: &list)
        var hit = ControlRegion<L.Action>(
            rect, .choose, id, accessibility: .init(label: triggerLabel, expanded: isOpen))
        if isOpen { hit.accessibility.help = source.description }
        list.hits.append(hit)
    }

    /// Draw in the host's global overlay stage, outside the paragraph/card clip.
    public func drawPreview<L: ControlDrawing>(
        id: String, anchor: Rect, viewport: Rect, at time: Double,
        reducedMotion: Bool = false, into list: inout L
    ) {
        let layout = previewLayout(anchor: anchor, viewport: viewport)
        let p = presentation(at: time, side: layout.side, reducedMotion: reducedMotion)
        guard p.opacity > 0.001, layout.bounds.width > 0, layout.bounds.height > 0 else { return }
        let base = layout.bounds
        let bounds = Rect(
            base.x + base.width * (1 - p.scale) / 2, base.y + base.height * (1 - p.scale) / 2 + p.offset,
            base.width * p.scale, base.height * p.scale)
        func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect {
            Rect(bounds.x + x * p.scale, bounds.y + y * p.scale, width * p.scale, height * p.scale)
        }
        list.commands.append(.rounded(bounds, 8, .raised.opacity(p.opacity)))
        list.commands.append(.roundedStroke(bounds.inset(0.5), 8, 1, .line.opacity(p.opacity)))
        list.commands.append(.clipRounded(bounds, 8))
        list.commands.append(.icon(rect(12, 12, 12, 12), .note, .muted.opacity(p.opacity)))
        list.commands.append(
            .text(rect(30, 12, base.width - 42, 18), source.domainLabel, 12 * p.scale, .muted.opacity(p.opacity), false)
        )
        var y = 30.0
        for title in layout.titleLines {
            list.commands.append(
                .styledText(
                    rect(12, y, base.width - 24, 20),
                    [StyledTextRun(title, .text.opacity(p.opacity), style: TextStyle(bold: true))], 13 * p.scale, false)
            )
            y += 18
        }
        if !layout.snippetLines.isEmpty { y += 4 }
        for snippet in layout.snippetLines {
            list.commands.append(
                .text(rect(12, y, base.width - 24, 19), snippet, 12 * p.scale, .muted.opacity(p.opacity), false))
            y += 17
        }
        list.commands.append(.unclip)
        if isOpen {
            list.hits.append(
                ControlRegion(
                    bounds, .choose, id + ".preview", accessibility: .init(label: source.description, role: .staticText)
                ))
        }
    }
}
