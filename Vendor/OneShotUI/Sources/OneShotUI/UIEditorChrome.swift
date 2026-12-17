import Foundation

public enum UIEditorStatus: Equatable, Sendable {
    case clean, modified, saving, saved
    case failure(String)
    public var title: String {
        switch self {
        case .clean: "Editing"
        case .modified: "Unsaved changes"
        case .saving: UIStrings.Status.saving
        case .saved: UIStrings.Status.saved
        case .failure: UIStrings.Status.saveFailed
        }
    }
    public var error: String? {
        if case .failure(let message) = self { return message }
        return nil
    }
}
public struct UIEditorLayout: Sendable {
    public let status, save, done, feedback: Rect
    public static func height(for status: UIEditorStatus) -> Double {
        status.error == nil ? 44 : 88
    }
    public init(in rect: Rect, status: UIEditorStatus, closing: Bool = false) {
        let saveWidth = rect.width >= 280 ? 72.0 : 32
        let doneWidth = rect.width >= 200 ? (closing ? 96.0 : 64) : 32
        done = Rect(rect.x + max(0, rect.width - doneWidth - 8), rect.y + 6, doneWidth, 32)
        save = Rect(max(rect.x, done.x - saveWidth - 8), rect.y + 6, saveWidth, 32)
        self.status = Rect(rect.x + 12, rect.y + 6, max(0, save.x - rect.x - 24), 32)
        feedback = Rect(
            rect.x + 8, rect.y + 46, max(0, rect.width - 16), max(0, min(36, rect.height - 50)))
    }
}
public enum UIEditorChrome {
    public static func draw<List: ControlDrawing>(
        status: UIEditorStatus, dirty: Bool, closing: Bool = false, in rect: Rect,
        value: String = "",
        at time: Double = 0, reduceMotion: Bool = false, success: Double = 1,
        focused: List.Action? = nil, presses: [List.Action: Double] = [:],
        hovers: [List.Action: Double] = [:], saveAction: List.Action, doneAction: List.Action,
        into list: inout List
    ) where List.Action: Hashable {
        guard rect.width > 0, rect.height > 0 else { return }
        let layout = UIEditorLayout(in: rect, status: status, closing: closing)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        list.fill(rect, .panel)
        list.commands.append(
            .line(
                rect.x, rect.y + rect.height - 1, rect.x + rect.width, rect.y + rect.height - 1, 1,
                .line))
        let title = status == .saving && closing ? "Saving before closing…" : status.title
        if rect.width < 88 {
            list.commands.append(
                .centerText(
                    Rect(rect.x + 4, rect.y, max(0, rect.width - 8), min(44, rect.height)), title,
                    11, .muted, false))
            list.hits.append(
                List.statusRegion(
                    rect, title + (status.error.map { ". " + $0 } ?? ""),
                    accessibilityLabel: "Document status"))
            return
        }
        let statusWidth = layout.status.width
        if statusWidth > 20 {
            let side = 14.0
            if status == .saving {
                list.commands.append(
                    .rotatedIcon(
                        Rect(layout.status.x, layout.status.y + 9, side, side), .spinner, .muted,
                        reduceMotion || !time.isFinite ? 0 : time * Double.pi * 3))
            } else if status == .saved {
                let scale = reduceMotion ? 1 : min(1.15, max(0, success))
                list.commands.append(
                    .icon(
                        Rect(
                            layout.status.x + (side - side * scale) / 2,
                            layout.status.y + 9 + (side - side * scale) / 2, side * scale,
                            side * scale), .check, .success))
            } else if dirty {
                list.commands.append(
                    .ellipse(Rect(layout.status.x + 4, layout.status.y + 13, 6, 6), .muted))
            }
            list.text(
                title, layout.status.x + 22, layout.status.y + 9, max(0, statusWidth - 22),
                size: 11, ink: status == .saved ? .success : .muted)
        }
        list.hits.append(
            List.statusRegion(
                Rect(rect.x, rect.y, max(0, layout.save.x - rect.x - 4), min(44, rect.height)),
                title, accessibilityLabel: "Document status"))
        if rect.width >= 88, rect.height >= 40 {
            let enabled = dirty && status != .saving
            UIControls.button(
                layout.save.width > 32 ? (status.error == nil ? "Save" : UIStrings.Action.retry) : "",
                in: layout.save,
                state: enabled ? (focused == saveAction ? .focused : .normal) : .disabled,
                icon: layout.save.width <= 32 ? .check : nil,
                pressProgress: enabled ? presses[saveAction] : 0,
                hoverProgress: enabled ? hovers[saveAction] : 0,
                action: enabled ? saveAction : nil,
                value: value.isEmpty ? "save" : value + ".save",
                accessibilityLabel: status.error == nil ? "Save document" : "Retry saving document",
                into: &list)
            UIControls.button(
                layout.done.width > 32 ? (closing ? "Keep open" : UIStrings.Action.done) : "", in: layout.done,
                variant: .ghost,
                state: focused == doneAction ? .focused : .normal,
                icon: layout.done.width <= 32 ? .close : nil,
                pressProgress: presses[doneAction], hoverProgress: hovers[doneAction],
                action: doneAction, value: value.isEmpty ? "done" : value + ".done",
                accessibilityLabel: closing ? "Keep editing without closing" : "Finish editing",
                into: &list)
        }
        if let error = status.error, layout.feedback.height >= 30 {
            UIControls.inlineFeedback(
                "Your edits are still here. " + error, tone: .danger, in: layout.feedback,
                into: &list)
        }
    }
}
