import Foundation

/// A pane's empty, working or failed state. Drawing and accessibility use the
/// same bounded layout; recovery stays usable when the pane is short.
public enum UIContentState {
    public enum Kind: Sendable { case empty, loading, failure, success }
    public struct Action<Command: UIControlAction>: Sendable {
        public let title: String
        public let action: Command
        public let value: String
        public init(_ title: String, _ action: Command, value: String = "") {
            self.title = title
            self.action = action
            self.value = value
        }
    }
    public static func draw<List: ControlDrawing>(
        _ title: String, detail: String, kind: Kind = .empty, icon: IconName = .information,
        in rect: Rect, action: Action<List.Action>? = nil, at time: Double = 0,
        reduceMotion: Bool = false,
        focused: Bool = false,
        into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        let inset = min(20, max(4, rect.width / 12))
        let width = max(1, rect.width - 2 * inset)
        let showAction = action != nil && rect.height >= 68 && width >= 64
        let actionHeight = showAction ? 42.0 : 0
        let showIcon = rect.height >= 150 && width >= 120
        let iconHeight = showIcon ? 38.0 : 0
        let lines = TextTypography.wrap(
            detail.replacingOccurrences(of: "\n", with: " "), width: width, size: 11)
        let capacity = max(0, min(3, Int((rect.height - 24 - actionHeight - iconHeight - 16) / 16)))
        let count = min(capacity, lines.count)
        let block = 24 + Double(count) * 16 + (count > 0 ? 8 : 0) + actionHeight + iconHeight
        let top = rect.y + max(0, (rect.height - block) / 2)
        var y = top
        if showIcon {
            let box = Rect(rect.x + (rect.width - 24) / 2, y, 24, 24)
            if kind == .loading {
                UILoadingIndicator.draw(in: box, at: time, reduceMotion: reduceMotion, into: &list)
            } else {
                list.commands.append(
                    .icon(
                        box, kind == .failure ? .warning : icon,
                        kind == .success ? .success : .muted))
            }
            y += 38
        }
        list.commands.append(
            .centerText(Rect(rect.x + inset, y, width, 24), title, 13, .text, false))
        y += 24
        if count > 0 {
            y += 8
            for (index, line) in lines.prefix(count).enumerated() {
                list.commands.append(
                    .centerText(
                        Rect(rect.x + inset, y, width, 16),
                        line + (index == count - 1 && lines.count > count ? "…" : ""), 11, .muted,
                        false))
                y += 16
            }
        }
        let status = Rect(rect.x, top, rect.width, min(rect.height, max(0, y - top))).clipped(
            to: rect)
        list.hits.append(
            List.statusRegion(status, title + ". " + detail, accessibilityLabel: title))
        if showAction, let action {
            let buttonWidth = min(width, max(120, Double(action.title.count) * 7 + 28))
            UIControls.button(
                action.title,
                in: Rect(rect.x + (rect.width - buttonWidth) / 2, y + 10, buttonWidth, 32),
                state: focused ? .focused : .normal, action: action.action, value: action.value,
                fillsBackground: false, into: &list)
        }
    }
}
