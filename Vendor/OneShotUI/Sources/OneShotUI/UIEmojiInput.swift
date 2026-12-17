import CoreText
import Foundation

/// EmojiInput's authored text/reaction owner. Real text fields, IME, undo,
/// focus, announcements and page scrolling remain host effects.
public struct UIEmojiInput: Sendable {
    public enum Focus: Sendable, Equatable {
        case editor, trigger
        case picker(UIEmojiPicker.Focus)
    }
    public enum Dismissal: Sendable, Equatable { case outside, escape, selection, ownerUnavailable }
    public enum Side: Sendable, Equatable { case bottom, top }
    public enum Effect: Sendable {
        case focus(Focus)
        case edit(UIFormattedEdit, focus: Focus)
    }
    public struct Reaction: Sendable, Equatable { public let emoji: String, count: Int }
    public struct Selection: Sendable {
        public let edit: UIFormattedEdit
        public let focus: Focus
    }
    public struct Layout: Sendable {
        public let bounds, field, editor, trigger: Rect
        public let reactions: [String: Rect]
    }
    public struct Popup: Sendable {
        /// Untransformed picker bounds plus its actual native search editor presentation.
        public let bounds, searchEditor: Rect
        public let side: Side
        public let scale, opacity, offsetY: Double
        public let needsPageReveal: Bool
        public var searchFontSize: Double { 13 * scale }
    }
    public private(set) var text = "", selection = NSRange(location: 0, length: 0), isComposing = false
    public private(set) var recent: [String] = [], reactions: [Reaction] = [], picker = UIEmojiPicker()
    public private(set) var isOpen = false, isPresented = false
    private(set) var visible = false, reducedMotion = false, lastTime = 0.0, layoutRevision = 0
    public let placeholder: String
    private var presence = UIFeedbackValue(0), travel = UIFeedbackValue(0), press = UIFeedbackValue(1),
        chips: [String: Chip] = [:], exiting: [String] = [], targetHeight = 36.0
    private var revision = 0, preparedRevision = -1, preparedWidth = -1.0, coarse = false, cached: Layout?, side: Side?,
        pageReveal = false
    private struct Chip: Sendable {
        var count: Int, width: Double, countWidth: Double, x = UIFeedbackValue(0), y = UIFeedbackValue(0),
            presence: UIFeedbackValue, roll = UIFeedbackValue(0)
        var isAnimating: Bool { x.isAnimating || y.isAnimating || presence.isAnimating || roll.isAnimating }
    }
    public init(placeholder: String = "Add a reaction or type") { self.placeholder = placeholder }
    public var contentHeight: Double { cached?.bounds.height ?? 36 }
    public var isAnimating: Bool {
        visible
            && (presence.isAnimating || travel.isAnimating || press.isAnimating || picker.isAnimating
                || chips.values.contains { $0.isAnimating })
    }
    public var nextDeadline: Double? { nil }
    public var popupOpacity: Double { min(1, max(0, presence.value)) }
    public var popupScale: Double { 0.97 + 0.03 * travel.value }
    public var triggerScale: Double { press.value }
    public var reactionPresentation: [String: (opacity: Double, scale: Double, countOffset: Double)] {
        chips.mapValues { (min(1, max(0, $0.presence.value)), 0.6 + 0.4 * $0.presence.value, $0.roll.value) }
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    private var snap: Bool { !visible || reducedMotion }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        let becameReduced = reducedMotion && !self.reducedMotion
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        presence.advance(at: now, snap: !visible)
        if becameReduced, presence.isAnimating {
            let opacity = presence.value
            presence.reset(opacity)
            presence.retarget(
                isOpen ? 1 : 0, at: now, duration: isOpen ? 0.15 : 0.1, curve: isOpen ? .linear : .easeInOut,
                snap: !visible)
        }
        if reducedMotion { travel.reset(1) } else { travel.advance(at: now, snap: !visible) }
        press.advance(at: now, snap: snap)
        picker.advance(at: now, visible: visible && isOpen, reducedMotion: reducedMotion)
        for key in Array(chips.keys) {
            guard var chip = chips[key] else { continue }
            chip.x.advance(at: now, snap: snap)
            chip.y.advance(at: now, snap: snap)
            chip.presence.advance(at: now, snap: snap)
            chip.roll.advance(at: now, snap: snap)
            chips[key] = chip
        }
        let settled = exiting.filter { chips[$0]?.presence.isAnimating == false }
        for key in settled { chips.removeValue(forKey: key) }
        exiting.removeAll { settled.contains($0) }
        updatePresentationExtent()
        if !isOpen && !presence.isAnimating && presence.value == 0 && isPresented {
            isPresented = false
            picker = UIEmojiPicker(recent: recent)
            side = nil
            pageReveal = false
        }
    }
    /// Genuine native edit notifications update both text and UTF-16 selection.
    /// Hosts call their onChange only for a genuine edit, not for focus/selection changes.
    public mutating func update(text: String, selection: NSRange, isComposing: Bool = false, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.text = text
        self.selection = Self.safeRange(selection, in: text)
        self.isComposing = isComposing
    }
    /// Preserve valid UTF-16 editor ranges, expanding malformed programmatic
    /// ranges to whole extended grapheme clusters (including ZWJ/VS sequences).
    private static func safeRange(_ proposed: NSRange, in text: String) -> NSRange {
        let count = text.utf16.count
        let start = min(count, proposed.location == NSNotFound ? count : max(0, proposed.location))
        let length = min(max(0, proposed.length), count - start)
        if length > 0 {
            return (text as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: start, length: length))
        }
        guard start > 0, start < count else { return NSRange(location: start, length: 0) }
        let cluster = (text as NSString).rangeOfComposedCharacterSequence(at: start)
        return NSRange(location: cluster.location == start ? start : cluster.location + cluster.length, length: 0)
    }
    /// Returns the requested native focus. A rapid reopen during exit retains
    /// the mounted picker's query/category; a new mount starts from Smileys.
    @discardableResult public mutating func setOpen(_ open: Bool, at now: Double, coarse: Bool = false) -> Focus? {
        guard accepts(now), !isComposing else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard isOpen != open else { return nil }
        let mounting = !isPresented
        isOpen = open
        if open {
            if mounting {
                picker = UIEmojiPicker(recent: recent)
                presence.reset(0)
                travel.reset(reducedMotion ? 1 : 0)
            }
            isPresented = true
            side = nil
            pageReveal = false
        }
        presence.retarget(
            open ? 1 : 0, at: now, duration: reducedMotion ? (open ? 0.15 : 0.1) : (open ? 0.3 : 0.12),
            curve: open ? (reducedMotion ? .linear : .spring) : .easeInOut, snap: !visible)
        if reducedMotion {
            travel.reset(1)
        } else {
            travel.retarget(
                open ? 1 : 0, at: now, duration: open ? 0.3 : 0.12, curve: open ? .spring : .easeInOut, snap: !visible)
        }
        picker.advance(at: now, visible: visible && open, reducedMotion: reducedMotion)
        if !open && !visible { advance(at: now, visible: visible, reducedMotion: reducedMotion) }
        if open && mounting && !coarse {
            _ = picker.focus(.search, at: now)
            return .picker(.search)
        }
        return nil
    }
    @discardableResult public mutating func dismiss(_ reason: Dismissal, at now: Double) -> Focus? {
        guard accepts(now), isPresented || isOpen || reason == .ownerUnavailable else { return nil }
        if reason == .ownerUnavailable {
            isComposing = false
            picker.updateQuery(picker.query, isComposing: false, at: now)
        }
        guard !isComposing, !picker.isComposing else { return nil }
        _ = setOpen(false, at: now, coarse: coarse)
        if reason == .ownerUnavailable { advance(at: now, visible: false, reducedMotion: reducedMotion) }
        return reason == .escape ? .trigger : nil
    }
    public mutating func setTriggerPressed(_ pressed: Bool, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        press.retarget(pressed ? 0.85 : 1, at: now, duration: 0.18, curve: .spring, snap: snap)
    }
    @discardableResult public mutating func pick(_ emoji: String, at now: Double) -> Selection? {
        guard accepts(now), !emoji.isEmpty, !isComposing, !picker.isComposing else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let range = Self.safeRange(selection, in: text)
        let next = (text as NSString).replacingCharacters(in: range, with: emoji)
        let caret = NSRange(location: range.location + emoji.utf16.count, length: 0)
        let wasEmpty = reactions.isEmpty
        text = next
        selection = caret
        recent = [emoji] + recent.filter { $0 != emoji }
        recent = Array(recent.prefix(8))
        picker.synchronize(recent: recent)
        if let index = reactions.firstIndex(where: { $0.emoji == emoji }) {
            let count = reactions[index].count + 1
            reactions[index] = Reaction(emoji: emoji, count: count)
            if var chip = chips[emoji] {
                chip.count = count
                let metrics = Self.chipMetrics(emoji, count: count)
                chip.width = metrics.width
                chip.countWidth = metrics.countWidth
                chip.roll.reset(-1)
                chip.roll.retarget(0, at: now, duration: 0.3, curve: .soft, snap: snap)
                chips[emoji] = chip
            }
        } else {
            reactions.append(Reaction(emoji: emoji, count: 1))
            exiting.removeAll { $0 == emoji }
            let metrics = Self.chipMetrics(emoji, count: 1)
            var chip =
                chips[emoji]
                ?? Chip(
                    count: 1, width: metrics.width, countWidth: metrics.countWidth,
                    presence: UIFeedbackValue(wasEmpty || snap ? 1 : 0))
            chip.count = 1
            chip.presence.retarget(1, at: now, duration: 0.35, curve: .pop, snap: snap)
            chips[emoji] = chip
        }
        revision += 1
        _ = setOpen(false, at: now, coarse: coarse)
        return Selection(edit: UIFormattedEdit(next, selection: caret), focus: .editor)
    }
    /// Reaction removal deliberately leaves the input and Recent untouched.
    public mutating func unreact(_ emoji: String, at now: Double) {
        guard accepts(now), let index = reactions.firstIndex(where: { $0.emoji == emoji }) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let count = reactions[index].count - 1
        if count > 0 {
            reactions[index] = Reaction(emoji: emoji, count: count)
            if var chip = chips[emoji] {
                chip.count = count
                let metrics = Self.chipMetrics(emoji, count: count)
                chip.width = metrics.width
                chip.countWidth = metrics.countWidth
                chip.roll.reset(-1)
                chip.roll.retarget(0, at: now, duration: 0.3, curve: .soft, snap: snap)
                chips[emoji] = chip
            }
        } else {
            reactions.remove(at: index)
            if reactions.isEmpty {
                chips = [:]
                exiting = []
            } else if var chip = chips[emoji] {
                chip.presence.retarget(0, at: now, duration: 0.12, curve: .ease, snap: snap)
                chips[emoji] = chip
                exiting.append(emoji)
            }
        }
        revision += 1
    }
    private static func chipMetrics(_ emoji: String, count: Int) -> (width: Double, countWidth: Double) {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([StyledTextRun(String(count), .text)], size: 11, mono: true))
        let countWidth = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
        return (18 + UIFeedbackText.width(emoji, size: 13) + 4 + countWidth, countWidth)
    }
    public mutating func updateSearch(_ text: String, isComposing: Bool = false, at now: Double) {
        guard accepts(now), isOpen else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        picker.updateQuery(text, isComposing: isComposing, at: now)
    }
    public mutating func clearPickerFocus() { picker.blur() }
    @discardableResult public mutating func focusPicker(_ focus: UIEmojiPicker.Focus, at now: Double) -> Effect? {
        guard accepts(now), isOpen else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let effect = picker.focus(focus, at: now)
        return handle(effect, at: now)
    }
    @discardableResult public mutating func activatePicker(_ focus: UIEmojiPicker.Focus, at now: Double) -> Effect? {
        guard accepts(now), isOpen else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let effect = picker.activate(focus, at: now)
        return handle(effect, at: now)
    }
    @discardableResult public mutating func pickerKey(
        _ key: UIEmojiPicker.Key, from focus: UIEmojiPicker.Focus, at now: Double, isComposing: Bool = false
    ) -> Effect? {
        guard accepts(now), isOpen else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let effect = picker.key(key, from: focus, at: now, isComposing: isComposing)
        return handle(effect, at: now)
    }
    private mutating func handle(_ effect: UIEmojiPicker.Effect?, at now: Double) -> Effect? {
        guard let effect else { return nil }
        switch effect {
        case .focus(let focus): return .focus(.picker(focus))
        case .pick(let emoji):
            guard let selected = pick(emoji, at: now) else { return nil }
            return .edit(selected.edit, focus: selected.focus)
        case .close: return dismiss(.escape, at: now).map { .focus($0) }
        }
    }
    @discardableResult public mutating func scrollPicker(by delta: Double) -> Bool { picker.scrollMain(by: delta) }
    public mutating func prepare(width: Double, viewportHeight: Double = 800, coarse: Bool = false) {
        guard width.isFinite, width >= 0, viewportHeight.isFinite, viewportHeight >= 0 else { return }
        guard cached == nil || width != preparedWidth || coarse != self.coarse || revision != preparedRevision else {
            return
        }
        self.coarse = coarse
        preparedWidth = width
        preparedRevision = revision
        let h = 36.0
        let button = coarse ? 32.0 : 28
        let field = Rect(0, 0, width, h)
        let trigger = Rect(max(0, width - button - 4), (h - button) / 2, min(button, width), button)
        var x = 0.0
        var y = h + 10
        var rows: [String: Rect] = [:]
        for reaction in reactions {
            guard var chip = chips[reaction.emoji] else { continue }
            let w = min(width, chip.width)
            if x > 0 && x + w > width {
                x = 0
                y += 29
            }
            let rect = Rect(x, y, w, 23)
            let isNew = cached?.reactions[reaction.emoji] == nil
            if isNew {
                chip.x.reset(x)
                chip.y.reset(y)
            } else {
                chip.x.retarget(x, at: lastTime, duration: 0.35, curve: .pop, snap: snap)
                chip.y.retarget(y, at: lastTime, duration: 0.35, curve: .pop, snap: snap)
            }
            chips[reaction.emoji] = chip
            rows[reaction.emoji] = rect
            x += w + 6
        }
        targetHeight = reactions.isEmpty ? h : y + 23
        cached = Layout(
            bounds: Rect(0, 0, width, targetHeight), field: field,
            editor: Rect(min(12, width), 8, max(0, width - 52), 20), trigger: trigger, reactions: rows)
        layoutRevision += 1
        updatePresentationExtent()
    }
    /// Keep exiting and moving content inside the native clip until it settles.
    private mutating func updatePresentationExtent() {
        guard let g = cached else { return }
        var height = targetHeight
        for chip in chips.values {
            let top =
                chip.y.isAnimating
                ? max(chip.y.from, chip.y.target) + abs(chip.y.target - chip.y.from) * 0.2 : chip.y.value
            let scalePadding = chip.presence.isAnimating ? 2.0 : 0
            height = max(height, top + 23 + scalePadding)
        }
        guard height != g.bounds.height else { return }
        cached = Layout(
            bounds: Rect(g.bounds.x, g.bounds.y, g.bounds.width, height), field: g.field, editor: g.editor,
            trigger: g.trigger, reactions: g.reactions)
        layoutRevision += 1
    }
    /// Prepare the popup independently of card width. Source width is 300pt,
    /// capped to viewport−32; placement flips only at each open, never on search.
    public mutating func preparePopup(anchor: Rect, viewport: Rect, coarse: Bool = false) -> Popup? {
        guard isPresented,
            [anchor.x, anchor.y, anchor.width, anchor.height, viewport.x, viewport.y, viewport.width, viewport.height]
                .allSatisfy(\.isFinite), viewport.width >= 0, viewport.height >= 0
        else { return nil }
        picker.prepare(width: min(300, max(0, viewport.width - 32)), viewportHeight: viewport.height, coarse: coarse)
        if side == nil {
            let height = picker.contentHeight
            let down = viewport.y + viewport.height - 8 - anchor.y - anchor.height
            let up = anchor.y - viewport.y - 8
            side = height + 6 > down && height + 8 <= up ? .top : .bottom
            pageReveal = height + 6 > down && height + 8 > up
        }
        return popup(anchor: anchor, viewport: viewport)
    }
    public func popup(anchor: Rect, viewport: Rect) -> Popup? {
        guard isPresented, let side,
            [anchor.x, anchor.y, anchor.width, anchor.height, viewport.x, viewport.y, viewport.width, viewport.height]
                .allSatisfy(\.isFinite), viewport.width >= 0, viewport.height >= 0
        else { return nil }
        let w = min(300, max(0, viewport.width - 32))
        let h = picker.contentHeight
        let x = max(viewport.x + 8, min(viewport.x + viewport.width - 8 - w, anchor.x + anchor.width - w))
        let y = side == .top ? anchor.y - 8 - h : anchor.y + anchor.height + 6
        let bounds = Rect(x, y, w, h)
        let scale = popupScale
        let offset = (side == .top ? 4.0 : -4) * (1 - travel.value)
        guard let layout = picker.layout(in: bounds) else { return nil }
        func transformed(_ r: Rect) -> Rect {
            Rect(
                x + w / 2 + (r.x - x - w / 2) * scale, y + h / 2 + (r.y - y - h / 2) * scale + offset, r.width * scale,
                r.height * scale)
        }
        return Popup(
            bounds: bounds, searchEditor: transformed(layout.editor), side: side, scale: scale, opacity: popupOpacity,
            offsetY: offset, needsPageReveal: pageReveal)
    }
    public mutating func acknowledgePageReveal() { pageReveal = false }
    public func layout(in bounds: Rect) -> Layout? {
        guard let g = cached, bounds.width == preparedWidth else { return nil }
        func shift(_ r: Rect) -> Rect { Rect(bounds.x + r.x, bounds.y + r.y, r.width, r.height) }
        return Layout(
            bounds: shift(g.bounds), field: shift(g.field), editor: shift(g.editor), trigger: shift(g.trigger),
            reactions: g.reactions.mapValues(shift))
    }
    public static func reactionID(_ emoji: String) -> String {
        emoji.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: "-")
    }
    public func draw<L: ControlDrawing>(
        id: String = "forms.emoji", in bounds: Rect, nativeEditor: Bool = true, focused: String? = nil,
        hovered: String? = nil, into list: inout L
    ) {
        guard let g = layout(in: bounds) else { return }
        UIControls.field(in: g.field, state: focused == id + ".input" ? .focused : .normal, into: &list)
        if !nativeEditor {
            list.text(
                text.isEmpty ? placeholder : text, g.editor.x, g.editor.y, g.editor.width, size: 13,
                ink: text.isEmpty ? .muted : .text)
        }
        let input = ControlRegion<L.Action>(
            g.field, .choose, id + ".input", accessibility: .init(label: placeholder, hidden: nativeEditor))
        list.hits.append(input)
        let triggerID = id + ".trigger"
        let t = g.trigger
        let s = triggerScale
        let r = Rect(t.x + t.width * (1 - s) / 2, t.y + t.height * (1 - s) / 2, t.width * s, t.height * s)
        if hovered == triggerID { list.commands.append(.rounded(r, 6, .raised)) }
        list.commands.append(.centerText(r, "😊", 16 * s, .text, false))
        if focused == triggerID { UIControls.focus(t, state: .focused, into: &list) }
        let trigger = ControlRegion<L.Action>(
            t, .choose, triggerID,
            accessibility: .init(label: "Pick emoji", help: "Emoji dialog", role: .popup, expanded: isOpen))
        list.hits.append(trigger)
        if !reactions.isEmpty {
            let group = ControlRegion<L.Action>(
                Rect(bounds.x, bounds.y + 46, bounds.width, max(0, g.bounds.height - 46)), .choose, id + ".reactions",
                accessibility: .init(label: "Reactions", role: .group, only: true))
            list.hits.append(group)
        }
        for emoji in reactions.map(\.emoji) + exiting {
            guard let chip = chips[emoji] else { continue }
            let rect = Rect(bounds.x + chip.x.value, bounds.y + chip.y.value, min(bounds.width, chip.width), 23)
            let value = id + ".reaction." + Self.reactionID(emoji)
            let active = !exiting.contains(emoji)
            var local = DrawingList<L.Action>(width: bounds.width, height: bounds.height)
            local.commands.append(.rounded(rect, 12, .accent.opacity(0.12)))
            local.commands.append(.roundedStroke(rect.inset(0.5), 12, 1, .accent))
            local.commands.append(.clipRounded(rect, 12))
            local.text(emoji, rect.x + 9, rect.y + 4, max(0, rect.width - 18), size: 13)
            let countWidth = chip.countWidth
            let count = Rect(rect.x + rect.width - 9 - countWidth, rect.y + 5, countWidth, 13)
            local.commands.append(.clip(count))
            local.text(
                String(chip.count), count.x, count.y + 13 * chip.roll.value, count.width, size: 11, ink: .muted,
                mono: true)
            local.commands.append(.unclip)
            local.commands.append(.unclip)
            if focused == value { UIControls.focus(rect, state: .focused, into: &local) }
            if active {
                let hit = ControlRegion<L.Action>(
                    rect, .choose, value,
                    accessibility: .init(
                        label: "\(UIEmojiCatalog.name(emoji)) \(chip.count), remove one", parentID: id + ".reactions"))
                local.hits.append(hit)
            }
            UIFeedbackDrawing.append(
                local, scale: 0.6 + 0.4 * chip.presence.value,
                anchor: .init(rect.x + rect.width / 2, rect.y + rect.height / 2),
                opacity: min(1, max(0, chip.presence.value)), clip: g.bounds, into: &list)
        }
    }
    /// Draw after all card clips, using the same Popup for the native search editor.
    public func drawPopup<L: ControlDrawing>(
        id: String = "forms.emoji", anchor: Rect, viewport: Rect, nativeSearch: Bool = true, hovered: String? = nil,
        into list: inout L
    ) {
        guard let p = popup(anchor: anchor, viewport: viewport), p.opacity > 0 else { return }
        var local = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
        picker.draw(id: id + ".picker", in: p.bounds, nativeSearch: nativeSearch, hovered: hovered, into: &local)
        let first = list.hits.count
        UIFeedbackDrawing.append(
            local, dy: p.offsetY, scale: p.scale,
            anchor: .init(p.bounds.x + p.bounds.width / 2, p.bounds.y + p.bounds.height / 2), opacity: p.opacity,
            interactive: isOpen, clip: viewport, into: &list)
        // Shared feedback clipping hides zero-area nodes; source offscreen cells
        // remain AX-actionable, so restore their metadata after transformation.
        if isOpen {
            for i in first..<list.hits.count {
                if list.hits[i].rect.width == 0 || list.hits[i].rect.height == 0 {
                    list.hits[i].accessibility.only = true
                }
                if list.hits[i].accessibility.only == true { list.hits[i].accessibility.hidden = false }
            }
        }
    }
}
