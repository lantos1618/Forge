import CoreText
import Foundation

extension UIGlobe {
    public mutating func prepare(width: Double, viewportWidth: Double? = nil, coarse: Bool = false) {
        let vw = viewportWidth ?? width
        guard width.isFinite, width >= 0, vw.isFinite, vw >= 0 else { return }
        if let p = prepared, p.width == width, p.viewportWidth == vw, p.coarse == coarse { return }
        let stacked = vw < 768
        let globeWidth = stacked ? width : max(0, width - 250)
        let globeHeight = min(height, max(0, vw - 32))
        let controlHeight = coarse ? 36.0 : 30
        let rowHeight = 36.0
        let labels = routes.map { hubs[$0.from].name + " → " + hubs[$0.to].name }
        let latencies = routes.map { $0.ms.map { UIWorldMap.Format.number().string($0) + " ms" } ?? "" }
        let listWidth = stacked ? width : 230
        // Drawing uses mono=true. Measure that same face once and reserve
        // rounding slack so suffixes survive right-aligned truncation.
        let latencyWidths = latencies.map { text -> Double in
            guard !text.isEmpty else { return 0 }
            let line = CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun(text, .muted)], size: 11, mono: true))
            return ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 2
        }
        let lines = labels.indices.map { i in
            UIFeedbackText.lines(
                labels[i], width: max(1, listWidth - 16 - 8 - 8 - (latencyWidths[i] > 0 ? latencyWidths[i] + 8 : 0)),
                size: 12)
        }
        let heights = lines.map { max(rowHeight, Double(max(1, $0.count)) * 19.2 + 16) }
        let headerLines = UIFeedbackText.lines(
            "Live routes" + (coarse ? " · drag the globe sideways to spin it" : ""), width: listWidth, size: 12)
        let headerHeight = Double(max(1, headerLines.count)) * 19.2 + 8
        let listHeight = headerHeight + heights.reduce(0, +) + Double(max(0, routes.count - 1)) * 2
        let bodyHeight = stacked ? globeHeight + 20 + listHeight : max(globeHeight, listHeight)
        let toggleWidth =
            max(UIFeedbackText.width("Auto-rotate on", size: 12), UIFeedbackText.width("Auto-rotate off", size: 12))
            + 24
        prepared = Prepared(
            width: width, viewportWidth: vw, height: controlHeight + 12 + bodyHeight, globeWidth: globeWidth,
            globeHeight: globeHeight, controlHeight: controlHeight, rowHeight: rowHeight, listHeight: listHeight,
            toggleWidth: toggleWidth, headerHeight: headerHeight, stacked: stacked, coarse: coarse, labels: labels,
            latencies: latencies, labelLines: lines, rowHeights: heights, latencyWidths: latencyWidths,
            headerLines: headerLines)
        recordGeometryPreparation()
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard let p = prepared, bounds.width == p.width,
            bounds.isFinite
        else { return nil }
        let bodyY = bounds.y + p.controlHeight + 12
        let bodyHeight = p.stacked ? p.globeHeight : max(p.globeHeight, p.listHeight)
        let globe = Rect(
            bounds.x, bodyY + (p.stacked ? 0 : (bodyHeight - p.globeHeight) / 2), p.globeWidth, p.globeHeight)
        let side = Rect(
            p.stacked ? bounds.x : bounds.x + p.globeWidth + 20,
            p.stacked ? globe.y + globe.height + 20 : bodyY + (bodyHeight - p.listHeight) / 2,
            p.stacked ? bounds.width : 230, p.listHeight)
        var y = side.y + p.headerHeight
        let rows = p.rowHeights.map { h -> Rect in
            defer { y += h + 2 }
            return Rect(side.x, y, side.width, h)
        }
        return Layout(
            bounds: Rect(bounds.x, bounds.y, bounds.width, p.height),
            toggle: Rect(
                bounds.x + max(0, bounds.width - p.toggleWidth), bounds.y, min(bounds.width, p.toggleWidth),
                p.controlHeight), globe: globe, list: side, rows: rows, stacked: p.stacked)
    }
    public func draw<L: ControlDrawing>(
        id: String = "globe", in bounds: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let p = prepared, let g = layout(in: bounds), g.radius > 0 else { return }
        let first = list.hits.count
        let pose = entrance
        let scale = pose.scale
        let alpha = pose.opacity
        list.commands.append(.clip(g.bounds))
        UIControls.button(
            autoRotate ? "Auto-rotate on" : "Auto-rotate off", in: g.toggle,
            state: focused == id + ".auto" ? .focused : hovered == id + ".auto" ? .hovered : .normal, action: .choose,
            value: id + ".auto", into: &list)
        if let i = list.hits.indices.last {
            list.hits[i].accessibility.role = .toggleButton
            list.hits[i].accessibility.pressed = autoRotate
            list.hits[i].keyboardID = id + ".auto"
        }
        func projected(_ v: UIGeographyProjection.Vector) -> UIGeographyProjection.Vector {
            let q = projection(v, in: g)
            return .init(g.center.x + (q.x - g.center.x) * scale, g.center.y + (q.y - g.center.y) * scale, q.z)
        }
        let r = g.radius * scale
        let disc = Rect(g.center.x - r, g.center.y - r, r * 2, r * 2)
        list.commands.append(.clip(g.globe))
        list.commands.append(.clipRounded(disc, r))
        list.commands.append(
            .radialGradient(
                disc, .init(0.325, 0.325), 0.05, .init(0.5, 0.5), 0.5,
                [.init(0, .panel.opacity(alpha)), .init(1, .line.opacity(alpha))]))
        list.commands.append(.unclip)
        list.commands.append(.arc(disc, 0, Double.pi * 2, scale, .muted.opacity(0.35 * alpha)))
        let marks = landMarks(in: g).map {
            UIBatchMark(
                g.center.x + ($0.x - g.center.x) * scale, g.center.y + ($0.y - g.center.y) * scale, $0.size * scale,
                opacity: $0.opacity)
        }
        list.commands.append(.marks(marks, .square, .text.opacity(alpha)))
        for (i, route) in routes.enumerated() {
            let points = arcs[i].map(projected)
            let on = highlightedRoute == nil || highlightedRoute == i
            let isHighlighted = highlightedRoute == i
            let color = route.color
            func stroke(_ start: Int, _ end: Int, _ width: Double, _ opacity: Double) {
                guard start < end else { return }
                var prior: UIGeographyProjection.Vector?
                for k in max(0, start)...min(48, end) {
                    let q = points[k]
                    if q.z < -0.05 {
                        prior = nil
                        continue
                    }
                    if let a = prior {
                        list.commands.append(.line(a.x, a.y, q.x, q.y, width * scale, color.opacity(opacity * alpha)))
                    }
                    prior = q
                }
            }
            stroke(0, 48, isHighlighted ? 2.4 : 1.4, on ? 0.35 : 0.08)
            let t = reducedMotion ? 1 : heads[i]
            let head = min(1, t)
            let tail = reducedMotion ? 0 : max(0, t - 0.35)
            if head > tail {
                stroke(Int(floor(tail * 48)), Int(floor(head * 48)), isHighlighted ? 3 : 2, on ? 0.95 : 0.2)
                let q = points[Int(floor(head * 48))]
                if q.z > -0.05 && t < 1 {
                    list.commands.append(
                        .ellipse(
                            Rect(q.x - 2.6 * scale, q.y - 2.6 * scale, 5.2 * scale, 5.2 * scale), color.opacity(alpha)))
                }
            }
        }
        for (i, hub) in hubs.enumerated() {
            guard hub.longitude.isFinite, hub.latitude.isFinite else { continue }
            let q = projected(hubVectors[i])
            guard q.z >= 0 else { continue }
            if !reducedMotion {
                let phase = (animationTime + Double(i) * 0.3).truncatingRemainder(dividingBy: 2) / 2
                let radius = (3 + phase * 10) * scale
                list.commands.append(
                    .arc(
                        Rect(q.x - radius, q.y - radius, radius * 2, radius * 2), 0, Double.pi * 2, 1.2 * scale,
                        .syntaxNumber.opacity((1 - phase) * 0.7 * q.z * alpha)))
            }
            list.commands.append(
                .ellipse(Rect(q.x - 3 * scale, q.y - 3 * scale, 6 * scale, 6 * scale), .syntaxNumber.opacity(alpha)))
            if q.z > 0.35 {
                list.text(
                    hub.name, q.x + 7 * scale, q.y - 7 * scale, max(0, g.globe.x + g.globe.width - q.x - 7 * scale),
                    size: 11 * scale, ink: .text.opacity(min(1, (q.z - 0.35) * 3) * alpha))
            }
        }
        list.commands.append(.unclip)
        let surface = ControlRegion<L.Action>(
            g.globe, .choose, id + ".surface",
            accessibility: .init(
                label: "Rotating globe with routes between cities",
                help: "Drag to spin; sideways drags on touch preserve vertical scrolling", role: .group),
            keyboardID: id + ".surface")
        list.hits.append(surface)
        for (i, line) in p.headerLines.enumerated() {
            list.text(line, g.list.x, g.list.y + Double(i) * 19.2, g.list.width, size: 12, ink: .muted)
        }
        for (i, route) in routes.enumerated() {
            let row = g.rows[i]
            let value = id + ".route.\(i)"
            if highlightedRoute == i || hovered == value { list.commands.append(.rounded(row, 6, .raised)) }
            if focused == value { list.commands.append(.roundedStroke(row.inset(1), 6, 2, .accent)) }
            list.commands.append(.ellipse(Rect(row.x + 8, row.y + (row.height - 8) / 2, 8, 8), route.color))
            let latencyWidth = p.latencyWidths[i]
            let labelWidth = max(0, row.width - 32 - (latencyWidth > 0 ? latencyWidth + 8 : 0))
            let textHeight = Double(p.labelLines[i].count) * 19.2
            for (j, line) in p.labelLines[i].enumerated() {
                list.text(
                    line, row.x + 24, row.y + (row.height - textHeight) / 2 + Double(j) * 19.2, labelWidth, size: 12)
            }
            if !p.latencies[i].isEmpty {
                list.commands.append(
                    .rightText(
                        Rect(row.x + row.width - latencyWidth - 8, row.y + (row.height - 17.6) / 2, latencyWidth, 18),
                        p.latencies[i], 11, .muted, true))
            }
            let hit = ControlRegion<L.Action>(
                row, .choose, value,
                accessibility: .init(
                    label: p.labels[i] + (p.latencies[i].isEmpty ? "" : ", " + p.latencies[i]), role: .button,
                    pressed: highlightedRoute == i, controlsID: id + ".surface"), keyboardID: value)
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: first, to: g.bounds, into: &list)
    }
}
