import Foundation

/// Stick-to-bottom and virtual message window. Only rows intersecting the
/// overscan window (and the last streaming row) are measured and drawn.
public struct UIConversation: Sendable {
    public static let virtualizeAfter = 60, estimate = 120.0, threshold = 32.0
    public struct Item: Sendable { public let index: Int, rect: Rect, message: UIChatMessage.Layout }
    public struct Layout: Sendable {
        public let bounds: Rect, items: [Item], contentHeight: Double, virtualized: Bool
        public var jump: Rect {
            Rect(bounds.x + max(0, (bounds.width - 130) / 2), bounds.y + bounds.height - 40, 130, 32)
        }
    }
    private struct Measured: Sendable {
        let source: UIAIMessage, width: Double, expanded: Set<String>, collapsed: Set<String>,
            header: UIChatMessage.Header, height: Double
    }
    public private(set) var offset = 0.0, pinned = true, contentHeight = 0.0
    private(set) var measuredCount = 0
    private var sizes: [String: Measured] = [:], keys: [String] = [], prefix: [Double] = [0], bounds = Rect(0, 0, 0, 0),
        expanded: Set<String> = [], collapsed: Set<String> = []
    private var headers: [String: UIChatMessage.Header] = [:]
    public init() {}
    /// Header overrides are keyed by message ID and are reused by `layout`.
    /// Changed overrides invalidate only their rows; offscreen rows stay estimated.
    public mutating func synchronize(
        messages: [UIAIMessage], in bounds: Rect, expanded: Set<String> = [], collapsed: Set<String> = [],
        headers: [String: UIChatMessage.Header] = [:], measureText: ((String, Double) -> Double)? = nil
    ) {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width >= 0, bounds.height >= 0 else { return }
        let priorKeys = keys
        let priorPrefix = prefix
        let priorOffset = offset
        self.bounds = bounds
        self.expanded = expanded
        self.collapsed = collapsed
        keys = messages.map(\.id)
        let keep = Set(keys)
        sizes = sizes.filter { keep.contains($0.key) }
        self.headers = headers.filter { keep.contains($0.key) }
        func starts() -> [Double] {
            var values = [0.0]
            for m in messages {
                let cached = sizes[m.id]
                let height =
                    cached?.width == bounds.width && cached?.expanded == expanded && cached?.collapsed == collapsed
                        && cached?.header == (self.headers[m.id] ?? .init()) ? cached!.height : Self.estimate
                values.append(values.last! + height + 12)
            }
            return values
        }
        prefix = starts()
        if !pinned, let first = priorKeys.first, let inserted = keys.firstIndex(of: first), inserted > 0 {
            offset = priorOffset + prefix[inserted] - (priorPrefix.first ?? 0)
        }
        contentHeight = max(0, (prefix.last ?? 0) - 12)
        if pinned {
            offset = max(0, contentHeight - bounds.height)
        } else {
            offset = min(max(0, offset), max(0, contentHeight - bounds.height))
        }
        // Two passes converge after visible estimates become actual heights.
        measuredCount = 0
        for _ in 0..<2 {
            let visible = indices(messages: messages)
            let anchor = visible.first ?? 0
            let before = prefix.indices.contains(anchor) ? prefix[anchor] : 0
            for i in visible {
                let m = messages[i]
                if let old = sizes[m.id], old.source == m, old.width == bounds.width, old.expanded == expanded,
                    old.collapsed == collapsed, old.header == (self.headers[m.id] ?? .init())
                {
                    continue
                }
                let layout = UIChatMessage.layout(
                    m, in: Rect(0, 0, bounds.width, 0), expanded: expanded, collapsed: collapsed,
                    header: self.headers[m.id] ?? .init(), measureText: measureText)
                sizes[m.id] = .init(
                    source: m, width: bounds.width, expanded: expanded, collapsed: collapsed,
                    header: self.headers[m.id] ?? .init(), height: layout.height)
                measuredCount += 1
            }
            prefix = starts()
            contentHeight = max(0, (prefix.last ?? 0) - 12)
            if pinned {
                offset = max(0, contentHeight - bounds.height)
            } else {
                offset += prefix[anchor] - before
                offset = min(max(0, offset), max(0, contentHeight - bounds.height))
            }
        }
    }
    private func indices(messages: [UIAIMessage]) -> [Int] {
        guard !messages.isEmpty, prefix.count == messages.count + 1 else { return [] }
        if messages.count <= Self.virtualizeAfter { return Array(messages.indices) }
        let low = offset - 4 * Self.estimate
        let high = offset + bounds.height + 4 * Self.estimate
        var start = 0
        var end = messages.count
        while start < end {
            let middle = (start + end) / 2
            if prefix[middle + 1] < low { start = middle + 1 } else { end = middle }
        }
        var found: [Int] = []
        var i = start
        while i < messages.count, prefix[i] <= high {
            found.append(i)
            i += 1
        }
        let last = messages.count - 1
        if !found.contains(last) { found.append(last) }
        return found
    }
    public func layout(messages: [UIAIMessage], in bounds: Rect, measureText: ((String, Double) -> Double)? = nil)
        -> Layout
    {
        let items = indices(messages: messages).compactMap { i -> Item? in
            guard prefix.indices.contains(i) else { return nil }
            let rect = Rect(
                bounds.x, bounds.y + prefix[i] - offset, bounds.width, sizes[messages[i].id]?.height ?? Self.estimate)
            guard rect.y + rect.height >= bounds.y, rect.y <= bounds.y + bounds.height else { return nil }
            return .init(
                index: i, rect: rect,
                message: UIChatMessage.layout(
                    messages[i], in: rect, expanded: expanded, collapsed: collapsed,
                    header: headers[messages[i].id] ?? .init(), measureText: measureText))
        }
        return .init(
            bounds: bounds, items: items, contentHeight: contentHeight,
            virtualized: messages.count > Self.virtualizeAfter)
    }
    @discardableResult public mutating func scroll(delta: Double) -> UIScrollTransfer {
        let result = UIScrollTransfer(delta: delta, offset: offset, maximum: max(0, contentHeight - bounds.height))
        offset = result.offset
        if delta < 0, contentHeight > bounds.height + 1 { pinned = false }
        if contentHeight - offset - bounds.height <= Self.threshold { pinned = true }
        return result
    }
    public mutating func jump() {
        pinned = true
        offset = max(0, contentHeight - bounds.height)
    }
    public mutating func key(_ key: String) -> Bool {
        switch key {
        case .arrowUp: _ = scroll(delta: -40)
        case .arrowDown: _ = scroll(delta: 40)
        case .pageUp: _ = scroll(delta: -bounds.height * 0.8)
        case .pageDown: _ = scroll(delta: bounds.height * 0.8)
        case .home:
            offset = 0
            pinned = contentHeight <= bounds.height + Self.threshold
        case .end: jump()
        default: return false
        }
        return true
    }
}
