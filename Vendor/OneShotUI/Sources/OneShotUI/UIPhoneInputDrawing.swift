import CoreText
import Foundation

public struct UIPhoneInputLayout: Sendable {
    public let field, country, editor: Rect
    public init(in rect: Rect) {
        field = Rect(rect.x, rect.y, rect.width, 40)
        country = Rect(rect.x, rect.y, 100, 40)
        editor = Rect(rect.x + 112, rect.y + 9, max(0, rect.width - 124), 22)
    }
}
public enum UIPhoneInput {
    public static func draw<List: ControlDrawing>(
        _ state: UIPhoneInputState, id: String, in rect: Rect, nativeEditor: Bool = false,
        focused: String? = nil, pop: Double = 1, countryAction: List.Action,
        editAction: List.Action, into list: inout List
    ) {
        let layout = UIPhoneInputLayout(in: rect)
        UIControls.field(
            in: layout.field, state: focused == "phone:" + id ? .focused : .normal,
            invalid: state.message != nil, into: &list)
        list.commands.append(
            .line(layout.country.x + 100, rect.y + 1, layout.country.x + 100, rect.y + 39, 1, .line)
        )
        let scale = min(1, max(0.7, pop))
        list.text(
            state.country.flag, rect.x + 10, rect.y + 8 + 8 * (1 - scale), 26, size: 18 * scale,
            ink: Ink(1, 1, 1))
        list.text(state.country.dial, rect.x + 42, rect.y + 11, 40, size: 12)
        list.commands.append(.icon(Rect(rect.x + 84, rect.y + 16, 8, 8), .chevronDown, .muted))
        var country = ControlRegion<List.Action>(
            layout.country, countryAction, id,
            accessibility: .init(
                label: "Country: " + state.country.name + ", " + state.country.dial,
                role: .popup))
        country.keyboardID = "phone.country:" + id
        list.hits.append(country)
        if focused == country.keyboardID {
            list.commands.append(.roundedStroke(layout.country.inset(2), 5, 2, .accent))
        }
        if !nativeEditor {
            list.text(
                state.display.isEmpty ? state.placeholder : state.display, layout.editor.x,
                layout.editor.y, layout.editor.width, size: 13,
                ink: state.display.isEmpty ? .muted : .text)
            var edit = ControlRegion<List.Action>(
                Rect(rect.x + 102, rect.y, rect.width - 102, 40), editAction, id,
                accessibility: .init(label: "Phone number"))
            edit.keyboardID = "phone:" + id
            list.hits.append(edit)
        } else if !state.display.isEmpty, !state.formatted.remainder.isEmpty {
            let line = CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun(state.display, .text)], size: 13))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            list.text(
                state.formatted.remainder, layout.editor.x + width, layout.editor.y,
                max(0, layout.editor.width - width), size: 13, ink: Ink.muted.opacity(0.6))
        }
        let status =
            state.message
            ?? (state.prefixDraft != nil
                ? "Keep typing the international prefix."
                : (state.internationalValue.isEmpty
                    ? "Choose a country or paste +44… / 0044…" : state.internationalValue))
        list.text(
            status, rect.x, rect.y + 54, rect.width, size: 11,
            ink: state.message == nil ? .muted : .warning)
        list.hits.append(
            List.statusRegion(
                Rect(rect.x, rect.y + 54, rect.width, 20), status,
                accessibilityLabel: "Phone format"))
    }
}
