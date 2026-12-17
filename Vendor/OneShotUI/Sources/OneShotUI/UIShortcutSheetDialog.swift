import Foundation

/// The actual shared Dialog content, with a single autofocus Close action.
/// UIOverlayParts.Root owns presence, focus trapping, backdrop and safe areas.
public struct UIShortcutSheetDialogContent: UIOverlayPartsContent {
    public var id: String, title: String, sheet: UIShortcutSheet, viewportWidth: Double
    public private(set) var sheetLayout: UIShortcutSheet.Layout?, close = Rect(0, 0, 0, 0), height = 0.0
    private var titleLines: [String] = [], sheetY = 0.0
    public init(id: String, title: String, groups: [UIShortcutGroup], columns: Int = 2) {
        self.id = id
        self.title = title
        sheet = UIShortcutSheet(groups: groups, columns: columns)
        viewportWidth = 0
    }
    public var composition: UIOverlayParts.Content {
        .init(
            parts: [.title(id: id + ".title", text: title), .footer(id: id + ".footer"), .close(id: id + ".close")],
            width: 640)
    }
    public mutating func measure(width: Double, coarse: Bool) -> Double {
        let inner = max(0, width - 40)
        titleLines = TextTypography.chunks(
            runs: [.init(title, .text, style: .init(bold: true))], width: max(1, inner), size: 16, mono: false
        ).map(\.text)
        let layout = sheet.measure(width: inner, viewportWidth: viewportWidth)
        sheetLayout = layout
        sheetY = 20 + Double(titleLines.count) * 24 + 8
        let buttonHeight = coarse ? 32.0 : 30.0
        let buttonWidth = min(inner, max(56, UIFeedbackText.width(UIStrings.Action.close, size: 12) + 24))
        close = Rect(20 + inner - buttonWidth, sheetY + layout.height + 16, buttonWidth, buttonHeight)
        height = close.y + buttonHeight + 20
        return height
    }
    public mutating func prepare(_ context: UIOverlayParts.Context) -> DrawingList<ControlAction> {
        var list = DrawingList<ControlAction>(width: context.bounds.width, height: context.bounds.height)
        for (index, line) in titleLines.enumerated() {
            list.commands.append(
                .styledText(
                    Rect(20, 20 + Double(index) * 24, max(0, context.bounds.width - 40), 24),
                    [.init(line, .text, style: .init(bold: true))], 16, false))
        }
        if let layout = sheetLayout {
            sheet.draw(layout: layout, id: id, in: Rect(20, sheetY, layout.width, layout.height), into: &list)
        }
        UIControls.button(UIStrings.Action.close, in: close, action: .choose, value: id + ".close", into: &list)
        if let last = list.hits.indices.last { list.hits[last].accessibility.role = .button }
        return list
    }
}

/// Controlled ShortcutSheet variant="dialog". A close/trigger/hotkey only emits
/// openChanged; the owner commits through synchronizeOpen. No listed binding
/// executes, and the optional question-mark hotkey ignores editing and IME.
public struct UIShortcutSheetDialog: Sendable {
    public let id: String, hotkey: Bool
    public private(set) var root: UIOverlayParts.Root<UIShortcutSheetDialogContent>
    private var anchor = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), coarse = false
    public init(
        id: String = "shortcuts", groups: [UIShortcutGroup], columns: Int = 2, open: Bool = false, hotkey: Bool = false,
        title: String = "Keyboard shortcuts", triggerID: String? = nil
    ) {
        self.id = id
        self.hotkey = hotkey
        root = .init(
            id: id, kind: .dialog,
            trigger: .init(id: triggerID ?? id + ".trigger", label: "Open all keyboard shortcuts"),
            content: .init(id: id, title: title, groups: groups, columns: columns), open: open)
    }
    public var open: Bool { root.open }
    public var mounted: Bool { root.mounted }
    public var isAnimating: Bool { root.isAnimating }
    public var nextDeadline: Double? { root.nextDeadline }
    public var modalBounds: Rect { root.presentedPanel }
    public mutating func synchronizeOpen(_ value: Bool, at time: Double) {
        root.synchronizeOpen(value, at: time)
        refresh(at: time)
    }
    public mutating func prepare(
        anchor: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard root.alive, time.isFinite, time >= root.lastTime,
            [anchor.x, anchor.y, anchor.width, anchor.height, viewport.x, viewport.y, viewport.width, viewport.height]
                .allSatisfy(\.isFinite), viewport.width >= 0, viewport.height >= 0, viewport.width <= 16384,
            viewport.height <= 16384
        else { return }
        self.anchor = anchor
        self.viewport = viewport
        self.coarse = coarse
        root.updateContent { $0.viewportWidth = viewport.width }
        root.prepare(
            anchor: anchor, viewport: viewport, at: time, available: available, reducedMotion: reducedMotion,
            coarse: coarse)
    }
    private mutating func refresh(at time: Double) {
        root.prepare(
            anchor: anchor, viewport: viewport, at: time, available: root.available, reducedMotion: root.reducedMotion,
            coarse: coarse)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double, defaultPrevented: Bool = false)
        -> Bool
    {
        guard root.alive, time.isFinite, time >= root.lastTime, root.available else { return false }
        if value == id + ".outside" { return root.outside(at: time, defaultPrevented: defaultPrevented) }
        if value == id + ".panel" { return root.open && !defaultPrevented }
        return root.activate(value, at: time, defaultPrevented: defaultPrevented)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false, defaultPrevented: Bool = false
    ) -> Bool {
        guard root.available, !isComposing, !modifiers.reservesNavigation, !defaultPrevented else { return false }
        if hotkey, key == "?", !isEditing {
            return root.open ? root.outside(at: time) : root.activate(root.trigger.id, at: time)
        }
        if isEditing, key == .enter || key == .space { return false }
        let handled = root.key(key, focused: focused, shift: modifiers.contains(.shift), at: time)
        refresh(at: time)
        return handled
    }
    public mutating func focus(_ value: String?, at time: Double) {
        guard time.isFinite, time >= root.lastTime, root.alive else { return }
        if let pending = root.pendingFocus {
            _ = root.acknowledgeFocus(pending, focused: value)
        } else {
            root.observeFocus(value)
        }
    }
    @discardableResult public mutating func scroll(by delta: Double) -> Bool { root.scroll(by: delta) }
    public mutating func unmount(at time: Double) { root.unmount(at: time) }
    public mutating func takeEffects() -> [UIOverlayParts.Effect] { root.takeEffects() }
    public func draw<L: ControlDrawing>(focused: String? = nil, hovered: String? = nil, into list: inout L) {
        root.draw(into: &list)
        guard root.available, root.open else { return }
        let close = root.presentedRect(root.content.close)
        guard close.width > 0, close.height > 0, root.opacity > 0 else { return }
        if focused == id + ".close" {
            list.commands.append(.roundedStroke(close.inset(-2), 8, 1.5, .accent.opacity(root.opacity)))
        } else if hovered == id + ".close" {
            list.commands.append(.rounded(close, 8, .text.opacity(0.06 * root.opacity)))
        }
    }
}
