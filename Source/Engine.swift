import Foundation
import Metal

// Swift and Flow.metal share the gas-pass buffer layout and packed failure code.
private enum GasSlot {
    static let source = 0, destination = 1, walls = 2, gates = 3, parameters = 4
    static let faces = 5, outside = 6, ambient = 7, mesh = 8, volume = 9, status = 10, indices = 11, ports = 12
}
private enum GasStep {
    static let coupling = 16, initialPasses = 8, minimumPasses = 4, passPair = 2
    static let stableIntervals = 32, maximumDivisions = 16
    static let largeGrid = 100_000, diagnosticInterval = 128
    static let countIndex = 6, airIndex = 7, groupWidth = 128
    static let listGroup = MTLSize(width: groupWidth, height: 1, depth: 1)
    static let group = MTLSize(width: 16, height: 8, depth: 1)
    static let meshStride = MemoryLayout<SIMD4<Float>>.stride
    static let cellMask: UInt32 = 0xfffff, reasonMask: UInt32 = 15
    static let reasonShift = 20, passShift = 24
    static let waveLimit: UInt32 = 1
    static let resetImpulse: UInt32 = 1, addImpulse: UInt32 = 2
    static let impulseIndex = 3, passIndex = 4
}
private enum GasProperty {
    static let nitrogen = 296.8, oxygen = 259.84, helium: Float = 2077.1
    static let diatomicCv: Float = 2.5, gammaMinusOne: Float = 0.4
    static let ambientBar = 1.01325, oxygenFraction = 0.23
    static let pascalsPerBar = 1e5, cellsPerUnit = 4.0
}
private enum PassiveDrive {
    static let switchingSeconds = 0.000030, area = 2e-5, stiffness = 1000.0
    static let damping = 0.25, mass = 0.0001, travel = 0.002
}
private enum EngineText {
    static let angle = ".angle"
    static let millimetres = ".mm"
    static let returnRoute = "return"
    static let ventRoute = "vent"
    static let fixedRoute = "fixed"
    static let noGPU = "A Metal device is required. Run locally on a Mac with Metal enabled."
    static let resource = "Flow"
    static let shaderExtension = "metal"
    static let shaderFile = "Flow.metal"
    static let advance = "advance"
    static let regular = "advanceRegular"
    static let air = "advanceAirTiles"
    static let missingKernel = "Missing Metal kernel"
    static let curl = "curlField"
    static let missingCurl = "Cannot initialize Metal vorticity field"
    static let lattice = "lattice"
    static let missingLattice = "Missing viscous solver"
    static let memory = "Could not allocate playback buffers"
    static let invalidLoad = "Non-finite load"
    static let stability = "Stability check failed. Reset and try a smaller pressure difference."
    static let empty = "Empty chamber"
    static let retryMemory = "Cannot allocate Metal retry buffers."
    static let command = "Metal command allocation failed"
    static let wave = "Wave-speed limit"
    static let invalid = "Nonphysical gas state"
    static func rejection(_ status: UInt32, nx: Int, planeCount: Int, steps: Int, divisions: Int) -> String {
        let index = Int(status & GasStep.cellMask)
        let code = (status >> GasStep.reasonShift) & GasStep.reasonMask
        let reason = code == GasStep.waveLimit ? wave : invalid
        let location = index < planeCount
            ? "cell (\(index % nx), \(index / nx))" : "volume cell \(index - planeCount)"
        let step = steps + Int(status >> GasStep.passShift) / divisions + 1
        return "\(reason) at \(location) during step \(step) even at 1/\(divisions) Δt. Last accepted step \(steps)."
    }
}

let nx = 256
let ny = 112
let count = nx * ny
let dx = 0.00025
let depth = 0.010
let dt = 0.00000008
let volume = dx * dx * depth
let initialT = 300.0
func gasR(_ y: Double) -> Double { GasProperty.nitrogen * (1 - y) + GasProperty.oxygen * y }
func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double { min(hi, max(lo, v)) }

struct Cell {
    var q = SIMD4<Float>.zero
    var s = SIMD4<Float>.zero
    var helium: Float { max(0, s.z) / q.x }
    var mixtureR: Float { Float(GasProperty.nitrogen) - Float(GasProperty.nitrogen - GasProperty.oxygen) * oxygen + (GasProperty.helium - Float(GasProperty.nitrogen)) * helium }
    var gm1: Float {
        if s.z <= 0 { return GasProperty.gammaMinusOne }
        let r = mixtureR
        return r / (GasProperty.diatomicCv * r - GasProperty.helium * helium)
    }
    var pressure: Float { gm1 * (q.w - 0.5 * (q.y * q.y + q.z * q.z) / q.x) }
    var speed: Float { (q.y * q.y + q.z * q.z).squareRoot() / q.x }
    var origin: Float { s.w / q.x }
    var oxygen: Float { s.x / q.x }
    var mach: Float { speed / ((1 + gm1) * pressure / q.x).squareRoot() }
    var kelvin: Float { pressure / (q.x * mixtureR) }
}
struct Sample {
    var generator = GeneratorState()
    var slides = [SlideState]()
    var heliumMass = 0.0
    // Plane, tank, cylinder head side and spring side peak gas speeds.
    var speeds = SIMD4<Float>.zero
    var time = 0.0, mass = 0.0, energy = 0.0, species = 0.0, peak = 0.0, opening = 0.0
    var taggedMass = 0.0, sealTravel = 0.0, sealBow = 0.0, sealLoad = 0.0
    var temperature = SIMD8<Double>.zero
    var pressure = SIMD8<Double>.zero
    var flow = SIMD16<Double>.zero
    var density = SIMD8<Double>.zero
    var inventory = SIMD8<Double>.zero
    var channels = SIMD16<Double>.zero
    var angles = SIMD16<Double>.zero
    var portFractions = SIMD16<Double>.zero
}
struct EngineFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
final class Engine {
    var nx: Int { design.nx }
    var ny: Int { design.ny }
    var count: Int { design.count }
    static let capacity = 830000
    let device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLComputePipelineState
    private(set) var buffers: [MTLBuffer]
    let walls: MTLBuffer
    private let airPipeline: MTLComputePipelineState
    private let regularPipeline: MTLComputePipelineState
    private var gasIndices: MTLBuffer?
    private var portBuffer: MTLBuffer?
    // Installed once per reset or edit. Both sides of an uninterrupted
    // playback handoff already have identical zone, face and outside maps.
    private final class RegionStamp {}
    private var regions = RegionStamp()
    private var trial: MTLBuffer?
    private var gasStatus: MTLBuffer?
    private(set) var retries = 0, substeps = 1
    // The mechanical clock stays fixed. Auto adapts the number of finite-volume
    // passes inside a full coupling interval. Keep the decision with the state
    // for deterministic rewind and worker handoff.
    struct GasCadence {
        var automatic = false
        var passes = GasStep.initialPasses
        var accepted = 0
        var lastFraction = 1.0
        var iterations = 0
    }
    var cadence = GasCadence()
    var cells: UnsafeMutablePointer<Cell> { buffers[steps % 2].contents().assumingMemoryBound(to: Cell.self) }
    var solid: UnsafeMutablePointer<UInt8> { walls.contents().assumingMemoryBound(to: UInt8.self) }
    var design: Design
    let diagnostics: MetalDiagnostics?
    let meshBuffer: MTLBuffer
    let faceBuffer: MTLBuffer
    let outside: MTLBuffer
    let latticePipeline: MTLComputePipelineState
    let curlPipeline: MTLComputePipelineState
    let curlBuffer: MTLBuffer
    var bodies = [Flap]()
    var watching = false, breakpoint = false
    var hits = [(Int, String)]()
    var pull: (Int, Double)?
    var materialState = SolidState()
    var seal = SealState()
    var occupied = [[Int]]()
    var generator = GeneratorState()
    var manual = 0.0, switched = false
    var steps = 0, lift = 0.0, velocity = 0.0
    var slides = [SlideState]()
    var sample = Sample(), initial = Sample()
    var fraction: Double {
        if design.spatial { return manual }
        if let a = design.settings.device {
            if a.scene != nil { return 0 }
            if a.indexed { return phase }
            if a.tensile { return materialState.strain / a.maxStrain! }
            return a.reactor ? progress(a) : clamp(lift / a.distance)
        }
        switch design.drive {
        case .slider(let joint): return lift / joint.stroke
        case .manual: return design.spool == nil ? manual : lift
        case .spring: return lift / 0.002
        case .shuttle: return lift
        case .timed(let rise): return clamp((controlTimeUS - design.trigger) / rise)
        }
    }
    private var controlTimeUS: Double { Double(steps - steps % GasStep.coupling) * dt * 1e6 }
    func opening(_ p: Port) -> Double {
        if let spool = design.spool, spool.controls(p) { return 2 * spool.window(p, fraction).1 / p.size }
        if let link = design.links[p.name] {
            let val: Double
            if link.source.hasSuffix(EngineText.angle) {
                val =
                    (bodies.first(where: { $0.hinge + EngineText.angle == link.source })?.angle ?? 0) * 180 / Double.pi
            } else {
                val = link.source.hasSuffix(EngineText.millimetres) ? lift * 1000 : fraction
            }
            return clamp((val - link.low) / (link.high - link.low))
        }
        switch p.route {
        case EngineText.returnRoute: return 1 - actualTravel
        case EngineText.ventRoute: return controlTimeUS >= design.trigger ? 1 : 0
        case EngineText.fixedRoute: return 1
        default: return actualTravel
        }
    }
    var gate: [SIMD2<Float>] {
        var array = [SIMD2<Float>](repeating: .zero, count: 12)
        for (i, p) in design.ports.enumerated() {
            let (y, w) = portWindow(p)
            array[i] = .init(Float(y), Float(w))
        }
        return array
    }
    struct Checkpoint {
        var generator: GeneratorState
        var step: Int, lift: Double, velocity: Double, switched: Bool, manual: Double
        var slides = [SlideState]()
        var cadence: GasCadence
        var partial: Data?
        var bytes: Data, parts: [Flap], seal: SealState, pull: (Int, Double)?, material: SolidState
    }
    var checkpoints = [Checkpoint]()
    func cache() {
        let bytes =
            design.settings.device?.scene == nil
            ? Data(bytes: cells, count: count * MemoryLayout<Cell>.stride) : Data()
        if checkpoints.last?.step == steps { checkpoints.removeLast() }
        checkpoints.append(
            .init(
                generator: generator, step: steps, lift: lift, velocity: velocity, switched: switched,
                manual: manual, slides: slides, cadence: cadence,
                partial: design.spatial && steps % GasStep.coupling != 0 ? Data(bytes: mesh, count: count * GasStep.meshStride) : nil,
                bytes: bytes,
                parts: bodies, seal: seal, pull: pull, material: materialState))
        let limit = design.settings.device?.scene == nil ? max(5, min(34, 96_000_000 / (count * 32))) : 512
        if checkpoints.count > limit { checkpoints.removeFirst() }
    }
    // Restore a complete conserved state, including the actuator, then discard the abandoned future.
    func rewind(_ target: Int) {
        guard let cp = checkpoints.min(by: { abs($0.step - target) < abs($1.step - target) }) else { return }
        cadence = cp.cadence
        steps = cp.step
        lift = cp.lift
        velocity = cp.velocity
        switched = cp.switched
        manual = cp.manual
        generator = cp.generator
        failure = nil
        bodies = cp.parts
        seal = cp.seal
        pull = cp.pull
        materialState = cp.material
        slides = cp.slides
        rebuildMask()
        if let partial = cp.partial {
            partial.withUnsafeBytes {
                meshBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: count * GasStep.meshStride)
            }
        }
        if !cp.bytes.isEmpty {
            cp.bytes.withUnsafeBytes {
                buffers[steps % 2].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            }
        }
        history.removeAll(where: { $0.time > Double(steps) * timeStep })
        checkpoints.removeAll(where: { $0.step > steps })
        measure()
        if history.isEmpty { history = [sample] }
    }
    var history: [Sample] = []
    var failure: String?
    init(initialDesign: Design? = nil) throws {
        let count = Engine.capacity
        guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else {
            throw EngineFailure(EngineText.noGPU)
        }
        self.device = gpu
        self.queue = queue
        let url =
            Bundle.main.url(forResource: EngineText.resource, withExtension: EngineText.shaderExtension)
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent(EngineText.shaderFile)
        let source = try String(contentsOf: url, encoding: .utf8)
        let options = MTLCompileOptions()
        options.mathMode = .safe
        let lib = try gpu.makeLibrary(source: source, options: options)
        diagnostics = try MetalDiagnostics.make(gpu, lib)
        guard let function = lib.makeFunction(name: EngineText.advance),
              let air = lib.makeFunction(name: EngineText.air),
              let regular = lib.makeFunction(name: EngineText.regular) else {
            throw EngineFailure(EngineText.missingKernel)
        }
        pipeline = try gpu.makeComputePipelineState(function: function)
        airPipeline = try gpu.makeComputePipelineState(function: air)
        regularPipeline = try gpu.makeComputePipelineState(function: regular)
        guard let curl = lib.makeFunction(name: EngineText.curl),
            let result = gpu.makeBuffer(length: count * 4, options: .storageModeShared)
        else { throw EngineFailure(EngineText.missingCurl) }
        guard let kernel = lib.makeFunction(name: EngineText.lattice) else {
            throw EngineFailure(EngineText.missingLattice)
        }
        latticePipeline = try gpu.makeComputePipelineState(function: kernel)
        curlPipeline = try gpu.makeComputePipelineState(function: curl)
        curlBuffer = result
        buffers = (0..<2).map { _ in
            gpu.makeBuffer(length: count * MemoryLayout<Cell>.stride, options: .storageModeShared)!
        }
        walls = gpu.makeBuffer(length: count, options: .storageModeShared)!
        outside = gpu.makeBuffer(length: count, options: .storageModeShared)!
        meshBuffer = gpu.makeBuffer(length: count * GasStep.meshStride, options: .storageModeShared)!
        faceBuffer = gpu.makeBuffer(length: count, options: .storageModeShared)!
        design = try initialDesign ?? Design(examples[initialAssembly].1)
        reset()
    }
    // Reuse immutable GPU pipeline states. Only the solver's mutable buffers
    // are private to the worker. copyState runs before the first dispatch.
    init(playbackFor source: Engine) throws {
        let count = Engine.capacity
        device = source.device
        queue = source.queue
        pipeline = source.pipeline
        regularPipeline = source.regularPipeline
        airPipeline = source.airPipeline
        diagnostics = try source.diagnostics.map { try MetalDiagnostics(source.device, $0.blocks, $0.stripes) }
        latticePipeline = source.latticePipeline
        curlPipeline = source.curlPipeline
        design = source.design
        func allocate(_ bytes: Int) throws -> MTLBuffer {
            guard let b = source.device.makeBuffer(length: bytes, options: .storageModeShared) else {
                throw EngineFailure(EngineText.memory)
            }
            return b
        }
        buffers = try source.buffers.map { try allocate($0.length) }
        walls = try allocate(count)
        outside = try allocate(count)
        meshBuffer = try allocate(count * GasStep.meshStride)
        faceBuffer = try allocate(count)
        curlBuffer = try allocate(count * 4)
    }
    func setManual(_ value: Double) {
        guard case .manual = design.drive else { return }
        manual = clamp(value)
        updateReadouts()
        if history.last?.time == sample.time { history[history.count - 1] = sample }
        cache()
    }
    func installRegions() {
        regions = RegionStamp()
        portBuffer = design.ring?.ports?.records.withUnsafeBytes {
            device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
        gasIndices = design.gasPartition?.indices.withUnsafeBytes {
            device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
        if design.gasPartition != nil && gasIndices == nil { failure = EngineText.memory }
        let exterior = outside.contents().assumingMemoryBound(to: UInt8.self)
        let zones =
            usesMetalDiagnostics ? diagnostics?.zones.contents().assumingMemoryBound(to: UInt8.self) : nil
        for i in 0..<count {
            exterior[i] = design.zone[i] == design.air ? 1 : 0
            zones?[i] = UInt8(truncatingIfNeeded: design.zone[i])
        }
        for i in design.supplyCells { exterior[i] = 2 }
        design.faces.withUnsafeBytes {
            faceBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: design.planeCount)
        }
    }
    func reset() {
        design.runningStep = nil
        retries = 0
        substeps = 1
        cadence = GasCadence()
        steps = 0
        generator = GeneratorState(
            target: design.settings.generator?.target ?? 0, rate: design.settings.generator?.rate ?? 0,
            active: design.settings.generator?.active ?? false)
        slides = design.guides.map { _ in SlideState(pitch: design.spacing) }
        pull = nil
        materialState = SolidState()
        materialState.solids = design.settings.device?.scene?.initial ?? []
        hits.removeAll()
        breakpoint = false
        lift = 0
        velocity = 0
        failure = nil
        switched = false
        if case .manual(let a) = design.drive {
            manual = a
            if design.spool != nil { lift = a }
        }
        bodies = design.flaps
        seal = SealState(position: (design.membrane?.w ?? 0) * fraction * 0.001)
        seal.contact = design.elastomer.stiffness * max(0, design.elastomer.compression - seal.travel)
        rebuildMask()
        installRegions()
        let marker = design.marker
        for i in 0..<count where !design.gases.isEmpty {
            let g = design.gases[max(0, design.zone[i])]
            let y = g.oxygen
            let p = g.bar * GasProperty.pascalsPerBar
            let R = gasR(y) + (2077.1 - 296.8) * g.helium
            let rho = p / (R * design.temperature)
            let internalEnergy = g.helium == 0 ? p / 0.4 : p * (2.5 - 2077.1 * g.helium / R)
            cells[i] = Cell(
                q: .init(Float(rho), 0, 0, Float(internalEnergy)),
                s: .init(Float(rho * y), 0, Float(rho * g.helium), design.zone[i] == marker ? Float(rho) : 0))
        }
        if let a = design.settings.device, a.viscous { advanceLattice(a, 0) }
        measure()
        initial = sample
        history = [sample]
        checkpoints.removeAll()
        cache()
    }
    func rebuildMask() {
        design.wall.withUnsafeBytes {
            walls.contents().copyMemory(from: $0.baseAddress!, byteCount: design.planeCount)
        }
        if let r = design.ring { solid.advanced(by: design.planeCount).update(from: r.mask, count: r.extra) }
        if design.spatial { resetMesh() }
        maskSpool()
        occupied = bodies.map { $0.grid() }
        for part in occupied { for i in part { solid[i] = 1 } }
    }
    // Hinged plates integrate pressure moments on exposed cell faces. Solid
    // rasterisation is a split approximation. Newly exposed cells use an
    // adjacent field value and do not enforce swept-volume conservation.
    func moveParts() {
        let h = Double(GasStep.coupling) * dt
        let area = dx * depth
        let mask = solid
        let data = cells
        for k in bodies.indices {
            var f = bodies[k]
            let p = f.pivot
            var torque = 0.0
            let old = occupied[k]
            for i in old {
                let x = (Double(i % nx) + 0.5) * dx - p.x * 0.001
                let y = (Double(i / nx) + 0.5) * dx - p.y * 0.001
                func pressure(_ j: Int) -> Double {
                    mask[j] == 0
                        ? (Double(data[j].pressure) - (design.settings.ambient ?? GasProperty.ambientBar) * GasProperty.pascalsPerBar) * area : 0
                }
                if i % nx > 0 { torque -= y * pressure(i - 1) }
                if i % nx < nx - 1 { torque += y * pressure(i + 1) }
                if i >= nx { torque += x * pressure(i - nx) }
                if i < count - nx { torque -= x * pressure(i + nx) }
            }
            let m = f.mg * 1e-6
            let L = f.part.h * 0.001
            let w = f.part.w * 0.001
            let arm = L / 2 - f.lowerArm * 0.001
            let inertia = m * ((L * L + w * w) / 12 + arm * arm)
            if let target = pull, target.0 == k {
                // Critically damped torsional spring driving the existing hinge.
                let wn = 25000.0
                torque += inertia * (wn * wn * (target.1 - f.angle) - 2 * wn * f.omega)
            }
            f.torque = torque
            if !torque.isFinite {
                failure = EngineText.invalidLoad
                return
            }
            f.omega +=
                (torque / inertia + m * (design.settings.gravity ?? 9.81) * arm * sin(f.angle) / inertia - f
                    .damping * f.omega) * h
            let previous = f.angle
            f.angle = clamp(f.angle + clamp(f.omega * h, -0.12 / f.part.h, 0.12 / f.part.h), 0, f.limit)
            if f.angle == 0 || f.angle == f.limit { f.omega = 0 }
            if f.angle != previous {
                let next = f.grid()
                let c = cos(f.angle)
                let s = sin(f.angle)
                let x = p.x + f.upperArm * s + f.part.w * c / 2
                let left = p.x - f.lowerArm * s - f.part.w * c / 2
                let y = p.y + f.lowerArm * c + f.part.w * s / 2
                let top = p.y - f.upperArm * c - f.part.w * s / 2
                for i in old { mask[i] = 0 }
                if next.isEmpty || left < 0 || x > 64 || y > 28 || top < 0
                    || next.contains(where: {
                        mask[$0] != 0 || design.faces[$0] != 0
                            || ($0 % nx < nx - 1 && design.faces[$0 + 1] != 0)
                            || design.zone[$0] != design.zone[old[0]]
                    })
                {
                    f.angle = previous
                    f.omega = 0
                    for i in old { mask[i] = 1 }
                } else {
                    for i in next { mask[i] = 1 }
                    if next != old {
                        let oldSet = Set(old)
                        for i in old where mask[i] == 0 {
                            for j in [i - 1, i + 1, i - nx, i + nx]
                            where j >= 0 && j < count && abs(i % nx - j % nx) <= 1 && mask[j] == 0
                                && !oldSet.contains(j) && design.zone[j] == design.zone[i]
                            {
                                data[i] = data[j]
                                data[i].s.y = 0
                                break
                            }
                        }
                    }
                    occupied[k] = next
                }
            }
            bodies[k] = f
        }
    }
    func measure() {
        if let a = design.settings.device, a.uniform {
            uniformState(a, paint: true)
            return
        }
        var a = Sample()
        a.time = Double(steps) * timeStep
        a.slides = slides
        let volume = design.cellVolume
        let weights = mesh
        let spatial = design.spatial
        var totals = SIMD8<Double>.zero
        a.opening = fraction
        if usesMetalDiagnostics, let diagnostics {
            do {
                try diagnostics.measure(self, sample: &a, totals: &totals)
            } catch {
                failure = error.localizedDescription
                return
            }
        } else {
            let data = cells
            let mask = solid
            let zones = design.zone
            let faces = design.faces
            let n = count
            let plane = design.planeCount
            let nx = self.nx
            let cellVolume = volume
            let tags = outside.contents().assumingMemoryBound(to: UInt8.self)
            let (speedWindow, divider) = cylinderWindow
            let barrel = headRegion
            for i in 0..<n where mask[i] == 0 {
                let c = data[i]
                let angular = i >= plane ? c.s.y : 0
                let p = Double(c.pressure - 0.5 * c.gm1 * angular * angular / c.q.x)
                if c.s.z < 0 || !(c.helium + c.oxygen <= 1.0002) || !p.isFinite || !(p > 0)
                    || !(c.origin >= -0.0001 && c.origin <= 1.0001)
                    || !(c.oxygen >= -0.0001 && c.oxygen <= 1.0001)
                {
                    failure = EngineText.stability
                    return
                }
                var k = zones[i]
                if i < plane {
                    a.speeds.x = max(a.speeds.x, c.speed)
                    if spatial {
                        if tags[i] == 2 { a.speeds.y = max(a.speeds.y, c.speed) }
                        if speedWindow.z > 0 {
                            let x = Int32(i % nx)
                            let y = Int32(i / nx)
                            if x >= speedWindow.x && x < speedWindow.y && y >= speedWindow.z
                                && y < speedWindow.w
                            {
                                if x < divider {
                                    if let barrel { k = barrel }
                                    a.speeds.z = max(a.speeds.z, c.speed)
                                } else {
                                    a.speeds.w = max(a.speeds.w, c.speed)
                                }
                            }
                        }
                    }
                }
                let capacity = spatial ? Double(weights[i].x) : 1
                let volume = capacity * cellVolume
                if spatial {
                    a.temperature[k] +=
                        (angular == 0 ? Double(c.kelvin) : p / Double(c.q.x * c.mixtureR)) * capacity
                }
                a.pressure[k] += p * capacity
                totals[k] += capacity
                a.inventory[k] += Double(c.q.x) * volume
                if i < plane && c.s.y != 0 && i % nx < nx - 1 && faces[i + 1] >= 2 {
                    a.flow[Int(faces[i + 1]) - 2] += Double(c.s.y) * dx * depth * 1000
                }
                a.mass += Double(c.q.x) * capacity
                a.energy += Double(c.q.w) * capacity
                a.species += Double(c.s.x) * capacity
                a.heliumMass += Double(c.s.z) * volume
                a.taggedMass += Double(c.s.w) * volume

                a.peak = max(
                    a.peak,
                    angular == 0
                        ? Double(c.mach)
                        : sqrt(
                            Double(c.q.y * c.q.y + c.q.z * c.q.z + angular * angular)
                                / (Double((1 + c.gm1) * c.q.x) * p)))
            }
        }
        for k in design.gases.indices {
            if spatial && totals[k] == 0 { continue }
            guard totals[k] > 0 else {
                failure = EngineText.empty
                return
            }
            a.pressure[k] /= totals[k] * GasProperty.pascalsPerBar
            a.density[k] = a.inventory[k] / (totals[k] * volume)
            a.temperature[k] =
                spatial
                ? a.temperature[k] / totals[k]
                : a.pressure[k] * GasProperty.pascalsPerBar / max(1e-30, a.density[k] * gasR(design.gases[k].oxygen))
        }
        a.mass *= volume
        a.energy *= volume
        a.species *= volume

        sample = a
        updateReadouts()
    }
    func updateReadouts() {
        sample.generator = generator
        sample.opening = fraction
        sample.sealTravel = seal.travel
        sample.sealBow = seal.bow
        sample.sealLoad = seal.load
        for k in bodies.indices { sample.angles[k] = bodies[k].angle * 180 / Double.pi }
        for k in design.ports.indices { sample.portFractions[k] = opening(design.ports[k]) }
        sense()
    }
    // Sample chamber pressures every 16 steps, independently of display rate.
    // A one-way pilot operates a zero-thickness shutter. No displaced gas volume.
    func pilot() {
        if let a = design.settings.device {
            integrateActuator(a)
            return
        }
        if case .shuttle(let a, let b, let trip) = design.drive {
            let dp = sample.pressure[a] - sample.pressure[b]
            if dp > trip { switched = true }
            if dp < -trip { switched = false }
            lift = clamp(lift + (switched ? 1 : -1) * dt * Double(GasStep.coupling) / PassiveDrive.switchingSeconds)
            return
        }
        if case .slider(let j) = design.drive {
            let h = Double(GasStep.coupling) * dt
            let load =
                (sample.pressure[j.a] - sample.pressure[j.b]) * GasProperty.pascalsPerBar * j.area - j.preload - j.spring * lift
            velocity = (velocity + h * load / j.mass) / (1 + h * j.damping / j.mass)
            lift += h * velocity
            if lift <= 0 {
                lift = 0
                velocity = max(velocity, 0)
            }
            if lift >= j.stroke {
                lift = j.stroke
                velocity = min(velocity, 0)
            }
            return
        }
        guard case .spring(let a, let b, let preload) = design.drive else { return }
        let h = Double(GasStep.coupling) * dt
        let force =
            (sample.pressure[a] - sample.pressure[b]) * GasProperty.pascalsPerBar * PassiveDrive.area - preload - PassiveDrive.stiffness * lift - PassiveDrive.damping * velocity
        velocity += h * force / PassiveDrive.mass
        lift += h * velocity
        if lift <= 0 {
            lift = 0
            velocity = max(velocity, 0)
        }
        if lift >= PassiveDrive.travel {
            lift = PassiveDrive.travel
            velocity = min(velocity, 0)
        }
    }
    var perf = PerformanceCounters()
    var profiling = false
    // The accepted buffer stays read-only until every pass has succeeded.
    // Only moving-wall tractions can be written outside the two trial buffers.
    private func solveGas(_ batch: Int) -> Bool {
        if trial == nil { trial = device.makeBuffer(length: buffers[0].length, options: .storageModeShared) }
        if gasStatus == nil { gasStatus = device.makeBuffer(length: MemoryLayout<UInt32>.stride, options: .storageModeShared) }
        guard let trial, let gasStatus else {
            failure = EngineText.retryMemory
            return false
        }
        let result = gasStatus.contents().assumingMemoryBound(to: UInt32.self)
        var previous: [(Int, SIMD4<Float>)] = []
        if design.spatial && steps % GasStep.coupling != 0 {
            for (k, b) in design.guides.enumerated() {
                for (j, _) in b.posed(slides[k]).faces {
                    let i = j + slides[k].shift
                    if solid[i] == 0 { previous.append((i, mesh[i])) }
                }
            }
        }
        let adapt = cadence.automatic && design.spatial && batch == GasStep.coupling
        // Even pass counts land in the transactional buffer just like the
        // reference scheme. Incomplete intervals keep the base step.
        var passes = adapt ? cadence.passes : batch
        var divisions = 1
        while true {
            let started = profiling ? PerformanceCounters.clock() : 0
            guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else {
                failure = EngineText.command
                return false
            }
            let partition = gasIndices == nil ? nil : design.gasPartition
            enc.setComputePipelineState(pipeline)
            if design.ring?.ports != nil && portBuffer == nil {
                failure = EngineText.memory
                enc.endEncoding()
                return false
            }
            enc.setBuffer(portBuffer ?? faceBuffer, offset: 0, index: GasSlot.ports)
            enc.setBuffer(gasIndices ?? faceBuffer, offset: 0, index: GasSlot.indices)
            result.pointee = UInt32.max
            enc.setBuffer(gasStatus, offset: 0, index: GasSlot.status)
            enc.setBuffer(meshBuffer, offset: 0, index: GasSlot.mesh)
            let region = design.ring?.parameters ?? [SIMD4<UInt32>.zero, .zero]
            region.withUnsafeBytes { enc.setBytes($0.baseAddress!, length: $0.count, index: GasSlot.volume) }
            enc.setBuffer(walls, offset: 0, index: GasSlot.walls)
            enc.setBuffer(outside, offset: 0, index: GasSlot.outside)
            enc.setBuffer(faceBuffer, offset: 0, index: GasSlot.faces)
            gate.withUnsafeBytes { enc.setBytes($0.baseAddress!, length: $0.count, index: GasSlot.gates) }
            let fraction = Float(batch) / Float(passes)
            var params = SIMD8<UInt32>(
                UInt32(nx), UInt32(ny), (Float(timeStep / design.spacing) * fraction).bitPattern,
                0, 0, fraction.bitPattern, 0, 0)
            params[GasStep.countIndex] = UInt32(partition?.coupledCount ?? 0)
            var ambient = SIMD4<Float>(
                Float((design.settings.ambient ?? GasProperty.ambientBar) * GasProperty.pascalsPerBar), Float(design.temperature),
                Float(design.settings.oxygen ?? GasProperty.oxygenFraction), Float((design.settings.sponge ?? 0) * GasProperty.cellsPerUnit))
            enc.setBytes(&ambient, length: MemoryLayout.size(ofValue: ambient), index: GasSlot.ambient)
            let current = buffers[steps % 2]
            let alternate = buffers[1 - steps % 2]
            for j in 0..<passes {
                // Only the first inner pass of a 16-step interval clears the
                // wall impulse. Subsequent contributions are time-weighted.
                params[GasStep.impulseIndex] = design.spatial ? (steps % GasStep.coupling == 0 && j == 0 ? GasStep.resetImpulse : GasStep.addImpulse) : 0
                params[GasStep.passIndex] = UInt32(j)
                params[GasStep.airIndex] = (partition?.tileParams ?? 0) | (j + 1 == passes ? AirGrid.finalPassBit : 0)
                enc.setBytes(&params, length: MemoryLayout.size(ofValue: params), index: GasSlot.parameters)
                let even = j.isMultiple(of: 2)
                enc.setBuffer(j == 0 ? current : (even ? trial : alternate), offset: 0, index: GasSlot.source)
                enc.setBuffer(even ? alternate : trial, offset: 0, index: GasSlot.destination)
                if let partition {
                    enc.setComputePipelineState(pipeline)
                    enc.dispatchThreads(.init(width: partition.coupledCount, height: 1, depth: 1),
                                        threadsPerThreadgroup: GasStep.listGroup)
                    enc.setComputePipelineState(regularPipeline)
                    enc.dispatchThreads(.init(width: partition.regularCount, height: 1, depth: 1),
                                        threadsPerThreadgroup: GasStep.listGroup)
                    if partition.tileCount > 0 {
                        enc.setComputePipelineState(airPipeline)
                        enc.dispatchThreads(.init(width: partition.tileCount, height: 1, depth: 1),
                                            threadsPerThreadgroup: GasStep.listGroup)
                    }
                } else {
                    enc.dispatchThreads(.init(width: nx, height: (count + nx - 1) / nx, depth: 1),
                                        threadsPerThreadgroup: GasStep.group)
                }
                if j + 1 < passes { enc.memoryBarrier(scope: .buffers) }
            }
            enc.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
            if let e = cb.error {
                failure = e.localizedDescription
                return false
            }
            let measured = profiling ? PerformanceCounters.clock() : 0
            if profiling {
                perf.submit += measured - started
                perf.device += cb.gpuEndTime - cb.gpuStartTime
            }
            let status = result.pointee
            if status == UInt32.max {
                // Odd passes already land at the next parity for an odd batch.
                if passes.isMultiple(of: 2) {
                    let destination = (steps + batch) % 2
                    self.trial = buffers[destination]
                    buffers[destination] = trial
                }
                cadence.lastFraction = Double(fraction)
                cadence.iterations += passes
                if adapt {
                    cadence.passes = min(GasStep.coupling, passes)
                    cadence.accepted += 1
                    // Probe a longer step only after a stable stretch.
                    if cadence.accepted >= GasStep.stableIntervals {
                        cadence.passes = max(GasStep.minimumPasses, cadence.passes - GasStep.passPair)
                        cadence.accepted = 0
                    }
                }
                substeps = divisions
                return true
            }
            for (i, value) in previous { mesh[i] = value }
            if divisions == GasStep.maximumDivisions {
                failure = EngineText.rejection(status, nx: nx, planeCount: design.planeCount,
                                               steps: steps, divisions: divisions)
                return false
            }
            retries += 1
            cadence.accepted = 0
            if passes < batch {
                passes = min(batch, passes + GasStep.passPair)
            } else {
                divisions *= 2
                passes = batch * divisions
            }
        }
    }
    func advance(_ n: Int) {
        if let scene = design.settings.device?.scene {
            advancePhysical(scene, n)
            return
        }
        if let a = design.settings.device, a.viscous {
            advanceLattice(a, n)
            return
        }
        if let a = design.settings.device, a.uniform {
            advanceUniform(a, n)
            return
        }
        var remaining = n
        while remaining > 0 && failure == nil && !breakpoint {
            // Sample timed openings at the same boundary in both step and playback modes.
            let batch = min(GasStep.coupling - steps % GasStep.coupling, remaining)
            guard solveGas(batch) else { return }
            let measured = profiling ? PerformanceCounters.clock() : 0
            if generator.active { generator.pendingSteps += batch }
            steps += batch
            remaining -= batch
            if steps % GasStep.coupling == 0 {
                if design.spatial {
                    do { try advanceSlides() } catch {
                        failure = error.localizedDescription
                        return
                    }
                    refill()
                } else {
                    moveSpool()
                    moveParts()
                }
            }
            let moved = profiling ? PerformanceCounters.clock() : 0
            if profiling { perf.motion += moved - measured }
            if count > GasStep.largeGrid && !(watching && design.signals.contains(where: { $0.threshold != nil }))
                && remaining > 0 && steps % GasStep.diagnosticInterval != 0
            {
                continue
            }
            measure()
            if profiling {
                perf.diagnostics += PerformanceCounters.clock() - moved
            }
            guard failure == nil else { return }
            if steps % GasStep.coupling == 0 {
                if !design.spatial {
                    pilot()
                    advanceSeal()
                }
                updateReadouts()
                recordSample()
            }
        }
    }
}

// Handoff is always on the main queue, with no command in flight on either
// engine. Only the active ping-pong buffer has to be copied. Mesh data and
// history use Swift's copy-on-write storage.
extension Engine {
    func copyState(from other: Engine) {
        design = other.design
        gasIndices = other.gasIndices
        portBuffer = other.portBuffer
        slides = other.slides
        steps = other.steps
        retries = other.retries
        substeps = other.substeps
        cadence = other.cadence
        manual = other.manual
        generator = other.generator
        lift = other.lift
        velocity = other.velocity
        switched = other.switched
        occupied = other.occupied
        bodies = other.bodies
        seal = other.seal
        materialState = other.materialState
        pull = other.pull
        sample = other.sample
        initial = other.initial
        history = other.history
        checkpoints = other.checkpoints
        failure = other.failure
        cells.update(from: other.cells, count: count)
        solid.update(from: other.solid, count: count)
        if design.spatial {
            meshBuffer.contents().copyMemory(from: other.meshBuffer.contents(), byteCount: count * GasStep.meshStride)
        }
        guard regions !== other.regions else { return }
        regions = other.regions
        if usesMetalDiagnostics, let src = other.diagnostics {
            diagnostics?.zones.contents().copyMemory(from: src.zones.contents(), byteCount: count)
        }
        outside.contents().copyMemory(from: other.outside.contents(), byteCount: count)
        faceBuffer.contents().copyMemory(from: other.faceBuffer.contents(), byteCount: count)
    }
}

extension Engine {
    func vorticity(layer: Int = 0) -> [Float]? {
        guard let cb = queue.makeCommandBuffer(), let encoder = cb.makeComputeCommandEncoder() else {
            return nil
        }
        encoder.setComputePipelineState(curlPipeline)
        for (index, buffer) in [buffers[steps % 2], walls, faceBuffer, curlBuffer].enumerated() {
            let offset = index == 0 ? layer * MemoryLayout<Cell>.stride : (index == 1 ? layer : 0)
            encoder.setBuffer(buffer, offset: offset, index: index)
        }
        var inv = Float(1 / design.spacing)
        encoder.setBytes(&inv, length: MemoryLayout<Float>.size, index: 4)
        encoder.dispatchThreads(
            .init(width: nx, height: ny, depth: 1), threadsPerThreadgroup: GasStep.group
        )
        encoder.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        guard cb.error == nil else { return nil }
        return Array(
            UnsafeBufferPointer(start: curlBuffer.contents().assumingMemoryBound(to: Float.self), count: count))
    }
}
