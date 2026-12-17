import Foundation

/// Local address suggestions with caller-owned time. No geocoder, network,
/// timers or native responders are created by this component.
public struct UIAddressAutocomplete: Sendable {
    public struct Record: Sendable, Equatable {
        public var street, city, postcode, country: String
        public init(street: String = "", city: String = "", postcode: String = "", country: String = "") {
            self.street = street
            self.city = city
            self.postcode = postcode
            self.country = country
        }
        public subscript(_ field: Field) -> String {
            get {
                switch field {
                case .street: street
                case .city: city
                case .postcode: postcode
                case .country: country
                }
            }
            set {
                switch field {
                case .street: street = newValue
                case .city: city = newValue
                case .postcode: postcode = newValue
                case .country: country = newValue
                }
            }
        }
    }
    public enum Field: String, CaseIterable, Hashable, Sendable { case street, city, postcode, country }
    public enum Key: Sendable, Equatable { case up, down, enter, escape, tab, home, end, other }
    public enum Origin: Sendable, Equatable {
        case input(Field)
        case selection
        case autofill(Field)
    }
    public enum Effect: Sendable, Equatable {
        /// The entire picked record, emitted immediately before delayed fills.
        case selected(Record)
        /// Native extension: observe individual edits/fills without confusing
        /// them with the source's onChange (represented by selected).
        case valuesChanged(Record, Origin)
        case focus(Field)
        case reveal(Rect)
        case announce(String)
    }
    public let id: String
    public private(set) var addresses: [Record], values: Record
    public private(set) var matches: [Record] = [], active = 0, term = "", open = false, shown = false, mounted = false
    public private(set) var focused: Field?, pendingFocus: Field?
    private(set) var available = true, visible = false, reducedMotion = false, disposed = false, lastTime = 0.0
    public private(set) var generation: UInt64 = 1
    private(set) var revision: UInt64 = 0, queryBuildCount = 0
    public private(set) var presentedMatches: [Record] = [], presentedTerm = "", presentedActive = 0
    private(set) var scrollOffset = 0.0, viewportHeight = 0.0, rowHeight = 36.8
    public var label: String, placeholder: String
    private var searchKeys: [String], cachedTerm: [UInt16] = [], cachedTermValid = false, effects: [Effect] = []
    private var fillJobs: [Fill] = [], flashAt: [Field: Double] = [:], rowBirth: [Int: Double] = [:]
    private var panel = UIFeedbackValue(0), closeAt: Double?, exitOpacity = 1.0, exitY = 0.0, exitScale = 1.0,
        entryY = -4.0, entryScale = 0.97
    private var revealedGeneration: UInt64 = 0, popupGeneration: UInt64 = 0
    private struct Fill: Sendable { let field: Field, value: String, deadline: Double, generation: UInt64 }
    private var fillGeneration: UInt64 = 0

    /// defaultValue is a native convenience; the reference mounts empty fields.
    public init(
        addresses: [Record], defaultValue: Record = .init(), label: String = "Address",
        placeholder: String = "Start typing, e.g. Bahn", id: String = "address"
    ) {
        self.addresses = addresses
        values = defaultValue
        self.label = label
        self.placeholder = placeholder
        self.id = id
        searchKeys = addresses.map { ($0.street + " " + $0.city).lowercased() }
        rebuild()
    }
    func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    public var maximumScroll: Double { max(0, Double(presentedMatches.count) * rowHeight - viewportHeight) }
    public var nextDeadline: Double? { disposed ? nil : fillJobs.map(\.deadline).min() }
    public var isAnimating: Bool {
        visible && (panel.isAnimating || closeAt != nil || !rowBirth.isEmpty || !flashAt.isEmpty)
    }
    public var panelOpacity: Double {
        guard mounted else { return 0 }
        if let closeAt { return max(0, exitOpacity * (1 - UIAsyncOptions.easeIn((lastTime - closeAt) / 0.12))) }
        return min(1, max(0, panel.value))
    }
    public var panelY: Double {
        if reducedMotion { return 0 }
        if let closeAt { return exitY * (1 - UIAsyncOptions.easeIn((lastTime - closeAt) / 0.12)) }
        return entryY * (1 - panel.value)
    }
    public var panelScale: Double {
        if reducedMotion { return 1 }
        if let closeAt { return exitScale + (0.97 - exitScale) * UIAsyncOptions.easeIn((lastTime - closeAt) / 0.12) }
        return entryScale + (1 - entryScale) * panel.value
    }
    public func flashOpacity(_ field: Field) -> Double {
        guard visible, !reducedMotion, let began = flashAt[field] else { return 0 }
        return 1 - UIAsyncOptions.easeOut((lastTime - began) / 0.9)
    }
    public func rowPresentation(_ index: Int) -> (opacity: Double, y: Double) {
        guard let began = rowBirth[index] else { return (1, 0) }
        let p = min(1, max(0, (lastTime - began - Double(min(index, 8)) * 0.018) / 0.18))
        let e = UIAsyncOptions.easeOut(p)
        return (e, reducedMotion ? 0 : -3 * (1 - e))
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func setAddresses(_ addresses: [Record], at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.addresses = addresses
        searchKeys = addresses.map { ($0.street + " " + $0.city).lowercased() }
        cachedTermValid = false
        rebuild()
        refreshShown(at: now)
    }
    private mutating func rebuild() {
        term = UICommandPalette.sourceTrim(values.street).lowercased()
        let units = Array(term.utf16)
        guard !cachedTermValid || units != cachedTerm else { return }
        cachedTerm = units
        cachedTermValid = true
        queryBuildCount += 1
        matches = []
        if units.count >= 2 {
            for (index, key) in searchKeys.enumerated()
            where (key as NSString).range(of: term, options: .literal).location != NSNotFound {
                matches.append(addresses[index])
                if matches.count == 5 { break }
            }
        }
        active = min(active, max(0, matches.count - 1))
        revision &+= 1
    }
    /// Native host requests focus, then calls acknowledgeFocus only after the
    /// actual text responder accepts it. A request never opens the list itself.
    public mutating func requestFocus(_ field: Field, at now: Double) {
        guard accepts(now), available else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        pendingFocus = field
        effects.append(.focus(field))
    }
    @discardableResult public mutating func acknowledgeFocus(_ field: Field, generation: UInt64? = nil, at now: Double)
        -> Bool
    {
        guard accepts(now), available, generation == nil || generation == self.generation else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        focused = field
        pendingFocus = nil
        open = field == .street
        refreshShown(at: now)
        return true
    }
    public mutating func blur(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        focused = nil
        pendingFocus = nil
        open = false
        refreshShown(at: now)
    }
    /// Composition text is still the field value, as in the source's onChange.
    /// Selection keys, rather than ordinary text updates, are protected by IME.
    public mutating func input(_ text: String, field: Field = .street, isComposing: Bool = false, at now: Double) {
        guard accepts(now), available else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        values[field] = text
        revision &+= 1
        effects.append(.valuesChanged(values, .input(field)))
        if field == .street {
            active = 0
            open = true
            rebuild()
            refreshShown(at: now)
            revealActive(center: false)
        }
    }
    /// Picking schedules each source setTimeout, including the zero-delay city
    /// callback. The caller services nextDeadline; selected is observable first.
    @discardableResult public mutating func pick(_ index: Int, at now: Double) -> Bool {
        guard accepts(now), available, shown, matches.indices.contains(index) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let record = matches[index]
        open = false
        refreshShown(at: now)
        values.street = record.street
        revision &+= 1
        rebuild()
        fillGeneration &+= 1
        fillJobs = []
        for (index, field) in [Field.city, .postcode, .country].enumerated() {
            fillJobs.append(
                .init(
                    field: field, value: record[field], deadline: now + Double(index) * 0.09, generation: fillGeneration
                ))
        }
        effects.append(.selected(record))
        effects.append(.valuesChanged(values, .selection))
        return true
    }
    @discardableResult public mutating func key(_ key: Key, isComposing: Bool = false, at now: Double) -> Bool {
        guard accepts(now), available, shown, !isComposing else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch key {
        case .escape:
            open = false
            refreshShown(at: now)
            return true
        case .tab:
            open = false
            refreshShown(at: now)
            return false  // preserve native Tab traversal
        case .up, .down:
            guard !matches.isEmpty else { return false }
            active = min(matches.count - 1, max(0, active + (key == .down ? 1 : -1)))
            presentedActive = active
            revealActive(center: false)
            return true
        case .enter: return pick(active, at: now)
        case .home, .end, .other: return false
        }
    }
    public mutating func hover(_ index: Int) {
        guard available, shown, matches.indices.contains(index) else { return }
        active = index
        presentedActive = index
    }
    public mutating func dismiss(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        open = false
        refreshShown(at: now)
    }
    private mutating func refreshShown(at now: Double) {
        let next = open && term.utf16.count >= 2 && available
        if next {
            let oldCount = shown ? presentedMatches.count : 0
            presentedMatches = matches
            presentedTerm = term
            presentedActive = active
            for index in rowBirth.keys where index >= matches.count { rowBirth[index] = nil }
            if visible, !reducedMotion, oldCount < matches.count {
                for i in oldCount..<matches.count { rowBirth[i] = now }
            }
        }
        guard next != shown else { return }
        let opacity = panelOpacity
        let scale = panelScale
        let y = panelY
        shown = next
        revision &+= 1
        if next {
            mounted = true
            closeAt = nil
            popupGeneration &+= 1
            panel.reset(opacity)
            entryScale = opacity < 0.999 ? (scale - opacity) / (1 - opacity) : 0.97
            entryY = opacity < 0.999 ? y / (1 - opacity) : -4
            if opacity == 0 {
                entryScale = 0.97
                entryY = -4
            }
            panel.retarget(1, at: now, duration: 0.3, curve: .spring, snap: !visible || reducedMotion)
            revealActive(center: true)
            effects.append(
                .announce(
                    matches.isEmpty
                        ? "No matching addresses" : "\(matches.count) suggestion" + (matches.count == 1 ? "" : "s")))
        } else {
            exitOpacity = opacity
            exitScale = scale
            exitY = y
            closeAt = now
            panel.retarget(0, at: now, duration: 0.12, curve: .easeInOut, snap: !visible || reducedMotion)
            rowBirth = [:]
            if !visible || reducedMotion {
                mounted = false
                closeAt = nil
            }
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool, available: Bool? = nil) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if let available { self.available = available }
        let due = fillJobs.filter { $0.deadline <= now }
        fillJobs.removeAll { $0.deadline <= now }
        for job in due where job.generation == fillGeneration {
            values[job.field] = job.value
            revision &+= 1
            flashAt[job.field] = visible && !reducedMotion ? now : nil
            effects.append(.valuesChanged(values, .autofill(job.field)))
        }
        for field in flashAt.keys where !visible || reducedMotion || now - (flashAt[field] ?? now) >= 0.9 {
            flashAt[field] = nil
        }
        for index in rowBirth.keys
        where !visible || reducedMotion || now - (rowBirth[index] ?? now) >= 0.18 + Double(min(index, 8)) * 0.018 {
            rowBirth[index] = nil
        }
        panel.advance(at: now, snap: !visible || reducedMotion)
        if closeAt.map({ !visible || reducedMotion || now - $0 >= 0.12 }) == true {
            closeAt = nil
            mounted = false
        }
        if !self.available {
            open = false
            focused = nil
            pendingFocus = nil
            refreshShown(at: now)
            effects.removeAll {
                if case .focus = $0 { return true }
                if case .reveal = $0 { return true }
                return false
            }
        }
    }
    public mutating func prepareList(viewportHeight: Double, coarse: Bool = false) {
        guard viewportHeight.isFinite, viewportHeight >= 0 else { return }
        let h = coarse ? 40.0 : 36.8
        let changed = self.viewportHeight != viewportHeight || rowHeight != h
        self.viewportHeight = viewportHeight
        rowHeight = h
        scrollOffset = min(maximumScroll, max(0, scrollOffset))
        if changed { revealActive(center: false) }
    }
    private mutating func revealActive(center: Bool) {
        guard presentedMatches.indices.contains(presentedActive), viewportHeight > 0 else { return }
        let top = Double(presentedActive) * rowHeight
        let bottom = top + rowHeight
        if center {
            scrollOffset = min(maximumScroll, max(0, top - (viewportHeight - rowHeight) / 2))
        } else if top < scrollOffset {
            scrollOffset = top
        } else if bottom > scrollOffset + viewportHeight {
            scrollOffset = min(maximumScroll, bottom - viewportHeight)
        }
    }
    /// Popup geometry is bottom-only. Request page reveal once for this open
    /// generation; the host applies it, then prepares the translated anchor.
    public mutating func requestPopupReveal(_ rect: Rect, required: Double) {
        guard shown, available, required > 0, required.isFinite, revealedGeneration != popupGeneration else { return }
        revealedGeneration = popupGeneration
        effects.append(.reveal(rect))
    }
    @discardableResult public mutating func scroll(by delta: Double) -> UIScrollTransfer {
        let transfer = UIScrollTransfer(delta: delta, offset: scrollOffset, maximum: maximumScroll)
        scrollOffset = transfer.offset
        return transfer
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: false, reducedMotion: reducedMotion, available: false)
        fillGeneration &+= 1
        generation &+= 1
        fillJobs = []
        flashAt = [:]
        rowBirth = [:]
        disposed = true
        effects.removeAll {
            if case .focus = $0 { return true }
            if case .reveal = $0 { return true }
            return false
        }
    }
}
