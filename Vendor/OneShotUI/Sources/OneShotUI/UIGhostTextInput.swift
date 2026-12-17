import CoreText
import Foundation

/// GhostTextInput, OneShot UI 0.13.0 ai.tsx:777–807. AppKit owns the real
/// editor, selection, undo and IME; this model supplies completion and chrome.
public struct UIGhostTextInput: Sendable {
    public typealias Suggester = @Sendable (String) -> String?
    public private(set) var value: String
    public let placeholder: String
    public private(set) var completion, rest: String?
    public private(set) var isComposing = false
    public private(set) var announcement = ""
    private(set) var announcementDeadline: Double?
    private var suggestions: [String]?
    private var suggest: Suggester?
    private var prefixWidth = 0.0
    private var pendingAnnouncement: String?
    private var lastTime: Double?
    private var bump = ControlSpring(1, style: .init(response: 0.4, damping: 0.7))

    public init(value: String = "", placeholder: String = "", suggestions: [String]? = nil, suggest: Suggester? = nil) {
        self.value = value
        self.placeholder = placeholder
        self.suggestions = suggestions
        self.suggest = suggest
        refresh(at: nil)
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    private static func same(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case (.some(let a), .some(let b)): return a.utf16.elementsEqual(b.utf16)
        default: return false
        }
    }
    private mutating func refresh(at time: Double?) {
        let previous = completion
        completion = nil
        rest = nil
        prefixWidth = CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(TextTypography.attributed([StyledTextRun(value, .text)], size: 13)), nil,
            nil, nil)
        if !value.isEmpty, !isComposing {
            if let suggestions {
                let prefix = Array(value.lowercased().utf16)
                completion = suggestions.first {
                    $0.utf16.count > value.utf16.count && Array($0.lowercased().utf16).starts(with: prefix)
                }
            } else if let suffix = suggest?(value), !suffix.isEmpty {
                completion = value + suffix
            }
            if let completion { rest = String(decoding: completion.utf16.dropFirst(value.utf16.count), as: UTF16.self) }
        }
        if !Self.same(completion, previous) || (time != nil && pendingAnnouncement == nil && announcement.isEmpty) {
            // Clear the published value as well as the timer, so returning to
            // the same suggestion after composition can announce it again.
            announcement = ""
            pendingAnnouncement = completion.map { "Suggestion: " + $0 + ". Press Tab to accept." }
            announcementDeadline = pendingAnnouncement == nil ? nil : time.map { $0 + 0.6 }
        }
    }
    /// Preserve the exact text, including case and whitespace. Marked text
    /// suspends completion until the native input method commits it.
    @discardableResult public mutating func update(_ text: String, isComposing: Bool = false, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let changed = !value.utf16.elementsEqual(text.utf16) || self.isComposing != isComposing
        value = text
        self.isComposing = isComposing
        lastTime = time
        if changed {
            refresh(at: time)
        } else if announcementDeadline == nil, pendingAnnouncement != nil {
            announcementDeadline = time + 0.6
        }
        return changed
    }
    public mutating func configure(suggestions: [String]?, suggest: Suggester? = nil, at time: Double) {
        guard accepts(time) else { return }
        self.suggestions = suggestions
        self.suggest = suggest
        lastTime = time
        refresh(at: time)
    }
    /// Returns the new value for the native editor/onChange. Tab is consumed
    /// only when this returns a value; ordinary Tab otherwise moves focus.
    public mutating func accept(at time: Double, reducedMotion: Bool = false) -> String? {
        guard accepts(time), !isComposing, let completion else { return nil }
        value = completion
        lastTime = time
        refresh(at: time)
        bump = ControlSpring(reducedMotion ? 1 : 1.02, time: time, style: .init(response: 0.4, damping: 0.7))
        bump.retarget(1, at: time, reducedMotion: reducedMotion)
        return value
    }
    public mutating func advance(at time: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        if reducedMotion || !visible { bump.retarget(1, at: time, reducedMotion: true) } else { bump.advance(to: time) }
        // Hidden controls keep the pending message without scheduling an
        // already-expired wake. Visibility starts a fresh debounce interval.
        if !visible {
            announcementDeadline = nil
        } else if announcementDeadline == nil, pendingAnnouncement != nil {
            announcementDeadline = time + 0.6
        }
        if visible, let deadline = announcementDeadline, time >= deadline {
            announcement = pendingAnnouncement ?? ""
            pendingAnnouncement = nil
            announcementDeadline = nil
        }
    }
    public var isAnimating: Bool { bump.isAnimating }
    public var suggestionAvailable: Bool { completion != nil && !isComposing }
    public var prefixAdvance: Double { prefixWidth }
    public mutating func cancelAnnouncements() {
        pendingAnnouncement = nil
        announcementDeadline = nil
        announcement = ""
    }
    public func scale(reducedMotion: Bool = false) -> Double { reducedMotion ? 1 : bump.value }

    public struct Layout: Sendable {
        public let field, editor, hint: Rect
        public let editorFontSize: Double
    }
    public func layout(in bounds: Rect, reducedMotion: Bool = false) -> Layout {
        let scale = scale(reducedMotion: reducedMotion)
        let height = 36.0
        let field = Rect(
            bounds.x - bounds.width * (scale - 1) / 2, bounds.y - height * (scale - 1) / 2, bounds.width * scale,
            height * scale)
        return Layout(
            field: field,
            editor: Rect(field.x + 12 * scale, field.y + 8 * scale, max(0, field.width - 24 * scale), 20 * scale),
            hint: Rect(bounds.x, bounds.y + 42, bounds.width, 24), editorFontSize: 13 * scale)
    }
    /// horizontalScroll is the real editor's horizontal displacement in logical
    /// display points; it keeps the ghost aligned when the native field scrolls.
    public func draw<L: ControlDrawing>(
        id: String = "ghost.text", in bounds: Rect, nativeEditor: Bool = true,
        horizontalScroll: Double = 0, focused: Bool = false, hovered: Bool = false,
        reducedMotion: Bool = false, into list: inout L
    ) {
        let layout = layout(in: bounds, reducedMotion: reducedMotion)
        let scale = scale(reducedMotion: reducedMotion)
        list.commands.append(.rounded(layout.field, 7, .panel))
        list.commands.append(.roundedStroke(layout.field.inset(0.5), 7, 1, .line))
        UIControls.focus(layout.field, state: focused ? .focused : .normal, into: &list)
        list.hits.append(
            ControlRegion(
                layout.field, .choose, id + ".input",
                accessibility: .init(label: "Message with suggestions, " + value, hidden: nativeEditor)))
        list.commands.append(.clip(layout.editor))
        if !nativeEditor {
            list.commands.append(
                .text(
                    layout.editor, value.isEmpty ? placeholder : value, 13 * scale, value.isEmpty ? .muted : .text,
                    false))
        }
        if let rest, !isComposing {
            let x = layout.editor.x + prefixWidth * scale - (horizontalScroll.isFinite ? horizontalScroll : 0)
            // The editor clips its overflow; truncating the suffix would add an
            // ellipsis that is not part of the proposed value.
            list.commands.append(
                .styledText(
                    Rect(x, layout.editor.y, max(1, layout.editor.x + layout.editor.width - x), layout.editor.height),
                    [StyledTextRun(rest, .muted)], 13 * scale, false))
        }
        list.commands.append(.unclip)
        if suggestionAvailable {
            let value = id + ".accept"
            if hovered { list.commands.append(.rounded(layout.hint, 5, .raised)) }
            list.commands.append(.text(layout.hint, "Press Tab or click to accept", 12, .muted, false))
            list.hits.append(
                ControlRegion(
                    layout.hint, .choose, value, accessibility: .init(label: "Accept suggestion: " + (completion ?? ""))
                ))
        } else {
            list.commands.append(.text(layout.hint, "Suggestions appear as you type", 12, .muted, false))
        }
    }
}
