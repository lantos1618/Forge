import CoreText
import Foundation

extension UIDataFlow {
    struct Prepared: Sendable {
        var width, viewportWidth, canvasWidth, canvasHeight, modelWidth, modelHeight, scale, engineRadius: Double
        var tall, coarse: Bool
        var sourceRects, targetRects: [Rect], incoming, outgoing: [Route]
        var engine: UIChartVertex
        var labelWidths: [String: Double]
        var controlsHeight: Double
        var displayRevision: Int, sourceSubs, targetSubs: [String]
    }
    public struct Route: Sendable {
        /// 64 samples of a cubic, evenly spaced by arc length; model coordinates.
        public let points: [UIChartVertex]
        public let controlPoints: [UIChartVertex]
    }
    public struct Layout: Sendable {
        public let bounds, controls, speed, pause, diagram, canvas, engine: Rect
        public let sources, targets, stats: [Rect]
        public let tall: Bool, scale: Double
        public var height: Double { bounds.height }
    }
    public var preferredFrameInterval: Double { prepared?.coarse == true ? 1.0 / 30 : 1.0 / 60 }
    public var geometryRevision: Int { layoutRevision }
    public var metricRevision: Int { metricsRevision }
    public var contentSize: (width: Double, height: Double) {
        guard let p = prepared else { return (0, 0) }
        return (p.width, contentHeight(p))
    }
    public var incomingRoutes: [Route] { prepared?.incoming ?? [] }
    public var outgoingRoutes: [Route] { prepared?.outgoing ?? [] }
    public var maximumScroll: Double { prepared.map { max(0, $0.canvasWidth - $0.width) } ?? 0 }
    private func contentHeight(_ p: Prepared) -> Double {
        let count = shownP95 == nil ? 3 : 4
        let cols = p.viewportWidth >= 640 ? count : 2
        let rows = (count + cols - 1) / cols
        return p.controlsHeight + 12 + p.canvasHeight + 12 + Double(rows) * 68 + Double(rows - 1) * 12
    }
    /// Only changes to width/mode or authored data rebuild cubic lookups. Cached
    /// static label measurements survive scrolling, metrics and animation frames.
    public mutating func prepare(width: Double, viewportWidth: Double? = nil, coarse: Bool = false) {
        guard width.isFinite, width >= 0, (viewportWidth ?? width).isFinite else { return }
        let vw = max(0, viewportWidth ?? width)
        let tall = width > 0 && width < 560
        if var p = prepared, p.width == width, p.viewportWidth == vw, p.coarse == coarse {
            if p.displayRevision != metricsRevision {
                p.sourceSubs = sourceSubtitles()
                p.targetSubs = targetSubtitles()
                p.displayRevision = metricsRevision
                prepared = p
            }
            return
        }
        let modelWidth = tall ? 320.0 : 960
        let nh = 44.0
        let nw = tall ? 148.0 : 150
        let er = tall ? 46.0 : 62
        let sourceRows = ceil(Double(sources.count) / 2)
        let targetRows = ceil(Double(targets.count) / 2)
        let ex = modelWidth / 2
        let ey = tall ? 8 + sourceRows * 54 + 40 + er : 190
        let dTop = ey + er + 52
        let modelHeight = tall ? dTop + targetRows * 54 : 380
        let canvasWidth = tall ? min(420, width) : max(width, coarse ? 960 : 640)
        let scale = canvasWidth / modelWidth
        func columns(_ count: Int, _ i: Int, _ top: Double) -> Rect {
            let solo = i == count - 1 && count % 2 == 1
            return Rect(solo ? (modelWidth - nw) / 2 : 8 + Double(i % 2) * (nw + 8), top + Double(i / 2) * 54, nw, nh)
        }
        let sr = sources.indices.map { i in
            tall
                ? columns(sources.count, i, 8)
                : Rect(20, 34 + Double(i) * ((modelHeight - 68 - nh) / Double(max(1, sources.count - 1))), nw, nh)
        }
        let tr = targets.indices.map { i in
            tall
                ? columns(targets.count, i, dTop)
                : Rect(
                    modelWidth - 20 - nw,
                    70 + Double(i) * ((modelHeight - 140 - nh) / Double(max(1, targets.count - 1))), nw, nh
                )
        }
        func mid(_ count: Int, _ i: Int) -> Double { Double(i) - Double(count - 1) / 2 }
        let incoming = sr.enumerated().map { i, r -> Route in
            let x0 = tall ? r.x + nw / 2 : r.x + nw
            let y0 = tall ? r.y + nh : r.y + nh / 2
            let x1 = tall ? ex + mid(sources.count, i) * 12 : ex - er - 6
            let y1 = tall ? ey - er - 6 : ey + mid(sources.count, i) * 14
            return Self.route([
                .init(x0, y0), .init(tall ? x0 : x0 + 110, tall ? y0 + 40 : y0),
                .init(tall ? x1 : x1 - 110, tall ? y1 - 40 : y1), .init(x1, y1),
            ])
        }
        let outgoing = tr.enumerated().map { i, r -> Route in
            let x0 = tall ? ex + mid(targets.count, i) * 14 : ex + er + 6
            let y0 = tall ? ey + er + 6 : ey + mid(targets.count, i) * 16
            let x1 = tall ? r.x + nw / 2 : r.x
            let y1 = tall ? r.y : r.y + nh / 2
            return Self.route([
                .init(x0, y0), .init(tall ? x0 : x0 + 110, tall ? y0 + 30 : y0),
                .init(tall ? x1 : x1 - 110, tall ? y1 - 30 : y1), .init(x1, y1),
            ])
        }
        var widths = prepared?.labelWidths ?? [:]
        func measure(_ text: String, _ size: Double) {
            let key = String(size) + "|" + text
            if widths[key] == nil { widths[key] = UIFeedbackText.width(text, size: size) }
        }
        for node in sources { measure(node.label, tall ? 13 : 12) }
        for node in targets { measure(node.label, tall ? 13 : 12) }
        let engineKey = "b13.0|" + engine
        if widths[engineKey] == nil {
            let line = CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun(engine, .text, style: TextStyle(bold: true))], size: 13))
            widths[engineKey] = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        for text in stages { measure(text, tall ? 12.5 : 11) }
        measure("Speed", 12)
        measure("Pause", 12)
        measure("Resume", 12)
        prepared = Prepared(
            width: width, viewportWidth: vw, canvasWidth: canvasWidth, canvasHeight: modelHeight * scale,
            modelWidth: modelWidth,
            modelHeight: modelHeight, scale: scale, engineRadius: er, tall: tall, coarse: coarse, sourceRects: sr,
            targetRects: tr, incoming: incoming, outgoing: outgoing, engine: .init(ex, ey), labelWidths: widths,
            controlsHeight: coarse ? 36 : 30, displayRevision: metricsRevision, sourceSubs: sourceSubtitles(),
            targetSubs: targetSubtitles())
        layoutRevision += 1
        scrollOffset = min(max(0, canvasWidth - width), scrollOffset)
        if let focused { reveal(focused) }
    }
    private func sourceSubtitles() -> [String] {
        sources.map { String(format: "%.0f", Self.jsRound($0.rate * speed)) + " ev/s" }
    }
    private func targetSubtitles() -> [String] {
        targets.indices.map {
            Self.integerText(Double(snapshot.delivered.indices.contains($0) ? snapshot.delivered[$0] : 0))
                + " delivered"
        }
    }
    private static func route(_ c: [UIChartVertex]) -> Route {
        func point(_ t: Double) -> UIChartVertex {
            let a = 1 - t
            return .init(
                a * a * a * c[0].x + 3 * a * a * t * c[1].x + 3 * a * t * t * c[2].x + t * t * t * c[3].x,
                a * a * a * c[0].y + 3 * a * a * t * c[1].y + 3 * a * t * t * c[2].y + t * t * t * c[3].y)
        }
        var dense: [UIChartVertex] = []
        var lengths = [0.0]
        for i in 0...160 {
            let p = point(Double(i) / 160)
            if let previous = dense.last { lengths.append(lengths.last! + hypot(p.x - previous.x, p.y - previous.y)) }
            dense.append(p)
        }
        let length = lengths.last! > 0 ? lengths.last! : 1
        var output: [UIChartVertex] = []
        var k = 0
        for i in 0..<64 {
            let s = Double(i) / 63 * length
            while k < 159 && lengths[k + 1] < s { k += 1 }
            let divisor = lengths[k + 1] - lengths[k]
            let f = (s - lengths[k]) / (divisor == 0 ? 1 : divisor)
            output.append(
                .init(dense[k].x + (dense[k + 1].x - dense[k].x) * f, dense[k].y + (dense[k + 1].y - dense[k].y) * f))
        }
        return Route(points: output, controlPoints: c)
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard let p = prepared, p.width == bounds.width else { return nil }
        let pauseTitle = paused ? "Resume" : "Pause"
        let pauseWidth = (p.labelWidths["12.0|" + pauseTitle] ?? 48) + 24
        let sliderWidth = p.coarse ? 120.0 : 90
        let labelWidth = p.labelWidths["12.0|Speed"] ?? 36
        let pause = Rect(bounds.x + max(0, bounds.width - pauseWidth), bounds.y, pauseWidth, p.controlsHeight)
        let speed = Rect(pause.x - 8 - sliderWidth, bounds.y, sliderWidth, p.controlsHeight)
        let controls = Rect(
            speed.x - 8 - labelWidth, bounds.y, labelWidth + 16 + sliderWidth + pauseWidth, p.controlsHeight)
        let diagram = Rect(bounds.x, bounds.y + p.controlsHeight + 12, bounds.width, p.canvasHeight)
        let canvas = Rect(
            diagram.x + (p.tall ? max(0, (bounds.width - p.canvasWidth) / 2) : 0) - scrollOffset, diagram.y,
            p.canvasWidth, p.canvasHeight)
        func r(_ a: Rect) -> Rect {
            Rect(canvas.x + a.x * p.scale, canvas.y + a.y * p.scale, a.width * p.scale, a.height * p.scale)
        }
        let count = shownP95 == nil ? 3 : 4
        let cols = p.viewportWidth >= 640 ? count : 2
        let tileWidth = max(0, (bounds.width - Double(cols - 1) * 12) / Double(cols))
        let top = diagram.y + diagram.height + 12
        return Layout(
            bounds: Rect(bounds.x, bounds.y, bounds.width, contentHeight(p)), controls: controls, speed: speed,
            pause: pause, diagram: diagram, canvas: canvas,
            engine: r(
                Rect(p.engine.x - p.engineRadius, p.engine.y - p.engineRadius, p.engineRadius * 2, p.engineRadius * 2)),
            sources: p.sourceRects.map(r), targets: p.targetRects.map(r),
            stats: (0..<count).map { i in
                Rect(bounds.x + Double(i % cols) * (tileWidth + 12), top + Double(i / cols) * 80, tileWidth, 68)
            }, tall: p.tall, scale: p.scale)
    }
    public func rect(for node: Node, in bounds: Rect) -> Rect? {
        guard let g = layout(in: bounds) else { return nil }
        switch node {
        case .source(let i): return g.sources.indices.contains(i) ? g.sources[i] : nil
        case .target(let i): return g.targets.indices.contains(i) ? g.targets[i] : nil
        }
    }
    public mutating func reveal(_ node: Node) {
        guard let p = prepared, contains(node), !p.tall else { return }
        let rect: Rect
        switch node {
        case .source(let i): rect = p.sourceRects[i]
        case .target(let i): rect = p.targetRects[i]
        }
        let left = rect.x * p.scale
        let right = (rect.x + rect.width) * p.scale
        if left < scrollOffset {
            scrollOffset = max(0, left)
        } else if right > scrollOffset + p.width {
            scrollOffset = min(maximumScroll, right - p.width)
        }
    }
    public func particlePosition(_ particle: Particle, in bounds: Rect) -> UIChartVertex? {
        guard let p = prepared, let g = layout(in: bounds) else { return nil }
        let routes = particle.outgoing ? p.outgoing : p.incoming
        guard routes.indices.contains(particle.path) else { return nil }
        let points = routes[particle.path].points
        let f = min(1, max(0, particle.progress)) * 63
        let a = min(62, Int(f))
        let u = f - Double(a)
        return .init(
            g.canvas.x + (points[a].x + (points[a + 1].x - points[a].x) * u) * p.scale,
            g.canvas.y + (points[a].y + (points[a + 1].y - points[a].y) * u) * p.scale)
    }
    public func draw<L: ControlDrawing>(
        id: String = "dataflow", in bounds: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let p = prepared, let g = layout(in: bounds), bounds.width > 0 else { return }
        let first = list.hits.count
        let slider = UISliderLayout(in: g.speed)
        let x = slider.x(for: sliderValue.fraction)
        let track = slider.track
        list.commands.append(.clip(g.bounds))
        list.text(
            "Speed", g.controls.x, g.controls.y + (g.controls.height - 19.2) / 2, max(0, g.speed.x - g.controls.x - 8),
            size: 12, ink: .muted)
        list.commands.append(.rounded(track, 3, .raised))
        list.commands.append(.rounded(Rect(track.x, track.y, track.width * sliderValue.fraction, 6), 3, .text))
        list.commands.append(.ellipse(Rect(x - 8, track.y + track.height / 2 - 8, 16, 16), .text))
        if focused == id + ".speed" {
            list.commands.append(.ellipse(Rect(x - 12, track.y + track.height / 2 - 12, 24, 24), .accent.opacity(0.3)))
        }
        var speedHit = ControlRegion<L.Action>(
            g.speed, .choose, id + ".speed", accessibility: .init(label: "Speed"), slider: sliderValue)
        speedHit.keyboardID = speedHit.value
        list.hits.append(speedHit)
        UIControls.button(
            paused ? "Resume" : "Pause", in: g.pause,
            state: focused == id + ".pause" ? .focused : hovered == id + ".pause" ? .hovered : .normal, action: .choose,
            value: id + ".pause", into: &list)
        list.commands.append(.rounded(g.diagram, 12, .background))
        list.commands.append(.clipRounded(g.diagram, 12))
        func point(_ v: UIChartVertex) -> UIChartVertex {
            .init(g.canvas.x + v.x * p.scale, g.canvas.y + v.y * p.scale)
        }
        func route(_ route: Route, _ node: Node) {
            let progress = routeProgress(node)
            let ink: Ink = (routeIsTraced(node) ? Ink.muted : Ink.line).opacity(routeOpacity(node))
            guard progress > 0 else { return }
            let end = progress * 63
            for i in 0..<63 where Double(i) < end {
                let a = point(route.points[i])
                let v = route.points[i + 1]
                let f = min(1, end - Double(i))
                let b = point(
                    .init(
                        route.points[i].x + (v.x - route.points[i].x) * f,
                        route.points[i].y + (v.y - route.points[i].y) * f))
                list.commands.append(.line(a.x, a.y, b.x, b.y, 1.5 * p.scale, ink))
            }
        }
        for (i, path) in p.incoming.enumerated() { route(path, .source(i)) }
        for (i, path) in p.outgoing.enumerated() { route(path, .target(i)) }
        for particle in particles {
            let routes = particle.outgoing ? p.outgoing : p.incoming
            guard routes.indices.contains(particle.path) else { continue }
            let samples = routes[particle.path].points
            let f = particle.progress * 63
            let a = min(62, max(0, Int(f)))
            let u = f - Double(a)
            let v = point(
                .init(
                    samples[a].x + (samples[a + 1].x - samples[a].x) * u,
                    samples[a].y + (samples[a + 1].y - samples[a].y) * u))
            let base: Ink
            if particle.outgoing {
                guard targets.indices.contains(particle.path) else { continue }
                base = targets[particle.path].color
            } else {
                guard sources.indices.contains(particle.path) else { continue }
                base = sources[particle.path].color
            }
            let color = base.opacity(particleIsTraced(particle) ? 1 : 0.12)
            for (radius, alpha) in [(8.0, 0.04), (5.0, 0.12), (2.8, 0.35), (1.6, 1.0)] {
                list.commands.append(
                    .ellipse(Rect(v.x - radius, v.y - radius, radius * 2, radius * 2), color.opacity(alpha)))
            }
        }
        let center = point(p.engine)
        for (radius, alpha, width, dash, gap, turn) in [
            (p.engineRadius + 8, 0.35, 1.5, 3.0, 7.0, -1.0 / 24),
            (p.engineRadius + 18, 0.25, 1.0, 40.0, 300.0, 1.0 / 9),
        ] {
            let circumference = 2 * Double.pi * radius
            let step = (dash + gap) / circumference * 2 * Double.pi
            let span = dash / circumference * 2 * Double.pi
            let offset = (reducedMotion ? 0 : (ringTime * turn).truncatingRemainder(dividingBy: 1)) * 2 * Double.pi
            let r = radius * p.scale
            var angle = 0.0
            while angle < 2 * Double.pi {
                list.commands.append(
                    .arc(
                        Rect(center.x - r, center.y - r, 2 * r, 2 * r), angle - offset,
                        min(angle + span, 2 * Double.pi) - offset, width * p.scale, .accent.opacity(alpha)))
                angle += step
            }
        }
        let entrance = engineEntrance
        let er = p.engineRadius * p.scale * entrance.scale
        let outer = (p.engineRadius + 18) * p.scale * entrance.scale
        let engineRect = Rect(center.x - er, center.y - er, er * 2, er * 2)
        list.commands.append(
            .arc(
                Rect(center.x - outer, center.y - outer, outer * 2, outer * 2), 0, 2 * Double.pi, p.scale,
                .accent.opacity(0.12 * entrance.opacity)))
        list.commands.append(.ellipse(engineRect, .panel.opacity(entrance.opacity)))
        list.commands.append(.arc(engineRect, 0, 2 * Double.pi, p.scale, .line.opacity(entrance.opacity)))
        list.commands.append(.ellipse(engineRect, .accent.opacity(pulseOpacity * entrance.opacity)))
        let ew = max(2 * er, (p.labelWidths["b13.0|" + engine] ?? 0) * p.scale)
        let title = Rect(center.x - ew / 2, center.y - 18 * p.scale, ew, 20.8 * p.scale)
        let measured = (p.labelWidths["b13.0|" + engine] ?? 0) * p.scale
        list.commands.append(
            .styledText(
                Rect(center.x - measured / 2, title.y, measured, title.height),
                [StyledTextRun(engine, .text.opacity(entrance.opacity), style: TextStyle(bold: true))], 13 * p.scale,
                false))
        let stagePose = stagePresentation
        let stageSize = (p.tall ? 12.5 : 11) * p.scale
        let stageRect = Rect(center.x - 80 * p.scale, center.y + 2 * p.scale, 160 * p.scale, 20 * p.scale)
        if stagePose.oldOpacity > 0 {
            list.commands.append(
                .centerText(
                    stageRect, stagePose.old, stageSize, .muted.opacity(stagePose.oldOpacity * entrance.opacity), false)
            )
        }
        if stagePose.newOpacity > 0 {
            list.commands.append(
                .centerText(
                    stageRect, stagePose.new, stageSize, .muted.opacity(stagePose.newOpacity * entrance.opacity), false)
            )
        }
        let group = ControlRegion<L.Action>(
            g.diagram, .choose, id + ".diagram",
            accessibility: .init(
                label: "Data flow from sources through a processing engine to destinations", role: .group, only: true))
        list.hits.append(group)
        for i in sources.indices {
            node(
                .source(i), label: sources[i].label, sub: p.sourceSubs[i], icon: sources[i].icon,
                color: sources[i].color, rect: g.sources[i], id: id, geometry: g, prepared: p, focused: focused,
                into: &list)
        }
        for i in targets.indices {
            node(
                .target(i), label: targets[i].label, sub: p.targetSubs[i], icon: targets[i].icon,
                color: targets[i].color, rect: g.targets[i], id: id, geometry: g, prepared: p, focused: focused,
                into: &list)
        }
        let engineHit = ControlRegion<L.Action>(
            g.engine.clipped(to: g.diagram), .choose, id + ".engine",
            accessibility: .init(
                label: engine + ": " + stageLabel, parentID: id + ".diagram", role: .staticText, only: true))
        list.hits.append(engineHit)
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(g.diagram.inset(0.5), 12, 1, .line))
        let labels = ["Throughput", "Processed", "In flight", "Latency p95"]
        for (i, rect) in g.stats.enumerated() {
            list.commands.append(.rounded(rect, 8, .raised))
            list.text(labels[i], rect.x + 12, rect.y + 10, max(0, rect.width - 24), size: 11, ink: .muted)
            let text = metricStrings.indices.contains(i) ? metricStrings[i] : "0"
            let previous = previousMetricStrings.indices.contains(i) ? previousMetricStrings[i] : text
            UIRollingNumber.drawFormatted(
                text, from: previous, progress: numberProgress, fontSize: 18,
                in: Rect(rect.x + 12, rect.y + 30, max(0, rect.width - 24), 22), into: &list)
            let unit = i == 0 ? "ev/s" : i == 3 ? "ms" : ""
            let unitX = rect.x + 12 + Double(text.count) * 18 * 8.5 / 13 + 2
            if !unit.isEmpty {
                list.text(unit, unitX, rect.y + 36, max(0, rect.x + rect.width - 12 - unitX), size: 12, ink: .muted)
            }
            let hit = ControlRegion<L.Action>(
                rect, .choose, id + ".stat.\(i)",
                accessibility: .init(
                    label: labels[i] + ": " + text + (unit.isEmpty ? "" : " " + unit), role: .staticText, only: true))
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: first, to: g.bounds, into: &list)
        for i in first..<list.hits.count
        where self.node(for: list.hits[i].value, id: id) != nil
            && (list.hits[i].rect.width <= 0 || list.hits[i].rect.height <= 0)
        {
            list.hits[i].accessibility.only = true
            list.hits[i].accessibility.hidden = false
            list.hits[i].accessibility.enabled = true
        }
    }
    /// Every source SVG node has tabIndex=0, including horizontally clipped
    /// nodes. Preserve raw AX/pointer metadata and reveal upon native focus.
    public func navigationCandidates<A: UIControlAction>(_ hits: [ControlRegion<A>], id: String = "dataflow")
        -> [ControlRegion<A>]
    {
        hits.map { hit in
            guard node(for: hit.value, id: id) != nil else { return hit }
            var stop = hit
            stop.accessibility.only = false
            stop.accessibility.hidden = false
            stop.accessibility.enabled = true
            return stop
        }
    }
    private func node<L: ControlDrawing>(
        _ node: Node, label: String, sub: String, icon: IconName, color: Ink, rect: Rect, id: String,
        geometry g: Layout, prepared p: Prepared, focused: String?, into list: inout L
    ) {
        let alpha = nodeOpacity(node)
        let scale = p.scale
        let value = self.id(for: node, id: id)
        list.commands.append(.rounded(rect, 10 * scale, .panel.opacity(alpha)))
        list.commands.append(
            .roundedStroke(
                rect.inset(0.5 * scale), 10 * scale, focused == value ? 2 : scale,
                (focused == value ? Ink.accent : Ink.line).opacity(alpha)))
        let iconRect = Rect(rect.x + 10 * scale, rect.y + 10 * scale, 24 * scale, 24 * scale)
        list.commands.append(.rounded(iconRect, 7 * scale, color.opacity(0.15 * alpha)))
        list.commands.append(
            .icon(
                Rect(rect.x + 15.5 * scale, rect.y + 15.5 * scale, 13 * scale, 13 * scale), icon, color.opacity(alpha)))
        let font = p.tall ? 13.0 : 12
        let labelWidth = max(0, (p.labelWidths[String(font) + "|" + label] ?? 108) * scale)
        list.text(
            label, rect.x + 42 * scale, rect.y + (p.tall ? 6 : 8) * scale, max(labelWidth, (rect.width - 42 * scale)),
            size: font * scale, ink: .text.opacity(alpha))
        list.text(
            sub, rect.x + 42 * scale, rect.y + 23 * scale, max(rect.width - 42 * scale, Double(sub.count) * 7 * scale),
            size: (p.tall ? 12 : 11) * scale, ink: .muted.opacity(alpha))
        let visible = rect.clipped(to: g.diagram)
        var hit = ControlRegion<L.Action>(
            visible, .choose, value,
            accessibility: .init(label: label + " " + sub, parentID: id + ".diagram", role: .button), keyboardID: value)
        if visible.width <= 0 || visible.height <= 0 {
            hit.accessibility.only = true
            hit.accessibility.hidden = false
            hit.accessibility.enabled = true
        }
        list.hits.append(hit)
    }
}
