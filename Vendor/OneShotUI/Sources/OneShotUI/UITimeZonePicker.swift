import Foundation

/// Compact DatesZoneField used beside DateTimePicker, over the actual static
/// shared chooser. This is not the standalone full-form TimeZonePicker API. Filtering is one trimmed, case-insensitive substring, not
/// the legacy fuzzy menu search. Preparation alone builds all-IANA options.
public struct UITimeZonePicker: Sendable {
    public enum Effect: Sendable, Equatable {
        case changed(String)
        case focusInput(selectAll: Bool)
    }
    public private(set) var value: String, model: UIAsyncOptions
    private(set) var layout = UIAsyncOptionsLayout()
    private(set) var controlled: Bool
    public private(set) var typing = false, label: String
    private(set) var lastTime = 0.0
    public private(set) var disabled = false, readOnly = false
    public let zones: [String]?
    public struct InputPresentation: Sendable {
        public let editor, hit: Rect
        public let fontSize: Double
    }
    private(set) var labelRevision = 0
    private var labelKey = "", preparedWidth = -1.0
    private var hour: Double?, effects: [Effect] = []
    public init(value: String = "UTC", controlled: Bool = false, zones: [String]? = nil, at instant: Date) {
        self.value = value
        self.controlled = controlled
        self.zones = zones
        let seconds = instant.timeIntervalSince1970.isFinite ? floor(instant.timeIntervalSince1970 / 3600) * 3600 : 0
        let label = Self.label(value, at: Date(timeIntervalSince1970: seconds))
        self.label = label
        labelKey = value + "|" + String(seconds)
        labelRevision = 1
        model = UIAsyncOptions(
            options: [UIChoice(title: label, value: value)], value: [value], controlled: true, hasLoader: false,
            emptyMessage: { _ in "No matching time zones" })
    }
    private static func label(_ zone: String, at: Date) -> String {
        "(GMT" + UIZonedClock.offsetText(UIZonedClock.zoneOffset(zone, at: at)) + ") "
            + zone.replacingOccurrences(of: "_", with: " ")
    }
    public var text: String { typing ? model.text : label }
    public var open: Bool { model.open }
    public var mounted: Bool { model.mounted }
    public var isAnimating: Bool { model.isAnimating || layout.isAnimating }
    public var nextDeadline: Double? { nil }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func configure(disabled: Bool = false, readOnly: Bool = false, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        self.disabled = disabled
        self.readOnly = readOnly
        model.configure(disabled: disabled, readOnly: readOnly, at: now)
        if disabled || readOnly { blur(at: now) }
    }
    public mutating func synchronize(_ value: String, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        self.value = value
        model.synchronizeSelection([value], at: now)
    }
    private mutating func updateLabel(at instant: Date) {
        let seconds = floor(instant.timeIntervalSince1970 / 3600) * 3600
        let key = value + "|" + String(seconds)
        guard key != labelKey else { return }
        labelKey = key
        label = Self.label(value, at: Date(timeIntervalSince1970: seconds))
        labelRevision += 1
    }
    private mutating func prepareOptions(at instant: Date, clock now: Double) {
        guard instant.timeIntervalSince1970.isFinite else { return }
        let next = floor(instant.timeIntervalSince1970 / 3600)
        let at = Date(timeIntervalSince1970: next * 3600)
        updateLabel(at: instant)
        guard hour != next else { return }
        hour = next
        model.setOptions(UIZonedClock.timeZoneOptions(at: at, zones: zones), at: now)
    }
    public mutating func show(at now: Double, instant: Date) {
        guard accepts(now), !disabled, !readOnly, instant.timeIntervalSince1970.isFinite else { return }
        lastTime = now
        prepareOptions(at: instant, clock: now)
        model.focus(at: now)
        if !typing, let selected = model.list.firstIndex(where: { $0.value == value }) {
            model.hover(selected)
            model.reveal(center: false)
        }
        _ = model.takeEffects()
    }
    public mutating func focus(at now: Double, instant: Date) {
        guard accepts(now), !disabled, !readOnly, instant.timeIntervalSince1970.isFinite else { return }
        show(at: now, instant: instant)
        effects.append(.focusInput(selectAll: true))
    }
    public mutating func input(_ text: String, isComposing: Bool = false, at now: Double, instant: Date) {
        guard accepts(now), !disabled, !readOnly, instant.timeIntervalSince1970.isFinite else { return }
        if !model.open { show(at: now, instant: instant) }
        lastTime = now
        typing = true
        model.input(text, isComposing: isComposing, at: now)
        _ = model.takeEffects()
    }
    public mutating func blur(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        typing = false
        // Source blur cancels query; a typed exact label is not a selection.
        model.reset(to: [value], at: now)
        model.setOptions(model.options, at: now)
        _ = model.takeEffects()
    }
    @discardableResult public mutating func pick(_ index: Int, at now: Double) -> Bool {
        guard accepts(now), model.open, !disabled, !readOnly else { return false }
        lastTime = now
        guard model.list.indices.contains(index) else { return false }
        let selected = model.list[index].value
        guard model.pick(index, at: now) else { return false }
        let count = effects.count
        consume(at: now)
        if count == effects.count {
            typing = false
            effects.append(.changed(selected))
        }
        return true
    }
    private mutating func consume(at now: Double) {
        for effect in model.takeEffects() {
            if case .selectionChanged(let values) = effect, let selected = values.first {
                if !controlled {
                    value = selected
                    model.synchronizeSelection([selected], at: now)
                }
                typing = false
                effects.append(.changed(selected))
            }
        }
    }
    @discardableResult public mutating func key(
        _ key: UIAsyncOptions.Key, isComposing: Bool = false, at now: Double, instant: Date
    ) -> Bool {
        guard accepts(now), !disabled, !readOnly, !isComposing, instant.timeIntervalSince1970.isFinite else {
            return false
        }
        lastTime = now
        if key == .enter, model.open { return pick(model.active, at: now) }
        if !model.open, key != .escape, key != .tab { show(at: now, instant: instant) }
        let handled = model.key(key, at: now, isComposing: isComposing)
        consume(at: now)
        if key == .escape || key == .tab { blur(at: now) }
        return handled
    }
    public mutating func hover(_ index: Int) { model.hover(index) }
    @discardableResult public mutating func scroll(by delta: Double) -> Bool { model.scroll(by: delta) }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        model.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        layout.advance(at: now, visible: visible, reducedMotion: reducedMotion)
    }
    public mutating func prepare(
        width: Double, viewportHeight: Double, at now: Double, instant: Date, coarse: Bool = false,
        visible: Bool = true, reducedMotion: Bool = false
    ) {
        guard accepts(now), width.isFinite, width >= 0, viewportHeight.isFinite, viewportHeight >= 0,
            instant.timeIntervalSince1970.isFinite
        else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        preparedWidth = width
        updateLabel(at: instant)
        if model.open { prepareOptions(at: instant, clock: now) }
        // DatesZoneField uses ordinary inputClass:36pt/font13 even on touch.
        // Only the popup option rows below receive the coarse40 metrics.
        layout.prepare(model, width: width, coarse: false, at: now, visible: visible, reducedMotion: reducedMotion)
        model.prepare(
            viewportHeight: UIAsyncOptionsDrawing.listViewportHeight(model, viewportHeight: viewportHeight),
            coarse: coarse, width: width)
    }
    /// Source input padding ps32/right12, globe14 at x12. No dropdown
    /// chevron, synthetic search icon or Combobox single-pick field spring.
    public func inputPresentation(in bounds: Rect) -> InputPresentation? {
        guard bounds.width == preparedWidth else { return nil }
        let font = 13.0
        let height = font * 1.6
        let input = Rect(bounds.x + 32, bounds.y, max(0, bounds.width - 44), 36)
        return InputPresentation(
            editor: Rect(input.x, input.y + (input.height - height) / 2, input.width, height), hit: input,
            fontSize: font)
    }
    public func popup(anchor: Rect, viewport: Rect) -> UIAsyncOptionsDrawing.PopupGeometry? {
        model.mounted ? UIAsyncOptionsDrawing.popupGeometry(model, anchor: anchor, viewport: viewport) : nil
    }
    public func draw<L: ControlDrawing>(
        id: String = "zoned.zone", in bounds: Rect, nativeInput: Bool = true, focused: String? = nil,
        hovered: String? = nil, into list: inout L
    ) {
        let bounds = Rect(bounds.x, bounds.y, bounds.width, 36)
        guard let p = inputPresentation(in: bounds) else { return }
        let shell = ControlRegion<L.Action>(
            bounds, .choose, id + ".focus", accessibility: .init(label: "Time zone", enabled: !disabled, hidden: true))
        list.hits.append(shell)
        if readOnly { list.commands.append(.rounded(bounds, 6, .raised)) }
        UIControls.field(
            in: bounds, state: disabled ? .disabled : (focused == id + ".input" ? .focused : .normal),
            fillsBackground: !readOnly, into: &list)
        list.commands.append(.icon(Rect(bounds.x + 12, bounds.y + (bounds.height - 14) / 2, 14, 14), .globe, .muted))
        if !nativeInput {
            list.text(
                text.isEmpty ? "Search time zones" : text, p.editor.x, p.editor.y, p.editor.width, size: p.fontSize,
                ink: text.isEmpty ? .muted : .text)
        }
        var hit = ControlRegion<L.Action>(
            p.hit, .choose, id + ".input",
            accessibility: .init(label: "Time zone", role: .combobox, hidden: nativeInput))
        hit.keyboardID = hit.value
        hit.accessibility.enabled = !disabled
        hit.accessibility.expanded = open
        hit.accessibility.controlsID = id + ".list"
        hit.accessibility.activeDescendantID =
            open && model.list.indices.contains(model.active) ? id + ".option.\(model.active)" : nil
        hit.accessibility.help =
            (readOnly ? UIStrings.Accessibility.readOnly + " " : "")
            + "Editable time-zone search. Up and Down move results. Enter chooses. Escape closes."
        list.hits.append(hit)
    }
    public func drawPopup<L: ControlDrawing>(
        id: String = "zoned.zone", anchor: Rect, viewport: Rect, focused: String? = nil, into list: inout L
    ) {
        guard let geometry = popup(anchor: anchor, viewport: viewport) else { return }
        let start = list.hits.count
        UIAsyncOptionsDrawing.drawPopup(
            model, id: id, label: "Time zone", geometry: geometry, viewport: viewport, focused: focused, into: &list)
        guard model.open else { return }
        // DatesZoneField explicitly has virtualize=false. Reuse the shared
        // pixel renderer, but retain EVERY option in source AX order, including
        // nonvisible rows outside its default >100-option virtual keep set.
        let added = Array(list.hits.dropFirst(start))
        let prefix = id + ".option."
        let existing = Dictionary(
            uniqueKeysWithValues: added.filter { $0.value.hasPrefix(prefix) }.map { ($0.value, $0) })
        var all = added.filter { !$0.value.hasPrefix(prefix) }
        for (index, choice) in model.list.enumerated() {
            let value = prefix + String(index)
            if let hit = existing[value] {
                all.append(hit)
            } else {
                let hit = ControlRegion<L.Action>(
                    Rect(geometry.content.x, geometry.content.y, 0, 0), .choose, value,
                    accessibility: .init(
                        label: choice.title, parentID: id + ".list", role: .option, checked: choice.selected,
                        enabled: choice.enabled, only: true, positionInSet: index + 1, setSize: model.list.count,
                        hidden: false))
                all.append(hit)
            }
        }
        list.hits.removeSubrange(start..<list.hits.count)
        list.hits.append(contentsOf: all)
    }
}
