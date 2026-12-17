import CoreText
import Foundation

extension UIOrgChart {
    public mutating func prepare(width: Double, viewportWidth: Double? = nil, coarse: Bool = false) {
        let vw = viewportWidth ?? width
        guard width.isFinite, width >= 0, width <= 1_000_000, vw.isFinite, vw >= 0 else { return }
        if let p = prepared, p.width == width, p.viewportWidth == vw, p.coarse == coarse { return }
        var positions = Array(repeating: (x: 0.0, y: 20.0, shown: false), count: entries.count)
        var slot = 0.0
        func place(_ i: Int) {
            let children = closed.contains(entries[i].node.id) ? [] : entries[i].children
            let y = Double(entries[i].depth) * 110 + 20
            if children.isEmpty {
                positions[i] = (slot, y, true)
                slot += 192
            } else {
                for child in children { place(child) }
                positions[i] = ((positions[children.first!].x + positions[children.last!].x) / 2, y, true)
            }
        }
        if !entries.isEmpty { place(0) }
        for i in entries.indices where !positions[i].shown {
            if let parent = entries[i].parent { positions[i] = (positions[parent].x, positions[parent].y, false) }
        }
        let treeW = max(170, slot - 22)
        let contentWidth = max(0, width - 2)
        let scale = fit && contentWidth > 0 ? max(0.55, min(1, (contentWidth - 26) / treeW)) : 1
        let avail = (contentWidth - 2) / scale
        let innerW = max(treeW + 24, avail)
        let off = max(12, (avail - treeW) / 2)
        let maxY = positions.filter(\.shown).map(\.y).max() ?? 20
        let innerH = max(maxY + 84, (height - 2) / scale)
        let placements = entries.indices.map { i in
            Placement(
                id: entries[i].node.id, parentID: entries[i].parent.map { entries[$0].node.id }, x: positions[i].x,
                y: positions[i].y, shown: positions[i].shown)
        }
        var connectors: [Connector] = []
        for i in entries.indices where positions[i].shown {
            guard let parent = entries[i].parent else { continue }
            let px = positions[parent].x + off + 85
            let py = positions[parent].y + 54
            let cx = positions[i].x + off + 85
            let cy = positions[i].y
            let my = py + 28
            let s = cx == px ? 0.0 : (cx > px ? 1.0 : -1.0)
            var points = [UIChartVertex(px, py + 12)]
            if s == 0 {
                points.append(.init(px, cy))
            } else {
                points.append(.init(px, my - 8))
                func quadratic(_ a: UIChartVertex, _ b: UIChartVertex, _ c: UIChartVertex) {
                    for k in 1...8 {
                        let t = Double(k) / 8
                        let u = 1 - t
                        points.append(
                            .init(
                                u * u * a.x + 2 * u * t * b.x + t * t * c.x, u * u * a.y + 2 * u * t * b.y + t * t * c.y
                            ))
                    }
                }
                quadratic(.init(px, my - 8), .init(px, my), .init(px + s * 8, my))
                points.append(.init(cx - s * 8, my))
                quadratic(.init(cx - s * 8, my), .init(cx, my), .init(cx, my + 8))
                points.append(.init(cx, cy))
            }
            var lengths = [0.0]
            for k in 1..<points.count {
                lengths.append(lengths.last! + hypot(points[k].x - points[k - 1].x, points[k].y - points[k - 1].y))
            }
            connectors.append(
                Connector(child: entries[i].node.id, points: points, lengths: lengths, length: lengths.last!))
        }
        var widths = widthCache
        var fittedTexts = labelCache
        func measured(_ text: String, _ size: Double, _ bold: Bool = false, _ mono: Bool = false) -> Double {
            let key = "\(size)|\(bold)|\(mono)|" + text
            if let old = widths[key] { return old }
            let runs = [StyledTextRun(text, .text, style: bold ? TextStyle(bold: true) : nil)]
            let line = CTLineCreateWithAttributedString(TextTypography.attributed(runs, size: size, mono: mono))
            let result = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            widths[key] = result
            return result
        }
        func fitted(_ text: String, _ size: Double, _ bold: Bool) -> String {
            let key = "\(size)|\(bold)|" + text
            if let old = fittedTexts[key] { return old }
            let bounded = String(text.prefix(4096))
            if bounded == text, measured(bounded, size, bold) <= 104 {
                fittedTexts[key] = text
                return text
            }
            let chars = Array(bounded)
            var low = 0
            var high = chars.count
            while low < high {
                let mid = (low + high + 1) / 2
                if measured(String(chars.prefix(mid)) + "…", size, bold) <= 104 { low = mid } else { high = mid - 1 }
            }
            let result = String(chars.prefix(low)) + "…"
            fittedTexts[key] = result
            return result
        }
        let closedSet = closed
        let inks: [Ink] = [.accent, .success, .warning, .danger, .syntaxNumber, .muted]
        let labels = entries.map { entry -> Label in
            let node = entry.node
            let closed = closedSet.contains(node.id)
            let count = closed ? entry.descendants : entry.children.count
            let badge = (closed ? "+" : "") + Self.integer(count)
            let size = coarse ? 12.0 : 11
            let hash = node.name.unicodeScalars.reduce(0) { ($0 + Int(String($1).utf16.first ?? 0)) % 6 }
            let spoken =
                closed
                ? "+\(Self.integer(count)) hidden, expand \(node.name)’s team"
                : "\(Self.integer(count)) \(count==1 ? "report":"reports"), collapse \(node.name)’s team"
            return Label(
                name: fitted(node.name, 13, true), role: fitted(node.role, 11, false),
                initials: node.name.components(separatedBy: " ").prefix(2).compactMap(\.first).map(String.init).joined()
                    .uppercased(), avatar: inks[hash], badge: badge, badgeLabel: spoken,
                badgeWidth: max(coarse ? 32 : 22, measured(badge, size, true, true) + (coarse ? 16 : 12)),
                badgeTextWidth: measured(badge, size, true, true))
        }
        var dots: [UIBatchMark] = []
        let rows = max(0, Int(ceil(min(10_000, height) / 18)))
        let cols = max(0, Int(ceil(width / 18)))
        if rows > 0, cols > 0 {
            for row in 0..<rows {
                for col in 0..<min(cols, 65_536 / max(1, rows)) {
                    dots.append(.init(Double(col) * 18 + 9, Double(row) * 18 + 9, 2))
                }
            }
        }
        prepared = Prepared(
            width: width, viewportWidth: vw, controlHeight: coarse ? 36 : 30, scale: scale, treeWidth: treeW,
            innerWidth: innerW, innerHeight: innerH, offset: off, maxX: max(0, innerW * scale - contentWidth),
            maxY: max(0, innerH * scale - max(0, height - 2)),
            fitWidth: max(measured("Actual size", 12), measured("Fit to width", 12)) + 24,
            expandWidth: measured(UIStrings.Action.expandAll, 12) + 24, coarse: coarse, placements: placements,
            connectors: connectors, labels: labels, dots: dots)
        widthCache = widths
        labelCache = fittedTexts
        recordPreparation()
    }
    private static func integer(_ value: Int) -> String {
        let chars = Array(String(value))
        return chars.enumerated().reduce("") { result, item in
            result + (item.offset > 0 && (chars.count - item.offset) % 3 == 0 ? "," : "") + String(item.element)
        }
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard let p = prepared, bounds.width == p.width,
            bounds.isFinite, bounds.width >= 0,
            bounds.height >= 0
        else { return nil }
        let controls = Rect(bounds.x, bounds.y, bounds.width, p.controlHeight)
        let canvas = Rect(bounds.x, bounds.y + p.controlHeight + 8, bounds.width, height)
        let viewport = canvas.inset(1)
        let s = scaleMotion.value
        let origin = UIChartVertex(viewport.x - scrollX, viewport.y - scrollY)
        let expand = Rect(
            bounds.x + max(0, bounds.width - p.expandWidth), bounds.y, min(bounds.width, p.expandWidth), p.controlHeight
        )
        let fit =
            showsFitControl
            ? Rect(
                max(bounds.x, expand.x - 6 - p.fitWidth), bounds.y, min(p.fitWidth, max(0, expand.x - 6 - bounds.x)),
                p.controlHeight) : nil
        var nodes: [String: Rect] = [:]
        var badges: [String: Rect] = [:]
        for i in entries.indices {
            let t = p.placements[i]
            let pose = poses.indices.contains(i) ? poses[i] : Pose(x: t.x + p.offset, y: t.y, shown: t.shown)
            let rect = Rect(origin.x + pose.x.value * s, origin.y + pose.y.value * s, 170 * s, 54 * s)
            nodes[entries[i].node.id] = rect
            if !entries[i].children.isEmpty {
                let w = p.labels[i].badgeWidth * s
                let h = (p.coarse ? 32.0 : 22) * s
                badges[entries[i].node.id] = Rect(rect.x + (rect.width - w) / 2, rect.y + rect.height - h / 2, w, h)
            }
        }
        return Layout(
            bounds: Rect(bounds.x, bounds.y, bounds.width, p.controlHeight + 8 + height), controls: controls,
            canvas: canvas, viewport: viewport,
            content: Rect(origin.x, origin.y, p.innerWidth * p.scale, p.innerHeight * p.scale), fitButton: fit,
            expandAll: expand, nodes: nodes, badges: badges, scale: s, targetScale: p.scale)
    }
    public func navigationCandidates<A: UIControlAction>(
        _ hits: [ControlRegion<A>], in bounds: Rect, id: String = "orgchart"
    ) -> [ControlRegion<A>] {
        guard let g = layout(in: bounds) else { return hits }
        return hits.compactMap { hit in
            if hit.value == id + ".canvas" {
                var copy = hit
                copy.accessibility.only = true
                return copy
            }
            guard hit.value.hasPrefix(id + ".node.") else { return hit }
            let name = String(hit.value.dropFirst((id + ".node.").count))
            guard let i = index[name], prepared?.placements[i].shown == true, let rect = g.badges[name] else {
                return nil
            }
            var copy = hit
            copy.rect = rect
            copy.accessibility.only = false
            copy.accessibility.hidden = false
            return copy
        }
    }
}
