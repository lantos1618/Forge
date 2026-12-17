import Foundation

/// OneShot UI v0.13 MobileTabBar. Owns no clock, phone, application focus or services.
/// Source buttons use aria-current="page", not ARIA tabs or roving arrow focus.
public struct UIMobileTabBar: Sendable {
    public enum Icon: Sendable, Equatable {
        case home, inbox
        case system(IconName)
    }
    public struct Item: Sendable, Equatable {
        public var value, label: String
        public var icon: Icon?
        public var count: Int
        public init(_ value: String, _ label: String, icon: Icon? = nil, count: Int = 0) {
            self.value = value
            self.label = label
            self.icon = icon
            self.count = count
        }
    }
    public enum Effect: Sendable, Equatable {
        case valueChanged(String)
        case action
    }
    public enum Key: Sendable { case enter, space, left, right, up, down, home, end, escape, tab }
    public struct Layout: Sendable {
        public let bounds: Rect, tabs: [Rect], action: Rect?, indicator: Rect?
    }
    public struct Badge: Sendable {
        public let count: Int, scale: Double
        public let exiting: Bool
    }
    struct BadgeMotion: Sendable { var count: Int, from = 0.0, target = 1.0, value = 0.0, at: Double?, duration = 0.35 }
    public private(set) var items: [Item]
    public private(set) var actionLabel: String, actionIcon: IconName, hasAction: Bool, safeAreaBottom: Double
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, layoutRevision = 0
    public private(set) var focusedTarget: String?
    private var ownValue: String, controlledValue: String?, effects: [Effect] = []
    private var width = 0.0, indicator = UIFeedbackValue(0), hasIndicator = false
    private var badges: [String: BadgeMotion] = [:], bounces: [String: Double] = [:], actionAt: Double?
    private var prepared = false, disposed = false
    public var isMounted: Bool { !disposed }
    public init(
        items: [Item], value: String? = nil, defaultValue: String? = nil, onAction: Bool = false,
        actionLabel: String = "New", actionIcon: IconName = .add, safeAreaBottom: Double = 0
    ) {
        var seen = Set<String>()
        self.items = items.filter { seen.insert($0.value).inserted }
        ownValue = defaultValue ?? self.items.first?.value ?? ""
        controlledValue = value
        hasAction = onAction
        self.actionLabel = actionLabel
        self.actionIcon = actionIcon
        self.safeAreaBottom = safeAreaBottom.isFinite ? max(0, safeAreaBottom) : 0
        for item in self.items where item.count > 0 { badges[item.value] = BadgeMotion(count: item.count, at: nil) }
    }
    public var value: String { controlledValue ?? ownValue }
    public var preferredHeight: Double { 64 + safeAreaBottom }
    public var selectedIndex: Int? { items.firstIndex { $0.value == value } }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (indicator.isAnimating || !bounces.isEmpty || actionAt != nil || badges.values.contains { $0.at != nil })
    }
    public var nextDeadline: Double? { nil }
    public func tabID(_ value: String, id: String) -> String { id + ".item." + Data(value.utf8).base64EncodedString() }
    public func actionID(id: String) -> String { id + ".action" }
    public func itemValue(for target: String, id: String) -> String? {
        items.first { tabID($0.value, id: id) == target }?.value
    }
    public func focusOrder(id: String) -> [String] {
        guard !disposed else { return [] }
        var result = items.map { tabID($0.value, id: id) }
        if hasAction { result.insert(actionID(id: id), at: (items.count + 1) / 2) }
        return result
    }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    private func cellIndex(_ index: Int) -> Int { index + (hasAction && index >= (items.count + 1) / 2 ? 1 : 0) }
    private var targetCenter: Double? {
        selectedIndex.map { (Double(cellIndex($0)) + 0.5) * width / Double(max(1, items.count + (hasAction ? 1 : 0))) }
    }
    private mutating func retarget(at now: Double, snap: Bool = false) {
        guard let target = targetCenter else {
            hasIndicator = false
            return
        }
        indicator.retarget(
            target, at: now, duration: 0.4, curve: .spring, snap: snap || !hasIndicator || !visible || reducedMotion)
        hasIndicator = true
    }
    public mutating func prepare(width: Double, safeAreaBottom: Double? = nil, at now: Double) {
        guard accepts(now), width.isFinite, width >= 0,
            safeAreaBottom == nil || (safeAreaBottom!.isFinite && safeAreaBottom! >= 0)
        else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let safe = safeAreaBottom ?? self.safeAreaBottom
        if self.width != width || safe != self.safeAreaBottom || !prepared {
            self.width = width
            self.safeAreaBottom = safe
            layoutRevision += 1
            retarget(at: now, snap: true)
        }
        if !prepared {
            for id in Array(badges.keys) {
                badges[id]?.value = visible && !reducedMotion ? 0 : 1
                badges[id]?.at = visible && !reducedMotion ? now : nil
            }
        }
        prepared = true
    }
    public mutating func setValue(_ value: String?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        controlledValue = value
        retarget(at: now)
    }
    public mutating func update(
        items: [Item], onAction: Bool? = nil, actionLabel: String? = nil, actionIcon: IconName? = nil, at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let prior = self.items
        let priorAction = hasAction
        var seen = Set<String>()
        self.items = items.filter { seen.insert($0.value).inserted }
        if let onAction { hasAction = onAction }
        if let actionLabel { self.actionLabel = actionLabel }
        if let actionIcon { self.actionIcon = actionIcon }
        let ids = Set(self.items.map(\.value))
        badges = badges.filter { ids.contains($0.key) }
        bounces = bounces.filter { ids.contains($0.key) }
        for item in self.items {
            let old = prior.first { $0.value == item.value }?.count ?? 0
            guard old != item.count else { continue }
            if item.count > 0 {
                let from = badges[item.value]?.value ?? 0
                badges[item.value] = BadgeMotion(
                    count: item.count, from: from, target: 1, value: visible && !reducedMotion ? from : 1,
                    at: visible && !reducedMotion ? now : nil, duration: 0.35)
            } else if var badge = badges[item.value] {
                // Presence retains the old rendered number during its exit pop.
                badge.from = badge.value
                badge.target = 0
                badge.at = visible && !reducedMotion ? now : nil
                badge.duration = 0.2
                if badge.at == nil { badges.removeValue(forKey: item.value) } else { badges[item.value] = badge }
            }
        }
        if prior.map(\.value) != self.items.map(\.value) || priorAction != hasAction { layoutRevision += 1 }
        if !hasAction { actionAt = nil }
        retarget(at: now)
    }
    /// A controlled selection requests onChange; only setValue accepts that request.
    @discardableResult public mutating func select(_ value: String, at now: Double) -> Bool {
        guard accepts(now), items.contains(where: { $0.value == value }) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if value != self.value, visible, !reducedMotion { bounces[value] = now }
        if controlledValue == nil { ownValue = value }
        effects.append(.valueChanged(value))
        retarget(at: now)
        return true
    }
    @discardableResult public mutating func activateAction(at now: Double) -> Bool {
        guard accepts(now), hasAction else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        actionAt = visible && !reducedMotion ? now : nil
        effects.append(.action)
        return true
    }
    @discardableResult public mutating func activate(_ target: String, id: String, at now: Double) -> Bool {
        if target == actionID(id: id) { return activateAction(at: now) }
        guard let value = itemValue(for: target, id: id) else { return false }
        return select(value, at: now)
    }
    /// Source native buttons activate on Enter/Space. Sequential Tab focus belongs
    /// to the host; arrow/Home/End keys intentionally remain unhandled.
    @discardableResult public mutating func key(
        target: String, key: Key, id: String, at now: Double, alt: Bool = false, control: Bool = false,
        meta: Bool = false
    ) -> Bool {
        guard !alt, !control, !meta, key == .enter || key == .space else { return false }
        return activate(target, id: id, at: now)
    }
    /// Record only focus the host has already acknowledged. Never request OS focus.
    @discardableResult public mutating func focusNavigationTarget(_ target: String?, id: String, at now: Double) -> Bool
    {
        guard accepts(now), target == nil || focusOrder(id: id).contains(target!) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        focusedTarget = target
        return true
    }
    public mutating func takeEffects() -> [Effect] {
        let result = effects
        effects = []
        return result
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: false, reducedMotion: reducedMotion)
        disposed = true
        focusedTarget = nil
        effects = []
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        indicator.advance(at: now, snap: snap)
        bounces = bounces.filter { !snap && now - $0.value < 0.35 }
        if snap || actionAt.map({ now - $0 >= 0.35 }) == true { actionAt = nil }
        for id in Array(badges.keys) {
            guard var badge = badges[id] else { continue }
            if let at = badge.at {
                if snap || now - at >= badge.duration {
                    badge.value = badge.target
                    badge.at = nil
                } else {
                    badge.value =
                        badge.from + (badge.target - badge.from)
                        * UIFeedbackCurve.pop.value((now - at) / badge.duration)
                }
            } else if snap {
                badge.value = badge.target
            }
            if badge.target == 0 && badge.at == nil { badges.removeValue(forKey: id) } else { badges[id] = badge }
        }
    }
    public func badge(for value: String) -> Badge? {
        badges[value].map { Badge(count: $0.count, scale: max(0, $0.value), exiting: $0.target == 0) }
    }
    public func iconOffset(for value: String) -> Double {
        guard let at = bounces[value] else { return 0 }
        let p = Self.easeOut((lastTime - at) / 0.35)
        return p < 0.5 ? -8 * p : -8 * (1 - p)
    }
    // play() expands all channels to three keyframes; rotate [0,90] therefore
    // becomes [0,90,90]. WAAPI eases the whole timeline before interpolation.
    public var actionRotation: Double {
        actionAt.map { min(1, 2 * Self.easeOut((lastTime - $0) / 0.35)) * Double.pi / 2 } ?? 0
    }
    public var actionScale: Double {
        guard let at = actionAt else { return 1 }
        let p = Self.easeOut((lastTime - at) / 0.35)
        return p < 0.5 ? 1 - 0.2 * p : 0.8 + 0.2 * p
    }
    private static func easeOut(_ input: Double) -> Double { UIFeedbackCurve.cssEaseOut.value(input) }
    public func layout(in rect: Rect) -> Layout {
        guard !disposed, prepared, rect.width == width,
            rect.isFiniteAndNonEmpty
        else { return Layout(bounds: Rect(0, 0, 0, 0), tabs: [], action: nil, indicator: nil) }
        let bounds = Rect(rect.x, rect.y, rect.width, min(rect.height, preferredHeight))
        let n = items.count + (hasAction ? 1 : 0)
        let cell = rect.width / Double(max(1, n))
        let bodyHeight = max(0, bounds.height - max(6, safeAreaBottom))
        let tabs = items.indices.map { Rect(rect.x + Double(cellIndex($0)) * cell, rect.y, cell, bodyHeight) }
        let action =
            hasAction
            ? Rect(
                rect.x + (Double((items.count + 1) / 2) + 0.5) * cell - 22, rect.y + (bodyHeight - 44) / 2 - 10, 44, 44)
            : nil
        let line = hasIndicator && selectedIndex != nil ? Rect(rect.x + indicator.value - 14, rect.y, 28, 3) : nil
        return Layout(bounds: bounds, tabs: tabs, action: action, indicator: line)
    }
}
