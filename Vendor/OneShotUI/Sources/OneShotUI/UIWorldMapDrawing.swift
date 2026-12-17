import Foundation

extension UIWorldMap {
    public mutating func prepare(width: Double, viewportWidth: Double? = nil, coarse: Bool = false) {
        let vw = viewportWidth ?? width
        guard width.isFinite, width >= 0, vw.isFinite, vw >= 0 else { return }
        if let p = prepared, p.width == width, p.viewportWidth == vw, p.coarse == coarse { return }
        let stacked = vw < 768
        let controlHeight = coarse ? 36.0 : 30
        let rowHeight = coarse ? 36.0 : 28
        let mapWidth = stacked ? width : max(0, width - 250)
        let mapHeight = mapWidth * world.height / world.width
        let order = Dictionary(
            world.countries.enumerated().map { ($0.element.name, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let selected = currentMetric
        let rank = data.compactMap { entry -> (String, Double)? in entry.value[metric].map { (entry.key, $0) } }.sorted
        { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            let ai = order[a.0] ?? Int.max
            let bi = order[b.0] ?? Int.max
            return ai == bi ? a.0 < b.0 : ai < bi
        }.prefix(top)
        let first = rank.first?.1 ?? 1
        let denominator = first == 0 ? 1 : first
        let ranked = rank.map {
            Ranked(
                country: $0.0, name: names[$0.0] ?? $0.0, valueText: (selected.short ?? selected.format).string($0.1),
                value: $0.1, fraction: $0.1 / denominator)
        }
        var tips: [String: String] = [:]
        var widths: [String: Double] = [:]
        for c in world.countries {
            tips[c.interactionID] = data[c.name]?[metric].map { selected.format.string($0) } ?? UIStrings.Status.noData
            widths["country." + c.interactionID] =
                max(UIFeedbackText.width(c.name, size: 12), UIFeedbackText.width(tips[c.interactionID]!, size: 12)) + 16
        }
        for i in hubs.indices {
            widths["hub.\(i)"] =
                max(UIFeedbackText.width(hubs[i].name, size: 12), UIFeedbackText.width("Regional hub", size: 12)) + 16
        }
        let legendHeight = mapWidth < 260 ? 40.0 : 18.0
        let headerLines = UIFeedbackText.lines(
            "Top countries · " + selected.label + (coarse ? " · tap to spotlight" : ""), width: stacked ? width : 230,
            size: 12)
        let headerHeight = Double(max(1, headerLines.count)) * 19.2 + 8
        let listHeight = headerHeight + Double(ranked.count) * rowHeight
        let maxBody =
            stacked ? mapHeight + 8 + legendHeight + 20 + listHeight : max(mapHeight + 8 + legendHeight, listHeight)
        prepared = Prepared(
            width: width, viewportWidth: vw, controlHeight: controlHeight, rowHeight: rowHeight,
            height: controlHeight + 12 + maxBody, mapWidth: mapWidth, mapHeight: mapHeight, listHeight: listHeight,
            legendHeight: legendHeight, headerHeight: headerHeight, maximumValue: Self.maximum(data, metric),
            stacked: stacked, coarse: coarse,
            metricWidths: metrics.map { UIFeedbackText.width($0.label, size: 12) + 24 }, ranked: ranked, tooltips: tips,
            rowTexts: ranked.map { $0.valueText },
            rowValueWidths: ranked.map { min(70, max(46, UIFeedbackText.width($0.valueText, size: 11))) },
            headerLines: headerLines, tooltipWidths: widths)
        recordGeometryPreparation()
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard let p = prepared, bounds.width == p.width,
            bounds.isFinite
        else { return nil }
        let controlsWidth = min(bounds.width, p.metricWidths.reduce(0, +))
        let controls = Rect(bounds.x + bounds.width - controlsWidth, bounds.y, controlsWidth, p.controlHeight)
        var x = controls.x
        let metricRects = p.metricWidths.map { w -> Rect in
            let part = p.metricWidths.reduce(0, +) > 0 ? w * controlsWidth / p.metricWidths.reduce(0, +) : 0
            defer { x += part }
            return Rect(x, controls.y, part, controls.height)
        }
        let map = Rect(bounds.x, bounds.y + p.controlHeight + 12, p.mapWidth, p.mapHeight)
        let legend = Rect(map.x, map.y + map.height + 8, map.width, p.legendHeight)
        let side = Rect(
            p.stacked ? bounds.x : map.x + map.width + 20, p.stacked ? legend.y + legend.height + 20 : map.y,
            p.stacked ? bounds.width : 230, p.listHeight)
        let rows = p.ranked.indices.map {
            Rect(side.x, side.y + p.headerHeight + Double($0) * p.rowHeight, side.width, p.rowHeight)
        }
        return Layout(
            bounds: Rect(bounds.x, bounds.y, bounds.width, p.height), controls: controls, map: map, legend: legend,
            list: side, metrics: metricRects, rows: rows, stacked: p.stacked, scale: p.mapWidth / world.width)
    }
    public func draw<L: ControlDrawing>(
        id: String = "worldmap", in bounds: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let p = prepared, let g = layout(in: bounds), g.scale > 0 else { return }
        let first = list.hits.count
        list.commands.append(.clip(g.bounds))
        list.commands.append(.rounded(g.controls, 6, .raised))
        for (i, m) in metrics.enumerated() {
            let r = g.metrics[i]
            let value = self.id(for: .metric(m.key), id: id)
            let active = metric == m.key
            if active { list.commands.append(.rounded(r.inset(2), 4, .panel)) }
            list.commands.append(.centerText(r, m.label, 12, active ? .text : .muted, false))
            if focused == value { list.commands.append(.roundedStroke(r.inset(1), 5, 2, .accent)) }
            let hit = ControlRegion<L.Action>(
                r, .choose, value,
                accessibility: .init(label: m.label, parentID: id + ".metrics", role: .radio, checked: active),
                keyboardID: value)
            list.hits.append(hit)
        }
        let metricGroup = ControlRegion<L.Action>(
            g.controls, .choose, id + ".metrics",
            accessibility: .init(label: "Map metric", role: .radioGroup, only: true))
        list.hits.append(metricGroup)
        func point(_ p: UIChartVertex) -> UIChartVertex { .init(g.map.x + p.x * g.scale, g.map.y + p.y * g.scale) }
        func path(_ c: Country, _ i: Int, outlined: Bool = false) {
            let alpha = outlined ? 1 : opacity(country: i)
            let mesh = c.geometry.strip.map(point)
            let hasData = data[c.name]?[metric] != nil
            if !mesh.isEmpty {
                list.commands.append(.triangleStrip(mesh, (hasData ? Ink.line : Ink.raised).opacity(alpha)))
                if hasData {
                    list.commands.append(
                        .triangleStrip(
                            mesh,
                            .accent.opacity(
                                (outlined ? Self.band(data[c.name]?[metric], maxValue: p.maximumValue) : fills[i].value)
                                    * alpha)))
                }
            }
            let border = (outlined ? c.geometry.highlightBorderStrip : c.geometry.borderStrip).map(point)
            if !border.isEmpty {
                list.commands.append(.triangleStrip(border, (outlined ? Ink.text : Ink.panel).opacity(alpha)))
            }
        }
        for (i, c) in world.countries.enumerated() {
            path(c, i)
            let b = c.geometry.bounds
            let r = Rect(g.map.x + b.x * g.scale, g.map.y + b.y * g.scale, b.width * g.scale, b.height * g.scale)
            let value = self.id(for: .country(c.interactionID), id: id)
            let hit = ControlRegion<L.Action>(
                r, .choose, value,
                accessibility: .init(
                    label: c.name + ": " + (p.tooltips[c.interactionID] ?? UIStrings.Status.noData),
                    parentID: id + ".map", role: .button, only: true), keyboardID: value)
            list.hits.append(hit)
        }
        if let selected = hoveredCountryIdentity,
            let i = world.countries.firstIndex(where: { $0.interactionID == selected })
        {
            path(world.countries[i], i, outlined: true)
        }
        // The map is a single pointer surface: host coordinate hit-testing uses
        // exact cached country winding, never overlapping bounding-box targets.
        let surface = ControlRegion<L.Action>(
            g.map, .choose, id + ".map",
            accessibility: .init(
                label: "World map by " + currentMetric.label.lowercased(),
                help: "Hover or tap a country or regional hub", role: .group))
        list.hits.append(surface)
        for (i, hub) in hubs.enumerated() {
            let x = g.map.x + hub.x * g.scale
            let y = g.map.y + hub.y * g.scale
            let r = 2.6 * g.scale
            if !reducedMotion, visible {
                let delay = Double(i) * 0.27
                let t = pulseTime - delay
                if t >= 0 {
                    let progress = t.truncatingRemainder(dividingBy: 2.2) / 2.2
                    let pose = UIFeedbackCurve.easeOut.value(progress)
                    let radius = 9.6 * g.scale * (0.31 + 0.69 * pose)
                    list.commands.append(
                        .arc(
                            Rect(x - radius, y - radius, radius * 2, radius * 2), 0, Double.pi * 2, 1.5 * g.scale,
                            .syntaxNumber.opacity(0.9 * (1 - pose))))
                }
            }
            list.commands.append(.ellipse(Rect(x - r, y - r, r * 2, r * 2), .syntaxNumber))
            list.commands.append(.arc(Rect(x - r, y - r, r * 2, r * 2), 0, Double.pi * 2, g.scale, .panel))
            let h = ControlRegion<L.Action>(
                Rect(x - 7 * g.scale, y - 7 * g.scale, 14 * g.scale, 14 * g.scale), .choose,
                self.id(for: .hub(i), id: id),
                accessibility: .init(label: hub.name + ": Regional hub", role: .button, only: true))
            list.hits.append(h)
        }
        list.text("Low", g.legend.x, g.legend.y, 24, size: 11, ink: .muted)
        for (i, band) in [0.12, 0.28, 0.46, 0.66, 0.88].enumerated() {
            let r = Rect(g.legend.x + 27 + Double(i) * 24, g.legend.y + 4, 22, 8)
            list.commands.append(.rounded(r, 2, .line))
            list.commands.append(.rounded(r, 2, .accent.opacity(band)))
        }
        let wrap = p.legendHeight > 18
        let highX = g.legend.x + (g.legend.width < 180 ? 0 : 151)
        let highY = g.legend.y + (g.legend.width < 180 ? 22 : 0)
        let noX = wrap ? g.legend.x : g.legend.x + 188
        let noY = g.legend.y + (wrap ? 22 : 0)
        list.text("High", highX, highY, 26, size: 11, ink: .muted)
        let noDataX = wrap && g.legend.width < 180 ? noX + 42 : noX
        list.commands.append(.rounded(Rect(noDataX, noY + 4, 8, 8), 2, .raised))
        list.text(
            UIStrings.Status.noData, noDataX + 12, noY, max(0, g.legend.x + g.legend.width - noDataX - 12), size: 11,
            ink: .muted)
        for (i, line) in p.headerLines.enumerated() {
            list.text(line, g.list.x, g.list.y + Double(i) * 19.2, g.list.width, size: 12, ink: .muted)
        }
        for (i, row) in p.ranked.enumerated() {
            let r = g.rows[i]
            let country = world.countries.first { $0.name == row.country }
            let value = country.map { self.id(for: .row($0.interactionID), id: id) } ?? id + ".row.missing.\(i)"
            if spotlightCountry == row.country || hovered == value { list.commands.append(.rounded(r, 6, .raised)) }
            if focused == value { list.commands.append(.roundedStroke(r.inset(1), 6, 2, .accent)) }
            let textWidth = p.rowValueWidths[i]
            let bar = Rect(r.x + r.width - textWidth - 8 - 44, r.y + (r.height - 5) / 2, 44, 5)
            list.text(row.name, r.x + 6, r.y + (r.height - 19.2) / 2, max(0, bar.x - r.x - 14), size: 12)
            list.commands.append(.rounded(bar, 2, .raised))
            list.commands.append(
                .rounded(
                    Rect(bar.x, bar.y, max(0, min(1, row.fraction)) * bar.width * barProgress(row: i), bar.height), 2,
                    .accent))
            list.commands.append(
                .rightText(
                    Rect(r.x + r.width - textWidth - 6, r.y + (r.height - 17.6) / 2, textWidth, 18), row.valueText, 11,
                    .muted, true))
            let hit = ControlRegion<L.Action>(
                r, .choose, value,
                accessibility: .init(
                    label: row.name + ": " + row.valueText, role: .button, pressed: spotlightCountry == row.country,
                    controlsID: country.map { self.id(for: .country($0.interactionID), id: id) }), keyboardID: value)
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: first, to: g.bounds, into: &list)
    }
    /// Draw after the host's card clips have ended, using its readable viewport.
    public func drawTooltip<L: ControlDrawing>(in bounds: Rect, viewport: Rect, into list: inout L) {
        guard let p = prepared, layout(in: bounds) != nil, viewport.width > 0, viewport.height > 0,
            viewport.isFinite
        else { return }
        if let tooltip = lastTooltip, tooltipMotion.value > 0 {
            let title: String
            let detail: String
            let key: String
            switch tooltip {
            case .country(let n):
                guard let c = world.countries.first(where: { $0.interactionID == n }) else { return }
                title = c.name
                detail = p.tooltips[n] ?? UIStrings.Status.noData
                key = "country." + n
            case .hub(let i):
                guard hubs.indices.contains(i) else { return }
                title = hubs[i].name
                detail = "Regional hub"
                key = "hub.\(i)"
            default: return
            }
            let w = min(max(0, viewport.width - 16), max(80, p.tooltipWidths[key] ?? 160))
            let right = tooltipPoint.x + 14 + w <= viewport.x + viewport.width - 8
            let x = min(
                viewport.x + viewport.width - w - 8,
                max(viewport.x + 8, right ? tooltipPoint.x + 14 : tooltipPoint.x - 14 - w))
            let y = min(
                viewport.y + viewport.height - 54, max(viewport.y + 8, tooltipPoint.y - (tooltipTouch ? 76 : 44)))
            let r = Rect(x, y, w, 46)
            let alpha = tooltipMotion.value
            list.commands.append(.rounded(r, 6, .panel.opacity(alpha)))
            list.commands.append(.roundedStroke(r, 6, 1, .line.opacity(alpha)))
            list.commands.append(
                .styledText(
                    Rect(x + 8, y + 5, max(0, w - 16), 18),
                    [StyledTextRun(title, .text.opacity(alpha), style: TextStyle(bold: true))], 12, false))
            list.text(detail, x + 8, y + 23, max(0, w - 16), size: 12, ink: .muted.opacity(alpha))
        }
    }
}
