import Foundation

/// The reference's labelled textarea, with native editing supplied by AppKit.
/// The returned editor rectangle keeps padding and help text out of input space.
public struct UITextAreaLayout: Sendable {
    public let label: Rect
    public let field: Rect
    public let editor: Rect
    public let help: Rect
    public let count: Rect
    public init(in rect: Rect) {
        label = Rect(rect.x, rect.y, rect.width, 20)
        field = Rect(rect.x, rect.y + 26, rect.width, max(40, rect.height - 52))
        editor = field.inset(12)
        help = Rect(rect.x, field.y + field.height + 7, max(0, rect.width - 130), 18)
        count = Rect(rect.x + max(0, rect.width - 126), help.y, min(126, rect.width), 18)
    }
}

extension UIControls {
    @discardableResult public static func textArea<List: ControlDrawing>(
        _ title: String, text: String, placeholder: String, help: String,
        limit: Int, in rect: Rect, state: State = .normal, invalid: Bool = false,
        nativeEditor: Bool = false, into list: inout List
    ) -> UITextAreaLayout {
        let layout = UITextAreaLayout(in: rect)
        list.text(title, layout.label.x, layout.label.y, layout.label.width, size: 12)
        field(in: layout.field, state: state, invalid: invalid, into: &list)
        if !nativeEditor {
            let lines =
                text.isEmpty
                ? [placeholder]
                : text.components(separatedBy: "\n").flatMap {
                    $0.isEmpty
                        ? [""]
                        : TextTypography.wrap($0, width: max(1, layout.editor.width), size: 13)
                }
            let capacity = max(1, Int(layout.editor.height / 19))
            for (i, line) in lines.prefix(capacity).enumerated() {
                list.text(
                    line + (i == capacity - 1 && lines.count > capacity ? "…" : ""),
                    layout.editor.x, layout.editor.y + Double(i) * 19, layout.editor.width,
                    size: 13, ink: text.isEmpty ? .muted : .text)
            }
        }
        list.text(
            help, layout.help.x, layout.help.y, layout.help.width, size: 10,
            ink: invalid ? .danger : .muted)
        list.commands.append(
            .rightText(
                layout.count, "\(text.utf8.count.formatted()) / \(limit.formatted()) bytes", 10,
                invalid ? .danger : .muted, false))
        return layout
    }

    /// Compact alert used in forms and the composer. Full, untruncated feedback
    /// is available to accessibility; a dismiss action occupies its own target.
    public static func inlineFeedback<List: ControlDrawing>(
        _ message: String, tone: Tone = .information, loading: Bool = false, at time: Double = 0,
        reduceMotion: Bool = false, in rect: Rect, dismissAction: List.Action? = nil,
        value: String = "",
        accessible: Bool = true, into list: inout List
    ) {
        guard rect.width > 48, rect.height >= 30 else { return }
        list.commands.append(.rounded(rect, 8, tone.ink.opacity(0.08)))
        let side = loading ? 14.0 : 16.0
        list.commands.append(
            .rotatedIcon(
                Rect(rect.x + 10, rect.y + (rect.height - side) / 2, side, side),
                loading ? .spinner : tone.icon, tone.ink,
                loading ? UILoadingIndicator.angle(at: time, reduceMotion: reduceMotion) : 0))
        let dismissWidth = dismissAction == nil ? 0.0 : 34.0
        let width = max(1, rect.width - 46 - dismissWidth)
        let lines = TextTypography.wrap(
            message.replacingOccurrences(of: "\n", with: " "), width: width, size: 11)
        let capacity = max(1, min(2, Int((rect.height - 12) / 15)))
        let top = rect.y + (rect.height - Double(min(lines.count, capacity)) * 15) / 2
        for (i, line) in lines.prefix(capacity).enumerated() {
            list.text(
                line + (i == capacity - 1 && lines.count > capacity ? "…" : ""), rect.x + 34,
                top + Double(i) * 15, width, size: 11)
        }
        if accessible {
            list.hits.append(
                List.statusRegion(
                    Rect(rect.x, rect.y, rect.width - dismissWidth, rect.height),
                    message, accessibilityLabel: "Status"))
        }
        if let dismissAction {
            button(
                "", in: Rect(rect.x + rect.width - 34, rect.y + (rect.height - 32) / 2, 32, 32),
                variant: .ghost, icon: .close,
                action: dismissAction, value: value, accessibilityLabel: "Dismiss status",
                into: &list)
        }
    }
}
