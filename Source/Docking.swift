import AppKit
import OneShotUI


enum DockPane: String {
    case timeline = "Timeline", code = "Code", chat = "Chat", files = "Files"
    static let prefix = "dock"
    var id: String { Self.prefix + rawValue }
    var hint: String {
        self == .timeline ? "Drag the timeline to the top or bottom" : "Drag \(rawValue) to the left or right"
    }
}
enum DockSize {
    static let chat = 332.0, side = 248.0, editor = 390.0
    static let edge = 110.0, minimumDrag = 5.0, timelineRatio = 0.28
    static let inset = 6.0, tint = 0.18, border = 2.0, radius = 10.0
    static let columns = 2, rows = 3, dot = 2.4, startX = 5.0, startY = -6.0
    static let pitchX = 4.0, pitchY = 5.0
}
private enum DockKey {
    static let workspaceLayout = "workspaceLayout"
    static let filesRight = "filesRight"
    static let chatRight = "chatRight"
    static let filesOuter = "filesOuter"
    static let codeRight = "codeRight"
    static let traceTop = "traceTop"
    static let sizes = "sizes"
    static let psiInputs = "psiInputs"
    static let chat = "chat"
    static let side = "side"
    static let editor = "editor"
    static let files = "files"
    static let psi = "psi"
    static let bar = "bar"
}

extension Workspace {
    static let barPerPsi = 0.06894757293168
    static func pressure(_ input: String, psi: Bool) -> Double? {
        var text = input.trimmed.lowercased()
        var factor = psi ? barPerPsi : 1
        if text.hasSuffix(DockKey.psi) {
            text.removeLast(DockKey.psi.count)
            factor = barPerPsi
        } else if text.hasSuffix(DockKey.bar) {
            text.removeLast(DockKey.bar.count)
            factor = 1
        }
        return Double(text.trimmed).map { $0 * factor }
    }
    func restoreLayout() {
        guard !preview, let d = UserDefaults.standard.dictionary(forKey: DockKey.workspaceLayout) else { return }
        filesRight = d[DockKey.filesRight] as? Bool ?? false
        chatRight = d[DockKey.chatRight] as? Bool ?? !filesRight
        filesOuter = d[DockKey.filesOuter] as? Bool ?? true
        codeRight = d[DockKey.codeRight] as? Bool ?? false
        traceTop = d[DockKey.traceTop] as? Bool ?? false
        widths = d[DockKey.sizes] as? [String: Double] ?? [:]
        psiInputs = d[DockKey.psiInputs] as? Bool ?? false
    }
    func saveLayout() {
        guard !preview else { return }
        let state: [String: Any] = [
            DockKey.chatRight: chatRight, DockKey.filesOuter: filesOuter, DockKey.filesRight: filesRight, DockKey.codeRight: codeRight, DockKey.traceTop: traceTop, DockKey.sizes: widths,
            DockKey.psiInputs: psiInputs,
        ]
        UserDefaults.standard.set(state, forKey: DockKey.workspaceLayout)
    }
    func resetLayout() {
        widths.removeAll()
        filesRight = false
        chatRight = true
        filesOuter = true
        traceTop = false
        codeRight = false
        saveLayout()
        refresh()
    }
    func dockGrip(_ pane: DockPane, _ r: Rect) {
        let id = pane.id
        regions[id] = r
        tips[id] = pane.hint
        for i in 0..<DockSize.columns {
            for j in 0..<DockSize.rows {
                let x = r.x + DockSize.startX + Double(i) * DockSize.pitchX
                let y = r.y + r.height / 2 + DockSize.startY + Double(j) * DockSize.pitchY
                draw(.ellipse(Rect(x, y, DockSize.dot, DockSize.dot), hover == id ? .blue : .muted))
            }
        }
    }
    func dockAt(_ point: NSPoint) -> String? {
        regions.first { $0.key.hasPrefix(DockPane.prefix) && $0.value.contains(point.x, point.y) }?.key
    }
    func dockMove(_ p: NSPoint, finish: Bool) {
        guard let id = docking, let start = dockPoint else { return }
        defer {
            if finish {
                docking = nil
                dockPoint = nil
                dropHint.removeFromSuperview()
                NSCursor.arrow.set()
                refresh()
            }
        }
        guard hypot(p.x - start.x, p.y - start.y) > DockSize.minimumDrag else { return }
        let top = p.y < bounds.midY
        let right = p.x > bounds.midX
        if finish {
            guard bounds.contains(p) else { return }
            switch id {
            case DockPane.timeline.id: traceTop = top
            case DockPane.code.id: codeRight = right
            case DockPane.chat.id:
                chatRight = right
                filesOuter = min(p.x, bounds.width - p.x) > DockSize.edge
            default:
                filesRight = right
                filesOuter = min(p.x, bounds.width - p.x) <= DockSize.edge
            }
            saveLayout()
        } else {
            NSCursor.closedHand.set()
            let horizontal = id == DockPane.timeline.id
            let outer = min(p.x, bounds.width - p.x) <= DockSize.edge
            let width = horizontal ? bounds.width : id == DockPane.files.id ? (widths[DockKey.side] ?? DockSize.side)
                : id == DockPane.chat.id ? (widths[DockKey.chat] ?? DockSize.chat) : (widths[DockKey.editor] ?? DockSize.editor)
            var inset = 0.0
            if (id == DockPane.code.id || (!outer && id == DockPane.files.id)), chatOpen && chatRight == right {
                inset += widths[DockKey.chat] ?? DockSize.chat
            }
            if (id == DockPane.code.id || (!outer && id == DockPane.chat.id)), regions[DockKey.files] != nil && filesRight == right {
                inset += widths[DockKey.side] ?? DockSize.side
            }
            let height = horizontal ? bounds.height * DockSize.timelineRatio : bounds.height
            dropHint.frame = NSRect(
                x: right ? bounds.width - width - inset : inset,
                y: horizontal && !top ? bounds.height - height : 0, width: width, height: height
            ).insetBy(dx: DockSize.inset, dy: DockSize.inset)
            dropHint.wantsLayer = true
            dropHint.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(DockSize.tint).cgColor
            dropHint.layer?.borderWidth = DockSize.border
            dropHint.layer?.borderColor = NSColor.systemBlue.cgColor
            dropHint.layer?.cornerRadius = DockSize.radius
            if dropHint.superview == nil { addSubview(dropHint) }
        }
    }
}
