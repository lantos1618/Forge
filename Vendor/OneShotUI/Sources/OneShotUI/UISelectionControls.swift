import Foundation

extension UIControls {
    public static func select<List: ControlDrawing>(
        _ title: String, in rect: Rect, state: State = .normal, action: List.Action? = .choose, value: String = "",
        accessibilityLabel: String? = nil, fillsBackground: Bool = true, into list: inout List
    ) {
        field(in: rect, state: state, fillsBackground: fillsBackground, into: &list)
        list.text(
            title, rect.x + 12, rect.y + (rect.height - 20) / 2, max(0, rect.width - 44), size: 12,
            ink: state == .disabled ? .muted : .text)
        list.commands.append(
            .icon(Rect(rect.x + rect.width - 28, rect.y + (rect.height - 14) / 2, 14, 14), .chevronDown, .muted))
        if state != .disabled, let action {
            list.hits.append(
                ControlRegion(
                    rect, action, value,
                    accessibility: .init(
                        label: accessibilityLabel.map { $0 + ", " + title } ?? "Choose " + title, role: .popup)))
        }
    }

    public static func checkbox<List: ControlDrawing>(
        _ title: String, checked: Bool, in rect: Rect, state: State = .normal, position: Double? = nil,
        action: List.Action? = .toggle, value: String = "", into list: inout List
    ) {
        let progress = min(1, max(0, position.flatMap { $0.isFinite ? $0 : nil } ?? (checked ? 1 : 0)))
        let box = Rect(rect.x, rect.y + (rect.height - 18) / 2, 18, 18)
        list.commands.append(.rounded(box, 4, .panel))
        list.commands.append(.rounded(box, 4, .text.opacity(progress * (state == .disabled ? 0.3 : 1))))
        list.commands.append(.roundedStroke(box, 4, 1, checked && state != .disabled ? .text : .line))
        if progress > 0 {
            let first = min(1, progress / 0.35)
            let second = max(0, (progress - 0.35) / 0.65)
            let ink = Ink.onPrimary.opacity(state == .disabled ? 0.6 : 1)
            list.commands.append(.line(box.x + 4, box.y + 9, box.x + 4 + 3 * first, box.y + 9 + 3 * first, 1.8, ink))
            if second > 0 {
                list.commands.append(
                    .line(box.x + 7, box.y + 12, box.x + 7 + 7 * second, box.y + 12 - 7 * second, 1.8, ink))
            }
        }
        focus(box, state: state, into: &list)
        list.text(
            title, rect.x + 28, rect.y + (rect.height - 20) / 2, max(0, rect.width - 28), size: 13,
            ink: state == .disabled ? .muted : .text)
        if state != .disabled, let action {
            list.hits.append(
                ControlRegion(
                    rect, action, value, accessibility: .init(label: title, role: .checkbox, checked: checked)))
        }
    }

    public static func radio<List: ControlDrawing>(
        _ title: String, selected: Bool, in rect: Rect, state: State = .normal, position: Double? = nil,
        action: List.Action? = .choose, value: String = "", into list: inout List
    ) {
        let progress = min(1.15, max(0, position.flatMap { $0.isFinite ? $0 : nil } ?? (selected ? 1 : 0)))
        let ring = Rect(rect.x, rect.y + (rect.height - 18) / 2, 18, 18)
        list.commands.append(.rounded(ring, 9, .panel))
        list.commands.append(.roundedStroke(ring, 9, 1.3, selected && state != .disabled ? .text : .line))
        let side = 8 * progress
        if side > 0 {
            list.commands.append(
                .ellipse(
                    Rect(ring.x + (18 - side) / 2, ring.y + (18 - side) / 2, side, side),
                    state == .disabled ? .muted : .text))
        }
        focus(ring, state: state, into: &list)
        list.text(
            title, rect.x + 28, rect.y + (rect.height - 20) / 2, max(0, rect.width - 28), size: 13,
            ink: state == .disabled ? .muted : .text)
        if state != .disabled, let action {
            list.hits.append(
                ControlRegion(rect, action, value, accessibility: .init(label: title, role: .radio, checked: selected)))
        }
    }
}
