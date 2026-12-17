import Foundation

public enum UILaneDrawing {
    public struct Stroke: Sendable { public let points: [UIChartVertex], ink: Ink, width: Double, dashed: Bool }
    /// Six-point quadratic samples preserve the source6pt rounded elbows using
    /// existing portable line commands; no app renderer/SVG dependency exists.
    public static func strokes<Node: UILaneNode>(
        _ row: UILaneRow<Node>, height: Double, laneWidth: Double = 14, nodeY: Double? = nil, cap: Int = Int.max,
        palette: [Ink] = UILanes.palette, highlight: Set<Int>? = nil
    ) -> [Stroke] {
        let colors = palette.isEmpty ? UILanes.palette : palette
        let m = min(height, max(0, nodeY ?? height / 2))
        let count = colors.count
        let x: (Int) -> Double = { 4 + laneWidth / 2 + Double(min($0, cap)) * laneWidth }
        var result: [Stroke] = []
        var seen = Set<String>()
        func quadratic(_ a: UIChartVertex, _ control: UIChartVertex, _ b: UIChartVertex) -> [UIChartVertex] {
            (1...6).map { i in
                let t = Double(i) / 6
                let u = 1 - t
                return UIChartVertex(
                    u * u * a.x + 2 * u * t * control.x + t * t * b.x, u * u * a.y + 2 * u * t * control.y + t * t * b.y
                )
            }
        }
        for edge in row.edges {
            let a = x(edge.fromLane)
            let b = x(edge.toLane)
            let sign = b > a ? 1.0 : (b < a ? -1 : 0)
            let radius = min(6, abs(b - a), m)
            let folded = edge.fromLane >= cap && edge.toLane >= cap
            var points: [UIChartVertex] = []
            if edge.half == .full {
                points = [.init(a, 0), .init(a, height)]
            } else if edge.kind == .missing {
                let dy = edge.half == .bottom ? 1.0 : -1
                points = [
                    .init(a, m),
                    .init(edge.firstParent ? a : a + laneWidth * 0.7, m + dy * m * (edge.firstParent ? 0.76 : 0.64)),
                ]
            } else if edge.half == .top {
                if a == b {
                    points = [.init(a, 0), .init(b, m)]
                } else {
                    let bend = UIChartVertex(a, m - radius)
                    points = [.init(a, 0), bend]
                    points.append(contentsOf: quadratic(bend, .init(a, m), .init(a + sign * radius, m)))
                    points.append(.init(b, m))
                }
            } else if a == b {
                points = [.init(a, m), .init(a, height)]
            } else {
                let bend = UIChartVertex(b - sign * radius, m)
                points = [.init(a, m), bend]
                points.append(contentsOf: quadratic(bend, .init(b, m), .init(b, m + radius)))
                points.append(.init(b, height))
            }
            let key =
                String(folded ? -1 : edge.color) + "|"
                + points.map { String($0.x) + "," + String($0.y) }.joined(separator: ";")
            guard seen.insert(key).inserted else { continue }
            let lit = highlight != nil && edge.firstParent && edge.parent >= 0 && highlight!.contains(edge.child)
            let alpha = highlight != nil && !lit ? 0.22 : (edge.kind == .missing ? 0.6 : 1)
            let color = folded ? Ink.muted : colors[(edge.color % count + count) % count]
            result.append(
                .init(
                    points: points, ink: color.opacity(alpha), width: lit ? 2.5 : 2,
                    dashed: folded || edge.kind == .missing))
        }
        return result
    }
    public static func gutter<Node: UILaneNode, L: ControlDrawing>(
        _ row: UILaneRow<Node>, in rect: Rect, laneWidth: Double = 14, nodeY: Double? = nil, cap: Int = Int.max,
        palette: [Ink] = UILanes.palette, highlight: Set<Int>? = nil, emphasis: Bool = false, into list: inout L
    ) {
        for stroke in strokes(
            row, height: rect.height, laneWidth: laneWidth, nodeY: nodeY, cap: cap, palette: palette,
            highlight: highlight)
        {
            var phase = 0.0
            for i in 1..<stroke.points.count {
                let a = stroke.points[i - 1]
                let b = stroke.points[i]
                let dx = b.x - a.x
                let dy = b.y - a.y
                let length = hypot(dx, dy)
                if !stroke.dashed {
                    list.commands.append(
                        .line(rect.x + a.x, rect.y + a.y, rect.x + b.x, rect.y + b.y, stroke.width, stroke.ink))
                    continue
                }
                guard length > 0 else { continue }
                var distance = 0.0
                while distance < length {
                    let at = (phase + distance).truncatingRemainder(dividingBy: 5)
                    let run = min(length - distance, at < 2 ? 2 - at : 5 - at)
                    if at < 2 {
                        let t = distance / length
                        let u = (distance + run) / length
                        list.commands.append(
                            .line(
                                rect.x + a.x + dx * t, rect.y + a.y + dy * t, rect.x + a.x + dx * u,
                                rect.y + a.y + dy * u, stroke.width, stroke.ink))
                    }
                    distance += max(0.00001, run)
                }
                phase = (phase + length).truncatingRemainder(dividingBy: 5)
            }
        }
        let colors = palette.isEmpty ? UILanes.palette : palette
        let count = colors.count
        let m = min(rect.height, max(0, nodeY ?? rect.height / 2))
        let x = rect.x + 4 + laneWidth / 2 + Double(min(row.lane, cap)) * laneWidth
        let y = rect.y + m
        let dim = highlight != nil && !highlight!.contains(row.index)
        let ink = (row.lane >= cap ? .muted : colors[(row.color % count + count) % count]).opacity(dim ? 0.35 : 1)
        if emphasis {
            list.commands.append(.arc(Rect(x - 7.5, y - 7.5, 15, 15), 0, .pi * 2, 1.5, .accent.opacity(dim ? 0.35 : 1)))
        }
        if row.parents.count > 1 {
            list.commands.append(.ellipse(Rect(x - 3.5, y - 3.5, 7, 7), .panel))
            list.commands.append(.arc(Rect(x - 3.5, y - 3.5, 7, 7), 0, .pi * 2, 2, ink))
        } else {
            let radius = emphasis ? 5.0 : 4.0
            list.commands.append(.ellipse(Rect(x - radius, y - radius, radius * 2, radius * 2), ink))
            list.commands.append(.arc(Rect(x - radius, y - radius, radius * 2, radius * 2), 0, .pi * 2, 1.5, .panel))
        }
    }
}

extension UILaneGraph {
    /// Only viewport rows emit pixels; overscan plus active keep emit metadata.
    /// Append a row hit before its child controls, so a child button/link never
    /// activates its surrounding row. Consumer row drawing remains generic.
    public func draw<L: ControlDrawing>(
        id: String = "lanes", label: String = "Graph", in bounds: Rect, nodeY: Double? = nil, focused: Bool? = nil,
        emphasis: ((UILaneRow<Node>) -> Bool)? = nil, rowLabel: ((UILaneRow<Node>) -> String)? = nil,
        header: ((Rect, inout L) -> Void)? = nil, renderRow: (UILaneRow<Node>, RowState, Rect, inout L) -> Void,
        into list: inout L
    ) {
        let viewport = Rect(bounds.x, bounds.y + headerHeight, bounds.width, max(0, bounds.height - headerHeight))
        let hasFocus = focused ?? self.focused
        let group = ControlRegion<L.Action>(
            bounds, .choose, id,
            accessibility: .init(
                label: label, role: .group, only: true, setSize: layout.rows.count + (headerHeight > 0 ? 1 : 0)))
        list.hits.append(group)
        if header != nil, headerHeight > 0 {
            let hit = ControlRegion<L.Action>(
                Rect(bounds.x, bounds.y, bounds.width, headerHeight), .choose, id + ".header",
                accessibility: .init(
                    label: "Column headings", parentID: id, role: .row, only: true, positionInSet: 1,
                    setSize: layout.rows.count + 1))
            list.hits.append(hit)
        }
        list.commands.append(.clip(viewport))
        for index in renderedIndices() {
            let row = layout.rows[index]
            guard let rect = rowRect(index, in: bounds) else { continue }
            let clipped = rect.clipped(to: viewport)
            let isVisible = clipped.width > 0 && clipped.height > 0
            let state = rowState(index)
            let value = id + ".row." + row.node.id
            let hit = ControlRegion<L.Action>(
                isVisible ? clipped : Rect(viewport.x, viewport.y, 0, 0), .choose, value,
                accessibility: .init(
                    label: rowLabel?(row) ?? row.node.id, parentID: id, role: .row, checked: state.selected,
                    enabled: true, only: !isVisible, positionInSet: index + 1 + (headerHeight > 0 ? 1 : 0),
                    setSize: layout.rows.count + (headerHeight > 0 ? 1 : 0), hidden: false), keyboardID: id + ".rows")
            list.hits.append(hit)
            guard isVisible else { continue }
            list.commands.append(.clip(rect))
            let commandStart = list.commands.count
            let hitStart = list.hits.count
            if state.selected {
                list.commands.append(.fill(rect, .selected))
            } else if hover == index {
                list.commands.append(.fill(rect, .raised))
            }
            if state.active, hasFocus { list.commands.append(.roundedStroke(rect.inset(1), 0, 2, .accent)) }
            let gutter = Rect(rect.x, rect.y, gutterWidth, rect.height)
            let content = Rect(rect.x + gutterWidth, rect.y, max(0, rect.width - gutterWidth), rect.height)
            var center = nodeY
            if center == nil, automaticRows { center = 16 }
            UILaneDrawing.gutter(
                row, in: gutter, laneWidth: laneWidth, nodeY: center, cap: maxLanes, palette: layout.palette,
                highlight: highlight, emphasis: emphasis?(row) ?? false, into: &list)
            renderRow(row, state, content, &list)
            for i in hitStart..<list.hits.count where list.hits[i].accessibility.parentID == nil {
                list.hits[i].accessibility.parentID = value
            }
            if state.opacity < 1 {
                var part = DrawingList<L.Action>(width: rect.width, height: rect.height)
                part.commands = Array(list.commands.dropFirst(commandStart))
                part.hits = Array(list.hits.dropFirst(hitStart))
                list.commands.removeSubrange(commandStart..<list.commands.count)
                list.hits.removeSubrange(hitStart..<list.hits.count)
                UIFeedbackDrawing.append(part, opacity: state.opacity, clip: viewport, into: &list)
            } else {
                UIFeedbackText.clipHits(from: hitStart, to: viewport, into: &list)
            }
            list.commands.append(.unclip)
        }
        list.commands.append(.unclip)
        if let header, headerHeight > 0 {
            list.commands.append(.clip(Rect(bounds.x, bounds.y, bounds.width, headerHeight)))
            header(
                Rect(bounds.x - horizontalOffset, bounds.y, max(bounds.width, contentMinimumWidth), headerHeight), &list
            )
            list.commands.append(.unclip)
        }
    }
}
