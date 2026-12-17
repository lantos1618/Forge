import Foundation

/// Composition only: the host supplies any chart and uses the same link for its annotations.
public struct UIChartWithJournal: Sendable {
    public struct Geometry: Sendable { public var chart, journal: Rect, stacked: Bool }
    public var journal: UITagJournal, link: UITimelineLink
    public var height: Double
    public var isAnimating: Bool { journal.isAnimating }
    public var nextDeadline: Double? { journal.nextDeadline }
    public init(
        tags: [UITimeTag], kinds: [UITimeTagKind] = [], height: Double = 260,
        journalOptions: UITagJournal.Options = .init(), link: UITimelineLink = .init()
    ) {
        var options = journalOptions
        options.maxHeight = height
        self.journal = UITagJournal(tags: tags, kinds: kinds, options: options)
        self.link = link
        self.height = height
    }
    public func geometry(in rect: Rect) -> Geometry {
        let h = max(0, height.isFinite ? height : 0)
        if rect.width < 640 {
            return Geometry(
                chart: Rect(rect.x, rect.y, max(0, rect.width), min(h, max(0, rect.height))),
                journal: Rect(rect.x, rect.y + h + 16, max(0, rect.width), max(0, min(h, rect.height - h - 16))),
                stacked: true)
        }
        let journalWidth = min(max(0, rect.width), max(220, rect.width * 0.36))
        let chartWidth = max(0, rect.width - journalWidth - 16)
        return Geometry(
            chart: Rect(rect.x, rect.y, chartWidth, min(h, max(0, rect.height))),
            journal: Rect(rect.x + chartWidth + 16, rect.y, journalWidth, min(h, max(0, rect.height))), stacked: false)
    }
    public mutating func synchronize(in rect: Rect) { journal.synchronize(in: geometry(in: rect).journal, link: &link) }
    public mutating func advance(in rect: Rect, at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        let journalRect = geometry(in: rect).journal
        journal.advance(
            link: link, at: now, visible: visible && UITimelineSupport.valid(journalRect), reducedMotion: reducedMotion)
    }
    @discardableResult public mutating func key(_ key: UITimelineLink.Key, in rect: Rect) -> UITimelineLink.Effect {
        journal.key(key, in: geometry(in: rect).journal, link: &link)
    }
    @discardableResult public mutating func action(_ value: String) -> UITimelineLink.Effect {
        journal.action(value, link: &link)
    }
    /// The callback receives shared annotation linkage. Synchronization after it follows chart-driven changes.
    public mutating func draw<L: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, into list: inout L,
        chart: (Rect, inout UITimelineLink, inout L) -> Void
    ) {
        guard UITimelineSupport.valid(rect) else { return }
        let g = geometry(in: rect)
        chart(g.chart, &link, &list)
        journal.synchronize(in: g.journal, link: &link)
        if g.journal.height > 0 {
            if g.stacked {
                list.commands.append(
                    .line(g.journal.x, g.journal.y - 8, g.journal.x + g.journal.width, g.journal.y - 8, 1, .line))
            } else {
                list.commands.append(
                    .line(g.journal.x - 8, g.journal.y, g.journal.x - 8, g.journal.y + g.journal.height, 1, .line))
            }
        }
        journal.draw(id: id + ".journal", in: g.journal, link: link, focused: focused, into: &list)
    }
}
