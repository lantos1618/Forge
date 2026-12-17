import Foundation

/// Native design tokens shared by the app and its component test gallery.
/// Geometry, drawing and hit regions stay together so polish cannot shrink a target.
public enum UIControls {
    @TaskLocal public static var showsFocusOutlines = true
    public static let radius = 8.0
    public static let height = 36.0
    public static let gap = 8.0
    public static let fontSize = 12.0

    public enum Variant: CaseIterable, Sendable { case primary, secondary, ghost, destructive }
    public enum State: CaseIterable, Sendable { case normal, hovered, pressed, focused, disabled }
    public enum Tone: CaseIterable, Equatable, Sendable {
        case neutral, information, success, warning, danger
        public var ink: Ink {
            switch self {
            case .neutral: .muted
            case .information: .accent
            case .success: .success
            case .warning: .warning
            case .danger: .danger
            }
        }
        public var icon: IconName {
            switch self {
            case .neutral, .information: .information
            case .success: .check
            case .warning, .danger: .warning
            }
        }
    }

    public static func button<List: ControlDrawing>(
        _ title: String, in rect: Rect, variant: Variant = .secondary,
        state: State = .normal, icon: IconName? = nil,
        pressProgress: Double? = nil, hoverProgress: Double? = nil,
        iconProgress: Double = 1, iconRotation: Double = 0, loading: Bool = false,
        action: List.Action? = nil, value: String = "", accessibilityLabel: String? = nil,
        shortcut: String? = nil, fillsBackground: Bool = true,
        into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let target = rect
        let pressed = pressProgress.flatMap { $0.isFinite ? $0 : nil } ?? (state == .pressed ? 1 : 0)
        let hovered = min(1, max(0, hoverProgress.flatMap { $0.isFinite ? $0 : nil } ?? (state == .hovered ? 1 : 0)))
        let scale = 1 - 0.035 * min(1.25, max(-0.15, pressed))
        let rect = Rect(
            rect.x + rect.width * (1 - scale) / 2, rect.y + rect.height * (1 - scale) / 2, rect.width * scale,
            rect.height * scale)
        let fontSize = Self.fontSize * scale
        let disabled = state == .disabled
        let shortcut = shortcut.flatMap { $0.isEmpty ? nil : $0 }
        let shortcutWidth = shortcut.map { min(88, max(22, Double($0.count) * 6 + 12)) } ?? 0
        let solid = variant == .primary || variant == .destructive
        let foreground: Ink = disabled ? .muted : (solid ? .onPrimary : .text)
        let background: Ink =
            disabled ? .raised : (variant == .primary ? .text : (variant == .destructive ? .danger : .panel))
        if variant != .ghost || hovered > 0 || state == .pressed || disabled {
            if fillsBackground || solid || disabled { list.commands.append(.rounded(rect, radius, background)) }
            if hovered > 0, !disabled {
                list.commands.append(
                    .rounded(
                        rect, radius, (solid ? Ink.onPrimary.opacity(hovered * 0.12) : Ink.raised.opacity(hovered))))
            }
        }
        if variant == .secondary {
            list.commands.append(.roundedStroke(rect, radius, 1, state == .hovered ? .muted : .line))
        }
        if state == .pressed {
            list.commands.append(.roundedStroke(rect.inset(2), radius - 2, 1, foreground.opacity(0.24)))
        }
        focus(rect, state: state, into: &list)
        if let icon = loading ? IconName.spinner : icon {
            let iconOnly = title.isEmpty
            let side = 14.0 * scale * min(1.15, max(0, iconProgress.isFinite ? iconProgress : 1))
            let iconRect = Rect(
                iconOnly ? rect.x + (rect.width - side) / 2 : rect.x + 12 + (14 * scale - side) / 2,
                rect.y + (rect.height - side) / 2, side, side)
            if side > 0 {
                list.commands.append(.rotatedIcon(iconRect, icon, foreground, iconRotation.isFinite ? iconRotation : 0))
            }
            if !iconOnly {
                list.commands.append(
                    .centerText(
                        Rect(rect.x + 32, rect.y, max(0, rect.width - 44 - shortcutWidth), rect.height), title,
                        fontSize, foreground, false))
            }
        } else {
            // Reduce the inset on compact buttons so the label still has room.
            let textInset = min(12, max(0, (rect.width - 32) / 2))
            list.commands.append(
                .centerText(
                    Rect(rect.x + textInset, rect.y, max(0, rect.width - 2 * textInset - shortcutWidth), rect.height),
                    title, fontSize, foreground, false))
        }
        if let shortcut {
            list.commands.append(
                .centerText(
                    Rect(rect.x + rect.width - 12 - shortcutWidth, rect.y, shortcutWidth, rect.height), shortcut, 10,
                    solid ? foreground : .muted, true))
        }
        if !disabled, !loading, let action {
            list.hits.append(
                ControlRegion(target, action, value, accessibility: .init(label: accessibilityLabel ?? title)))
        }
    }

    public static func field<List: ControlDrawing>(
        in rect: Rect, state: State = .normal, invalid: Bool = false, fillsBackground: Bool = true,
        into list: inout List
    ) {
        if fillsBackground { list.commands.append(.rounded(rect, radius, state == .disabled ? .raised : .panel)) }
        list.commands.append(.roundedStroke(rect, radius, invalid ? 1.5 : 1, invalid ? .danger : .line))
        focus(rect, state: state, into: &list)
    }

    /// Returns the native editor frame; the icon and clear target cannot cover it.
    public static func search<List: ControlDrawing>(
        in rect: Rect, hasQuery: Bool, focused: Bool = false, clearState: State = .normal,
        fillsBackground: Bool = true, clearAction: List.Action = .reset, clearValue: String = "search",
        into list: inout List
    ) -> Rect {
        field(in: rect, state: focused ? .focused : .normal, fillsBackground: fillsBackground, into: &list)
        list.commands.append(.icon(Rect(rect.x + 12, rect.y + (rect.height - 14) / 2, 14, 14), .search, .muted))
        if hasQuery {
            button(
                "", in: Rect(rect.x + rect.width - 34, rect.y + 2, 32, rect.height - 4), variant: .ghost,
                state: clearState,
                icon: .close, action: clearAction, value: clearValue, accessibilityLabel: "Clear search", into: &list)
        }
        return searchEditor(in: rect, hasQuery: hasQuery)
    }
    public static func searchEditor(in rect: Rect, hasQuery: Bool) -> Rect {
        Rect(rect.x + 36, rect.y + (rect.height - 22) / 2, max(0, rect.width - 48 - (hasQuery ? 30 : 0)), 22)
    }

    public static func focus<List: ControlDrawing>(_ rect: Rect, state: State, into list: inout List) {
        if showsFocusOutlines, state == .focused {
            list.commands.append(.roundedStroke(rect.inset(-3), radius + 3, 2, .accent))
        }
    }

    /// The full row is the target. The knob can animate without changing input geometry.
    public static func toggle<List: ControlDrawing>(
        _ title: String, on: Bool, in rect: Rect, state: State = .normal,
        position: Double? = nil, action: List.Action = .toggle, value: String = "",
        into list: inout List
    ) {
        let track = Rect(rect.x + rect.width - 36, rect.y + (rect.height - 22) / 2, 36, 22)
        let progress = min(1.1, max(-0.1, position.flatMap { $0.isFinite ? $0 : nil } ?? (on ? 1 : 0)))
        let stretch = state == .disabled ? 0 : min(3, abs(progress - (on ? 1 : 0)) * 6)
        list.text(
            title, rect.x, rect.y + (rect.height - 20) / 2, max(0, rect.width - 52), size: 13,
            ink: state == .disabled ? .muted : .text)
        list.commands.append(.rounded(track, 11, state == .disabled ? .raised : .line))
        if state != .disabled { list.commands.append(.rounded(track, 11, .text.opacity(progress))) }
        list.commands.append(
            .rounded(
                Rect(track.x + 3 + progress * 14 - (on ? 0 : stretch), track.y + 3, 16 + stretch, 16), 8,
                state == .disabled ? .muted : .onPrimary))
        focus(track, state: state, into: &list)
        if state != .disabled {
            list.hits.append(
                ControlRegion(rect, action, value, accessibility: .init(label: title + ", " + (on ? "On" : "Off"))))
        }
    }

    /// Pointer and keyboard users share exactly the same segment frames.
    public static func segments<List: ControlDrawing>(
        _ labels: [String], selected: Int, in rect: Rect,
        action: List.Action = .choose, values: [String]? = nil,
        focused: Int? = nil, position: Double? = nil, into list: inout List
    ) {
        guard !labels.isEmpty, rect.width > 8, rect.height > 8 else { return }
        list.commands.append(.rounded(rect, radius + 2, .raised))
        let width = (rect.width - 8) / Double(labels.count)
        let offset = position.flatMap { $0.isFinite ? $0 : nil } ?? Double(selected)
        let pill = Rect(
            rect.x + 4 + min(Double(labels.count - 1) + 0.08, max(-0.08, offset)) * width, rect.y + 4, width,
            rect.height - 8)
        list.commands.append(.rounded(pill, radius - 2, .panel))
        list.commands.append(.roundedStroke(pill, radius - 2, 0.75, .line.opacity(0.65)))
        for (i, label) in labels.enumerated() {
            let cell = Rect(rect.x + 4 + Double(i) * width, rect.y + 4, width, rect.height - 8)
            if showsFocusOutlines, i == focused { list.commands.append(.roundedStroke(cell, radius - 2, 2, .accent)) }
            list.commands.append(.centerText(cell, label, fontSize, i == selected ? .text : .muted, false))
            list.hits.append(
                ControlRegion(
                    cell, action, values.flatMap { i < $0.count ? $0[i] : nil } ?? String(i),
                    accessibility: .init(label: label + (i == selected ? ", selected" : ""))))
        }
    }

    public static func badge<List: ControlDrawing>(
        _ title: String, tone: Tone = .neutral, in rect: Rect, into list: inout List
    ) {
        list.commands.append(.rounded(rect, rect.height / 2, tone.ink.opacity(0.10)))
        list.commands.append(.centerText(rect, title, 11, tone.ink, false))
    }

    #if canImport(CoreText)
        public static func alert<List: ControlDrawing>(
            _ title: String, detail: String, tone: Tone, in rect: Rect, into list: inout List
        ) {
            list.commands.append(.rounded(rect, 10, tone.ink.opacity(0.08)))
            list.commands.append(.icon(Rect(rect.x + 12, rect.y + 15, 16, 16), tone.icon, tone.ink))
            list.text(title, rect.x + 40, rect.y + 11, rect.width - 52, size: 13)
            let lines = TextTypography.chunks(
                detail.replacingOccurrences(of: "\n", with: " "), width: max(1, rect.width - 52), size: 11, mono: false
            ).map(\.text)
            let capacity = max(0, Int((rect.height - 40) / 16))
            for (i, line) in lines.prefix(capacity).enumerated() {
                list.text(
                    line + (i == capacity - 1 && lines.count > capacity ? "…" : ""), rect.x + 40,
                    rect.y + 33 + Double(i) * 16, rect.width - 52, size: 11, ink: .muted)
            }
        }

        public static func emptyState<List: ControlDrawing>(
            _ title: String, detail: String, icon: IconName = .information, in rect: Rect, into list: inout List
        ) {
            let top = rect.y + max(20, min(64, (rect.height - 128) / 2))
            list.commands.append(.icon(Rect(rect.x + (rect.width - 28) / 2, top, 28, 28), icon, .muted))
            list.commands.append(
                .centerText(Rect(rect.x + 16, top + 44, max(0, rect.width - 32), 26), title, 15, .text, false))
            let lines = TextTypography.chunks(detail, width: max(1, rect.width - 40), size: 12, mono: false).map(\.text)
            for (i, line) in lines.prefix(2).enumerated() {
                list.commands.append(
                    .centerText(
                        Rect(rect.x + 20, top + 80 + Double(i) * 18, max(0, rect.width - 40), 20), line, 12, .muted,
                        false))
            }
        }
    #endif

}
