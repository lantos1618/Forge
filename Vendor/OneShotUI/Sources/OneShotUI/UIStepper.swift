import Foundation

public struct UIStepperLayout: Sendable {
    public var decrease, value, increase: Rect
    public init(in rect: Rect) {
        let side = min(40, max(28, rect.width / 5))
        let gap = min(8, max(0, (rect.width - 2 * side) / 8))
        decrease = Rect(rect.x, rect.y, side, rect.height)
        value = Rect(
            rect.x + side + gap, rect.y, max(0, rect.width - 2 * (side + gap)), rect.height)
        increase = Rect(rect.x + rect.width - side, rect.y, side, rect.height)
    }
}

/// A bounded number control with independently addressable decrease, value and increase targets.
public enum UIStepper {
    public static func adjusted(_ value: Int, by direction: Int, in range: ClosedRange<Int>) -> Int {
        let current = min(range.upperBound, max(range.lowerBound, value))
        if direction < 0, current > range.lowerBound { return current - 1 }
        if direction > 0, current < range.upperBound { return current + 1 }
        return current
    }
    public static func draw<List: ControlDrawing>(
        _ title: String, value: String, id: String, in rect: Rect, canDecrease: Bool = true,
        canIncrease: Bool = true,
        focusedAction: List.Action? = nil, pressedAction: List.Action? = nil,
        hoveredAction: List.Action? = nil,
        presses: [List.Action: Double] = [:], hovers: [List.Action: Double] = [:],
        rollingValue: Double? = nil, decreaseAction: List.Action, selectAction: List.Action,
        increaseAction: List.Action, into list: inout List
    ) where List.Action: Hashable {
        guard rect.width >= 124, rect.height >= 28 else {
            list.commands.append(.centerText(rect, value, 12, .text, false))
            return
        }
        let layout = UIStepperLayout(in: rect)
        for (action, key, box, label, enabled) in [
            (decreaseAction, "down", layout.decrease, "−", canDecrease),
            (selectAction, "select", layout.value, value, true),
            (increaseAction, "up", layout.increase, "+", canIncrease),
        ] {
            let state: UIControls.State =
                !enabled
                ? .disabled
                : (focusedAction == action
                    ? .focused
                    : (pressedAction == action
                        ? .pressed : (hoveredAction == action ? .hovered : .normal)))
            let name =
                action == decreaseAction
                ? "Decrease \(title), \(value)"
                : (action == increaseAction ? "Increase \(title), \(value)" : "\(title), \(value)")
            let first = list.hits.count
            let rolling = action == selectAction && rollingValue?.isFinite == true
            UIControls.button(
                rolling ? "" : label, in: box, state: state, pressProgress: presses[action],
                hoverProgress: hovers[action], action: action, value: id, accessibilityLabel: name,
                into: &list)
            for index in first..<list.hits.count {
                list.hits[index].keyboardID = "stepper:\(id):\(key)"
            }
            if rolling, let shown = rollingValue {
                let lower = floor(shown)
                let fraction = shown - lower
                list.commands.append(.clip(box.inset(3)))
                list.commands.append(
                    .centerText(
                        Rect(box.x + 6, box.y - fraction * box.height, box.width - 12, box.height),
                        String(format: "%.0f", lower), 12, .text, false))
                if fraction > 0.0001 {
                    list.commands.append(
                        .centerText(
                            Rect(
                                box.x + 6, box.y + (1 - fraction) * box.height, box.width - 12,
                                box.height), String(format: "%.0f", lower + 1), 12, .text, false))
                }
                list.commands.append(.unclip)
            }
        }
    }
}
