import SwiftUI
import UniformTypeIdentifiers

func fmt(_ value: Double, _ places: Int = 2) -> String { String(format: "%.*f", places, value) }
func rgb(_ n: Int) -> Color {
    Color(.sRGB, red: Double(n >> 16) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
}
// Graphite chrome and a single selection accent. Chart series keep their
// colours across the time trace, section labels and pressure inspector.
let base = rgb(0x191a1d)
let pane = rgb(0x212225)
let rim = rgb(0x37393e)
let muted = rgb(0xadb1b7)
let accentBlue = rgb(0x9cc9ff)
let series = [
    rgb(0x68b4fc), rgb(0xf5b568), rgb(0x64c9af), rgb(0xb4a0ef), rgb(0xf58791), rgb(0xd2cf78), rgb(0x9bdae3),
    rgb(0xd4d9e0),
]
enum Palette: String, CaseIterable {
    case balance = "Balance"
    case ocean = "Ocean"
    case thermal = "Thermal"
    case viridis = "Viridis"
    case mono = "Graphite"
    var stops: [Int] {
        switch self {
        case .balance: return [0x184a99, 0x3890ca, 0xadd5e5, 0xf2f5f7, 0xf7d5a3, 0xe67849, 0xa22e39]
        case .thermal: return [0x191631, 0x562364, 0xa82c5e, 0xe74f3b, 0xf99732, 0xffdd70, 0xfff8da]
        case .viridis: return [0x440154, 0x443983, 0x31688e, 0x21918c, 0x35b779, 0x90d743, 0xfde725]
        case .mono: return [0xf5f6f7, 0xa4b5bf, 0x50606a, 0x121923]
        case .ocean: return [0xf5f6f6, 0xdef0f8, 0xadddf6, 0x61bdf5, 0x1888e2, 0x2262ca, 0x3942a7, 0x41257a]
        }
    }
    var table: [UInt32] { Self.tables[self]! }
    static let tables = Dictionary(uniqueKeysWithValues: allCases.map { ($0, lookup($0.stops)) })
    static func lookup(_ ramp: [Int]) -> [UInt32] {
        (0...1023).map { i in
            let a = Double(i) / 1023 * Double(ramp.count - 1)
            let j = min(Int(a), ramp.count - 2)
            func channel(_ shift: Int) -> UInt32 {
                let l = (ramp[j] >> shift) & 255
                let r = (ramp[j + 1] >> shift) & 255
                return UInt32(Double(l) + Double(r - l) * (a - Double(j)))
            }
            return channel(16) | (channel(8) << 8) | (channel(0) << 16) | 0xff00_0000
        }
    }
}
enum Field: String, CaseIterable {
    case origin = "Origin"
    case curl = "Vorticity"
    case speed = "Speed"
    case density = "Density"
    case pressure = "Pressure"
    case mach = "Mach"
    case helium = "Helium"
    case oxygen = "Oxygen"
    case temperature = "Temperature"
    var scale: (Double, Double, String) {
        switch self {
        case .origin: return (0, 1, "source fraction")
        case .curl: return (0, 200000, "s⁻¹ |ω|")
        case .speed: return (0, 1, "m/s")
        case .density: return (0, 5, "kg/m³")
        case .pressure: return (0, 5, "bar abs")
        case .mach: return (0, 1.5, "Mach")
        case .helium: return (0, 1, "He mass fraction")
        case .oxygen: return (0, 1, "O₂ mass fraction")
        case .temperature: return (180, 420, "K")
        }
    }
    func value(_ c: Cell, curl: Float = 0, volume: Bool = false) -> Double {
        if volume {
            switch self {
            case .pressure: return Double(c.pressure3) * 1e-5
            case .temperature: return Double(c.pressure3 / (c.q.x*c.mixtureR))
            case .speed: return Double(c.speed3)
            case .mach: return Double(c.speed3 / ((1+c.gm1)*c.pressure3/c.q.x).squareRoot())
            default: break
            }
        }
        switch self {
        case .origin: return Double(c.origin)
        case .curl: return Double(abs(curl))
        case .speed: return Double(c.speed)
        case .density: return Double(c.q.x)
        case .pressure: return Double(c.pressure) * 1e-5
        case .mach: return Double(c.mach)
        case .helium: return Double(c.helium)
        case .oxygen: return Double(c.oxygen)
        case .temperature: return Double(c.kelvin)
        }
    }
}
enum Tool: String, CaseIterable {
    case move = "cursorarrow"
    case pan = "hand.raised"
    case paper = "doc"
    case block = "cube"
    case probe = "scope"
    case box = "rectangle"
    case disk = "circle"
    case cut = "rectangle.dashed"
    var tip: String {
        switch self {
        case .move: return "Select or drag a component"
        case .pan: return "Pan the section"
        case .paper: return "Draw hinged paper"
        case .block: return "Draw a hinged block"
        case .probe: return "Move over the field to sample a cell"
        case .box: return "Drag a solid rectangle"
        case .disk: return "Drag from centre to radius"
        case .cut: return "Drag to cut a rectangular opening"
        }
    }
}
class Studio: ObservableObject {
    let e: Engine
    let chat = EditThread()
    @Published var sidebar = true
    @Published var tab = 0
    @Published var model = false
    @Published var clip = true
    @Published var focus = ""
    @Published var draftName = ""
    @Published var file: URL?
    @Published var zoom = 1.0
    @Published var pan = CGSize.zero
    var valveCamera = false
    var canvasSize = CGSize(width: 800, height: 300)
    var orbitCenter: CGPoint?
    var orbitOffset = CGSize.zero
    @Published var z = 0.0
    @Published var yaw = -0.49
    @Published var pitch = 0.32
    @Published var surface: CGImage? { didSet { if model && surface != nil { metrics.didRender() } } }

    var renderer: ModelRenderer?
    var rotation = [Float](repeating: 0, count: count)
    var mask = [UInt8]()
    var planarProfiles = [Part]()
    var drawingMask = [UInt8]()
    var live = true
    var outline: CGPath?
    var wallFringe = [Int]()
    @Published var showCells = false { didSet { render() } }
    var inspectCells: Bool { showCells && !model && live && e.design.spatial }
    var part: Part? { e.design.parts.first { $0.id == focus } }
    var title: String { file?.lastPathComponent ?? (selected >= 0 ? examples[selected].0 : "Untitled") }
    var levels: [Double] { e.design.levels }
    func pick(_ id: String) {
        focus = id
        draftName = id.components(separatedBy: ".").first ?? id
    }
    func fit() {
        valveCamera = false
        orbitCenter = nil
        orbitOffset = .zero
        zoom = 1
        pan = .zero
        yaw = -0.49
        pitch = 0.32
        render()
    }
    var layerOffset: Int { e.layerOffset(z) }
    func refreshSection() {
        mask = e.design.section(z)
        planarProfiles = e.design.planarProfiles(z)
        drawingMask = planarProfiles.isEmpty ? mask : e.design.section(z, omitting: planarProfiles)
        live = mask == e.design.wall && z >= -5 && z < 5 && (e.design.settings.turns == nil || z == 0)
        if let grid = e.design.ring, grid.whole, abs(z*4) <= Double(grid.layers) {
            live = true
            mask = Array(UnsafeBufferPointer(start: e.solid.advanced(by: layerOffset), count: e.design.planeCount))
            drawingMask = mask
        }
        if !live, e.design.settings.turns != nil {
            for (k, slide) in e.slides.enumerated() {
                let g = e.design.guides[k]
                let solid =
                    g.flex == nil
                    ? e.design.turned.bodies[k + 1].solid : TurnSolid(e.design, parts: g.posed(slide).parts)
                let cut = solid.slice(z, offset: slide.x * 1000 / e.design.scale)
                for i in cut.indices where cut[i] != 0 {
                    mask[i] = 1
                    drawingMask[i] = 1
                }
            }
        }
        outline = e.design.sectionOutline(z)
        wallFringe.removeAll(keepingCapacity: true)
        if live, outline != nil {
            let w = e.nx
            for i in mask.indices where mask[i] != 0 {
                if (i >= w && mask[i - w] == 0) || (i + w < mask.count && mask[i + w] == 0)
                    || (i % w > 0 && mask[i - 1] == 0) || (i % w < w - 1 && mask[i + 1] == 0)
                {
                    wallFringe.append(i)
                }
            }
        }
        if !live && !e.design.spatial { playing = false }
        render()
    }
    func setView(_ three: Bool) {
        model = three
        fit()
    }
    func export() {
        playing = false
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Valve.obj"
        if panel.runModal() == .OK, let u = panel.url {
            do { try Hull(e, limit: nil).obj().write(to: u, atomically: true, encoding: .utf8) } catch {
                message = error.localizedDescription
            }
        }
    }
    func modify(_ p: Part, key: String, values: [String]) {
        guard !changed else {
            message = "Build pending edits first."
            return
        }
        var rows = source.components(separatedBy: "\n")
        guard rows.indices.contains(p.line) else { return }
        guard let group = e.design.groups[p.line], p.id.hasPrefix(group.0 + "."),
            let nameRange = rows[p.line].range(of: "assembly(\"\(group.0)\")")
        else {
            message = "Edit computed assembly positions in Code."
            return
        }
        var newID = p.id
        if key == "at", values.count == 2, let x = Double(values[0]), let y = Double(values[1]) {
            let tail = rows[p.line][nameRange.upperBound...]
            guard
                let loc = tail.range(
                    of: #"^\.at\(\s*mm\([-+0-9.]+\),\s*mm\([-+0-9.]+\)\s*\)"#, options: .regularExpression)
            else {
                message = "Edit computed positions in TypeScript."
                return
            }
            let a = group.1 + (x - p.x) * e.design.scale
            let b = group.2 + (y - p.y) * e.design.scale
            rows[p.line].replaceSubrange(loc, with: ".at(mm(\(a)), mm(\(b)))")
        } else if key == p.kind {
            rows[p.line].replaceSubrange(nameRange, with: "assembly(\"\(values[0])\")")
            newID = values[0] + String(p.id.dropFirst(group.0.count))
            for i in rows.indices {
                rows[i] = rows[i].replacingOccurrences(of: "\"" + group.0 + ".", with: "\"" + values[0] + ".")
            }
        }
        if editInPlace(rows.joined(separator: "\n")) { pick(newID) }
    }
    func rename() {
        guard let p = part else { return }
        guard !draftName.isEmpty, draftName.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
            message = "Use letters, digits and underscores."
            return
        }
        modify(p, key: p.kind, values: [draftName])
    }
    func deletePart() {
        guard !changed, let p = part else { return }
        var rows = source.components(separatedBy: "\n")
        guard rows.indices.contains(p.line), rows[p.line].trimmed.hasPrefix("engine.add(assembly("),
            !rows[p.line].contains(";"), rows[p.line].components(separatedBy: "assembly(").count == 2
        else {
            message = "Remove reusable assemblies in Code."
            return
        }
        rows.remove(at: p.line)
        if editInPlace(rows.joined(separator: "\n")) { pick("") }
    }
    func select(at point: CGPoint) -> Part? {
        let d = e.design
        if live, d.spatial,
            let hit = e.mechanism().last(where: { part in
                guard part.0.contains(point) else { return false }
                guard let shape = part.3 else { return true }
                return shape.contains(CGPoint(x: point.x - part.0.minX + shape.bounds.minX, y: point.y))
            })
        {
            return d.parts.first { $0.id == hit.2 }
        }
        if live, let a = d.spool, a.lands(e.fraction).contains(where: { $0.contains(point) }) { return a.body }
        if live, let m = d.membrane,
            e.seal.pad(m).contains(point)
                || e.seal.profile(m).contains(where: { hypot($0.x - point.x, $0.y - point.y) < 0.55 })
        {
            return m
        }
        for f in e.bodies.reversed() where live && f.grid().contains(Int(point.y * 4) * nx + Int(point.x * 4)) {
            return f.part
        }
        return d.parts.reversed().first { p in
            p.active(z) && !p.moving && p.bounds.contains(point) && (p.polygon?.contains(point) ?? true)
                && (!p.circular || hypot(point.x - p.x, point.y - p.y) <= p.w)
        }
    }
    func relocate(_ p: Part, _ dx: Double, _ dy: Double) {
        let x = ((p.x + dx) * 4).rounded() / 4
        let y = ((p.y + dy) * 4).rounded() / 4
        modify(p, key: "at", values: [String(x), String(y)])
    }
    @Published var source = examples[initialAssembly].1
    @Published var selected = initialAssembly
    @Published var field = Field.pressure { didSet { render() } }
    @Published var tool = Tool.move
    @Published var palette = Palette.ocean { didSet { render() } }
    @Published var showPlane = true { didSet { if model { render() } } }
    var planeVisible: Bool {
        e.design.settings.device?.scene == nil && model && clip && live && showPlane
            && e.design.settings.device?.tensile != true
    }
    @Published var emphasizeSlowFlow = false { didSet { if model { renderCamera() } } }
    @Published var streamlines = false { didSet { if model { renderCamera() } } }
    @Published var arrows = true { didSet { if model { render() } } }
    @Published var labels = true
    private(set) var wallClock = RunClock()
    @Published var playing = false {
        didSet {
            playbackEpoch &+= 1
            wallClock.setRunning(playing && recording == nil)
            metrics = PlaybackMetrics()
        }
    }
    var recording: Recording? {
        didSet {
            wallClock.setRunning(playing && recording == nil)
            if playing && recording == nil {
                metrics = PlaybackMetrics()
                schedule = PlaybackSchedule()
            }
        }
    }
    var marks = [Int]()
    var playbackEpoch = 0 {
        didSet { schedule = PlaybackSchedule() }
    }
    var framePending = false
    var worker: Engine?
    @Published var showRates = true
    @Published var showStress = false
    var metrics = PlaybackMetrics()
    var playbackSpeed: Double? { metrics.speed }
    @Published var adaptive = false
    private var schedule = PlaybackSchedule()
    private var adaptivePace = PlaybackPace.fastest
    var playbackPace: PlaybackPace { adaptive && e.design.spatial ? adaptivePace : .fixed(rate) }
    var playbackModeLabel: String { playbackPace.label }
    var playbackBatch: Int {
        schedule.batch(playbackPace, step: e.steps, dt: e.timeStep, smooth: metrics.batch)
    }
    private var batchReady: Bool {
        schedule.ready(playbackPace, batch: playbackBatch, dt: e.timeStep, at: ProcessInfo.processInfo.systemUptime)
    }
    func selectPace(_ mode: PlaybackPace) {
        guard mode != playbackPace else { return }
        if case let .fixed(ticks) = mode {
            rate = ticks
            adaptive = false
        } else {
            guard e.design.spatial else { return }
            adaptivePace = mode
            adaptive = true
        }
        if e.design.spatial {
            // Invalidate a pending solve without pausing or resetting the run.
            playbackEpoch &+= 1
            metrics = PlaybackMetrics()
        }
    }
    func tick() {
        if playing && recording == nil && metrics.sample(dt: e.timeStep) {
            objectWillChange.send()
        }
        guard playing, !framePending else { return }
        if recording != nil {
            seek(e.steps + rate, pause: false)
            return
        }
        guard batchReady else { return }
        if worker == nil {
            do { worker = try Engine(playbackFor: e) } catch {
                playing = false
                message = error.localizedDescription
                return
            }
        }
        guard let worker else { return }
        worker.copyState(from: e)
        submit(worker, playbackEpoch)
    }
    private func submit(_ worker: Engine, _ token: Int) {
        let batch = playbackBatch
        if worker.cadence.automatic != adaptive {
            worker.cadence.automatic = adaptive
            worker.cache()
        }
        worker.watching = true
        worker.breakpoint = false
        worker.hits.removeAll()
        framePending = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let before = worker.cadence.iterations
            let initial = worker.steps
            let start = ProcessInfo.processInfo.systemUptime
            worker.advance(batch)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let completed = worker.steps - initial
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.framePending = false
                guard self.playing, self.playbackEpoch == token else { return }
                let value = self.e.manual
                self.e.copyState(from: worker)
                self.acceptEvents(worker)
                let changedTarget = self.e.manual != value
                if changedTarget { self.e.setManual(value) }
                self.metrics.completed(completed, seconds: elapsed, gasPasses: worker.cadence.iterations - before)
                self.schedule.completed(self.playbackPace, steps: completed, dt: self.e.timeStep,
                                        seconds: elapsed, at: ProcessInfo.processInfo.systemUptime)
                // Keep large spatial solves running while the UI paints the private
                // snapshot. An edit, pause or seek invalidates the in-flight epoch.
                if self.playing && token == self.playbackEpoch && !changedTarget
                    && self.e.failure == nil && self.e.design.spatial && self.batchReady
                    && self.recording == nil && (self.adaptive || (self.e.count > 100000 && self.rate >= 32))
                {
                    self.submit(worker, token)
                }
                let paintStart = ProcessInfo.processInfo.systemUptime
                self.render()
                self.metrics.painted(seconds: ProcessInfo.processInfo.systemUptime - paintStart)
            }
        }
    }
    @Published var rate = 16
    @Published var message = ""
    @Published var image: CGImage? { didSet { if !model && image != nil { metrics.didRender() } } }
    @Published var port = 0
    var committed = examples[initialAssembly].1
    var hasBuild = true
    var changed: Bool { !hasBuild || source != committed }
    var baseline = examples[initialAssembly].1
    var undo: [String] = []
    init(_ engine: Engine) throws {
        e = engine
        do { renderer = try ModelRenderer(engine) } catch { message = error.localizedDescription }
        rate = engine.design.settings.rate ?? 128
        adaptive = engine.design.settings.adaptive == true
        model = engine.design.settings.mode == "3d"
        if let start = engine.design.settings.z { z = start / engine.design.scale; clip = true }
        if CommandLine.arguments.contains("--model") { model = true }
        if CommandLine.arguments.contains("--solid") {
            model = true
            clip = false
        }
        refreshSection()
    }
    var species: [Field] {
        let gases = e.design.gases
        var fields: [Field] = []
        if Set(gases.map(\.helium)).count > 1 { fields.append(.helium) }
        if Set(gases.map(\.oxygen)).count > 1 { fields.append(.oxygen) }
        return fields
    }
    private var fieldSamples = [Float]()
    private(set) var fieldScale = Field.pressure.scale
    private(set) var transfer = ColourTransfer(.pressure, Field.pressure.scale, true)
    private var linearFields = Set<Field>()
    var curved: Bool { !linearFields.contains(field) && field.supportsCurve }
    func toggleCurve() {
        if curved { linearFields.insert(field) } else { linearFields.remove(field) }
        render()
    }
    private var cameraPixels: [UInt32]?
    // A camera change never changes the solved field or its colour range.
    func renderCamera() {
        if model, planeVisible, let pix = cameraPixels {
            let hull = Hull(e, limit: z, valve: valveCamera, focus: orbitCenter, separateHousing: true)
            let transform = ModelRenderer.transform(hull, yaw, pitch, zoom, orbitOffset)
            let unit = Float(max(1, canvasSize.width)) * Float(zoom) / (90 * hull.fit)
            let plane = FlowPlane(e, pixels: pix, z: z, vectors: arrows, traces: streamlines, emphasize: emphasizeSlowFlow, transform: transform, unit: unit)
            surface = renderer?.render(hull, yaw, pitch, zoom, pan: orbitOffset, flow: plane)
            if surface == nil { message = "Could not render 3D." }
        } else {
            render()
        }
    }
    func render() {
        cameraPixels = nil
        let nx = e.nx
        let ny = e.ny
        let count = e.design.planeCount
        if rotation.count != count { rotation = [Float](repeating: 0, count: count) }
        if let f = e.failure {
            playing = false
            message = f
            return
        }
        if let d = e.design.settings.device, d.diagram {
            if d.viscous { renderLattice(d) } else { image = nil }
            return
        }
        if model && !planeVisible {
            surface = renderer?.render(
                Hull(e, limit: clip ? z : nil, valve: valveCamera, focus: orbitCenter, separateHousing: true),
                yaw, pitch, zoom,
                pan: orbitOffset)
            if surface == nil { message = "Could not render 3D." }
            return
        }
        var pix = [UInt32](repeating: 0, count: count)
        let layer = layerOffset
        let cells = e.cells.advanced(by: layer)
        if self.field == .curl && live {
            guard let values = e.vorticity(layer: layer) else {
                message = "Vorticity calculation failed."
                playing = false
                return
            }
            rotation = Array(values.prefix(count))
        }
        let curl = rotation
        let walls = e.solid.advanced(by: layer)
        let field = self.field
        let active = live
        let mask = self.mask
        let table = palette.table
        // Scan the actual open cells, including local extrema outside the
        // seeded chamber range. Keep the numeric data unchanged for probes.
        if fieldSamples.count != count { fieldSamples = [Float](repeating: 0, count: count) }
        var (low, high, unit) = field.scale
        if active {
            // Fit the low end around ambient for pressure and density.
            // Expand immediately if a rarefaction takes it below that band.
            let bottom: Float = (field == .pressure || field == .density) ? 0.95 : Float(low)
            let bounds = FieldRaster.sample(field, cells: cells, walls: walls, volume: layer != 0,
                                            curl: curl, values: &fieldSamples, bounds: .init(bottom, Float(high)))
            low = floor(Double(bounds.x) * 10) / 10
            high = field == .mach ? ceil(Double(bounds.y) * 10) / 10 : ceil(Double(bounds.y))
        }
        fieldScale = (low, high, unit)
        let mapping = ColourTransfer(field, fieldScale, curved)
        transfer = mapping
        if active { mapping.prepare(&fieldSamples) }
        let specimen = e.design.settings.device?.tensile == true || e.design.settings.device?.scene != nil
        let wallPixel: UInt32 = model ? 0 : 0xfff6_f6f5
        let rawCells = inspectCells
        FieldRaster.paint(&pix, samples: fieldSamples, mapping: mapping, table: table, mask: mask,
                          walls: walls, wallPixel: wallPixel, active: active, raw: rawCells, specimen: specimen)
        // Extend neighbouring gas colours under the vector silhouette to avoid
        // displaying the square edges of partially covered cells. Display only.
        if active && !rawCells {
            func fringe(_ i: Int) {
                guard i >= 0, i < count else { return }
                for j in [i - 1, i + 1, i - nx, i + nx]
                where j >= 0 && j < count && walls[j] == 0 && (j / nx == i / nx || j % nx == i % nx) {
                    pix[i] = pix[j]
                    return
                }
            }
            if !model {
                for i in wallFringe { fringe(i) }
            }
            for (k, b) in e.design.guides.enumerated() {
                let state = e.slides[k]
                for i in b.posed(state).grid { fringe(i + state.shift) }
                // A sub-cell gap has a shared face, not a row of gas cells.
                // Extend the measured upstream colour beneath the lip cap.
                // Leave the raw occupancy and numerical probes untouched.
                if let flex = b.flex {
                    let pose = flex.poses[flex.index(state.bend)]
                    let left = pose.tip.lowerBound + state.shift
                    let right = pose.tip.upperBound + state.shift
                    if pose.openFraction > 0 && walls[left - 1] == 0 && walls[right + 1] == 0 {
                        let upwind = state.lipFlow >= 0 ? left - 1 : right + 1
                        for i in left...right { pix[i] = pix[upwind] }
                    }
                }
            }
            if !planarProfiles.isEmpty && (model || outline == nil) {
                for i in 0..<count where mask[i] != 0 && drawingMask[i] == 0 { fringe(i) }
            }
        }
        if model {
            cameraPixels = pix
            renderCamera()
            return
        }
        let data = pix.withUnsafeBytes { Data($0) } as CFData
        image = CGImage(
            width: nx, height: ny, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: nx * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: .init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
    func run(_ n: Int) {
        e.watching = true
        e.advance(n)
        e.watching = false
        acceptEvents(e)
        render()
    }
    func reset() {
        playing = false
        wallClock = RunClock()
        message = ""
        recording = nil
        marks.removeAll()
        e.reset()
        refreshSection()
    }
    @discardableResult func apply(_ text: String, remember: Bool = true) -> Bool {
        playing = false
        do {
            let d = try Design(text)
            if remember && hasBuild && committed != text {
                undo.append(committed)
                if undo.count > 64 { undo.removeFirst() }
            }
            source = text
            committed = text
            hasBuild = true
            if e.nx != d.nx || e.ny != d.ny {
                valveCamera = false
                orbitCenter = nil
                orbitOffset = .zero
                zoom = 1
                pan = .zero
            }
            e.design = d
            if part == nil { pick("") }
            z = clamp(z, d.levels.first!, d.levels.last! - 0.001)
            port = 0
            let cfg = d.settings
            if let v = cfg.mode { model = v == "3d" }
            if cfg.device?.diagram == true || cfg.device?.tensile == true || cfg.device?.scene != nil {
                model = false
                z = 0
                tool = .move
            }

            if let v = cfg.z {
                z = v / d.scale
                clip = true
            }
            if let v = cfg.rate { rate = v }
            adaptive = cfg.adaptive == true
            if let v = cfg.labels { labels = v }
            reset()
            if cfg.device?.viscous == true {
                field = .curl
                palette = .balance
            }
            if d.spatial && (tool == .paper || tool == .block) { tool = .move }
            if (field == .helium || field == .oxygen) && !species.contains(field) { field = .pressure }
            if let v = cfg.quantity {
                field = v
                showPlane = true
            }
            if let v = cfg.colours { palette = v }
            if let v = cfg.vectors { arrows = v }
            if let n = cfg.steps, n > 0 { run(n) }
            if let v = cfg.playing, live, e.failure == nil { playing = v }
            if !d.warning.isEmpty && message.isEmpty { message = d.warning }
            if let blocked = d.ports.first(where: { p in
                !(0..<ny).contains(where: { j in
                    let i = j * nx + p.x
                    return abs(Double(j) + 0.5 - p.y) < p.size / 2 + 0.5 && d.wall[i] == 0 && d.wall[i - 1] == 0
                })
            }) {
                message = "Port ‘\(blocked.name)’ is covered by a wall."
            }
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
    func load(_ k: Int) {
        let txt = examples[k].1
        if apply(txt, remember: false) {
            selected = k
            file = nil
            baseline = txt
            tool = .move
            undo = []
            pick("")
            z = 0
            refreshSection()
            fit()
        }
    }
    func adjust(_ knob: Knob, _ value: Double) {
        guard !changed else { return }
        let v =
            value >= knob.hi
            ? knob.hi
            : value <= knob.lo ? knob.lo : clamp((value * 1000).rounded() / 1000, knob.lo, knob.hi)
        guard let updated = knob.replacing(in: source, with: v) else {
            message = "Adjust computed defaults in TypeScript."
            return
        }
        applyControl(updated, remember: false)
    }
    func draw(_ a: CGPoint, _ b: CGPoint) {
        guard tool != .probe, !changed else { return }
        func q(_ v: Double) -> Double { (v * 4).rounded() / 4 * e.design.scale }
        let x = q(min(a.x, b.x))
        let y = q(min(a.y, b.y))
        let w = q(abs(a.x - b.x))
        let h = q(abs(a.y - b.y))
        guard live, e.design.spatial, [.box, .disk, .cut].contains(tool) else {
            message = "Draw on the centre section."
            return
        }
        let prefix = tool == .disk ? "Disk" : (tool == .cut ? "Cut" : "Box")
        var number = 1
        while e.design.parts.contains(where: { $0.id.hasPrefix(prefix + String(number) + ".") }) { number += 1 }
        let name = prefix + String(number)
        let shape: String
        if tool == .disk {
            let r = q(hypot(w, h) / e.design.scale)
            guard r > 0 else { return }
            shape = "circle(mm(\(r)))"
        } else {
            guard w > 0 && h > 0 else { return }
            shape = "rectangle(mm(\(w)), mm(\(h)))"
        }
        let atX = tool == .disk ? q(a.x) : x
        let atY = tool == .disk ? q(a.y) : y
        let op = tool == .cut ? "subtract" : "add"
        let command =
            "engine.add(assembly(\"\(name)\").at(mm(\(atX)), mm(\(atY))).\(op)(\(shape).at(mm(0), mm(0)).name(\"Profile\")))"
        if editInPlace(source + "\n" + command) {
            pick(name + ".Profile")
            sidebar = true
            tab = 0
            tool = .move
        }
    }
    func writeExport(_ ext: String) {
        playing = false
        let panel = NSSavePanel()
        let name = (title as NSString).deletingPathExtension
        panel.nameFieldStringValue = name + "." + ext
        guard panel.runModal() == NSApplication.ModalResponse.OK, let url = panel.url else { return }
        do {
            let data = try ext == "csv" ? Data(e.csv().utf8) : jsonData(e.design.exchange())
            try data.write(to: url, options: .atomic)
        } catch { message = error.localizedDescription }
    }

}

extension Gas {
    var displayName: String { name == "Atmosphere" ? "Free air" : name.shortID }
}
