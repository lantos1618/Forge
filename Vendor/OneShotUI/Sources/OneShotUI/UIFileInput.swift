import Foundation

public struct UIFileItem: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case reading(Double)
        case ready(Int)
        case failure(String)
        case cancelled
    }
    public let id, name: String
    public var phase: Phase
    public init(id: String, name: String, phase: Phase = .reading(0)) {
        self.id = id
        self.name = name
        self.phase = phase
    }
}
public struct UIFileInputState: Sendable, Equatable {
    public var items: [UIFileItem] = []
    public var dragging = false
    public var message: String?
    public init() {}
    public var reading: Bool {
        items.contains {
            if case .reading = $0.phase { return true }
            return false
        }
    }
}
public enum UISkeleton {
    public static func line<List: ControlDrawing>(
        in rect: Rect, at time: Double = 0, phase: Double = 0, into list: inout List
    ) {
        let opacity = 0.55 + 0.18 * sin((time.isFinite ? time : 0) * 2 * Double.pi / 1.2 + phase)
        list.commands.append(.rounded(rect, min(6, rect.height / 2), Ink.line.opacity(opacity)))
    }
    public static func row<List: ControlDrawing>(
        in rect: Rect, at time: Double = 0, phase: Double = 0, into list: inout List
    ) {
        line(in: Rect(rect.x, rect.y + 4, 28, 28), at: time, phase: phase, into: &list)
        line(
            in: Rect(rect.x + 40, rect.y + 5, rect.width * 0.5, 8), at: time, phase: phase + 0.2,
            into: &list)
        line(
            in: Rect(rect.x + 40, rect.y + 21, rect.width * 0.65, 7), at: time, phase: phase + 0.4,
            into: &list)
    }
}
public struct UIFileInputLayout: Sendable {
    public let drop: Rect
    public let rows: [Rect]
    public let help: Rect
    public init(in rect: Rect, count: Int) {
        drop = Rect(rect.x, rect.y, rect.width, 64)
        rows = (0..<max(0, count)).map {
            Rect(rect.x, rect.y + 72 + Double($0) * 36, rect.width, 32)
        }
        help = Rect(rect.x, rect.y + 84 + Double(max(2, count)) * 36, rect.width, 20)
    }
}
public enum UIFileInput {
    public static func draw<List: ControlDrawing>(
        _ state: UIFileInputState, id: String, in rect: Rect, at time: Double = 0,
        focused: String? = nil, limits: String, help: String, browseAction: List.Action,
        retryAction: List.Action, removeAction: List.Action, into list: inout List
    ) {
        let layout = UIFileInputLayout(in: rect, count: state.items.count)
        list.commands.append(.rounded(layout.drop, 8, state.dragging ? .selected : .panel))
        list.commands.append(
            .roundedStroke(layout.drop, 8, state.dragging ? 2 : 1, state.dragging ? .accent : .line)
        )
        list.commands.append(.icon(Rect(rect.x + 12, rect.y + 22, 18, 18), .folder, .muted))
        list.text("Drop files or browse", rect.x + 42, rect.y + 12, rect.width - 54, size: 12)
        list.text(
            limits, rect.x + 42, rect.y + 34, rect.width - 54, size: 10,
            ink: .muted)
        var browse = ControlRegion<List.Action>(
            layout.drop, browseAction, id, accessibility: .init(label: "Choose files for local import"))
        browse.keyboardID = "files.browse"
        list.hits.append(browse)
        if focused == browse.keyboardID {
            list.commands.append(.roundedStroke(layout.drop.inset(-2), 10, 2, .accent))
        }
        for (index, file) in state.items.enumerated() {
            let row = layout.rows[index]
            let reading: Bool
            let status: String
            let icon: IconName
            switch file.phase {
            case .reading(let progress):
                reading = true
                status = "Reading \(Int(min(1,max(0,progress.isFinite ? progress:0))*100))%"
                icon = .artifact
            case .ready(let bytes):
                reading = false
                status =
                    "Ready · "
                    + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                icon = .check
            case .failure(let message):
                reading = false
                status = message
                icon = .warning
            case .cancelled:
                reading = false
                status = "Read cancelled"
                icon = .stop
            }
            let retry: Bool
            switch file.phase {
            case .failure, .cancelled: retry = true
            default: retry = false
            }
            let textWidth = max(0, row.width - (retry ? 104 : 68))
            list.commands.append(.icon(Rect(row.x + 2, row.y + 8, 14, 14), icon, .muted))
            list.text(file.name, row.x + 24, row.y, textWidth, size: 11)
            if reading, case .reading(let progress) = file.phase, progress == 0 {
                UISkeleton.line(
                    in: Rect(row.x + 24, row.y + 21, min(100, textWidth), 5), at: time, into: &list)
            } else {
                list.text(status, row.x + 24, row.y + 17, textWidth, size: 9, ink: .muted)
            }
            if case .reading(let progress) = file.phase {
                list.commands.append(
                    .rounded(
                        Rect(
                            row.x + 24, row.y + 31,
                            textWidth * min(1, max(0, progress.isFinite ? progress : 0)), 2), 1,
                        .accent))
            }
            if retry {
                UIControls.button(
                    "", in: Rect(row.x + row.width - 68, row.y, 32, 32), variant: .ghost,
                    icon: .refresh, action: retryAction, value: file.id,
                    accessibilityLabel: "Retry " + file.name, into: &list)
            }
            UIControls.button(
                "", in: Rect(row.x + row.width - 32, row.y, 32, 32), variant: .ghost, icon: .close,
                action: removeAction, value: file.id, accessibilityLabel: "Remove " + file.name,
                into: &list)
            list.hits.append(
                List.statusRegion(
                    Rect(row.x, row.y, row.width - (retry ? 72 : 36), 32),
                    file.name + ". " + status, accessibilityLabel: file.name))
        }
        let message = state.message ?? help
        list.text(
            message, layout.help.x, layout.help.y, layout.help.width, size: 10,
            ink: state.message == nil ? .muted : .danger)
        list.hits.append(
            List.statusRegion(
                layout.help, message, accessibilityLabel: "File import status"))
    }
}
