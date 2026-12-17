import Foundation

extension UIOnboardingTour {
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let g = layout(in: bounds), bounds.width > 0, bounds.height > 0 else { return }
        let first = list.hits.count
        list.commands.append(.clipRounded(bounds, 8))
        drawSpotlight(g.spotlight, in: bounds, opacity: g.spotlightOpacity, into: &list)
        var panel = DrawingList<L.Action>(width: bounds.width, height: bounds.height)
        panel.commands.append(.backdrop(g.tooltip, 8, 1))
        panel.commands.append(.rounded(g.tooltip, 8, .panel))
        panel.commands.append(.roundedStroke(g.tooltip, 8, 1, .line))
        let groupID = id + ".dialog"
        let group = ControlRegion<L.Action>(
            g.tooltip, .choose, groupID,
            accessibility: .init(
                label: "Product tour",
                help: "Step \(g.index+1) of \(g.count). " + (displayedStep?.title ?? "")
                    + (displayedStep?.body.map { ". " + $0 } ?? ""), role: .dialog, only: true, modal: false))
        panel.hits.append(group)
        // The dialog's own box intercepts pointers. The spotlight and scrim do
        // not: there is deliberately no outside-dismiss hit or focus trap.
        let pointer = ControlRegion<L.Action>(
            g.tooltip, .choose, groupID, accessibility: .init(parentID: groupID, hidden: true))
        panel.hits.append(pointer)
        var content = DrawingList<L.Action>(width: bounds.width, height: bounds.height)
        UIFeedbackText.draw(g.titleLines, in: g.title, size: 13, pitch: 19.5, bold: true, into: &content)
        UIFeedbackText.draw(g.bodyLines, in: g.body, size: 12, pitch: 18, ink: .muted, into: &content)
        UIFeedbackDrawing.append(content, dx: g.contentX, opacity: g.contentOpacity, clip: g.tooltip, into: &panel)
        panel.text(
            "\(g.index+1) of \(g.count)", g.footer.x, g.footer.y + 5, max(0, (g.skip?.x ?? g.next.x) - g.footer.x - 8),
            size: 12, ink: .muted)
        func state(_ control: Control) -> UIControls.State {
            let value = self.id(for: control, prefix: id)
            return focused == value ? .focused : (hovered == value ? .hovered : .normal)
        }
        if let skip = g.skip {
            UIControls.button(
                "Skip", in: skip, variant: .ghost, state: state(.skip), action: .choose,
                value: self.id(for: .skip, prefix: id), into: &panel)
        }
        UIControls.button(
            g.index == g.count - 1 ? UIStrings.Action.done : UIStrings.Action.next, in: g.next, variant: .primary,
            state: state(.next), action: .choose, value: self.id(for: .next, prefix: id), into: &panel)
        for i in panel.hits.indices where panel.hits[i].accessibility.parentID == nil && panel.hits[i].value != groupID
        {
            panel.hits[i].accessibility.parentID = groupID
            panel.hits[i].accessibility.role = .button
        }
        UIFeedbackDrawing.append(
            panel, dy: g.tooltipY, opacity: g.tooltipOpacity, interactive: open && !g.exiting, clip: bounds, into: &list
        )
        // Arrow is a 10px square rotated45deg (225deg when above). The half
        // beneath the panel is occluded; emit its visible triangular half.
        let center = g.tooltip.x + g.arrowX + 5
        let edge = g.above ? g.tooltip.y + g.tooltip.height + g.tooltipY : g.tooltip.y + g.tooltipY
        let apex = edge + (g.above ? 8.0710678119 : -8.0710678119)
        let half = 7.0710678119
        list.commands.append(
            .triangle(center - half, edge, center, apex, center + half, edge, Ink.panel.opacity(g.tooltipOpacity)))
        list.commands.append(.line(center - half, edge, center, apex, 1, .line.opacity(g.tooltipOpacity)))
        list.commands.append(.line(center, apex, center + half, edge, 1, .line.opacity(g.tooltipOpacity)))
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: first, to: bounds, into: &list)
    }
    private func drawSpotlight<L: ControlDrawing>(_ hole: Rect, in bounds: Rect, opacity: Double, into list: inout L) {
        let ink = Ink(0, 0, 0, 0.45 * opacity)
        let left = bounds.x
        let right = bounds.x + bounds.width
        let top = bounds.y
        let bottom = bounds.y + bounds.height
        func fill(_ box: Rect) {
            let clipped = box.clipped(to: bounds)
            if clipped.width > 0, clipped.height > 0 { list.commands.append(.fill(clipped, ink)) }
        }
        // Four nonoverlapping bands reproduce the clipped 9999px box-shadow.
        fill(Rect(left, top, bounds.width, max(0, min(bottom, hole.y) - top)))
        fill(Rect(left, max(top, hole.y + hole.height), bounds.width, max(0, bottom - max(top, hole.y + hole.height))))
        let y = max(top, hole.y)
        let height = max(0, min(bottom, hole.y + hole.height) - y)
        fill(Rect(left, y, max(0, min(right, hole.x) - left), height))
        fill(Rect(max(left, hole.x + hole.width), y, max(0, right - max(left, hole.x + hole.width)), height))
        // Circular corner cutouts, in half-pixel bands. These fill only the
        // rounded-hole corners, never the spotlight or a second shadow layer.
        let radius = min(8, hole.width / 2, hole.height / 2)
        guard radius > 0 else { return }
        let count = max(1, Int(ceil(radius * 2)))
        let pitch = radius / Double(count)
        for row in 0..<count {
            let offset = (Double(row) + 0.5) * pitch
            let dy = radius - offset
            let inset = radius - sqrt(max(0, radius * radius - dy * dy))
            for x in [hole.x, hole.x + hole.width - inset] {
                fill(Rect(x, hole.y + Double(row) * pitch, inset, pitch))
                fill(Rect(x, hole.y + hole.height - Double(row + 1) * pitch, inset, pitch))
            }
        }
    }
}
