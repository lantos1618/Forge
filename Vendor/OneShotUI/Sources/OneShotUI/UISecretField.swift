import Foundation

public struct UIPasswordChecks: Sendable {
    public let length, uppercase, number, symbol: Bool
    public init(_ value: String) {
        length = value.count >= 8
        uppercase = value.unicodeScalars.contains { CharacterSet.uppercaseLetters.contains($0) }
        number = value.contains { $0.wholeNumberValue != nil }
        symbol = value.unicodeScalars.contains {
            CharacterSet.symbols.contains($0) || CharacterSet.punctuationCharacters.contains($0)
        }
    }
    public var values: [Bool] { [length, uppercase, number, symbol] }
    public var count: Int { values.filter { $0 }.count }
}
public struct UISecretFieldLayout: Sendable {
    public let field, editor, toggle: Rect
    public init(in rect: Rect) {
        field = rect
        toggle = Rect(rect.x + rect.width - 36, rect.y + (rect.height - 32) / 2, 32, 32)
        editor = Rect(rect.x + 12, rect.y + (rect.height - 22) / 2, max(0, rect.width - 56), 22)
    }
}
public enum UISecretField {
    public static func draw<List: ControlDrawing>(
        _ text: String, id: String, label: String = "password",
        placeholder: String = "At least 8 characters", revealed: Bool = false,
        nativeEditor: Bool = false,
        focused: Bool = false, enabled: Bool = true, invalid: Bool = false, in rect: Rect,
        editAction: List.Action, toggleAction: List.Action, into list: inout List
    ) {
        let layout = UISecretFieldLayout(in: rect)
        UIControls.field(
            in: rect, state: !enabled ? .disabled : (focused ? .focused : .normal),
            invalid: invalid, into: &list)
        if !nativeEditor {
            list.text(
                text.isEmpty
                    ? placeholder
                    : (revealed ? text : String(repeating: "•", count: min(16, text.count))),
                layout.editor.x, layout.editor.y, layout.editor.width, size: 13,
                ink: text.isEmpty ? .muted : .text)
            if enabled {
                var edit = ControlRegion<List.Action>(
                    Rect(layout.editor.x, rect.y + (rect.height - 32) / 2, layout.editor.width, 32),
                    editAction, id, accessibility: .init(label: "Enter " + label))
                edit.keyboardID = "secret:" + id
                list.hits.append(edit)
            }
        }
        UIControls.button(
            "", in: layout.toggle, variant: .ghost, state: enabled ? .normal : .disabled,
            icon: revealed ? .eyeSlash : .eye,
            action: toggleAction, value: id,
            accessibilityLabel: (revealed ? "Hide " : "Show ") + label, into: &list)
    }
    public static func checks<List: ControlDrawing>(
        _ checks: UIPasswordChecks, in rect: Rect, positions: [Int: Double] = [:],
        into list: inout List
    ) {
        let tone: Ink = checks.count < 2 ? .danger : (checks.count < 4 ? .warning : .success)
        let width = (rect.width - 18) / 4
        for index in 0..<4 {
            let box = Rect(rect.x + Double(index) * (width + 6), rect.y, width, 4)
            list.commands.append(.rounded(box, 2, .line))
            let progress = min(1, max(0, positions[index] ?? (index < checks.count ? 1 : 0)))
            if progress > 0 {
                list.commands.append(
                    .rounded(Rect(box.x, box.y, box.width * progress, box.height), 2, tone))
            }
        }
        for (index, title) in ["8+ characters", "Uppercase", "Number", "Symbol"].enumerated() {
            let x = rect.x + Double(index % 2) * rect.width / 2
            let y = rect.y + 18 + Double(index / 2) * 24
            list.commands.append(
                .icon(
                    Rect(x, y + 3, 12, 12), checks.values[index] ? .check : .information,
                    checks.values[index] ? .success : .muted))
            list.text(
                title, x + 18, y, rect.width / 2 - 22, size: 11,
                ink: checks.values[index] ? .text : .muted)
        }
        list.hits.append(
            List.statusRegion(
                Rect(rect.x, rect.y, rect.width, 68),
                "\(checks.count) of 4 password checks met", accessibilityLabel: "Password checks"))
    }
}
