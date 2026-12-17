import Foundation

public struct UITextFieldLayout: Sendable {
    public let label: Rect
    public let field: Rect
    public let editor: Rect
    public let help: Rect
    public init(in rect: Rect, trailingWidth: Double = 0) {
        label = Rect(rect.x, rect.y, rect.width, 20)
        field = Rect(rect.x, rect.y + 26, rect.width, 36)
        editor = Rect(field.x + 12, field.y + 7, max(0, field.width - 24 - trailingWidth), 22)
        help = Rect(rect.x, field.y + 44, rect.width, max(0, min(32, rect.height - 70)))
    }
}

extension UIControls {
    @discardableResult public static func labeledField<List: ControlDrawing>(
        _ title: String, text: String, placeholder: String = "", help: String = "",
        in rect: Rect, state: State = .normal, invalid: Bool = false, nativeEditor: Bool = false,
        trailingIcon: IconName? = nil, reserveTrailing: Double = 0, into list: inout List
    ) -> UITextFieldLayout {
        let layout = UITextFieldLayout(
            in: rect, trailingWidth: max(reserveTrailing, trailingIcon == nil ? 0 : 24))
        list.text(title, layout.label.x, layout.label.y, layout.label.width, size: 12)
        field(in: layout.field, state: state, invalid: invalid, into: &list)
        if !nativeEditor {
            list.text(
                text.isEmpty ? placeholder : text, layout.editor.x, layout.field.y + 10,
                layout.editor.width, size: 13, ink: text.isEmpty ? .muted : .text)
        }
        if let trailingIcon {
            list.commands.append(
                .icon(
                    Rect(layout.field.x + layout.field.width - 26, layout.field.y + 10, 16, 16),
                    trailingIcon, invalid ? .danger : .success))
        }
        let lines = TextTypography.wrap(help, width: max(1, layout.help.width), size: 11)
        for (i, line) in lines.prefix(Int(layout.help.height / 16)).enumerated() {
            list.text(
                line, layout.help.x, layout.help.y + Double(i) * 16, layout.help.width, size: 11,
                ink: invalid ? .danger : .muted)
        }
        return layout
    }
}

/// Fixed actions and a separately scrollable body. Longer action sets stack
/// instead of shrinking their labels and targets beyond the dialog's bounds.
public struct UIDialogLayout: Sendable {
    public let body: Rect
    public let footer: Rect
    public let footnote: Rect
    public let actions: [Rect]
    public let stacked: Bool
    public let minimumHeight: Double
    public init(
        width: Double, height: Double, labels: [String], shortcuts: [String?] = [],
        hasFootnote: Bool = false, minimumBodyHeight: Double = 96
    ) {
        let available = max(0, width - 48)
        let widths = labels.enumerated().map { index, title -> Double in
            var width = Double(title.count) * 6.5 + 32
            if index < shortcuts.count, let shortcut = shortcuts[index] {
                width += min(88, max(22, Double(shortcut.count) * 6 + 12))
            }
            return min(available, max(94, width))
        }
        stacked = widths.reduce(0, +) + Double(max(0, labels.count - 1)) * 12 > available
        let actionsHeight =
            labels.isEmpty
            ? 0 : (stacked ? Double(labels.count) * 36 + Double(labels.count - 1) * 8 : 36)
        let footerHeight = 24 + actionsHeight + 16 + (hasFootnote ? 24 : 0)
        footer = Rect(0, height - footerHeight, width, footerHeight)
        footnote = Rect(24, footer.y + 10, available, 18)
        body = Rect(24, 60, available, max(0, footer.y - 72))
        minimumHeight = 60 + max(0, minimumBodyHeight) + 12 + footerHeight
        if stacked {
            actions = labels.indices.map {
                Rect(24, height - 24 - actionsHeight + Double($0) * 44, available, 36)
            }
        } else {
            var x = width - 24 - widths.reduce(0, +) - Double(max(0, widths.count - 1)) * 12
            actions = widths.map { value in
                defer { x += value + 12 }
                return Rect(x, height - 60, value, 36)
            }
        }
    }
    public func clampedScroll(_ proposed: Double, contentHeight: Double) -> Double {
        guard proposed.isFinite else { return 0 }
        return min(max(0, proposed), max(0, contentHeight - body.height))
    }
}
