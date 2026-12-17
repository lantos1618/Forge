import Foundation

extension UITagsOverTime {
    /// Dispatch the prefix-stripped control ID; hover and keyboard use their dedicated APIs.
    @discardableResult public mutating func action(_ value: String, at now: Double, coarse: Bool = false) -> Effect {
        if value.hasPrefix("view."), let next = View(rawValue: String(value.dropFirst(5))) {
            setView(next, at: now)
        } else if value == "day.light" {
            setBusy(false, at: now)
        } else if value == "day.busy" {
            setBusy(true, at: now)
        } else if value == "lanes" {
            setLanes(!lanes, at: now)
        } else if value == "group" {
            setByHour(!byHour, at: now)
        } else if value == "undo" {
            return undo()
        } else if value.hasPrefix("edit.") {
            return edit(String(value.dropFirst(5)))
        } else if value.hasPrefix("delete.") {
            return delete(String(value.dropFirst(7)))
        } else if value.hasPrefix("chart.tag.") {
            let tag = String(value.dropFirst(10))
            if coarse && active != tag { activate(tag, via: .tap) } else { return select(tag) }
        } else if value.hasPrefix("inspect.tag.") {
            activate(String(value.dropFirst(12)), via: .tap)
        } else if value.hasPrefix("tag.") {
            let tag = String(value.dropFirst(4))
            if view == .ribbon { activate(tag, via: .tap) } else { return select(tag) }
        }
        return .none
    }
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, coarse: Bool = false, into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let initialHits = list.hits.count
        let g = geometry(in: rect)
        let columns = max(1, Int(rect.width / 94))
        let tabW = rect.width / Double(columns)
        let tabRows = ceil(Double(View.allCases.count) / Double(columns))
        list.commands.append(.clip(rect))
        UIControls.toggle(
            "Lanes", on: lanes, in: Rect(rect.x, rect.y, min(110, rect.width), 36),
            state: view.isChart ? .normal : .disabled, value: id + ".lanes", into: &list)
        let controlX = rect.x + max(0, rect.width - min(200, max(0, rect.width - 118)))
        let controlWidth = min(200, max(0, rect.width - 118))
        for (i, label) in ["Light day", "Busy day"].enumerated() {
            let r = Rect(controlX + Double(i) * controlWidth / 2, rect.y, controlWidth / 2, 36)
            let value = id + (i == 0 ? ".day.light" : ".day.busy")
            UIControls.button(
                label, in: r, variant: busy == (i == 1) ? .primary : .secondary,
                state: focused == value ? .focused : .normal, action: .choose, value: value, into: &list)
        }
        for (i, v) in View.allCases.enumerated() {
            let r = Rect(rect.x + Double(i % columns) * tabW, rect.y + 44 + Double(i / columns) * 34, tabW, 32)
            let value = id + ".view." + v.rawValue
            list.commands.append(.rounded(r, 5, v == view ? .raised : .panel))
            list.commands.append(.centerText(r, v.label, 11, v == view ? .text : .muted, false))
            if v == view {
                list.commands.append(
                    .line(r.x + 6, r.y + r.height - 1, r.x + r.width - 6, r.y + r.height - 1, 2, .accent))
            }
            let hit = ControlRegion<L.Action>(
                r, .choose, value,
                accessibility: .init(
                    label: v.label, parentID: id + ".views", help: "Left and Right switch views; Home and End jump.",
                    role: .tab, checked: v == view))
            list.hits.append(hit)
            if focused == value { list.commands.append(.roundedStroke(r.inset(1), 5, 1.5, .accent)) }
        }
        let descY = rect.y + 44 + tabRows * 34 + 8
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, rect.x, descY + Double(i) * 16, rect.width, size: 11, ink: .muted)
        }
        if view == .auto {
            let value = UISliderValue(widthPercent, range: 35...100)
            let r = Rect(rect.x, g.chart.y - 46, min(320, rect.width), 36)
            let track = UISliderLayout(in: Rect(r.x + 60, r.y, max(0, r.width - 100), 36))
            list.text("Width", r.x, r.y + 9, min(52, r.width), size: 12)
            list.commands.append(.rounded(track.track, 3, .line))
            list.commands.append(.ellipse(Rect(track.x(for: value.fraction) - 8, r.y + 10, 16, 16), .text))
            list.commands.append(.rightText(r, "\(Int(widthPercent))%", 11, .muted, false))
            let hit = ControlRegion<L.Action>(
                r, .choose, id + ".width", accessibility: .init(label: "Width, \(Int(widthPercent)) percent"),
                keyboardID: "slider:" + id + ".width", slider: value)
            list.hits.append(hit)
        }
        if view == .journal {
            UIControls.toggle(
                "Group by hour", on: byHour, in: Rect(rect.x, g.chart.y - 36, min(180, rect.width), 32),
                value: id + ".group", into: &list)
        }
        var contentBottom = g.chart.y
        if view == .ribbon {
            drawRibbon(
                id: id + ".ribbon", in: Rect(rect.x, g.chart.y, rect.width, ribbonHeight(width: rect.width)),
                compact: false, focused: focused, coarse: coarse, into: &list)
            let widget = Rect(rect.x, g.chart.y + ribbonHeight(width: rect.width) + 12, min(320, rect.width), 112)
            list.commands.append(.roundedStroke(widget, 8, 1, .line))
            list.text(UIStrings.Action.today, widget.x + 12, widget.y + 8, max(0, widget.width - 24), size: 12)
            list.commands.append(
                .rightText(
                    Rect(widget.x + 12, widget.y + 8, max(0, widget.width - 24), 20), "Compact, for widgets", 10,
                    .muted, false))
            drawRibbon(
                id: id + ".ribbon.compact", in: Rect(widget.x + 12, widget.y + 34, max(0, widget.width - 24), 70),
                compact: true, focused: focused, coarse: coarse, into: &list)
            contentBottom = widget.y + widget.height
        } else {
            drawChart(id: id, in: rect, geometry: g, focused: focused, coarse: coarse, into: &list)
            if view == .journal {
                drawJournal(id: id, in: g.journal, rows: g.journalRows, focused: focused, coarse: coarse, into: &list)
                contentBottom = max(g.chart.y + g.chart.height, g.journal.y + g.journal.height)
            } else {
                if lanes { drawLanes(id: id, geometry: g, focused: focused, coarse: coarse, into: &list) }
                contentBottom = lanes ? g.lanes.y + g.lanes.height : g.chart.y + g.chart.height
                for item in legendItems(width: rect.width) {
                    list.text(
                        item.kind.glyph + " " + item.kind.label, rect.x + item.x, contentBottom + 10 + item.y,
                        item.width, size: 11, ink: .muted)
                }
                contentBottom += 10 + legendHeight(width: rect.width)
            }
        }
        list.text(announcement, rect.x, contentBottom + 6, rect.width, size: 11, ink: .muted)
        if let deleted = lastDeleted {
            let t = day.tags.first { $0.id == deleted }
            list.text(
                "Deleted " + (t?.label ?? "tag"), rect.x, contentBottom + 27, max(0, rect.width - 76), size: 11,
                ink: .muted)
            UIControls.button(
                UIStrings.Action.undo,
                in: Rect(rect.x + max(0, rect.width - 66), contentBottom + 22, min(66, rect.width), 28),
                action: .choose, value: id + ".undo", into: &list)
        }
        let noteTop = contentBottom + 58
        let noteWidth = rect.width < 640 ? rect.width : (rect.width - 16) / 2
        let texts = [("Works well", goodLines), ("Breaks down", breakLines)]
        var ny = noteTop
        for (i, item) in texts.enumerated() {
            let nx = rect.width < 640 ? rect.x : rect.x + Double(i) * (noteWidth + 16)
            if rect.width >= 640 { ny = noteTop }
            list.text(item.0, nx, ny, noteWidth, size: 11, ink: i == 0 ? .success : .warning)
            for (j, line) in item.1.enumerated() {
                list.text(line, nx, ny + 20 + Double(j) * 16, noteWidth, size: 11, ink: .muted)
            }
            ny += Double(item.1.count) * 16 + 38
        }
        list.commands.append(.unclip)
        for i in initialHits..<list.hits.count {
            var r = list.hits[i].rect.clipped(to: rect)
            r.x = min(rect.x + rect.width, max(rect.x, r.x))
            r.y = min(rect.y + rect.height, max(rect.y, r.y))
            list.hits[i].rect = r
        }
    }
    private func kind(_ tag: UITimeTag) -> UITimeTagKind {
        kinds.first { $0.id == tag.kind } ?? .init(tag.kind, tag.label, "•", .muted)
    }
    private func group<L: ControlDrawing>(
        _ value: String, label: String, in rect: Rect, focused: String?, into list: inout L
    ) {
        let hit = ControlRegion<L.Action>(
            rect, .choose, value,
            accessibility: .init(
                label: label,
                help: "Arrow keys inspect values; up and down move between rows; Enter selects; Escape clears.",
                role: .group))
        list.hits.append(hit)
        if focused == value { list.commands.append(.roundedStroke(rect.inset(1), 5, 1.5, .accent)) }
    }
    private func mark<L: ControlDrawing>(
        _ tags: [UITimeTag], in box: Rect, id: String, coarse: Bool, highlight: Bool = true, into list: inout L
    ) {
        guard let first = tags.first else { return }
        let selected = tags.contains { $0.id == active }
        let k = kind(first)
        let halo = tags.compactMap { glyphMotion.frame("mark." + $0.id)?.halo }.max() ?? (selected ? 1 : 0)
        if highlight && halo > 0 { list.commands.append(.roundedStroke(box.inset(-2), 5, 2, k.ink.opacity(halo))) }
        let target =
            coarse
            ? Rect(
                box.x + (box.width - max(36, box.width)) / 2, box.y + (box.height - max(36, box.height)) / 2,
                max(36, box.width), max(36, box.height)) : box
        list.hits.append(
            ControlRegion(
                target, .choose, id + ".tag." + first.id,
                accessibility: .init(label: tags.map(describe).joined(separator: ". "), hidden: true)))
    }
    private func glyph<L: ControlDrawing>(
        _ tag: UITimeTag, x: Double, y: Double, more: Int = 0, size: Double = 20, opacity: Double = 1,
        scale: Double = 1, halo: Double? = nil, into list: inout L
    ) {
        let size = size * scale
        let k = kind(tag)
        let box = Rect(x - size / 2, y - size / 2, size, size)
        let lit = active == tag.id
        list.commands.append(.ellipse(box, .panel.opacity(opacity)))
        list.commands.append(.arc(box, 0, 2 * Double.pi, 1.5, k.ink.opacity(opacity)))
        list.commands.append(
            .centerText(
                Rect(box.x, box.y + 2, box.width, box.height), k.glyph, size * 0.52, .text.opacity(opacity), false))
        let halo = halo ?? (lit ? 1 : 0)
        if halo > 0 { list.commands.append(.arc(box.inset(-3), 0, 2 * Double.pi, 2, k.ink.opacity(0.35 * halo))) }
        if more > 0 {
            let b = Rect(box.x + size - 4, y - 7, UITimeTags.chipWidth(more), 14)
            list.commands.append(.rounded(b, 7, .text))
            list.commands.append(.centerText(b, "+\(more)", 10, .onPrimary, false))
        }
    }
    private func drawChart<L: ControlDrawing>(
        id: String, in rect: Rect, geometry g: Geometry, focused: String?, coarse: Bool, into list: inout L
    ) {
        let plot = g.plot
        let domain = plotDomain
        let shown = shownPoints()
        let fade = annotationOpacity()
        func x(_ t: Double) -> Double { plot.x + UITimeTags.x(t, start: day.start, end: day.end, width: plot.width) }
        func y(_ value: Double) -> Double { plot.y + (1 - domain.fraction(value)) * plot.height }
        func lineY(_ t: Double) -> Double {
            let f = min(Double(shown.count - 1), max(0, (t - day.start) / 60))
            let i = Int(f)
            let j = min(i + 1, shown.count - 1)
            return y(shown[i] + (shown[j] - shown[i]) * (f - Double(i)))
        }
        let seriesText =
            crosshair.map { time(day.points[$0].time) + ": Points " + String(day.points[$0].value) }
            ?? "511 points from " + time(day.start) + " to " + time(day.end)
        group(id + ".series", label: "Points. " + seriesText, in: g.chart, focused: focused, into: &list)
        for tick in domain.ticks {
            let py = y(tick)
            list.commands.append(.line(plot.x, py, plot.x + plot.width, py, 0.5, .line))
            list.commands.append(
                .rightText(
                    Rect(g.chart.x, py - 7, max(0, plot.x - g.chart.x - 8), 16), String(format: "%.0f", tick), 10,
                    .muted, false))
        }
        let tickStep = (UITimeTags.steps.first { $0 >= 510 / Double(max(1, Int(plot.width / 64))) } ?? 1440) * 60
        let first = day.dayStart + ceil((day.start - day.dayStart) / tickStep) * tickStep
        if plot.width > 0 {
            var lastLabelRight = -Double.infinity
            for tick in stride(from: first, through: day.end, by: tickStep) {
                let px = x(tick)
                list.commands.append(.line(px, plot.y, px, plot.y + plot.height, 0.5, .line))
                let label = Rect(
                    min(max(plot.x, px - 28), max(plot.x, plot.x + plot.width - 56)),
                    g.chart.y + (view == .journal ? 250 : 220) - 20, min(56, plot.width), 18)
                // Edge clamping can bring otherwise-spaced tick labels together.
                // Keep the grid, and omit labels that would collide.
                if label.x >= lastLabelRight + 6 {
                    list.commands.append(.centerText(label, time(tick), 10, .muted, false))
                    lastLabelRight = label.x + label.width
                }
            }
        }
        for span in g.annotation.spans {
            let k = kind(span)
            let box = Rect(x(span.at), plot.y, max(1, x(span.end!) - x(span.at)), plot.height)
            list.commands.append(.fill(box, k.ink.opacity((active == span.id ? 0.24 : 0.1) * fade)))
            list.commands.append(.fill(Rect(box.x, box.y, box.width, 3), k.ink.opacity(fade)))
            mark(
                [span], in: Rect(box.x, box.y - 5, max(8, box.width), 12), id: id + ".chart", coarse: coarse,
                highlight: false, into: &list)
        }
        if plot.width > 0, plot.height > 0, shown.count > 1 {
            let vertices = day.points.enumerated().flatMap { i, p in
                [UIChartVertex(x(p.time), y(shown[i])), UIChartVertex(x(p.time), y(0))]
            }
            list.commands.append(.triangleStrip(vertices, .syntaxString.opacity(0.18)))
            for i in 1..<shown.count {
                list.commands.append(
                    .line(
                        x(day.points[i - 1].time), y(shown[i - 1]), x(day.points[i].time), y(shown[i]), 2, .syntaxString
                    ))
            }
        }
        func tagY(_ t: Double) -> Double {
            let f = min(Double(day.points.count - 1), max(0, (t - day.start) / 60))
            let i = Int(f)
            let j = min(i + 1, day.points.count - 1)
            let v = day.points[i].value + (day.points[j].value - day.points[i].value) * (f - Double(i))
            return y(v)
        }
        let chosen = active.flatMap { id in annotationTags().first { $0.id == id } }
        let tagsLabel = chosen.map(describe) ?? "Tags, \(annotationTags().count) annotations"
        group(id + ".tags", label: tagsLabel, in: g.chart, focused: focused, into: &list)
        for p in g.annotation.points {
            let tag = p.tag
            let k = kind(tag)
            var px = plot.x + p.x
            var py: Double
            switch g.annotation.style {
            case .pins: py = max(g.chart.y + 10, tagY(tag.at) - 17 - Double(p.row) * 23)
            case .rug, .rollup: py = g.chart.y + (view == .journal ? 250 : 220) + 15.5 + Double(p.row) * 23
            case .flags: py = plot.y - 22
            default: py = tagY(tag.at)
            }
            let presentation = glyphMotion.frame("chart." + tag.id)
            if let presentation {
                px = rect.x + presentation.x
                py = rect.y + presentation.y
            }
            if g.annotation.style == .flags {
                let top = plot.y - (p.flag ? 4 : 10)
                var dy = top
                while dy < plot.y + plot.height {
                    list.commands.append(
                        .line(
                            px, dy, px, min(dy + 3, plot.y + plot.height), active == tag.id ? 2 : 1,
                            k.ink.opacity(fade * 0.7)))
                    dy += 6
                }
                let box = Rect(
                    px - 1, py, min(max(10, Double(tag.label.count) * 6.5 + 14), max(0, plot.x + plot.width - px)), 18)
                if p.flag {
                    list.commands.append(.rounded(box, 3, k.ink.opacity(fade * 0.18)))
                    list.text(tag.label, box.x + 4, box.y + 2, max(0, box.width - 8), size: 11)
                }
                mark([tag], in: box, id: id + ".chart", coarse: coarse, highlight: false, into: &list)
            } else if g.annotation.style == .dots {
                let r = 5 * (presentation?.scale ?? (active == tag.id ? 1.5 : 1))
                list.commands.append(.ellipse(Rect(px - r, py - r, r * 2, r * 2), k.ink.opacity(fade)))
                mark(
                    [tag], in: Rect(px - 5, py - 5, 10, 10), id: id + ".chart", coarse: coarse, highlight: false,
                    into: &list)
            } else if !p.hidden && g.annotation.style != .rollup {
                if g.annotation.style == .pins {
                    list.commands.append(.line(px, lineY(tag.at), px, py + 10, 1, k.ink.opacity(fade * 0.5)))
                }
                glyph(
                    tag, x: px, y: py, more: p.more.count, opacity: fade, scale: presentation?.scale ?? 1,
                    halo: presentation?.halo, into: &list)
                let represented = [tag] + p.more.compactMap { a in day.tags.first { $0.id == a } }
                mark(
                    represented,
                    in: Rect(px - 10, py - 10, 20 + (p.more.isEmpty ? 0 : UITimeTags.chipWidth(p.more.count) - 4), 20),
                    id: id + ".chart", coarse: coarse, highlight: false, into: &list)
            }
        }
        for b in g.annotation.bins {
            guard let t = day.tags.first(where: { $0.id == b.ids.first }) else { continue }
            let k = kind(t)
            let bw = min(max(0, b.width - 2), UITimeTags.chipWidth(b.ids.count) + 16)
            let box = Rect(plot.x + b.x - bw / 2, g.chart.y + 220 + 6 + Double(b.row) * 23, bw, 18)
            let lit = b.ids.contains(active ?? "")
            if lit {
                list.commands.append(
                    .fill(Rect(x(b.from), plot.y, max(1, x(b.to) - x(b.from)), plot.height), .line.opacity(0.5)))
            }
            list.commands.append(.rounded(box, 9, k.ink.opacity((lit ? 0.34 : 0.18) * fade)))
            list.commands.append(
                .centerText(box, (b.kind == "*" ? "+" : k.glyph) + " \(b.ids.count)", 11, .text.opacity(fade), false))
            mark(
                b.ids.compactMap { a in day.tags.first { $0.id == a } }, in: box, id: id + ".chart", coarse: coarse,
                highlight: false, into: &list)
        }
        if let i = crosshair, day.points.indices.contains(i) {
            let p = day.points[i]
            let px = x(p.time)
            list.commands.append(.line(px, plot.y, px, plot.y + plot.height, 1, .muted))
            list.commands.append(.ellipse(Rect(px - 4, y(p.value) - 4, 8, 8), .syntaxString))
            tip(seriesText, in: Rect(plot.x, plot.y, plot.width, plot.height), into: &list)
        }
        if let tag = chosen {
            let placed = g.annotation.points.first { $0.tag.id == tag.id }
            let host = placed.flatMap { p in p.hidden ? g.annotation.points.first { $0.more.contains(tag.id) } : p }
            let bin = g.annotation.bins.first { $0.ids.contains(tag.id) }
            if let host {
                let px = plot.x + host.x
                let py = tagY(host.tag.at)
                let ink = kind(tag).ink
                if g.annotation.style == .rug || g.annotation.style == .rollup {
                    let anchor = plot.x + (bin?.x ?? host.x)
                    var dy = py
                    while dy < g.chart.y + (view == .journal ? 250 : 220) - 18 {
                        list.commands.append(
                            .line(
                                anchor, dy, anchor, min(dy + 2, g.chart.y + (view == .journal ? 250 : 220) - 18), 1,
                                .muted))
                        dy += 5
                    }
                }
                list.commands.append(.ellipse(Rect(px - 4.5, py - 4.5, 9, 9), ink))
                list.commands.append(.arc(Rect(px - 4.5, py - 4.5, 9, 9), 0, 2 * Double.pi, 2, .panel))
            }
            let extra = bin.map { ", \($0.ids.count) tags, " + time($0.from) + " to " + time($0.to) } ?? ""
            tip(describe(tag) + extra, in: Rect(plot.x, plot.y, plot.width, plot.height), into: &list)
        }
    }
    private func drawLanes<L: ControlDrawing>(
        id: String, geometry g: Geometry, focused: String?, coarse: Bool, into list: inout L
    ) {
        let chosen = active.flatMap { a in day.tags.first { $0.id == a } }
        group(
            id + ".lanes.plot", label: "Lanes. " + (chosen.map(describe) ?? "Tags by kind, 09:00 to 17:30"),
            in: g.lanes, focused: focused, into: &list)
        for (i, k) in laneKinds().enumerated() {
            let cy = g.lanes.y + Double(i) * 26 + 15
            let track = Rect(g.plot.x, cy - 11, g.plot.width, 22)
            list.text(
                k.glyph + " " + k.label, g.lanes.x, cy - 7, max(0, g.plot.x - g.lanes.x - 8),
                size: g.lanes.width < 480 ? 10 : 11, ink: .muted)
            list.commands.append(.rounded(track, 11, .raised.opacity(0.65)))
            if g.laneRows[i].isEmpty {
                list.text("None", track.x + 10, cy - 7, max(0, track.width - 20), size: 11, ink: .muted)
            }
            for m in g.laneRows[i] {
                let t = m.tags[0]
                let px = g.plot.x + m.x
                let box: Rect
                if t.end != nil {
                    box = Rect(px, cy - 5, m.width, 10)
                    list.commands.append(.rounded(box, 5, k.ink.opacity(active == t.id ? 0.85 : 0.6)))
                } else if m.tags.count > 1 {
                    box = Rect(px - m.width / 2, cy - 8, m.width, 16)
                    list.commands.append(.rounded(box, 8, .panel))
                    list.commands.append(.roundedStroke(box, 8, 1.5, k.ink))
                    list.commands.append(.centerText(box, "\(m.tags.count)", 10, .text, false))
                } else {
                    box = Rect(px - 5, cy - 5, 10, 10)
                    list.commands.append(.ellipse(box, k.ink))
                }
                mark(m.tags, in: box, id: m.tags.count > 1 ? id + ".inspect" : id, coarse: coarse, into: &list)
            }
        }
        if let active, let m = g.laneRows.flatMap({ $0 }).first(where: { $0.tags.contains { $0.id == active } }) {
            tip(markDescription(m.tags), in: g.lanes, into: &list)
        }
    }
    private func drawRibbon<L: ControlDrawing>(
        id: String, in rect: Rect, compact: Bool, focused: String?, coarse: Bool, into list: inout L
    ) {
        let size = compact ? 14.0 : 18.0
        let stack = compact ? 1 : 2
        let pinHeight = Double(stack) * (size + 6) + 4
        let strip = compact ? 16.0 : 28.0
        let barY = rect.y + pinHeight + strip + 12
        let pins = ribbonPins(compact: compact, width: rect.width)
        let states = ribbonStates(compact: compact, width: rect.width)
        let selected = (day.tags + day.states).first { $0.id == active }
        group(
            id,
            label: "Posture over the day" + (compact ? ", compact" : "") + ". "
                + (selected.map(describe) ?? "09:00 to 17:30"), in: rect, focused: focused, into: &list)
        for p in pins.points where !p.hidden {
            let presentation = glyphMotion.offset((compact ? "compact." : "ribbon.") + p.tag.id)
            let py = rect.y + pinHeight - size / 2 - 4 - Double(p.row) * (size + 6) + (presentation?.y ?? 0)
            let px = rect.x + p.x + (presentation?.x ?? 0)
            glyph(
                p.tag, x: px, y: py, more: p.more.count, size: size, scale: presentation?.scale ?? 1,
                halo: presentation?.halo, into: &list)
            list.commands.append(.line(px, py + size / 2, px, rect.y + pinHeight, 1, .line))
            mark(
                [p.tag] + p.more.compactMap { a in day.tags.first { $0.id == a } },
                in: Rect(px - size / 2, py - size / 2, size, size), id: id.components(separatedBy: ".ribbon")[0],
                coarse: coarse, into: &list)
        }
        for state in states {
            let t = state.tags.max { ($0.end ?? $0.at) - $0.at < ($1.end ?? $1.at) - $1.at }!
            let box = Rect(rect.x + state.x, rect.y + pinHeight, state.width, strip)
            let ink = kind(t).ink
            list.commands.append(.fill(box, ink))
            if state.mixed {
                list.commands.append(.clip(box))
                var dx = box.x - box.height
                while dx < box.x + box.width {
                    list.commands.append(.line(dx, box.y + box.height, dx + box.height, box.y, 3, .panel.opacity(0.35)))
                    dx += 6
                }
                list.commands.append(.unclip)
            }
            mark(state.tags, in: box, id: id.components(separatedBy: ".ribbon")[0], coarse: coarse, into: &list)
        }
        if !compact {
            for tag in day.tags where tag.kind == "lunch" {
                let x = rect.x + UITimeTags.x(tag.at, start: day.start, end: day.end, width: rect.width)
                let w = max(6, (tag.end! - tag.at) / (day.end - day.start) * rect.width)
                let box = Rect(x, barY, w, 8)
                list.commands.append(.rounded(box, 4, kind(tag).ink))
                mark([tag], in: box, id: id.components(separatedBy: ".ribbon")[0], coarse: coarse, into: &list)
            }
        }
        let axisY = compact ? rect.y + pinHeight + strip + 2 : barY + 12
        for h in [9, 11, 13, 15, 17] {
            let px =
                rect.x
                + UITimeTags.x(day.dayStart + Double(h) * 3600, start: day.start, end: day.end, width: rect.width)
            list.commands.append(
                .centerText(
                    Rect(
                        min(max(rect.x, px - 24), max(rect.x, rect.x + rect.width - 48)), axisY, min(48, rect.width), 16
                    ), time(day.dayStart + Double(h) * 3600), 9, .muted, false))
        }
        if !compact {
            var x = rect.x
            var y = axisY + 24
            for k in kinds where ["posture", "slouching", "moving", "lying"].contains(k.id) {
                let minutes = day.states.filter { $0.kind == k.id }.reduce(0) {
                    $0 + Int((($1.end ?? $1.at) - $1.at) / 60)
                }
                let label = k.label + " \(minutes) min"
                let w = Double(label.count) * 5.5 + 14
                if x > rect.x && x + w > rect.x + rect.width {
                    x = rect.x
                    y += 18
                }
                list.text(label, x, y, min(w, rect.width), size: 10, ink: k.ink)
                x += w + 10
            }
        }
        if let selected {
            let members =
                states.first(where: { $0.tags.contains { $0.id == selected.id } })?.tags ?? pins.points.first(where: {
                    $0.tag.id == selected.id || $0.more.contains(selected.id)
                }).map { p in [p.tag] + p.more.compactMap { a in day.tags.first { $0.id == a } } } ?? [selected]
            tip(markDescription(members), in: rect, into: &list)
        }
    }
    private func drawJournal<L: ControlDrawing>(
        id: String, in rect: Rect, rows: [JournalRow], focused: String?, coarse: Bool, into list: inout L
    ) {
        group(
            id + ".journal",
            label: "Today's journal. "
                + (active.flatMap { a in journalTags.first { $0.id == a } }.map(describe) ?? "\(journalTags.count) tags"),
            in: rect, focused: focused, into: &list)
        list.commands.append(.clip(rect))
        let keep = active ?? journalTags.first?.id
        for row in rows where row.y + row.height > journalScroll && row.y < journalScroll + rect.height {
            let y = rect.y + row.y - journalScroll
            guard let t = row.tag else {
                list.text(time(row.hour!), rect.x + 8, y + 8, max(0, rect.width - 16), size: 11, ink: .muted)
                continue
            }
            let r = Rect(rect.x, y, rect.width, row.height)
            let lit = active == t.id
            let highlight = glyphMotion.frame("mark." + t.id)?.halo ?? (lit ? 1 : 0)
            if highlight > 0 { list.commands.append(.rounded(r, 6, .raised.opacity(highlight))) }
            list.text(time(t.at), r.x + 6, y + 9, min(66, max(0, r.width - 12)), size: 11, ink: .muted)
            glyph(t, x: r.x + 78, y: y + 18, size: 18, halo: 0, into: &list)
            let contentX = r.x + 94
            let contentWidth = max(0, r.width - 158)
            list.text(
                t.label + (t.end.map { " · \(Int(($0-t.at)/60)) min" } ?? ""), contentX, y + 2, contentWidth, size: 11)
            list.text(t.detail, contentX, y + 18, contentWidth, size: 10, ink: .muted)
            mark([t], in: Rect(r.x, r.y, max(0, r.width - 60), r.height), id: id, coarse: coarse, into: &list)
            for (i, icon) in ["✎", "×"].enumerated() {
                let box = Rect(
                    r.x + max(0, r.width - (coarse ? 66 : 58)) + Double(i) * (coarse ? 32 : 28), y + 4,
                    coarse ? 32 : 26, coarse ? 32 : 28)
                let value = id + (i == 0 ? ".edit." : ".delete.") + t.id
                list.commands.append(.centerText(box, icon, 15, i == 0 ? .muted : .danger, false))
                let catchRect = coarse ? Rect(box.x + (box.width - 44) / 2, box.y + (box.height - 44) / 2, 44, 44) : box
                list.hits.append(
                    ControlRegion(
                        catchRect.clipped(to: rect), .choose, value,
                        accessibility: .init(
                            label: (i == 0 ? "Edit " : "Delete ") + describe(t), role: .button, hidden: t.id != keep)))
            }
        }
        if journalTags.isEmpty {
            list.text("Nothing logged yet", rect.x + 8, rect.y + 20, max(0, rect.width - 16), size: 12, ink: .muted)
        }
        list.commands.append(.unclip)
    }
    private func tip<L: ControlDrawing>(_ text: String, in rect: Rect, into list: inout L) {
        let lines = tooltipLines(text, width: rect.width)
        let w = min(280, max(0, rect.width))
        let h = Double(lines.count) * 16 + 12
        let box = Rect(rect.x, rect.y + max(0, rect.height - h), w, h)
        list.commands.append(.rounded(box, 6, .raised))
        list.commands.append(.roundedStroke(box, 6, 1, .line))
        for (i, line) in lines.enumerated() {
            list.text(line, box.x + 8, box.y + 6 + Double(i) * 16, max(0, box.width - 16), size: 11)
        }
    }
}
