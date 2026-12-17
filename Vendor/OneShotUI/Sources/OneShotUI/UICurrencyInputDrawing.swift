import CoreText
import Foundation

public struct UICurrencyInputLayout: Sendable {
    public let field, code, editor: Rect
    public init(in rect: Rect) {
        field = Rect(rect.x, rect.y, rect.width, 40)
        code = Rect(rect.x, rect.y, 76, 40)
        editor = Rect(rect.x + 88, rect.y + 9, max(0, rect.width - 100), 22)
    }
}
public enum UICurrencyInput {
    public static func draw<List: ControlDrawing>(
        _ state: UICurrencyInputState, id: String, in rect: Rect, nativeEditor: Bool = false,
        focused: String? = nil, pop: Double = 1, currencyAction: List.Action,
        editAction: List.Action, into list: inout List
    ) {
        let layout = UICurrencyInputLayout(in: rect)
        UIControls.field(
            in: layout.field, state: focused == "currency:" + id ? .focused : .normal,
            invalid: state.message != nil, into: &list)
        list.commands.append(.line(rect.x + 76, rect.y + 1, rect.x + 76, rect.y + 39, 1, .line))
        let scale = min(1, max(0.7, pop))
        list.text(
            state.currency.code, rect.x + 12, rect.y + 11 + 6 * (1 - scale), 38, size: 12 * scale)
        list.commands.append(.icon(Rect(rect.x + 56, rect.y + 16, 8, 8), .chevronDown, .muted))
        var code = ControlRegion<List.Action>(
            layout.code, currencyAction, id,
            accessibility: .init(label: "Currency: " + state.currency.code, role: .popup))
        code.keyboardID = "currency.code:" + id
        list.hits.append(code)
        if focused == code.keyboardID {
            list.commands.append(.roundedStroke(layout.code.inset(2), 5, 2, .accent))
        }
        if !nativeEditor {
            let text = state.display.isEmpty ? state.placeholder : state.display
            let line = CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun(text, .text)], size: 13, mono: true))
            let textWidth = min(
                layout.editor.width, CTLineGetTypographicBounds(line, nil, nil, nil))
            list.text(
                text, layout.editor.x + layout.editor.width - textWidth, layout.editor.y, textWidth,
                size: 13, ink: state.display.isEmpty ? .muted : .text, mono: true)
            var edit = ControlRegion<List.Action>(
                Rect(rect.x + 78, rect.y, rect.width - 78, 40), editAction, id,
                accessibility: .init(label: "Amount"))
            edit.keyboardID = "currency:" + id
            list.hits.append(edit)
        }
        let status =
            state.message
            ?? (state.amount.isEmpty
                ? "Enter an amount, then switch the currency."
                : state.currency.code + " · Exact amount " + state.amount)
        list.text(
            status, rect.x, rect.y + 54, rect.width, size: 11,
            ink: state.message == nil ? .muted : .warning)
        list.hits.append(
            List.statusRegion(
                Rect(rect.x, rect.y + 54, rect.width, 20), status,
                accessibilityLabel: "Amount format"))
    }
}
