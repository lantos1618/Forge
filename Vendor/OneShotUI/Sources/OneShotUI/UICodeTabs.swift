import Foundation

#if canImport(CoreText)
    import CoreText
#endif

/// Native CodeTabs from OneShot UI 0.13.0, code.tsx at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Time, focus and clipboard writes
/// belong to the host. Preparing or drawing never reads a clock or the OS.
public struct UICodeTabs: Sendable {
    public typealias Language = UIDiff.Language
    public struct Tab: Sendable, Equatable {
        public var label, code: String
        public var language: Language?
        public init(label: String, code: String, language: Language? = nil) {
            self.label = label
            self.code = code
            self.language = language
        }
    }
    public struct CopyRequest: Sendable, Equatable { public let generation: UInt64, text: String }
    public enum Effect: Sendable, Equatable {
        case valueChanged(String)
        case focus(String)
        case clipboardWrite(CopyRequest)
        case cancelCopy(UInt64)
        case announcement(String)
    }
    public enum Feedback: Sendable, Equatable { case idle, copied, failed }
    public struct ScrollResult: Sendable, Equatable {
        public let consumedX, consumedY, remainderX, remainderY: Double
        public let changed: Bool
    }
    public struct Layout: Sendable {
        public let bounds, header, tabsViewport, copy, code: Rect
        /// Unclipped trigger rectangles, in the same order as tabs.
        public let tabs: [Rect]
        public let maximumCodeScrollX, maximumCodeScrollY: Double
        public let compact: Bool
    }
    struct PreparedRow: Sendable { let text: String, runs: [StyledTextRun], width: Double }
    struct PreparedTab: Sendable { let rows: [PreparedRow], width: Double, labelWidth: Double }
    public private(set) var tabs: [Tab]
    public private(set) var navigation: UITabNavigation
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    private(set) var scrollX = 0.0, scrollY = 0.0
    private(set) var feedback: Feedback = .idle
    public private(set) var pendingCopy: CopyRequest?
    private(set) var feedbackDeadline: Double?
    private(set) var preparationRevision = 0
    var prepared: [PreparedTab] = []
    var width = 0.0, coarse = false, compact = true
    var localTabs: [Rect] = []
    private var controlledValue: String?, ownValue: String
    private var effects: [Effect] = [], copySequence: UInt64 = 0
    private var heightFrom = 20.0, heightTarget = 20.0, heightAt: Double?, panelAt: Double?, feedbackAt: Double?
    private var hasPrepared = false, hasEntered = false
    static let lineHeight = 19.8
    static let idleCopyWidth = measure(UIStrings.Status.copied, mono: false) + 44
    static let failedCopyWidth = measure(UIStrings.Status.copyFailed, mono: false) + 44

    public init(tabs: [Tab] = UICodeTabs.examples, value: String? = nil, defaultValue: String? = nil) {
        let initial = defaultValue ?? tabs.first?.label ?? ""
        let desired = value ?? initial
        self.tabs = tabs
        controlledValue = value
        ownValue = initial
        let selected = tabs.first(where: { $0.label == desired })?.label ?? tabs.first?.label
        navigation = UITabNavigation(ids: tabs.map(\.label), selectedID: selected)
        _ = Self.heightCurve
        _ = UIFeedbackCurve.pop.value(0.5)
        prepareContent()
        heightTarget = contentHeight
        heightFrom = heightTarget
    }
    public var value: String { controlledValue ?? ownValue }
    public var selectedIndex: Int? { tabs.firstIndex(where: { $0.label == value }) ?? (tabs.isEmpty ? nil : 0) }
    public var selectedLabel: String? { selectedIndex.map { tabs[$0].label } }
    public var code: String { selectedIndex.map { tabs[$0].code } ?? "" }
    public var headerHeight: Double { coarse ? 44 : 40 }
    public var contentHeight: Double {
        20 + Double(selectedIndex.map { prepared[$0].rows.count } ?? 0) * Self.lineHeight
    }
    public var maximumHeight: Double {
        tabs.isEmpty ? 0 : headerHeight + 20 + Double(prepared.map { $0.rows.count }.max() ?? 0) * Self.lineHeight
    }
    public var preferredHeight: Double { tabs.isEmpty ? 0 : headerHeight + displayedContentHeight }
    public var displayedContentHeight: Double {
        guard let at = heightAt else { return heightTarget }
        return max(0, heightFrom + (heightTarget - heightFrom) * Self.heightSpring((lastTime - at) / 0.4))
    }
    public var panelOpacity: Double {
        guard let at = panelAt else { return 1 }
        return Self.ease((lastTime - at) / 0.22)
    }
    public var panelY: Double { reducedMotion ? 0 : 4 * (1 - panelOpacity) }
    public var feedbackScale: Double {
        guard let at = feedbackAt, !reducedMotion else { return 1 }
        return 0.5 + 0.5 * UIFeedbackCurve.pop.value((lastTime - at) / 0.4)
    }
    public var isAnimating: Bool {
        visible && (heightAt != nil || panelAt != nil || feedbackAt != nil || navigation.isAnimating)
    }
    /// Frame scheduling is driven by isAnimating. This is the separate timer
    /// deadline for CopyButton's authored 1500ms feedback lifetime.
    public var nextDeadline: Double? { feedbackDeadline }
    public var rowCount: Int { selectedIndex.map { prepared[$0].rows.count } ?? 0 }
    public func highlightedRuns(at line: Int) -> [StyledTextRun] {
        guard let i = selectedIndex, prepared[i].rows.indices.contains(line) else { return [] }
        return prepared[i].rows[line].runs
    }
    public func tabID(_ label: String, id: String) -> String { id + ".tab." + Data(label.utf8).base64EncodedString() }
    public func label(forTabID target: String, id: String) -> String? {
        tabs.first { tabID($0.label, id: id) == target }?.label
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }

    private mutating func prepareContent() {
        prepared = tabs.map { tab in
            let rows = UIDiff.lines(of: tab.code).map { text in
                let runs = Self.highlight(text, language: tab.language ?? .ts)
                return PreparedRow(text: text, runs: runs, width: Self.measure(runs))
            }
            return PreparedTab(
                rows: rows, width: rows.isEmpty ? 0 : (rows.map(\.width).max() ?? 0) + 58,
                labelWidth: max(32, Self.measure(tab.label, mono: false) + 20))
        }
        preparationRevision += 1
    }
    /// Preparation caches text metrics and trigger geometry. Warm drawing does
    /// no tokenization, typesetting or height measurement.
    public mutating func prepare(width: Double, coarse: Bool = false, viewportWidth: Double? = nil, at now: Double) {
        guard accepts(now), width.isFinite, width >= 0,
            viewportWidth == nil || (viewportWidth!.isFinite && viewportWidth! >= 0)
        else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let previousTabs = localTabs
        let previousViewport = navigation.viewportLength
        self.width = width
        self.coarse = coarse
        compact = (viewportWidth ?? width) < 640
        var x = 0.0
        localTabs = prepared.map { tab in
            let w = max(32, tab.labelWidth + (coarse ? 4 : 0))
            defer { x += w + 2 }
            return Rect(x, 0, w, headerHeight)
        }
        let g = layout(in: Rect(0, 0, width, preferredHeight))
        navigation.prepare(frames: localTabs, viewportLength: g.tabsViewport.width, at: now)
        if previousTabs != localTabs || previousViewport != g.tabsViewport.width { revealSelectedTab(at: now) }
        if !hasPrepared {
            heightFrom = contentHeight
            heightTarget = contentHeight
            heightAt = nil
            hasPrepared = true
        }
        scrollX = min(scrollX, g.maximumCodeScrollX)
        scrollY = min(scrollY, g.maximumCodeScrollY)
    }
    /// Controlled values retain the source fallback: an absent label renders
    /// the first tab while the supplied value itself remains unchanged.
    public mutating func setValue(_ value: String?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let prior = selectedLabel
        controlledValue = value
        synchronizeSelection(previous: prior, at: now)
    }
    public mutating func update(tabs: [Tab], at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let prior = selectedLabel
        cancelCopy()
        self.tabs = tabs
        prepareContent()
        navigation.configure(ids: tabs.map(\.label), disabled: [], at: now)
        synchronizeSelection(previous: prior, at: now)
        // Code can change under the same label, changing measured height too.
        retargetHeight(at: now)
        scrollX = 0
        scrollY = 0
        prepare(width: width, coarse: coarse, viewportWidth: compact ? 0 : 640, at: now)
    }
    @discardableResult public mutating func select(_ label: String, at now: Double) -> Bool {
        guard accepts(now), tabs.contains(where: { $0.label == label }) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let prior = selectedLabel
        if controlledValue == nil { ownValue = label }
        effects.append(.valueChanged(label))
        synchronizeSelection(previous: prior, at: now)
        return prior != selectedLabel
    }
    public mutating func focus(_ label: String?) { navigation.focus(label) }
    /// Call only after the host accepts focus. Like browser sequential focus,
    /// entry reveals an offscreen selected trigger without fighting manual scroll.
    @discardableResult public mutating func focusNavigationTarget(_ target: String, id: String, at now: Double) -> Bool
    {
        guard accepts(now), let label = label(forTabID: target, id: id), label == selectedLabel else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        navigation.focus(label)
        revealSelectedTab(at: now)
        return true
    }
    public func navigationCandidates<Action: UIControlAction>(_ hits: [ControlRegion<Action>], id: String)
        -> [ControlRegion<Action>]
    {
        hits.compactMap { original in
            guard let label = label(forTabID: original.value, id: id) else { return original }
            guard label == selectedLabel else { return nil }
            var anchor = original
            anchor.accessibility.only = false
            anchor.accessibility.hidden = false
            anchor.accessibility.role = .button
            anchor.keyboardID = original.value
            return anchor
        }
    }
    @discardableResult public mutating func key(
        _ key: UITabNavigation.Key, at now: Double, alt: Bool = false, control: Bool = false, meta: Bool = false
    ) -> Bool {
        // Source CodeHeaderTabs delegates arrows/Home/End to useRoving and
        // deliberately excludes Enter (the native trigger handles activation).
        guard accepts(now), key != .enter, key != .space else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        // The source roving index is the selected value, even when a controlled
        // host has not yet accepted the previous selection request.
        var requested = navigation
        requested.focus(selectedLabel)
        guard requested.key(key, at: now, alt: alt, control: control, meta: meta), let label = requested.focusedID
        else { return false }
        _ = select(label, at: now)
        effects.append(.focus(label))
        return true
    }
    private mutating func synchronizeSelection(previous: String?, at now: Double) {
        _ = navigation.setValue(selectedLabel, at: now)
        guard previous != selectedLabel else { return }
        revealSelectedTab(at: now)
        scrollX = 0
        scrollY = 0
        retargetHeight(at: now)
        panelAt = visible && !reducedMotion ? now : nil
    }
    private mutating func revealSelectedTab(at now: Double) {
        guard let index = selectedIndex, localTabs.indices.contains(index), navigation.viewportLength > 0 else {
            return
        }
        let r = localTabs[index]
        let offset = navigation.scrollOffset
        let length = navigation.viewportLength
        let target = r.x < offset ? r.x - 8 : (r.x + r.width > offset + length ? r.x + r.width - length + 8 : offset)
        _ = navigation.scroll(by: target - offset, at: now)
    }
    private mutating func retargetHeight(at now: Double) {
        let current = displayedContentHeight
        guard heightTarget != contentHeight else { return }
        heightFrom = current
        heightTarget = contentHeight
        heightAt = hasPrepared && visible && !reducedMotion ? now : nil
    }
    @discardableResult public mutating func scrollTabs(by delta: Double, at now: Double) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        return navigation.scroll(by: delta, at: now)
    }
    public mutating func scrollCode(dx: Double, dy: Double, in bounds: Rect? = nil) -> ScrollResult {
        let g = layout(in: bounds ?? Rect(0, 0, width, preferredHeight))
        let x = UIScrollTransfer(delta: dx, offset: scrollX, maximum: g.maximumCodeScrollX)
        let y = UIScrollTransfer(delta: dy, offset: scrollY, maximum: g.maximumCodeScrollY)
        let changed = x.offset != scrollX || y.offset != scrollY
        scrollX = x.offset
        scrollY = y.offset
        return .init(
            consumedX: dx.isFinite ? dx - x.remainder : 0, consumedY: dy.isFinite ? dy - y.remainder : 0,
            remainderX: x.remainder, remainderY: y.remainder, changed: changed)
    }
    @discardableResult public mutating func requestCopy(at now: Double) -> CopyRequest? {
        guard accepts(now), selectedIndex != nil, copySequence < UInt64.max else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        cancelCopy()
        copySequence += 1
        let request = CopyRequest(generation: copySequence, text: code)
        pendingCopy = request
        effects.append(.clipboardWrite(request))
        return request
    }
    /// Acknowledgement starts the timer, not request dispatch. Late results for
    /// superseded requests cannot announce success or restart feedback.
    public mutating func acknowledgeCopy(_ generation: UInt64, success: Bool, at now: Double) {
        guard accepts(now), pendingCopy?.generation == generation else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        pendingCopy = nil
        feedback = success ? .copied : .failed
        feedbackDeadline = now + 1.5
        feedbackAt = visible && !reducedMotion ? now : nil
        effects.append(.announcement(success ? UIStrings.Status.copied : UIStrings.Status.copyFailed))
    }
    public mutating func cancelCopy() {
        if let request = pendingCopy { effects.append(.cancelCopy(request.generation)) }
        pendingCopy = nil
        feedback = .idle
        feedbackDeadline = nil
        feedbackAt = nil
    }
    public mutating func drainEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public mutating func advance(at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if visible && !hasEntered {
            hasEntered = true
            panelAt = reducedMotion ? nil : now
        }
        navigation.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !visible || reducedMotion {
            heightAt = nil
            panelAt = nil
            feedbackAt = nil
        }
        if let at = heightAt, now - at >= 0.4 { heightAt = nil }
        if let at = panelAt, now - at >= 0.22 { panelAt = nil }
        if let at = feedbackAt, now - at >= 0.4 { feedbackAt = nil }
        if let deadline = feedbackDeadline, now >= deadline {
            feedback = .idle
            feedbackDeadline = nil
            feedbackAt = nil
        }
    }
    public func layout(in rect: Rect) -> Layout {
        guard !tabs.isEmpty, rect.isFiniteAndNonEmpty
        else {
            let z = Rect(0, 0, 0, 0)
            return .init(
                bounds: z, header: z, tabsViewport: z, copy: z, code: z, tabs: [], maximumCodeScrollX: 0,
                maximumCodeScrollY: 0, compact: compact)
        }
        let hh = min(headerHeight, rect.height)
        let header = Rect(rect.x, rect.y, rect.width, hh)
        let cw = min(
            compact ? (coarse ? 36 : 28) : (feedback == .failed ? Self.failedCopyWidth : Self.idleCopyWidth),
            max(0, rect.width - 12))
        let ch = min(coarse ? 36 : 28, hh)
        let copy = Rect(rect.x + rect.width - cw - min(6, rect.width / 2), rect.y + (hh - ch) / 2, cw, ch)
        let strip = Rect(
            rect.x + min(4, rect.width / 2), rect.y, max(0, copy.x - 8 - rect.x - min(4, rect.width / 2)), hh)
        let triggers = localTabs.map { Rect(strip.x + $0.x - navigation.scrollOffset, strip.y, $0.width, hh) }
        let body = Rect(rect.x, rect.y + hh, rect.width, min(max(0, rect.height - hh), displayedContentHeight))
        let extent = selectedIndex.map { prepared[$0].width } ?? 0
        return .init(
            bounds: rect, header: header, tabsViewport: strip, copy: copy, code: body, tabs: triggers,
            maximumCodeScrollX: max(0, extent - body.width), maximumCodeScrollY: max(0, contentHeight - body.height),
            compact: compact)
    }
    static func measure(_ text: String, mono: Bool) -> Double { measure([StyledTextRun(text, .text)], mono: mono) }
    static func measure(_ runs: [StyledTextRun], mono: Bool = true) -> Double {
        #if canImport(CoreText)
            return max(
                0,
                ceil(
                    CTLineGetTypographicBounds(
                        CTLineCreateWithAttributedString(TextTypography.attributed(runs, size: 12, mono: mono)), nil,
                        nil, nil)))
        #else
            return Double(runs.reduce(0) { $0 + $1.text.utf16.count }) * 7.2
        #endif
    }
    // Source motion.div uses Motion's default ease for the 220ms entrance.
    static func ease(_ p: Double) -> Double { UIFeedbackCurve.ease.value(p) }
    private static let heightCurve = UISpringCurve(0.15)
    static func heightSpring(_ input: Double) -> Double { heightCurve.value(input) }
}
