import Foundation

/// Exact map geometry and native drawing from OneShot UI v0.13 transitMapKit
/// (src/lib/aiagent.tsx) and the train in src/examples/transit-sim.tsx,
/// commit 83a885a0c3893547752ca8f33aea8c3add2ede92. Simulation/time remain host-owned.
public enum UIAgentTransitMap {
    public static let width = 1000.0, canvasHeight = 720.0, loopCenter = UIStatePoint(342, 140), loopRadius = 92.0
    public static let lineIDs = ["research", "payments", "approvals", "evals", "memory", "index"]
    public struct Position: Sendable { public let x, y, angle: Double }
    public struct Route: Sendable {
        public let id, label: String, color: Ink, points: [UIStatePoint], cumulative: [Double], length: Double
        fileprivate init(_ id: String, _ label: String, _ color: Ink, _ points: [UIStatePoint]) {
            self.id = id
            self.label = label
            self.color = color
            self.points = points
            var cumulative = [0.0]
            for (a, b) in zip(points, points.dropFirst()) {
                cumulative.append(cumulative.last! + hypot(b.x - a.x, b.y - a.y))
            }
            self.cumulative = cumulative
            length = id == "index" ? 2 * Double.pi * loopRadius : cumulative.last!
        }
    }
    public enum Anchor: Sendable { case start, middle, end }
    public struct Station: Sendable {
        public let id, line: String, point: UIStatePoint, labelOffset: UIStatePoint, anchor: Anchor
        fileprivate init(
            _ id: String, _ line: String, _ point: UIStatePoint, _ dx: Double, _ dy: Double, _ anchor: Anchor
        ) {
            self.id = id
            self.line = line
            self.point = point
            labelOffset = .init(dx, dy)
            self.anchor = anchor
        }
    }
    public struct Hub: Sendable {
        public let id: String, point: UIStatePoint, labelOffset: UIStatePoint, anchor: Anchor
        fileprivate init(_ id: String, _ point: UIStatePoint, _ dx: Double, _ dy: Double, _ anchor: Anchor) {
            self.id = id
            self.point = point
            labelOffset = .init(dx, dy)
            self.anchor = anchor
        }
    }
    public struct Segment: Sendable { public let id, line: String, from, to: Double }
    public struct Token: Sendable {
        public let id: String, number: Int, line: String, distance: Double, small, queued, error: Bool
        public init(
            id: String, number: Int, line: String, distance: Double, small: Bool = false, queued: Bool = false,
            error: Bool = false
        ) {
            self.id = id
            self.number = number
            self.line = line
            self.distance = distance.isFinite ? distance : 0
            self.small = small
            self.queued = queued
            self.error = error
        }
    }
    public struct StationMark: Sendable {
        public let line, station: String, visits, running, errors: Int, waiting: Bool, waitingCount: Int,
            queuedCount: Int, queueDirection: Double, approvalFraction: Double?
        public init(
            line: String, station: String, visits: Int = 0, running: Int = 0, errors: Int = 0, waiting: Bool = false,
            waitingCount: Int = 0, approvalFraction: Double? = nil, queuedCount: Int = 0, queueDirection: Double = 1
        ) {
            self.line = line
            self.station = station
            self.visits = max(0, visits)
            self.running = max(0, running)
            self.errors = max(0, errors)
            self.waiting = waiting || waitingCount > 0
            self.waitingCount = max(0, waitingCount)
            self.queuedCount = max(0, queuedCount)
            self.queueDirection = queueDirection.isFinite && queueDirection < 0 ? -1 : 1
            self.approvalFraction = approvalFraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        }
    }
    public struct Heat: Sendable {
        public let segmentID: String, level: Double
        public init(segmentID: String, level: Double) {
            self.segmentID = segmentID
            self.level = level.isFinite ? min(3, max(0, level)) : 0
        }
    }
    public struct Overlay: Sendable {
        public var tokens: [Token], marks: [StationMark], heat: [Heat], litLines: Set<String>?, eventLabel: String?
        public init(
            tokens: [Token] = [], marks: [StationMark] = [], heat: [Heat] = [], litLines: Set<String>? = nil,
            eventLabel: String? = nil
        ) {
            self.tokens = tokens
            self.marks = marks
            self.heat = heat
            self.litLines = litLines
            self.eventLabel = eventLabel
        }
    }
    public struct Train: Sendable { public let position: Position, length, thickness: Double }
    public struct LegendItem: Sendable { public let id, label: String, rect: Rect }
    public struct Layout: Sendable {
        public let mapFrame, viewport: Rect, legend: [LegendItem], maximumHorizontalScroll, horizontalOffset,
            legendHeight, recommendedHeight: Double
        public var content: Rect { mapFrame }
        public var maxHorizontalOffset: Double { maximumHorizontalScroll }
        public var scale: Double { mapFrame.width / UIAgentTransitMap.width }
        public func screen(_ point: UIStatePoint) -> UIStatePoint {
            .init(mapFrame.x + point.x * scale, mapFrame.y + point.y * scale)
        }
    }
    public static let routes: [Route] = [
        .init(
            "research", "Research", .hex(0x7B78D8), [.init(70, 300), .init(250, 300), .init(640, 300), .init(840, 300)]),
        .init(
            "payments", "Payments", .hex(0xC8603F),
            [.init(70, 120), .init(250, 300), .init(250, 360), .init(450, 560), .init(640, 560), .init(840, 560)]),
        .init(
            "approvals", "Approvals", .hex(0x4A9C78),
            [.init(640, 60), .init(640, 300), .init(640, 560), .init(640, 690)]),
        .init("evals", "Evals", .hex(0xB07A2E), [.init(640, 300), .init(780, 160), .init(900, 160)]),
        .init("memory", "Memory", .hex(0xC45C7C), [.init(250, 50), .init(250, 300)]),
        .init("index", "Indexing loop", .hex(0x2E9DB0), []),
    ]
    public static let hubs: [Hub] = [
        .init("Research", .init(250, 300), 14, -24, .start), .init("Product", .init(640, 300), -16, -24, .end),
        .init("Finance", .init(640, 560), 18, -24, .start),
    ]
    public static let stations: [Station] = [
        .init("Intake", "research", .init(70, 300), 0, 26, .start),
        .init("Analyst", "research", .init(445, 300), 0, 30, .middle),
        .init("Deploy", "research", .init(840, 300), 0, 30, .middle),
        .init("Search", "payments", .init(70, 120), 0, -14, .start),
        .init("Pay agent", "payments", .init(350, 460), -18, 10, .end),
        .init("Ledger", "payments", .init(840, 560), 0, 30, .middle),
        .init("Human", "approvals", .init(640, 60), 20, 5, .start),
        .init("Risk", "approvals", .init(640, 420), 20, 5, .start),
        .init("Audit", "approvals", .init(640, 690), 20, 5, .start),
        .init("Grader", "evals", .init(710, 230), 22, 18, .start),
        .init("Evals", "evals", .init(900, 160), 0, -16, .middle),
        .init("Memory", "memory", .init(250, 50), -18, 5, .end),
        .init("Recall", "memory", .init(250, 210), -18, 5, .end),
        .init("Embed", "index", .init(342, 48), 0, -14, .middle),
        .init("Cache", "index", .init(434, 140), 22, 4, .start),
        .init("Refresh", "index", .init(342, 232), 0, 26, .middle),
        .init("Index", "memory", .init(250, 140), -18, 5, .end),
    ]
    public static func route(_ line: String) -> Route? { routes.first { $0.id == line } }
    public static func length(_ line: String) -> Double? { route(line)?.length }
    public static func point(on line: String, distance input: Double) -> Position? {
        guard let route = route(line) else { return nil }
        let finiteDistance = input.isFinite ? input : 0
        if line == "index" {
            let wrapped = (finiteDistance.truncatingRemainder(dividingBy: route.length) + route.length)
                .truncatingRemainder(dividingBy: route.length)
            let angle = Double.pi + wrapped / loopRadius
            return Position(
                x: loopCenter.x + loopRadius * cos(angle), y: loopCenter.y + loopRadius * sin(angle),
                angle: angle + Double.pi / 2)
        }
        let distance = min(route.length, max(0, finiteDistance))
        var i = 1
        while i < route.points.count - 1, route.cumulative[i] < distance { i += 1 }
        let a = route.points[i - 1]
        let b = route.points[i]
        let segment = route.cumulative[i] - route.cumulative[i - 1]
        let t = segment > 0 ? (distance - route.cumulative[i - 1]) / segment : 0
        return Position(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, angle: atan2(b.y - a.y, b.x - a.x))
    }
    public static func nearest(on line: String, to point: UIStatePoint) -> Double? {
        guard point.x.isFinite, point.y.isFinite, let route = route(line) else { return nil }
        if line == "index" {
            let angle = atan2(point.y - loopCenter.y, point.x - loopCenter.x) - Double.pi
            let turn = 2 * Double.pi
            return ((angle.truncatingRemainder(dividingBy: turn) + turn).truncatingRemainder(dividingBy: turn))
                * loopRadius
        }
        var best = 0.0
        var distance = Double.infinity
        for i in 0..<(route.points.count - 1) {
            let a = route.points[i]
            let b = route.points[i + 1]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let length = hypot(dx, dy)
            let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (length * length)))
            let d = hypot(a.x + dx * t - point.x, a.y + dy * t - point.y)
            if d < distance - 0.01 {
                distance = d
                best = route.cumulative[i] + length * t
            }
        }
        return best
    }
    public static func stationPosition(line: String, station: String) -> Double? {
        if let stop = stations.first(where: { $0.id == station && $0.line == line }) {
            return nearest(on: line, to: stop.point)
        }
        if station == "Index", line == "index" { return 0 }
        if let hub = hubs.first(where: { $0.id == station }), route(line)?.points.contains(hub.point) == true {
            return nearest(on: line, to: hub.point)
        }
        return nil
    }
    public static let segments: [Segment] = routes.filter { $0.id != "index" }.flatMap { route -> [Segment] in
        let names =
            stations.filter { $0.line == route.id }.map(\.id)
            + hubs.filter { route.points.contains($0.point) }.map(\.id)
        let positions = Array(
            Set(names.compactMap { stationPosition(line: route.id, station: $0) }.map { ($0 * 10).rounded() / 10 })
        ).sorted()
        return zip(positions, positions.dropFirst()).enumerated().map {
            Segment(id: route.id + ":\($0.offset)", line: route.id, from: $0.element.0, to: $0.element.1)
        }
    }
    /// Polyline between two arc distances, including every intervening bend.
    public static func subpath(line: String, from a: Double, to b: Double) -> [UIStatePoint] {
        guard a.isFinite, b.isFinite, let route = route(line), line != "index",
            let first = point(on: line, distance: min(a, b)), let last = point(on: line, distance: max(a, b))
        else { return [] }
        let lower = min(a, b)
        let upper = max(a, b)
        var result = [UIStatePoint(first.x, first.y)]
        for i in 1..<(route.points.count - 1)
        where route.cumulative[i] > lower + 0.5 && route.cumulative[i] < upper - 0.5 { result.append(route.points[i]) }
        result.append(.init(last.x, last.y))
        return result
    }
    /// Source train: 70 map units per simulated second, beginning at 55% of the loop.
    public static func train(at clock: Double, reducedMotion: Bool = false) -> Train {
        // Reduced motion has no autonomous animation: source syncTrain still steps
        // to the supplied simulation clock when its panels refresh.
        let time = clock.isFinite ? clock : 0
        let loopLength = 2 * Double.pi * loopRadius
        let safeTime = time.truncatingRemainder(dividingBy: loopLength / 70)
        return Train(
            position: point(on: "index", distance: loopLength * 0.55 + 70 * safeTime)!, length: 24, thickness: 8)
    }
    private static func legend(width: Double) -> (items: [LegendItem], height: Double) {
        let entries = routes.map { ($0.id, $0.label) } + [("orchestrator", "Orchestrator")]
        var raw: [LegendItem] = []
        var x = 0.0
        var row = 0
        for (id, label) in entries {
            let w = min(width, Double(label.count) * 8 + 36)
            if x > 0, x + w > width {
                row += 1
                x = 0
            }
            raw.append(LegendItem(id: id, label: label, rect: Rect(x, Double(row) * 28, w, 20)))
            x += w + 20
        }
        if width >= 640 {
            for y in Set(raw.map { $0.rect.y }) {
                let end = raw.filter { $0.rect.y == y }.map { $0.rect.x + $0.rect.width }.max() ?? 0
                let offset = max(0, (width - end) / 2)
                raw = raw.map { item in
                    LegendItem(
                        id: item.id, label: item.label,
                        rect: Rect(
                            item.rect.x + (item.rect.y == y ? offset : 0), item.rect.y, item.rect.width,
                            item.rect.height))
                }
            }
        }
        return (raw, Double(row) * 28 + 38)
    }
    public static func recommendedHeight(width: Double) -> Double {
        guard width.isFinite, width > 0 else { return 0 }
        let mapWidth = width < 640 ? max(820, width) : width
        return mapWidth / self.width * canvasHeight + legend(width: width).height
    }
    public static func height(width: Double) -> Double { recommendedHeight(width: width) }
    public static func layout(in rect: Rect, horizontalOffset: Double = 0) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            return Layout(
                mapFrame: Rect(0, 0, 0, 0), viewport: Rect(0, 0, 0, 0), legend: [], maximumHorizontalScroll: 0,
                horizontalOffset: 0, legendHeight: 0, recommendedHeight: 0)
        }
        let mapWidth = rect.width < 640 ? max(820, rect.width) : rect.width
        let mapHeight = mapWidth / width * canvasHeight
        let maximum = max(0, mapWidth - rect.width)
        let offset = horizontalOffset.isFinite ? min(maximum, max(0, horizontalOffset)) : 0
        let legend = legend(width: rect.width)
        let viewport = Rect(rect.x, rect.y, rect.width, min(mapHeight, max(0, rect.height - legend.height)))
        return Layout(
            mapFrame: Rect(rect.x - offset, rect.y, mapWidth, mapHeight), viewport: viewport,
            legend: legend.items.map {
                LegendItem(
                    id: $0.id, label: $0.label,
                    rect: Rect(
                        rect.x + $0.rect.x, viewport.y + viewport.height + 6 + $0.rect.y, $0.rect.width, $0.rect.height
                    ).clipped(to: rect))
            },
            maximumHorizontalScroll: maximum, horizontalOffset: offset, legendHeight: legend.height,
            recommendedHeight: mapHeight + legend.height)
    }
    private static func stop(_ id: String) -> (point: UIStatePoint, label: String)? {
        if let station = stations.first(where: { $0.id == id }) { return (station.point, station.id) }
        if let hub = hubs.first(where: { $0.id == id }) { return (hub.point, hub.id + " orchestrator") }
        return nil
    }
    public static func summary(_ overlay: Overlay, selectedStation: String? = nil) -> String {
        if let selectedStation, let stop = stop(selectedStation) {
            let marks = overlay.marks.filter { $0.station == selectedStation }
            let visits = marks.reduce(0) { $0 + $1.visits }
            let waiting = marks.reduce(0) { $0 + max($1.waitingCount, $1.waiting ? 1 : 0) }
            let queued = marks.reduce(0) { $0 + $1.queuedCount }
            return stop.label + ". \(visits) visits, \(queued) queued, \(waiting) waiting for approval."
        }
        return
            "Transit map of agent teams. Research, Payments, Approvals, Evals, Memory and Indexing loop. \(overlay.tokens.count) agent tokens."
    }
    public static func draw<L: ControlDrawing>(
        _ overlay: Overlay = .init(), id: String, in rect: Rect, clock: Double = 0, reducedMotion: Bool = false,
        selectedStation: String? = nil, focused: Bool = false, showTrain: Bool = true, horizontalOffset: Double = 0,
        into list: inout L
    ) {
        let layout = layout(in: rect, horizontalOffset: horizontalOffset)
        let scale = layout.scale
        guard scale > 0, layout.viewport.height > 0 else { return }
        let narrow = rect.width < 640
        let fontScale = narrow ? 1.2 : 1.0
        func p(_ point: UIStatePoint) -> UIStatePoint { layout.screen(point) }
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Rect {
            let q = p(.init(x, y))
            return Rect(q.x, q.y, w * scale, h * scale)
        }
        func line(_ a: UIStatePoint, _ b: UIStatePoint, width: Double, ink: Ink) {
            let a = p(a)
            let b = p(b)
            list.commands.append(.line(a.x, a.y, b.x, b.y, width * scale, ink))
        }
        func circle(_ point: UIStatePoint, radius: Double, fill: Ink? = nil, stroke: Ink? = nil, width: Double = 1) {
            let bounds = box(point.x - radius, point.y - radius, 2 * radius, 2 * radius)
            if let fill { list.commands.append(.ellipse(bounds, fill)) }
            if let stroke { list.commands.append(.arc(bounds, 0, 2 * Double.pi, width * scale, stroke)) }
        }
        func text(_ value: String, at point: UIStatePoint, size: Double, anchor: Anchor, ink: Ink) {
            let q = p(point)
            let font = size * fontScale * scale
            let w = Double(value.count) * font * 0.65 + 8
            let top = q.y - font * 0.8
            let r = Rect(anchor == .start ? q.x : anchor == .end ? q.x - w : q.x - w / 2, top, w, font * 1.6)
            if anchor == .end {
                list.commands.append(.rightText(r, value, font, ink, false))
            } else if anchor == .middle {
                list.commands.append(.centerText(r, value, font, ink, false))
            } else {
                list.commands.append(.text(r, value, font, ink, false))
            }
        }
        func opacity(_ line: String) -> Double { overlay.litLines.map { $0.contains(line) ? 1 : 0.15 } ?? 1 }
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(overlay, selectedStation: selectedStation),
                help: "Inspect stations and line legend entries. On narrow screens scroll the map sideways.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        list.commands.append(.clip(layout.viewport))
        list.commands.append(.rounded(layout.viewport, 8, .background))
        let zones: [(Double, Double, Double, Double, String, Bool)] = [
            (40, 30, 520, 210, "Zone 1 · read", false), (40, 250, 900, 120, "Zone 2 · write", false),
            (700, 30, 240, 210, "Zone 4 · quality", true), (300, 390, 640, 320, "Zone 3 · money", false),
        ]
        for (x, y, w, h, label, topLeft) in zones {
            let r = box(x, y, w, h)
            list.commands.append(.fill(r, .muted.opacity(0.055)))
            let corners = [UIStatePoint(x, y), .init(x + w, y), .init(x + w, y + h), .init(x, y + h)]
            for i in corners.indices {
                let a = corners[i]
                let b = corners[(i + 1) % 4]
                let length = hypot(b.x - a.x, b.y - a.y)
                var offset = 0.0
                while offset < length {
                    let end = min(length, offset + 5)
                    line(
                        .init(a.x + (b.x - a.x) * offset / length, a.y + (b.y - a.y) * offset / length),
                        .init(a.x + (b.x - a.x) * end / length, a.y + (b.y - a.y) * end / length), width: 1, ink: .line)
                    offset += 9
                }
            }
            text(
                label, at: .init(topLeft ? x + 14 : x + w - 14, topLeft ? y + 22 : y + h - 12), size: 12,
                anchor: topLeft ? .start : .end, ink: .text)
        }
        for heat in overlay.heat where heat.level > 0 {
            guard let segment = segments.first(where: { $0.id == heat.segmentID }) else { continue }
            let level = min(3, max(0, heat.level))
            let widths = [8.0, 16, 20, 25]
            let alphas = [0.0, 0.22, 0.45, 0.45]
            let colors: [Ink] = [.muted, .muted, .warning, .danger]
            let lo = Int(floor(level))
            let hi = min(3, lo + 1)
            let t = level - Double(lo)
            let color = t < 0.5 ? colors[lo] : colors[hi]
            let width = widths[lo] + (widths[hi] - widths[lo]) * t
            let alpha = alphas[lo] + (alphas[hi] - alphas[lo]) * t
            let points = subpath(line: segment.line, from: segment.from, to: segment.to)
            let ink = color.opacity(alpha * (opacity(segment.line) > 0.5 ? 1 : 0.25))
            for (a, b) in zip(points, points.dropFirst()) { line(a, b, width: width, ink: ink) }
            for point in points { circle(point, radius: width / 2, fill: ink) }
        }
        for route in routes {
            let ink = route.color.opacity(opacity(route.id))
            if route.id == "index" {
                list.commands.append(
                    .arc(
                        box(loopCenter.x - loopRadius, loopCenter.y - loopRadius, loopRadius * 2, loopRadius * 2), 0,
                        2 * Double.pi, 8 * scale, ink))
                continue
            }
            for (a, b) in zip(route.points, route.points.dropFirst()) { line(a, b, width: 8, ink: ink) }
            for point in route.points.dropFirst().dropLast() { circle(point, radius: 4, fill: ink) }
            for (j, point) in route.points.enumerated() where j == 0 || j == route.points.count - 1 {
                if hubs.contains(where: { $0.point == point }) { continue }
                let angle =
                    j == 0
                    ? atan2(route.points[1].y - point.y, route.points[1].x - point.x)
                    : atan2(point.y - route.points[j - 1].y, point.x - route.points[j - 1].x)
                let nx = -sin(angle) * 11
                let ny = cos(angle) * 11
                line(.init(point.x - nx, point.y - ny), .init(point.x + nx, point.y + ny), width: 4, ink: ink)
            }
        }
        for station in stations where station.id != "Index" {
            if station.line == "index" {
                let dx = (station.point.x - loopCenter.x) / loopRadius
                let dy = (station.point.y - loopCenter.y) / loopRadius
                line(
                    station.point, .init(station.point.x + dx * 10, station.point.y + dy * 10), width: 3,
                    ink: route("index")!.color.opacity(opacity("index")))
            } else if let route = route(station.line), station.point != route.points.first,
                station.point != route.points.last, let distance = nearest(on: station.line, to: station.point),
                let position = point(on: station.line, distance: distance)
            {
                line(
                    station.point,
                    .init(station.point.x - sin(position.angle) * 10, station.point.y + cos(position.angle) * 10),
                    width: 3, ink: route.color.opacity(opacity(route.id)))
            }
        }
        if showTrain {
            let train = train(at: clock, reducedMotion: reducedMotion)
            let c = UIStatePoint(train.position.x, train.position.y)
            let u = UIStatePoint(cos(train.position.angle), sin(train.position.angle))
            let n = UIStatePoint(-u.y, u.x)
            let half = (train.length - train.thickness) / 2
            let r = train.thickness / 2
            let a = UIStatePoint(c.x - u.x * half, c.y - u.y * half)
            let b = UIStatePoint(c.x + u.x * half, c.y + u.y * half)
            let ink = route("index")!.color.opacity(opacity("index"))
            line(a, b, width: train.thickness, ink: .panel.opacity(opacity("index")))
            circle(a, radius: r, fill: .panel.opacity(opacity("index")))
            circle(b, radius: r, fill: .panel.opacity(opacity("index")))
            line(.init(a.x + n.x * r, a.y + n.y * r), .init(b.x + n.x * r, b.y + n.y * r), width: 2, ink: ink)
            line(.init(a.x - n.x * r, a.y - n.y * r), .init(b.x - n.x * r, b.y - n.y * r), width: 2, ink: ink)
            list.commands.append(
                .arc(
                    box(a.x - r, a.y - r, 2 * r, 2 * r), train.position.angle + Double.pi / 2,
                    train.position.angle + 3 * Double.pi / 2, 2 * scale, ink))
            list.commands.append(
                .arc(
                    box(b.x - r, b.y - r, 2 * r, 2 * r), train.position.angle - Double.pi / 2,
                    train.position.angle + Double.pi / 2, 2 * scale, ink))
        }
        circle(.init(250, 140), radius: 10, fill: .panel, stroke: .text, width: 3.5)
        for hub in hubs { circle(hub.point, radius: 22, fill: .panel, stroke: .text, width: 5) }
        for mark in overlay.marks {
            guard let distance = stationPosition(line: mark.line, station: mark.station),
                let position = point(on: mark.line, distance: distance)
            else { continue }
            let point = UIStatePoint(position.x, position.y)
            let ink = mark.errors > 0 ? Ink.danger : (route(mark.line)?.color ?? .muted)
            if mark.waiting, !reducedMotion {
                let time = clock.isFinite ? max(0, clock) : 0
                let phase = time.truncatingRemainder(dividingBy: 1.6) / 1.6
                let ease = 1 - pow(1 - phase, 3)
                circle(point, radius: 18 * (1 + 0.6 * ease), stroke: .warning.opacity(0.6 * (1 - ease)), width: 2)
            }
            if let fraction = mark.approvalFraction {
                circle(point, radius: 17, fill: .panel, stroke: .warning.opacity(0.25), width: 4)
                list.commands.append(
                    .arc(
                        box(point.x - 17, point.y - 17, 34, 34), -Double.pi / 2,
                        -Double.pi / 2 + 2 * Double.pi * fraction, 4 * scale, .warning))
                if mark.waitingCount > 1 {
                    let badge = UIStatePoint(point.x + 16, point.y - 16)
                    circle(badge, radius: 9, fill: .warning)
                    text(String(mark.waitingCount), at: badge, size: 11 / fontScale, anchor: .middle, ink: .panel)
                }
            } else {
                circle(
                    point, radius: mark.running > 0 ? 15 : 13, fill: .panel, stroke: ink.opacity(opacity(mark.line)),
                    width: mark.running > 0 ? 4.5 : 3)
                text(
                    mark.errors > 0 ? "!" : String(mark.visits), at: point, size: 11 / fontScale, anchor: .middle,
                    ink: mark.errors > 0 ? .danger : .text)
            }
        }
        for token in overlay.tokens {
            guard let position = point(on: token.line, distance: token.distance) else { continue }
            let point = UIStatePoint(position.x, position.y)
            let radius = token.small ? 8.0 : 10
            let color = token.error ? Ink.danger : (route(token.line)?.color ?? .muted)
            if token.queued {
                let ring = token.small ? 11.0 : 13
                let circumference = 2 * Double.pi * ring
                for start in stride(from: 0.0, to: circumference, by: 5.5) {
                    list.commands.append(
                        .arc(
                            box(point.x - ring, point.y - ring, ring * 2, ring * 2), start / ring,
                            min(start + 3, circumference) / ring, 1.5 * scale, .muted))
                }
            }
            circle(
                point, radius: radius, fill: color.opacity(opacity(token.line)),
                stroke: .panel.opacity(opacity(token.line)), width: 2.5)
            text(
                String(token.number), at: point, size: 10 / fontScale, anchor: .middle,
                ink: Ink(1, 1, 1).opacity(opacity(token.line)))
        }
        if let event = overlay.eventLabel {
            text(event, at: loopCenter, size: 11 / fontScale, anchor: .middle, ink: .text)
        }
        for station in stations {
            text(
                station.id, at: .init(station.point.x + station.labelOffset.x, station.point.y + station.labelOffset.y),
                size: 13, anchor: station.anchor, ink: station.id == "Index" ? .text : .muted)
        }
        for hub in hubs {
            text(
                hub.id, at: .init(hub.point.x + hub.labelOffset.x, hub.point.y + hub.labelOffset.y), size: 15,
                anchor: hub.anchor, ink: .text)
        }
        // Source queueTags: beside the head of the line-up, on the side away from its label.
        for mark in overlay.marks where mark.queuedCount > 0 {
            guard let station = stationPosition(line: mark.line, station: mark.station),
                let position = point(on: mark.line, distance: station - mark.queueDirection * 34)
            else { continue }
            let nx = -sin(position.angle)
            let ny = cos(position.angle)
            let label = stations.first { $0.id == mark.station }
            let side = (label.map { nx * $0.labelOffset.x + ny * $0.labelOffset.y > 0 } ?? false) ? -1.0 : 1
            let center = UIStatePoint(position.x + nx * side * 24, position.y + ny * side * 24)
            let w = (26 + Double(String(mark.queuedCount).count) * 8) * fontScale
            let h = 22 * fontScale
            let r = box(center.x - w / 2, center.y - h / 2, w, h)
            list.commands.append(.rounded(r, 11 * fontScale * scale, .panel))
            list.commands.append(.roundedStroke(r, 11 * fontScale * scale, 1.5 * scale, .warning))
            text("+\(mark.queuedCount)", at: center, size: 13, anchor: .middle, ink: .text)
        }
        let stops = stations.map { ($0.id, $0.point) } + hubs.map { ($0.id, $0.point) }
        for (name, point) in stops {
            let q = p(point)
            let hit = Rect(q.x - 14, q.y - 14, 28, 28).clipped(to: layout.viewport)
            if hit.width > 0, hit.height > 0 {
                list.hits.append(
                    ControlRegion(
                        hit, .choose, id + ".station." + name, accessibility: .init(label: name, hidden: true)))
            }
            if selectedStation == name { circle(point, radius: 27, stroke: .accent, width: 2) }
        }
        list.commands.append(.unclip)
        for item in layout.legend where item.rect.height >= 20 && item.rect.width >= 28 {
            let r = item.rect
            if item.id == "orchestrator" {
                list.commands.append(.ellipse(Rect(r.x + 2, r.y + 4, 12, 12), .panel))
                list.commands.append(.arc(Rect(r.x + 2, r.y + 4, 12, 12), 0, 2 * Double.pi, 2.5, .text))
            } else {
                list.commands.append(.rounded(Rect(r.x, r.y + 6, 20, 7), 2, route(item.id)!.color))
            }
            list.commands.append(
                .text(Rect(r.x + 28, r.y + 1, max(0, r.width - 28), 19), item.label, 13, .muted, false))
            list.hits.append(
                ControlRegion(
                    r, .choose, id + ".line." + item.id, accessibility: .init(label: item.label, hidden: true)))
        }
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        list.commands.append(.unclip)
    }
}
