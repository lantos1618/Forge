import Foundation

/// Sheet placement follows reading direction; narrow responsive drawers use the bottom edge.
public enum UISheetSide: String, CaseIterable, Codable, Sendable { case start, end, left, right, bottom }
public struct UISheetLayout: Sendable {
    public let edge: UISheetSide
    public let panel, header, body, footer, close: Rect
    public init(
        in viewport: Rect, side: UISheetSide = .end, rightToLeft: Bool = false, responsive: Bool = true,
        contentHeight: Double = 380, progress: Double = 1, drag: Double = 0
    ) {
        let resolved: UISheetSide =
            side == .start ? (rightToLeft ? .right : .left) : (side == .end ? (rightToLeft ? .left : .right) : side)
        edge = responsive && viewport.width < 640 ? .bottom : resolved
        let p = progress.isFinite ? min(1, max(0, progress)) : 1
        let width = edge == .bottom ? viewport.width : min(380, viewport.width * 0.92)
        let height = edge == .bottom ? min(max(0, contentHeight), viewport.height * 0.85) : viewport.height
        let x =
            edge == .left
            ? viewport.x - width * (1 - p) : (edge == .bottom ? viewport.x : viewport.x + viewport.width - width * p)
        let y =
            edge == .bottom ? viewport.y + viewport.height - height * p + max(0, drag.isFinite ? drag : 0) : viewport.y
        panel = Rect(x, y, width, height)
        header = Rect(x, y, width, 76)
        body = Rect(x + 20, y + 84, max(0, width - 40), max(0, height - 160))
        footer = Rect(x + 20, y + height - 64, max(0, width - 40), 44)
        close = Rect(x + width - 52, y + 20, 32, 32)
    }
    public static func dismissesDrag(distance: Double, velocity: Double) -> Bool { distance > 90 || velocity > 500 }
}

public enum UISheet {
    public static let motionStyle = ControlSpring.Style(response: 0.4, damping: 0.85)
    /// Replaces background targets with modal targets. The host owns focus, native editors and dismissal.
    public static func draw<List: ControlDrawing>(
        _ title: String, description: String, id: String, layout: UISheetLayout,
        viewport: Rect, progress: Double = 1, interactive: Bool = true, focused: String? = nil, into list: inout List,
        content: (UISheetLayout, inout List) -> Void
    ) {
        list.hits.removeAll()
        guard progress > 0.001 else { return }
        list.commands.append(.clip(viewport))
        list.fill(viewport, Ink.hex(0x000000).opacity(0.32 * min(1, max(0, progress))))
        list.hits.append(ControlRegion(viewport, .choose, id + ".dismiss", accessibility: .init(hidden: true)))
        list.commands.append(.rounded(layout.panel, layout.edge == .bottom ? 14 : 0, .panel))
        list.commands.append(.roundedStroke(layout.panel.inset(0.5), layout.edge == .bottom ? 14 : 0, 1, .line))
        list.hits.append(ControlRegion(layout.panel, .choose, id + ".block", accessibility: .init(hidden: true)))
        if layout.edge == .bottom {
            list.commands.append(
                .rounded(Rect(layout.panel.x + (layout.panel.width - 36) / 2, layout.panel.y + 8, 36, 4), 2, .line))
        }
        list.text(title, layout.panel.x + 20, layout.panel.y + 28, max(0, layout.panel.width - 80), size: 18)
        list.text(
            description, layout.panel.x + 20, layout.panel.y + 60, max(0, layout.panel.width - 40), size: 12,
            ink: .muted)
        UIControls.button(
            "", in: layout.close, variant: .ghost, state: focused == id + ".close" ? .focused : .normal, icon: .close,
            action: .choose, value: id + ".close", accessibilityLabel: "Close " + title, into: &list)
        content(layout, &list)
        list.commands.append(.unclip)
        if interactive {
            list.hits = list.hits.compactMap { region in
                var hit = region
                hit.rect = hit.rect.clipped(to: viewport)
                return hit.rect.width > 0 && hit.rect.height > 0 ? hit : nil
            }
        } else {
            list.hits.removeAll()
        }
    }
}
