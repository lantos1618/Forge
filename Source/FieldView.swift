import SwiftUI
import simd

func strokeLine(
    _ ctx: inout GraphicsContext, _ start: CGPoint, _ end: CGPoint, _ color: Color, _ width: CGFloat = 1
) {
    var line = Path()
    line.move(to: start)
    line.addLine(to: end)
    ctx.stroke(line, with: .color(color), lineWidth: width)
}
struct FieldView: View {
    private static let overviewZoom = 2.0

    // Keep the supply and valve clear in the overview. The detailed YZ
    // section needs the right corner when the valve is in close-up.
    private var readoutPosition: Alignment {
        if s.zoom >= Self.overviewZoom || s.valveCamera { return .topLeading }
        if s.model { return .topTrailing }
        return inspectCells ? .topLeading : .bottomLeading
    }
    @ObservedObject var s: Studio
    @State var gripStart: Double?
    @State var pulling: Int?
    @State var gripOffset = 0.0
    @State var driving: (start: Double, stroke: Double)?
    @State var cursor: CGPoint?
    @State var origin: CGPoint?
    @State var move: Part?
    @State var anchor = CGSize.zero
    @State var startYaw = 0.0
    @State var startPitch = 0.0
    @State var pinch: Double?
    var e: Engine { s.e }
    var nx: Int { e.nx }
    var ny: Int { e.ny }
    @State var heldStart: SIMD2<Double>?
    var status: String {
        if let scene = e.design.settings.device?.scene {
            let mass = scene.bodies.reduce(0.0) { $0 + ($1.fixed ? 0 : $1.mass) }
            return String(scene.bodies.count) + " bodies   ·   " + fmt(mass * 1000, 2)
                + " g moving mass   ·   1 ms step"
        }
        if inspectCells && cursor == nil {
            return e.design.cellStatus
        }
        if s.live && (s.field == .speed || s.field == .mach) {
            if let p = cursor, !s.model {
                let i = Int(clamp(p.y * 4, 0, Double(ny - 1))) * nx + Int(clamp(p.x * 4, 0, Double(nx - 1)))
                if e.solid[s.layerOffset+i] == 0 {
                    let gas = e.cells[s.layerOffset+i]
                    let speed = s.layerOffset == 0 ? gas.speed : gas.speed3
                    let pressure = s.layerOffset == 0 ? gas.pressure : gas.pressure3
                    let sound = sqrt((1 + gas.gm1) * pressure / gas.q.x)
                    return "Gas " + fmt(Double(speed), 3) + " m/s   ·   Sound " + fmt(Double(sound), 1)
                        + " m/s   ·   Mach " + fmt(Double(speed/sound), 3)
                }
            }
            if e.design.guides.contains(where: { $0.cylinder != nil }) {
                let v = e.sample.speeds
                return "Peak gas   Tank " + fmt(Double(v.y), 3) + "   ·   Head " + fmt(Double(v.z), 3)
                    + "   ·   Spring " + fmt(Double(v.w), 3) + " m/s"
            }
        }
        if e.design.highPressure && (cursor == nil || s.model) {
            return "Ideal gas extrapolation   ·   No structural failure prediction"
        }
        if let a = e.design.settings.device {
            if a.tensile {
                let m = e.materialState
                if a.heaterWatts != nil {
                    return fmt(m.gauge.kelvin, 2) + " K   ·   " + fmt(m.gauge.fraction * 100, 1)
                        + "% liquid   ·   " + fmt(m.gauge.joules, 1) + " J   ·   Uniform temperature"
                }
                let phase =
                    m.damage >= 1
                    ? "Separated"
                    : m.target != nil && m.stress < 0.00001
                        ? "Released" : (m.damage > 0 ? "Softening" : (m.plastic > 0 ? "Yielding" : "Elastic"))
                return (a.alloy ?? "Specimen") + "  ·  " + phase + "  ·  " + fmt(m.strain * 100)
                    + "% strain  ·  " + fmt(m.stress, 1) + " MPa"
            }
            if a.reactor {
                return "0D reaction   ·   " + fmt(e.fraction * 100, 1) + "%   ·   "
                    + fmt(e.design.temperature + 100 * e.fraction, 1) + " K"
            }
            if a.isRam {
                return "Two chambers   ·   " + fmt(e.lift * 1000) + " mm   ·   " + fmt(e.velocity) + " m/s"
            }
            return (e.coilOn ? "Coil on" : "Coil off") + "   ·   Lift " + fmt(e.lift * 1000) + " mm"
        }
        if e.design.ring?.whole == false && s.live && (s.model || cursor == nil) {
            return ["Upper", "Middle", "Lower"].map { $0 + " " + fmt(e.annularPressure($0.lowercased()), 3) }
                .joined(separator: "   ·   ") + " bar abs"
        }
        if e.design.spatial && !s.model && s.live && cursor == nil {
            return (e.design.ring == nil ? "" : "XY + annulus   ·   ")
                + e.design.guides.enumerated().filter { $0.element.parent == nil }.map { k, b in
                    b.id.shortID + " " + fmt(e.slides[k].x * 1000) + " mm"
                }.joined(separator: "   ·   ")
        }
        if s.model {
            return s.planeVisible
                ? (e.design.ring == nil
                    ? "XY flow slice   ·   Drag to orbit" : "XY slice + annular flow   ·   Drag to orbit")
                : "Geometry   ·   Drag to orbit"
        }
        if !s.live { return "Geometry slice   ·   Return to Z = 0 for the solver" }
        guard let p = cursor else {
            return s.tool == .move
                ? (fmt(e.design.width * e.design.scale, 0) + " × " + fmt(e.design.height * e.design.scale, 0)
                    + " mm    ·    " + fmt(e.design.spacing * 1000) + " mm grid")
                : s.tool.tip
        }
        let i = Int(clamp(p.y * 4, 0, Double(ny - 1))) * nx + Int(clamp(p.x * 4, 0, Double(nx - 1)))
        let a = "\(fmt(p.x*e.design.scale,1)), \(fmt(p.y*e.design.scale,1)) mm"
        if e.solid[s.layerOffset+i] != 0 { return a + "   ·   Solid" }
        let c = e.cells[s.layerOffset+i]
        let pressure = s.layerOffset == 0 ? c.pressure : c.pressure3
        let speed = s.layerOffset == 0 ? c.speed : c.speed3
        let mach = speed / ((1+c.gm1) * pressure / c.q.x).squareRoot()
        let kelvin = pressure / (c.q.x * c.mixtureR)
        if s.field == .helium {
            return a + "   He " + fmt(Double(c.helium) * 100, 2) + "% by mass   ·   "
                + fmt(Double(((1 + c.gm1) * pressure / c.q.x).squareRoot()), 1) + " m/s sound speed"
        }
        if s.field == .density {
            return a + "   ρ " + fmt(Double(c.q.x), 3) + " kg/m³    " + fmt(Double(pressure) * 1e-5, 3)
                + " bar    " + fmt(Double(kelvin), 1) + " K"
        }
        if s.field == .curl {
            return a + "   ω  " + fmt(Double(s.rotation[i]), 0) + " s⁻¹   ·   Positive counterclockwise"
        }
        if s.field == .origin, let k = e.design.marker {
            return a + "    " + fmt(Double(c.origin) * 100, 1) + "% of local mass from "
                + e.design.gases[k].name
        }
        return a
            + "   \(fmt(Double(pressure)*1e-5,3)) bar   \(fmt(Double(speed),1)) m/s   M \(fmt(Double(mach)))   \(fmt(Double(kelvin),0)) K   \(fmt(Double(c.oxygen)*100,1))% O₂"
    }
    func display(_ p: CGPoint, _ u: Double) -> CGPoint {
        CGPoint(x: p.x * u, y: p.y * u)
    }
    func path(_ rect: CGRect, _ u: Double) -> CGRect {
        CGRect(x: rect.minX * u, y: rect.minY * u, width: rect.width * u, height: rect.height * u)
    }
    func overlay(_ c: inout GraphicsContext, _ sz: CGSize) {
        let u = Double(sz.width) / e.design.width
        let d = e.design
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * u, y: y * u) }
        if let scene = d.settings.device?.scene {
            physicalSection(&c, scene, u)
            return
        }
        let camera = SectionViewport(size: sz, zoom: s.zoom, pan: s.pan)
        sectionGrid(&c, camera, u / 4)
        if inspectCells {
            if s.arrows { drawVectors(&c, scale: u) }
            return
        }
        // Draw the actual solids over the glyphs, including arrowheads.
        if s.live && s.arrows { drawVectors(&c, scale: u) }
        drawSection(&c, size: sz)
        if s.live {
            for (r, tint, _, outline) in e.mechanism() {
                let color = Color(red: Double(tint.x), green: Double(tint.y), blue: Double(tint.z))
                let rect = path(r, u)
                let silhouette = outline.map { Path($0.path(in: rect, scale: u)) } ?? Path(rect)
                c.fill(silhouette, with: .color(color))
                if d.settings.device?.tensile == true && r.minX >= 52 && r.height == 16 {
                    c.draw(
                        Text("↔").font(.system(size: 18, weight: .bold)).foregroundColor(.white),
                        at: pt(r.midX, r.midY))
                }
            }
            for (i, guide) in d.guides.enumerated() {
                guard let coil = guide.spec.coil else { continue }
                let points = coil.profile(e.slides[i].x)
                var path = Path()
                path.addLines(points.map { pt($0.x / d.scale, $0.y / d.scale) })
                c.stroke(
                    path, with: .color(rgb(0x203748)),
                    style: StrokeStyle(
                        lineWidth: max(1.8 / s.zoom, 0.22 * u), lineCap: .round, lineJoin: .round))
                c.stroke(
                    path, with: .color(rgb(0xffca75)),
                    style: StrokeStyle(
                        lineWidth: max(0.85 / s.zoom, 0.105 * u), lineCap: .round, lineJoin: .round))
            }
            for x in d.seats where d.settings.device?.isRam != true {
                let px = Double(x) / 4
                let span = d.spans[x]!
                var y = span.lowerBound / 4
                for p in d.ports.filter({ $0.x == x }).sorted(by: { $0.y < $1.y }) {
                    let (loc, r) = e.portWindow(p)
                    let a = loc / 4
                    let b = r / 4
                    strokeLine(&c, pt(px, y), pt(px, a - b), rgb(0x3e4955), 1.7)
                    y = a + b
                    for k in [a - b, a + b] {
                        strokeLine(&c, pt(px - 0.27, k), pt(px + 0.27, k), rgb(0x526a81), 1.7)
                    }
                }
                strokeLine(&c, pt(px, y), pt(px, span.upperBound / 4), rgb(0x3e4955), 1.7)
            }
            if let spool = d.spool {
                let lands = spool.lands(e.fraction)
                let center = spool.body.x + spool.body.w / 2
                let shaft = CGRect(x: center - 0.45, y: spool.top, width: 0.9, height: spool.bottom - spool.top)
                c.fill(Path(path(shaft, u)), with: .color(rgb(0x328177)))
                for rect in lands {
                    let shape = Path(roundedRect: path(rect, u), cornerRadius: 2)
                    c.fill(shape, with: .color(rgb(0x5fbbaa)))
                    c.stroke(shape, with: .color(rgb(0x245763)), lineWidth: 1.5)
                    for y in [rect.minY + 0.65, rect.maxY - 0.65] {
                        strokeLine(&c, pt(rect.minX, y), pt(rect.maxX, y), rgb(0x29565d), 2)
                    }
                }
            }
            if let m = d.membrane {
                var p = Path()
                p.addLines(e.seal.profile(m).map { display($0, u) })
                c.stroke(
                    p, with: .color(rgb(0x245763)),
                    style: StrokeStyle(lineWidth: u * 0.78, lineCap: .round, lineJoin: .round))
                c.stroke(
                    p, with: .color(rgb(0x70c7ba)),
                    style: StrokeStyle(lineWidth: u * 0.56, lineCap: .round, lineJoin: .round))
                let pad = Path(roundedRect: path(e.seal.pad(m), u), cornerRadius: 2)
                c.fill(pad, with: .color(rgb(0x419d95)))
                c.stroke(pad, with: .color(rgb(0x21545a)), lineWidth: 1.5)
            }
            for f in e.bodies {
                let p = display(f.pivot, u)
                let a = f.part
                var layer = c
                layer.translateBy(x: p.x, y: p.y)
                layer.rotate(by: .radians(f.angle))
                let box = Path(CGRect(x: -a.w * u / 2, y: -f.upperArm * u, width: a.w * u, height: a.h * u))
                layer.fill(box, with: .color(rgb(0xecaa54)))
                layer.stroke(box, with: .color(rgb(0x98672e)), lineWidth: 1.3)
                c.fill(
                    Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(base))
                c.fill(
                    Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(.white))
            }
            if s.tool == .probe, let at = cursor {
                let loc = display(at, u)
                strokeLine(&c, .init(x: loc.x, y: 0), .init(x: loc.x, y: sz.height), base.opacity(0.5), 0.6)
                strokeLine(&c, .init(x: 0, y: loc.y), .init(x: sz.width, y: loc.y), base.opacity(0.5), 0.6)
                c.stroke(
                    Path(ellipseIn: .init(x: loc.x - 5, y: loc.y - 5, width: 10, height: 10)),
                    with: .color(base), lineWidth: 1)
            }
        }
        if let p = s.part, p.active(s.z) {
            let bounds = e.mechanism().first { $0.2 == p.id }?.0 ?? p.bounds
            var rect = path(bounds, u)
            if let a = origin, let b = cursor, move != nil {
                rect = rect.offsetBy(dx: (b.x - a.x) * u, dy: (b.y - a.y) * u)
            }
            let selection = p.polygon.map { Path($0.path(in: rect, scale: u)) } ?? Path(rect)
            c.stroke(selection, with: .color(rgb(0x1976ff)), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
        }
        if let a = origin, let b = cursor, ![Tool.move, .pan, .probe].contains(s.tool) {
            let x = min(a.x, b.x) * u
            let y = min(a.y, b.y) * u
            let w = abs(a.x - b.x) * u
            let h = abs(a.y - b.y) * u
            let r = hypot(w, h)
            let rect = CGRect(x: x, y: y, width: s.tool == .paper ? 0.5 * u : w, height: h)
            let shape =
                s.tool == .disk
                ? Path(ellipseIn: CGRect(x: a.x * u - r, y: a.y * u - r, width: r + r, height: r + r))
                : Path(rect)
            c.fill(shape, with: .color(.blue.opacity(0.2)))
            c.stroke(shape, with: .color(.blue), lineWidth: 2)
        }
    }
    func position(_ p: CGPoint, _ sz: CGSize) -> CGPoint {
        let u = sz.width / e.design.width
        let x = (p.x - s.pan.width - sz.width / 2) / s.zoom + sz.width / 2
        let y = (p.y - s.pan.height - sz.height / 2) / s.zoom + sz.height / 2
        return CGPoint(
            x: clamp(x / u, 0, e.design.width - 0.0001), y: clamp(y / u, 0, e.design.height - 0.0001))
    }
    func dragGesture(_ sz: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { v in
            if let scene = e.design.settings.device?.scene, !s.model && s.tool != .pan {
                let (center, span) = scene.framing
                let p = position(v.startLocation, sz)
                let hit = center + SIMD2<Double>(p.x - 32, 14 - p.y) * span
                if heldStart == nil {
                    for i in scene.bodies.indices.reversed() {
                        let b = scene.bodies[i]
                        let root = scene.root(i)
                        let d = hit - e.materialState.solids[i].center
                        guard scene.bodies[root].drag && !scene.bodies[root].fixed,
                            abs(d.x) <= b.w / 2, abs(d.y) <= b.h / 2, !b.round || hypot(d.x, d.y) <= b.radius
                        else { continue }
                        heldStart = e.materialState.solids[root].center
                        e.materialState.held = root
                        break
                    }
                }
                if let start = heldStart, let i = e.materialState.held {
                    s.branch()
                    let delta = SIMD2<Double>(v.translation.width, -v.translation.height)
                    e.materialState.solids[i].center = start + delta * (64 * span / (sz.width * s.zoom))
                    e.materialState.solids[i].velocity = .zero
                    scene.placeAxles(&e.materialState.solids)
                    e.measurePhysical()
                    s.render()
                }
                return
            }
            if e.design.settings.device?.tensile == true && !s.model {
                let point = position(v.startLocation, sz)
                if gripStart == nil && abs(point.x - (53 + 32 * e.materialState.strain)) < 1.8
                    && (5...23).contains(point.y)
                {
                    gripStart = e.materialState.strain
                }
                if let start = gripStart {
                    s.grip(start + v.translation.width * 2 / (sz.width * s.zoom))
                }
                return
            }
            if origin == nil {
                let p = position(v.startLocation, sz)
                origin = p
                anchor = s.model ? s.orbitOffset : s.pan
                startYaw = s.yaw
                startPitch = s.pitch
                if !s.model && s.tool == .move {
                    move = s.select(at: p)
                    s.pick(move?.id ?? "")
                    if let part = move, s.live, !s.changed,
                        let k = e.design.guides.firstIndex(where: { b in
                            b.spec.motorForce != nil && b.limit > 0
                                && b.parts.contains(where: { $0.id == part.id })
                        })
                    {
                        driving = (e.slides[k].x, e.design.guides[k].limit)
                        move = nil
                    }
                    if let id = move?.id, s.live, !s.changed, e.design.settings.draggables?.contains(id) == true
                    {
                        pulling = e.bodies.firstIndex { $0.part.id == id }
                        if let index = pulling {
                            let h = e.bodies[index]
                            gripOffset = atan2(p.x - h.pivot.x, h.pivot.y - p.y) - h.angle
                        }
                    }
                }
            }
            cursor = position(v.location, sz)
            if let driving, let from = origin, let point = cursor {
                if abs(v.translation.width) > 1 {
                    let target = clamp(
                        (driving.start + (point.x - from.x) * 0.001 * e.design.scale) / driving.stroke)
                    if target != e.manual { s.setTarget(target) }
                }
            } else if let i = pulling, let point = cursor, e.bodies.indices.contains(i) {
                let hinge = e.bodies[i]
                let raw = atan2(point.x - hinge.pivot.x, hinge.pivot.y - point.y) - gripOffset
                let theta = clamp(atan2(sin(raw), cos(raw)), 0, hinge.limit)
                s.branch()
                e.pull = (i, theta)
                e.cache()
                if !s.playing { s.run(16) }
            } else if s.model && s.tool == .pan {
                s.orbitOffset = CGSize(
                    width: anchor.width + v.translation.width / sz.width,
                    height: anchor.height + v.translation.height / sz.height)
                s.renderCamera()
            } else if s.model {
                s.yaw = startYaw + v.translation.width / 130
                s.pitch = startPitch - v.translation.height / 130
                s.renderCamera()
            } else if s.tool == .pan {
                s.pan = CGSize(
                    width: anchor.width + v.translation.width, height: anchor.height + v.translation.height)
            }
        }.onEnded { v in
            defer {
                origin = nil
                move = nil
            }
            if e.design.settings.device?.scene != nil {
                if heldStart != nil {
                    s.branch()
                    if let scene = e.design.settings.device?.scene, let i = e.materialState.held,
                        scene.mechanics && s.playing
                    {
                        let scale = 64 * scene.framing.1 / (sz.width * s.zoom)
                        let launch = SIMD2<Double>(v.velocity.width, -v.velocity.height) * scale
                        if simd_length(launch).isFinite {
                            e.materialState.solids[i].velocity = launch
                            scene.placeAxles(&e.materialState.solids)
                        }
                    }
                    heldStart = nil
                    e.materialState.held = nil
                    e.cache()
                }
                return
            }
            if driving != nil {
                driving = nil
                return
            }
            if gripStart != nil {
                gripStart = nil
                s.grip(e.materialState.plastic)
                return
            }
            if pulling != nil {
                pulling = nil
                s.branch()
                e.pull = nil
                e.cache()
                return
            }
            guard !s.model, let a = origin, let b = cursor, hypot(v.translation.width, v.translation.height) > 3
            else { return }
            if let p = move {
                s.relocate(p, b.x - a.x, b.y - a.y)
            } else if ![Tool.move, .pan, .probe].contains(s.tool) {
                s.draw(a, b)
            }
        }
    }
    var body: some View {
        if let study = e.design.settings.device, study.diagram {
            DiagramView(s: s, a: study)
        } else {
            VStack(spacing: 8) {
                GeometryReader { g in
                    ZStack {
                        if s.model, let img = s.surface {
                            Image(decorative: img, scale: 1).resizable()
                            Canvas { c, size in orientation(&c, size) }.allowsHitTesting(false)
                        } else if let img = s.image {
                            Canvas { c, size in sectionCanvas(&c, size, img) }
                            if s.labels && s.live && e.design.settings.device?.scene == nil {
                                Canvas { c, size in annotations(&c, size) }.allowsHitTesting(false)
                            }
                        }
                    }.frame(width: g.size.width, height: g.size.height)
                        .background(rgb(0xe3e5e7)).clipShape(RoundedRectangle(cornerRadius: 5)).contentShape(
                            Rectangle()
                        )
                        .onAppear { s.canvasSize = g.size }
                        .onChange(of: g.size) { _, size in s.canvasSize = size }
                        .gesture(dragGesture(g.size)).simultaneousGesture(
                            MagnifyGesture().onChanged { v in
                                if pinch == nil { pinch = s.zoom }
                                let anchor = CGPoint(
                                    x: (v.startAnchor.x - 0.5) * g.size.width,
                                    y: (v.startAnchor.y - 0.5) * g.size.height)
                                s.zoomAt((pinch ?? 1) * v.magnification, anchor)
                            }.onEnded { _ in pinch = nil }
                        )
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p): if origin == nil { cursor = position(p, g.size) }
                            case .ended: if origin == nil { cursor = nil }
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if s.live && (!s.model || s.planeVisible) && !inspectCells && (s.zoom >= 5 || s.valveCamera) && s.field == .pressure
                                && e.design.ring?.whole == false
                                && g.size.width > 540
                            {
                                RingSection(s: s).padding(12).allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: readoutPosition) {
                            if s.showRates
                                || (s.showStress
                                    && (e.design.settings.device?.tensile == true
                                        || e.design.guides.contains(where: {
                                            $0.spec.bond != nil && $0.flex == nil
                                        })))
                            {
                                if s.showRates && !s.showStress && s.live && (s.zoom >= 5 || s.valveCamera)
                                    && (!s.model || s.planeVisible), let turn = SeatFlow(e) {
                                    TurnReadout(s: s, turn: turn, width: g.size.width).padding(9).allowsHitTesting(false)
                                } else {
                                    SolverReadout(s: s).padding(9).allowsHitTesting(false)
                                }
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            if !s.model && s.live && e.design.spatial && (s.zoom >= Self.overviewZoom || inspectCells) {
                                SectionScale(
                                    pitch: e.design.sectionPitchMM, points: g.size.width * s.zoom / Double(nx),
                                    tileSide: e.design.sectionTileSide, raw: inspectCells
                                )
                                .padding(9).allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) { CameraTools(s: s, size: g.size).padding(9) }
                }.aspectRatio(s.model ? 64.0 / 28 : Double(nx) / Double(ny), contentMode: .fit)
                HStack(spacing: 8) {
                    Text(status).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    if e.design.settings.device?.scene == nil && e.design.settings.device?.tensile != true
                        && s.live && (!s.model || s.planeVisible)
                    {
                        let (lo, hi, unit) = s.fieldScale
                        if s.field.supportsCurve {
                            Button(s.curved ? "Asinh" : "Linear") { s.toggleCurve() }.buttonStyle(.plain)
                                .help(
                                    "Toggle nonlinear or linear colours. Midpoint "
                                        + fmt(s.transfer.midpoint, 3) + " " + unit
                                        + ". Probes keep physical units.")
                        }
                        Text(fmt(lo, lo.rounded() == lo ? 0 : 1))
                        LinearGradient(
                            colors: s.palette.stops.map(rgb), startPoint: .leading, endPoint: .trailing
                        )
                        .frame(
                            width: 118, height: 5
                        ).clipShape(Capsule())
                        Text(
                            fmt(hi, s.field == .mach ? 1 : 0) + " "
                                + (s.field == .origin
                                    ? (e.design.marker.map { e.design.gases[$0].name.shortID } ?? "unmarked")
                                    : unit))
                    }
                }.foregroundStyle(muted).font(.system(size: 11).monospacedDigit()).frame(height: 16)
            }
        }
    }
}

// Keep geometry edges sharp even when the underlying cell field is interpolated.
extension FieldView {
    private func drawSection(_ c: inout GraphicsContext, size: CGSize) {
        let u = size.width / e.design.width
        let step = u / 4
        let ink = rgb(0x354350)
        let visible = SectionViewport(size: size, zoom: s.zoom, pan: s.pan).visible
        guard !visible.isEmpty else { return }
        var material = Path()
        var border = Path()
        if let outline = s.outline {
            material = Path(outline).applying(CGAffineTransform(scaleX: u, y: u))
            border = material
        } else {
            let mask = s.drawingMask
            let x0 = max(0, Int(visible.minX / step) - 2)
            let x1 = min(nx, Int(visible.maxX / step) + 3)
            for j in max(0, Int(visible.minY / step) - 2)..<min(ny, Int(visible.maxY / step) + 3) {
                var i = x0
                while i < x1 {
                    let k = j * nx + i
                    if mask[k] == 0 {
                        i += 1
                        continue
                    }
                    let begin = i
                    let top = Double(j) * step
                    let bottom = Double(j + 1) * step
                    while i < x1 && mask[j * nx + i] != 0 { i += 1 }
                    let x = Double(begin) * step
                    let right = Double(i) * step
                    material.addRect(.init(x: x, y: top, width: right - x, height: step + 0.04))
                    border.move(to: .init(x: x, y: top))
                    border.addLine(to: .init(x: x, y: bottom))
                    border.move(to: .init(x: right, y: top))
                    border.addLine(to: .init(x: right, y: bottom))
                    for side in [-1, 1] {
                        let row = j + side
                        let y = side < 0 ? top : bottom
                        var col = begin
                        while col < i {
                            if row >= 0 && row < ny && mask[row * nx + col] != 0 {
                                col += 1
                                continue
                            }
                            let start = col
                            while col < i && (row < 0 || row >= ny || mask[row * nx + col] == 0) { col += 1 }
                            border.move(to: .init(x: Double(start) * step, y: y))
                            border.addLine(to: .init(x: Double(col) * step, y: y))
                        }
                    }
                }
            }
            for p in s.planarProfiles {
                if let polygon = p.polygon {
                    let edge = Path(polygon.path(in: path(p.bounds, u), scale: u))
                    material.addPath(edge)
                    border.addPath(edge)
                }
            }
        }
        var slab = c
        slab.clip(to: material)
        slab.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [rgb(0x526170), rgb(0x414f5d)]), startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)))
        let hatch = 11.0 / s.zoom
        let first = floor((visible.minX - visible.maxY) / hatch) * hatch
        var strokes = Path()
        for a in stride(from: first, through: visible.maxX - visible.minY, by: hatch) {
            strokes.move(to: CGPoint(x: a + visible.minY, y: visible.minY))
            strokes.addLine(to: CGPoint(x: a + visible.maxY, y: visible.maxY))
        }
        slab.stroke(strokes, with: .color(.white.opacity(0.16)), lineWidth: 0.7 / s.zoom)
        c.stroke(border, with: .color(ink), lineWidth: 1.1 / s.zoom)
        if s.zoom == 1 && s.pan == .zero {
            let x = size.width - (e.design.ring == nil ? 150 : 208)
            let distance: Double = nx > 512 ? 25 : 5
            let y = size.height - 22
            let ruleColor = ink.opacity(0.8)
            strokeLine(&c, CGPoint(x: x - u * distance, y: y), CGPoint(x: x, y: y), ruleColor, 1.4)
            for xx in [x - u * distance, x] {
                strokeLine(&c, CGPoint(x: xx, y: y - 3), CGPoint(x: xx, y: y + 3), ruleColor, 1.4)
            }
            c.draw(
                Text(fmt(distance * e.design.scale, 0) + " mm").font(.system(size: 10, weight: .medium))
                    .foregroundColor(ruleColor),
                at: CGPoint(x: x - u * distance / 2, y: y - 10))
        }
    }

    private func drawVectors(_ ctx: inout GraphicsContext, scale u: Double) {
        let step = u / 4
        let pitch = step * s.zoom
        let layer = s.layerOffset
        let cells = e.cells.advanced(by: layer)
        let field = s.field
        let mapping = s.transfer
        let palette = s.palette.table
        let grid = VelocityGrid(e, layer: layer, pointsPerCell: pitch, emphasize: s.emphasizeSlowFlow)
        let shades = VelocityScale.shades
        var paths = Array(repeating: Path(), count: shades * 2)
        let cx = Double(nx) / 2 - s.pan.width / pitch
        let cy = Double(ny) / 2 - s.pan.height / pitch
        let rx = Double(nx) / (2 * s.zoom)
        let ry = Double(ny) / (2 * s.zoom)
        let columns = grid.samples(from: cx - rx, to: cx + rx, count: nx)
        for row in grid.samples(from: cy - ry, to: cy + ry, count: ny) {
            for col in columns {
                if s.streamlines && !grid.seed(col,row) { continue }
                guard let arrow = grid.arrow(col, row) else { continue }
                let i = arrow.cell
                let raw = field.value(cells[i], curl: s.rotation[i], volume: layer != 0)
                let dark = darkPixel(palette[mapping.index(Float(raw))])
                let bin = (dark ? shades : 0) + arrow.shade
                let center = SIMD2(Double(i % nx) + 0.5, Double(i / nx) + 0.5) * step
                let dir = arrow.direction
                let offset = dir * (arrow.length / (2 * s.zoom))
                let tip = center + offset
                let neck = tip - dir * (arrow.head / s.zoom)
                let wing = SIMD2(-dir.y, dir.x) * (arrow.wing / s.zoom)
                func point(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: p.x, y: p.y) }
                if s.streamlines {
                    grid.trace(arrow) { start, finish, index in
                        let v = field.value(cells[index], curl: s.rotation[index], volume: layer != 0)
                        let indexBin = (darkPixel(palette[mapping.index(Float(v))]) ? shades : 0) + arrow.shade
                        paths[indexBin].move(to: point(start * step))
                        paths[indexBin].addLine(to: point(finish * step))
                    }
                } else {
                    paths[bin].move(to: point(center - offset))
                    paths[bin].addLine(to: point(tip))
                }
                paths[bin].move(to: point(neck + wing))
                paths[bin].addLine(to: point(tip))
                paths[bin].addLine(to: point(neck - wing))
            }
        }
        for (bin, path) in paths.enumerated() where !path.isEmpty {
            let alpha = VelocityScale.opacity(Double(bin % shades) / Double(shades - 1))
            let color = (bin >= shades ? Color.white : rgb(VelocityScale.ink)).opacity(alpha)
            ctx.stroke(path, with: .color(color), lineWidth: VelocityScale.stroke / s.zoom)
        }
    }

    private func label(
        _ context: inout GraphicsContext, title: String, value: String?, at: CGPoint, color: Color, size: CGSize
    ) {
        let text = title
        let font = Font.system(size: 11, weight: .medium)
        let titleLine = context.resolve(Text(text).font(font).foregroundColor(rgb(0x43505c)))
        let a = titleLine.measure(in: size)
        let number = context.resolve(
            Text(value ?? "").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(
                rgb(0x1b2735)))
        let b = number.measure(in: size)
        let w = max(a.width + 12, b.width) + 16
        let h: Double = value == nil ? 23 : 38
        let x = clamp(at.x, w / 2 + 5, size.width - w / 2 - 5)
        let y = clamp(at.y, h / 2 + 4, size.height - h / 2 - 4)
        let rect = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
        let c = context
        let card = Path(roundedRect: rect, cornerRadius: 4)
        c.fill(card, with: .color(.white.opacity(0.94)))
        c.stroke(card, with: .color(base.opacity(0.18)), lineWidth: 0.75)
        let t = value == nil ? y : y - 7.5
        c.fill(
            Path(ellipseIn: .init(x: x - a.width / 2 - 6, y: t - 3, width: 6, height: 6)), with: .color(color))
        c.draw(titleLine, at: CGPoint(x: x + 5, y: t))
        if value != nil { c.draw(number, at: CGPoint(x: x, y: y + 7.2)) }
    }
}

extension FieldView {
    // Draw text in screen coordinates. Only its anchor follows the model transform.
    func annotations(_ c: inout GraphicsContext, _ size: CGSize) {
        let box = CGRect(origin: .zero, size: size)
        func screen(_ x: Double, _ y: Double) -> CGPoint {
            let scale = size.width / e.design.width * s.zoom
            return CGPoint(
                x: box.midX + s.pan.width + (x - e.design.width / 2) * scale,
                y: box.midY + s.pan.height + (y - e.design.height / 2) * scale)
        }
        for f in e.bodies {
            let p = screen(f.pivot.x, f.pivot.y)
            guard box.contains(p) else { continue }
            let title = f.part.id.shortID + "  " + fmt(f.angle * 180 / .pi, 1) + "°"
            label(
                &c, title: title, value: nil, at: CGPoint(x: p.x, y: p.y + 21), color: rgb(0xd88b2b), size: size
            )
        }
        if e.design.spool != nil {
            for p in e.design.ports {
                let x = Double(p.x) / 4 + (p.name.shortID == "A" ? -2.4 : 2.1)
                label(
                    &c, title: p.name.shortID, value: nil, at: screen(x, p.y / 4), color: rgb(0x328177),
                    size: size)
            }
        }
        if e.design.spatial {
            if let k = e.design.guides.firstIndex(where: { $0.parts.contains(where: { $0.id == s.focus }) }) {
                let b = e.design.guides[k]
                let a = e.slides[k]
                let bounds = b.parts.reduce(CGRect.null) { $0.union($1.bounds) }
                let tip = screen(bounds.midX + a.x * 1000 / e.design.scale, bounds.minY - 3)
                label(
                    &c, title: b.id.shortID + "  " + fmt(a.gasDrive) + " N",
                    value: b.flex != nil
                        ? fmt(a.inward * 1000, 3) + " mm inward"
                        : (b.parent == nil ? fmt(a.x * 1000, 3) + " mm" : fmt(a.shear * 1e6, 1) + " µm"),
                    at: tip, color: series[k], size: size)
                return
            }
            for (k, b) in e.design.guides.enumerated() where b.parent == nil {
                let bounds = b.parts.reduce(CGRect.null) { $0.union($1.bounds) }
                var center = screen(
                    bounds.midX + e.slides[k].x * 1000 / e.design.scale, max(0.9, bounds.minY - 3.0))
                if e.design.ring?.whole == false && s.zoom < 3 {
                    center.y -= k == 0 ? 29 : 5
                    if k == 1 { center.x += 45 }
                }
                if box.contains(center) {
                    if s.zoom >= 4 {
                        let lips = e.design.guides.indices.filter {
                            e.design.guides[$0].parent == k && e.design.guides[$0].flex != nil
                        }
                        if !lips.isEmpty {
                            let opening = lips.map { fmt(e.slides[$0].inward * 1000, 2) }.joined(
                                separator: " / ")
                            let core = e.design.guides.indices.last { i in
                                var root = i
                                while let parent = e.design.guides[root].parent { root = parent }
                                return i != k && root == k && e.design.guides[i].flex == nil
                            }
                            let pad = core.map { "  ·  Pad " + fmt(e.deflection($0) * 1e6, 1) + " µm" } ?? ""
                            label(
                                &c,
                                title: b.id.shortID + "  " + fmt(e.slides[k].x * 1000, 2) + " mm  ·  "
                                    + fmt(e.slides[k].speed, 2) + " m/s",
                                value: "Lips  " + opening + " mm" + pad, at: center, color: series[k],
                                size: size)
                            continue
                        }
                    }
                    label(
                        &c, title: b.id.shortID + "  " + fmt(e.slides[k].x * 1000, 2) + " mm", value: nil,
                        at: center, color: series[k], size: size)
                }
            }
            return
        }
        if e.design.settings.device?.tensile == true { return }
        for (k, g) in e.design.gases.enumerated() {
            if e.design.spool != nil && g.name.shortID == "Groove" { continue }
            let p = screen(g.x, g.y)
            guard box.contains(p) else { continue }
            label(
                &c, title: g.displayName,
                value: s.field == .density
                    ? fmt(e.sample.density[k]) + " kg/m³" : fmt(e.sample.pressure[k]) + " bar", at: p,
                color: series[k],
                size: size)
        }
    }

    private func orientation(_ c: inout GraphicsContext, _ size: CGSize) {
        let origin = CGPoint(x: 51, y: size.height - 51)
        let yaw = simd_quatf(angle: Float(s.yaw), axis: [0, 1, 0])
        let pitch = simd_quatf(angle: Float(s.pitch), axis: [1, 0, 0])
        let axes: [(SIMD3<Float>, String, Color)] = [
            ([1, 0, 0], "X", rgb(0xb54f48)), ([0, 1, 0], "Y", rgb(0x23815d)), ([0, 0, 1], "Z", rgb(0x3265a3)),
        ]
        for (axis, title, color) in axes {
            let v = (pitch * yaw).act(axis)
            let x = Double(v.x)
            let y = Double(-v.y)
            guard hypot(x, y) > 0.22 else { continue }
            let end = CGPoint(x: origin.x + x * 29, y: origin.y + y * 29)
            strokeLine(&c, origin, end, color, 1.6)
            c.fill(
                Path(ellipseIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)), with: .color(color))
            let label = CGPoint(x: end.x + x * 10 / hypot(x, y), y: end.y + y * 10 / hypot(x, y))
            c.draw(Text(title).font(.system(size: 10, weight: .semibold)).foregroundColor(color), at: label)
        }
        c.fill(
            Path(ellipseIn: CGRect(x: origin.x - 3, y: origin.y - 3, width: 6, height: 6)),
            with: .color(rgb(0x354350)))
    }
}
