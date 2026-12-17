import Foundation
import Metal

struct FillSpec: Codable {
    let id: String
    let x, y, width, height, pressure, helium, oxygen: Double
    var capacityMM3: Double?
}
struct CompressionSpring: Codable {
    // Endpoints are specified in mm at zero displacement. The slide moves in metres.
    let rate, freeLength, fixedX, movingX, y, radius: Double
    var direction: Double { movingX > fixedX ? 1 : -1 }
    func length(_ x: Double) -> Double { abs(movingX + x * 1000 - fixedX) }
    func compression(_ x: Double) -> Double { max(0, freeLength - length(x)) }
    func force(_ x: Double) -> Double { direction * 0.001 * rate * compression(x) }
    func profile(_ x: Double) -> [CGPoint] {
        let span = direction * min(freeLength, length(x))
        let sign: Double = direction
        var points = [CGPoint(x: fixedX, y: y), CGPoint(x: fixedX + span * 0.08, y: y)]
        for i in 0..<12 {
            let fraction = 0.12 + Double(i) * 0.76 / 11
            points.append(CGPoint(x: fixedX + span * fraction, y: y + (i % 2 == 0 ? sign : -sign) * radius))
        }
        points.append(CGPoint(x: fixedX + span * 0.92, y: y))
        points.append(CGPoint(x: fixedX + span, y: y))
        return points
    }
}
struct SlideSpec: Codable {
    let coil: CompressionSpring?
    let motorForce: Double?
    let manualForce: Double?
    let color: String?
    var tint: SIMD3<Float>? {
        guard let color, color.count == 7, color.first == "#", let n = UInt32(color.dropFirst(), radix: 16)
        else { return nil }
        return SIMD3(Float(n >> 16), Float(n >> 8 & 255), Float(n & 255)) / 255
    }
    func springForce(_ x: Double) -> Double {
        if let coil { return coil.force(x) }
        return (preload ?? 0) - (spring ?? 0) * x
    }
    let id: String
    struct Bond: Codable {
        struct Rubber: Codable, Equatable {
            let shear, damping: Double
            let name: String?
            let density: Double?
        }
        let to: String, material: Rubber, width, thickness: Double
        var bendDegrees: Double?
        func stiffness(span: Double) -> Double { material.shear * 1e5 * span * width / thickness }
    }
    let bond: Bond?
    let material: Bond.Rubber?
    var mass: Double
    let backTravel: Double?
    let stroke: Double
    let spring, damping, friction, servo, preload: Double?
}
struct SlideState {
    var bend = 0.0, angularRate = 0.0, inward = 0.0, torque = 0.0
    var motorLoad = 0.0, lipFlow = 0.0
    var gasSides = SIMD2<Double>.zero
    var cylinderBar = SIMD3<Double>.zero
    var skirtForce = 0.0
    var gasDrive: Double { force + skirtForce }
    var shear = 0.0, elastic = 0.0, x = 0.0, speed = 0.0, force = 0.0, work = 0.0, contact = 0.0
    var pitch = dx
    var shift: Int { Int((x / pitch).rounded()) }
    var offset: Double { x / pitch - Double(shift) }
}
struct Guide {
    let spec: SlideSpec
    let parts: [Part]
    let grid: [Int]
    // Fluid cell at rest and sign of pressure traction on the body.
    let faces: [(Int, Double)]
    let parent: Int?
    let limit: Double
    var minimum: Double = 0
    var flex: LipFlex?
    var bondCircumference: Double?
    var cylinder: CylinderProfile? = nil
    var id: String { spec.id }
}

extension Design {
    var stepSize: Double {
        if settings.device?.scene != nil || settings.device?.heaterWatts != nil { return 0.001 }
        return runningStep ?? (!spatial ? dt : scale * (gases.contains { $0.helium > 0 } ? 2.4e-8 : 5.6e-8))
    }
    mutating func buildSpatial() throws {
        let specs = settings.slides ?? []
        let fills = settings.fills ?? []
        guard specs.count <= 8, fills.count <= 7, gases.count == 1, let ambient = air,
            seats.isEmpty, ports.isEmpty, membrane == nil, flaps.isEmpty, spool == nil,
            settings.device == nil, case .manual = drive, trigger == 0, links.isEmpty,
            Set(parts.map(\.id)).count == parts.count, Set(specs.map(\.id)).count == specs.count
        else {
            throw EngineFailure(
                "Use one air region, up to 8 slides and 7 fills. Model passages in the geometry.")
        }
        func aligned(_ a: Double) -> Bool { a.isFinite && abs(a * 4 - (a * 4).rounded()) < 1e-7 }
        for i in parts.indices {
            if specs.contains(where: { parts[i].id.hasPrefix($0.id + ".") }) {
                guard parts[i].kind == "box" || parts[i].polygon != nil, parts[i].low == -5, parts[i].high == 5
                else {
                    throw EngineFailure("Use full-depth boxes or polygons in a slide.")
                }
                parts[i].kind = "guided"
            }
        }
        wall = section(0)
        var swept = Set<Int>()
        try validateTurns()
        for var spec in specs {
            let pieces = parts.filter { $0.id.hasPrefix(spec.id + ".") }
            if let material = spec.material {
                guard let rho = material.density, rho > 0, spec.mass == 0, material.shear > 0,
                    material.damping >= 0, let turn = turn(for: spec.id)
                else {
                    throw EngineFailure(
                        "For calculated mass, use a revolved profile and a material with positive density. Omit mass."
                    )
                }
                spec.mass = try turnedVolume(pieces, axis: turn.axis / scale) * rho / 1000
            }
            guard !pieces.isEmpty, spec.mass.isFinite, spec.mass > 0, spec.stroke >= 0.25 * scale,
                spec.stroke <= width * scale, aligned(spec.stroke / scale),
                [spec.spring, spec.damping, spec.friction, spec.servo].allSatisfy({ ($0 ?? 0) >= 0 })
            else {
                throw EngineFailure(
                    "Check " + spec.id + " profile, positive mass and stroke, and nonnegative loads.")
            }
            if let f = spec.motorForce, f <= 0 || spec.servo != nil || spec.manualForce != nil {
                throw EngineFailure("Use one positive motorForce per position-controlled slide.")
            }
            if spec.color != nil && spec.tint == nil { throw EngineFailure("Slide colour requires #RRGGBB") }
            if let c = spec.coil {
                guard spec.spring == nil, spec.preload == nil, c.rate > 0, c.freeLength > 0, c.radius > 0,
                    (0...width * scale).contains(c.fixedX), (0...width * scale).contains(c.movingX),
                    c.y >= c.radius, c.y + c.radius <= height * scale,
                    c.movingX > c.fixedX || c.movingX + spec.stroke < c.fixedX
                else {
                    throw EngineFailure(
                        "Check compression spring anchors, dimensions and rate. Omit spring and preload when using coil."
                    )
                }
            }
            var parent: Int?
            if let bond = spec.bond {
                guard let index = guides.firstIndex(where: { $0.id == bond.to }),
                    bond.material.shear > 0, bond.material.damping >= 0, bond.width > 0, bond.thickness > 0,
                    bond.stiffness(span: sectionDepth).isFinite
                else {
                    throw EngineFailure(
                        "Bond needs an earlier slide, positive shear modulus, width and thickness.")
                }
                if let m = spec.material, m != bond.material || m != guides[index].spec.material {
                    throw EngineFailure("Use one rubber for the piston and its flexible sectors.")
                }
                parent = index
            }
            var grid = Set<Int>()
            for p in pieces {
                guard p.polygon != nil || turn(for: p.id) != nil || [p.x, p.y, p.w, p.h].allSatisfy(aligned),
                    p.x >= 0.25, p.y >= 0.25,
                    p.x + p.w <= width - 0.25,
                    p.y + p.h <= height - 0.25
                else {
                    throw EngineFailure("Keep " + p.id + " inside the world and align it to the 0.25 mm grid.")
                }
                var sampled = false
                for y in Int(p.y * 4)..<Int(ceil((p.y + p.h) * 4)) {
                    for x in Int(p.x * 4)..<Int(ceil((p.x + p.w) * 4)) {
                        let point = CGPoint(x: (Double(x) + 0.5) / 4, y: (Double(y) + 0.5) / 4)
                        if !(p.polygon?.covers(x, y) ?? p.bounds.contains(point)) { continue }
                        sampled = true
                        grid.insert(y * nx + x)
                    }
                }
                guard sampled else { throw EngineFailure(p.id + " is too thin for the 0.25 mm grid.") }
            }
            let ordered = grid.sorted()
            guard ordered.allSatisfy({ wall[$0] == 0 }) else {
                throw EngineFailure(spec.id + " starts inside a wall.")
            }
            var faces = [(Int, Double)]()
            for i in ordered {
                if !grid.contains(i - 1) { faces.append((i - 1, 1)) }
                if !grid.contains(i + 1) { faces.append((i + 1, -1)) }
            }
            guard Set(faces.map { $0.0 }).count == faces.count else {
                throw EngineFailure("Allow at least two fluid cells between lands of " + spec.id)
            }
            var limit = 0
            for step in 1...Int((spec.stroke * 4 / scale).rounded()) {
                if faces.contains(where: { i, sign in
                    sign < 0 && ((i + step - 1) % nx >= nx - 1 || wall[i + step - 1] != 0)
                }) {
                    break
                }
                limit = step
            }
            // Reverse travel is opt-in for bonded rubber. Check the whole swept
            // region before allowing a sector to move past its unloaded origin.
            let back = spec.backTravel ?? 0
            guard back.isFinite, back >= 0, back <= spec.stroke, aligned(back / scale),
                back == 0 || (spec.material != nil && parent != nil && spec.bond?.bendDegrees == nil)
            else { throw EngineFailure("Use grid-aligned reverse travel on a bonded rubber band.") }
            let backCells = Int((back * 4 / scale).rounded())
            var flex: LipFlex?
            if let bond = spec.bond, let degrees = bond.bendDegrees {
                guard let parent, let t = turn(for: spec.id), pieces.count == 1, let piece = pieces.first,
                    piece.polygon != nil,
                    spec.material != nil, guides[parent].spec.material == spec.material,
                    guides[parent].flex == nil, guides[parent].limit <= Double(limit) * spacing
                else {
                    throw EngineFailure("A bending lip needs one polygon and a matching turned parent.")
                }
                flex = try LipFlex(
                    piece, axis: t.axis / scale, spec: spec, bond: bond, degrees: degrees, design: self)
            }
            var envelope = grid
            if backCells > 0 {
                for (i, sign) in faces where sign > 0 {
                    guard i % nx >= backCells, (0..<backCells).allSatisfy({ wall[i - $0] == 0 }) else {
                        throw EngineFailure(spec.id + " reverse travel intersects a wall.")
                    }
                    envelope.formUnion((i - backCells + 1)...i)
                }
            }
            if let flex {
                for pose in flex.poses {
                    for i in pose.grid {
                        guard i % nx + limit < nx - 1 else { throw EngineFailure("Lip leaves the domain.") }
                        for j in i...(i + limit) {
                            guard wall[j] == 0 else {
                                throw EngineFailure("Reduce lip bend to clear the housing.")
                            }
                            envelope.insert(j)
                        }
                    }
                }
            }
            for (i, sign) in faces where sign < 0 { envelope.formUnion(i..<(i + limit)) }
            let clearance = envelope.allSatisfy { i in
                !swept.contains(i - 1) && !swept.contains(i + 1) && !swept.contains(i - 2)
                    && !swept.contains(i + 2)
            }
            guard clearance && swept.isDisjoint(with: envelope) else {
                throw EngineFailure(
                    "Allow two horizontal cells between independent slide envelopes at " + spec.id)
            }
            swept.formUnion(envelope)
            // For adjacent coaxial sectors use the circumference of their
            // shared interface, in metres, in the shear area G A / L.
            var circumference: Double?
            if let parent, flex == nil, let turn = turn(for: spec.id) {
                let radial = pieces.map {
                    max(abs($0.bounds.minY * scale - turn.axis), abs($0.bounds.maxY * scale - turn.axis))
                }.max()!
                let inner = guides[parent].parts.map {
                    min(abs($0.bounds.minY * scale - turn.axis), abs($0.bounds.maxY * scale - turn.axis))
                }.min()!
                if abs(radial - inner) < 1e-7 && radial > 0 { circumference = 2 * .pi * radial * 0.001 }
            }
            guides.append(
                .init(
                    spec: spec, parts: pieces, grid: ordered, faces: faces, parent: parent,
                    limit: Double(limit) * spacing, minimum: -Double(backCells) * spacing, flex: flex, bondCircumference: circumference,
                    cylinder: CylinderProfile(pieces, turn: turn(for: spec.id), design: self)))
        }
        // Fill boxes specify initial data only. They do not create internal boundaries.
        zone = wall.map { $0 == 0 ? ambient : -1 }
        for f in fills {
            guard f.width > 0, f.height > 0, f.x >= 0, f.y >= 0, f.x + f.width <= width,
                f.y + f.height <= height,
                f.pressure > 0, Float(f.pressure * 1e5).isNormal, f.oxygen >= 0, f.helium >= 0,
                f.oxygen + f.helium <= 1,
                !gases.contains(where: { $0.name == f.id })
            else { throw EngineFailure("Check " + f.id + " extent, pressure and mass fractions.") }
            let k = gases.count
            var fluid = false
            for j in Int(f.y * 4)..<Int(ceil((f.y + f.height) * 4)) {
                for x in Int(f.x * 4)..<Int(ceil((f.x + f.width) * 4)) {
                    let i = j * nx + x
                    let a = (Double(x) + 0.5) / 4
                    let b = (Double(j) + 0.5) / 4
                    if wall[i] != 0 || a < f.x || b < f.y || a >= f.x + f.width || b >= f.y + f.height {
                        continue
                    }
                    guard zone[i] == ambient else { throw EngineFailure("Overlapping fills at " + f.id) }
                    zone[i] = k
                    fluid = true
                }
            }
            if let requested = f.capacityMM3 {
                guard settings.generator?.region == f.id, requested.isFinite, requested > 0 else {
                    throw EngineFailure("Use capacityMM3 on the stationary supply fill.")
                }
                // Only the connected gas containing the seed belongs to a round-ended tank.
                let seed = Int((f.y + f.height / 2) * 4) * nx + Int((f.x + f.width / 2) * 4)
                guard zone[seed] == k else { throw EngineFailure("The supply seed is in a wall.") }
                var queue = [seed]
                var at = 0
                zone[seed] = -2
                while at < queue.count {
                    let i = queue[at]
                    at += 1
                    guard
                        i >= nx && i < planeCount - nx && i % nx != 0 && i % nx != nx - 1 && !swept.contains(i)
                            && !swept.contains(i - 1) && !swept.contains(i + 1)
                    else { throw EngineFailure("Keep the supply clear of moving walls and the domain edge.") }
                    for j in [i - 1, i + 1, i - nx, i + nx] where zone[j] == k {
                        zone[j] = -2
                        queue.append(j)
                    }
                }
                for i in zone.indices {
                    if zone[i] == k { zone[i] = ambient } else if zone[i] == -2 { zone[i] = k }
                }
                supplyWeight = Float(requested * 1e-9 / (cellVolume * Double(queue.count)))
                guard supplyWeight >= 1 && supplyWeight.isFinite else {
                    throw EngineFailure("Supply capacity is smaller than the meshed section.")
                }
            }
            guard fluid else { throw EngineFailure(f.id + " contains no fluid cells.") }
            gases.append(
                .init(
                    name: f.id, x: f.x + f.width / 2, y: f.y + f.height / 2, bar: f.pressure, oxygen: f.oxygen,
                    helium: f.helium))
        }
        if let source = settings.generator {
            guard let k = gases.firstIndex(where: { $0.name == source.region }), k != ambient,
                source.target > 0, Float(source.target * 1e5).isNormal, source.rate > 0, source.rate.isFinite
            else {
                throw EngineFailure(
                    "An air generator needs a named fill, a positive pressure and a positive mass flow.")
            }
            supplyCells = zone.indices.filter { zone[$0] == k }
        }
        if var block = ring {
            let regions = try block.voxelize(self, swept: swept)
            ring = block
            zone.append(contentsOf: regions)
        }
        gasPartition = GasPartition(self, swept: swept)
    }
}

extension Engine {
    var timeStep: Double { design.stepSize }
    var mesh: UnsafeMutablePointer<SIMD4<Float>> {
        meshBuffer.contents().assumingMemoryBound(to: SIMD4<Float>.self)
    }
    func resetMesh() {
        let mask = solid
        let m = mesh
        m.update(repeating: .init(1, 0, 0, 0), count: count)
        if design.supplyWeight != 1 { for i in design.supplyCells { m[i].x = design.supplyWeight } }
        design.ring?.prepare(mesh: m)
        for (k, b) in design.guides.enumerated() {
            let a = slides[k]
            let shift = a.shift
            for j in b.posed(a).grid {
                mask[j + shift] = UInt8(k + 2)
                m[j + shift].w = Float(a.speed + a.angularRate * (b.flex?.lever(j, nx, design.spacing) ?? 0))
            }
        }
        for (k, b) in design.guides.enumerated() {
            let a = slides[k]
            let shift = a.shift
            if let flex = b.flex { setLipEdge(flex, a) }
            for (j, sign) in b.posed(a).faces where mask[j + shift] == 0 {
                m[j + shift].x = Float(1 + sign * a.offset)
            }
        }
    }
    func deflection(_ index: Int) -> Double {
        var root = index
        while let parent = design.guides[root].parent { root = parent }
        return slides[index].x - slides[root].x
    }
    func advanceSlides() throws {
        let h = timeStep * 16
        let mask = solid
        let m = mesh
        let gas = cells
        // Mesh volumes use units of one grid cell. Treat sub-cell x displacement
        // as a volume correction on the gas immediately beside each moving wall.
        // Split pressure work is evaluated using the very same mirrored HLLC
        // wall fluxes that the fluid integrated over the last 16 steps.
        var elastic = [Double](repeating: 0, count: slides.count)
        for (i, b) in design.guides.enumerated() {
            guard b.flex == nil, let parent = b.parent, let bond = b.spec.bond else { continue }
            let force =
                bond.stiffness(span: b.bondCircumference ?? design.sectionDepth)
                * (slides[parent].x - slides[i].x)
                + bond.material.damping
                * (slides[parent].speed - slides[i].speed)
            elastic[i] += force
            elastic[parent] -= force
        }
        let guides = design.guides.enumerated().map { $0.element.posed(slides[$0.offset]) }
        var attachedMass = [Double](repeating: 0, count: slides.count)
        // Resolve each traction once. The pad and both attached sectors use
        // the same face loads for motion, pressure work and the force display.
        var forces = [[(Int, Double)]]()
        var facePressure = [SIMD3<Double>](repeating: .zero, count: guides.count)
        var pushes = [SIMD2<Double>](repeating: .zero, count: guides.count)
        for (k, b) in guides.enumerated() {
            let shift = slides[k].shift
            let axis = b.spec.material != nil ? design.turn(for: b.id).map { $0.axis * 0.001 } : nil
            var tractions = [(Int, Double)]()
            func apply(_ i: Int, _ sign: Double, _ area: Double) {
                let pressure = Double(sign > 0 ? m[i].z : m[i].y) / 16
                let f = pressure * area
                pushes[k][sign > 0 ? 0 : 1] += f
                tractions.append((i, sign * f))
            }
            let pitch = design.spacing
            var areas = SIMD3<Double>.zero
            // The axial force uses circular annuli. Gas volumes in the section
            // are equal-depth strips. Project each face's total work onto those
            // strips in proportion to p*dV, preserving the signed sum per face.
            var strips = [(index: Int, side: Int, signedPressure: Double)]()
            var stripPressure = SIMD3<Double>.zero
            for (j, sign) in b.faces {
                let i = j + shift
                let y = (Double(i / nx) + 0.5) * pitch
                if mask[i] == 0 {
                    if let cylinder = b.cylinder {
                        let (side, area) = cylinder.face(j, sign, nx: nx, pitch: pitch)
                        apply(i, sign, area)
                        areas[side] += area
                        let pressure = Double(sign > 0 ? m[i].z : m[i].y) / 16
                        strips.append((tractions.count - 1, side, sign * pressure))
                        stripPressure[side] += pressure
                        facePressure[k][side] += pressure * area
                        continue
                    }
                    let span = axis.map { Double.pi * abs(y - $0) } ?? design.sectionDepth
                    apply(i, sign, pitch * span)
                    continue
                }
                // A one-row annular seat vanishes from the exposed-face
                // stencil on contact. Model a line seal at the land midpoint:
                // each edge pressure acts up to that line, with no gas flux
                // across the seal. Otherwise equal pressures pin the piston
                // by an artificial absolute-pressure load on the missing area.
                func onPad(_ tag: UInt8) -> Bool {
                    let id = Int(tag) - 2
                    return id == k
                        || (guides.indices.contains(id) && guides[id].parent == k && guides[id].flex != nil)
                }
                guard let axis, b.flex == nil, mask[i] == 1,
                    mask[i - nx] == 0, mask[i + nx] == 0,
                    onPad(mask[i - nx + Int(sign)]),
                    onPad(mask[i + nx + Int(sign)])
                else { continue }
                let half = 0.5 * pitch
                apply(i - nx, sign, .pi * half * abs(y - half / 2 - axis))
                apply(i + nx, sign, .pi * half * abs(y + half / 2 - axis))
            }
            for strip in strips where stripPressure[strip.side] > 0 {
                let effectiveArea = facePressure[k][strip.side] / stripPressure[strip.side]
                tractions[strip.index].1 = strip.signedPressure * effectiveArea
            }
            for side in 0..<3 where areas[side] > 0 { facePressure[k][side] /= areas[side] * 1e5 }
            forces.append(tractions)
        }
        var attached = [SIMD2<Double>](repeating: .zero, count: guides.count)
        for (k, b) in guides.enumerated() where b.flex != nil {
            guard let parent = b.parent else { continue }
            attachedMass[parent] += b.spec.mass
            attached[parent] += pushes[k]
        }
        var predicted = slides
        for (k, b) in guides.enumerated() {
            let old = slides[k]
            let spec = b.spec
            var next = old
            let tractions = forces[k]
            next.force = pushes[k].x - pushes[k].y
            next.skirtForce = attached[k].x - attached[k].y
            next.gasSides = pushes[k] + attached[k]
            next.cylinderBar = facePressure[k]
            if let flex = b.flex, let parent = b.parent {
                // Generalised moment from the signed axial tractions of the two gas faces.
                // Backward Euler for torsional spring and damping. The root moves
                // with the pad even after the piston itself reaches its stop.
                let torque = tractions.reduce(0.0) { $0 + $1.1 * flex.lever($1.0, nx, design.spacing) }
                let omega =
                    (flex.inertia * old.angularRate + h * (torque - flex.stiffness * old.bend))
                    / (flex.inertia + h * flex.damping + h * h * flex.stiffness)
                let angle = clamp(old.bend + h * omega, flex.minAngle, flex.maxAngle)
                next.bend = angle
                next.angularRate = (angle == flex.minAngle || angle == flex.maxAngle) ? 0 : omega
                // The last Metal pass wrote the signed right-face mass flux
                // before any remeshing. Partial rows already include aperture.
                let edge = flex.poses[flex.index(old.bend)].tip
                let rest = flex.poses[flex.index(0)].tip
                let start = edge.lowerBound + old.shift - 1
                var flow = mask[start] == 0 ? Double(gas[start].s.y) : 0
                let rows = (rest.lowerBound / nx) - (edge.lowerBound / nx)
                for r in 0..<abs(rows) {
                    let j = start + (r + 1) * rows.signum() * nx
                    if mask[j] == 0 && mask[j + 1] == 0 { flow += Double(gas[j].s.y) }
                }
                next.lipFlow = flow * design.spacing * design.sectionDepth * 1000
                next.torque = torque
                next.inward = flex.poses[flex.index(angle)].inward
                next.x = predicted[parent].x
                next.speed = predicted[parent].speed
                next.elastic = -next.force
                predicted[k] = next
                continue
            }
            let spring = spec.springForce(old.x)
            let push = (spec.manualForce ?? 0) * manual
            let servo = spec.servo ?? 0
            next.elastic = elastic[k]
            var net =
                next.gasDrive + elastic[k] + spring + push + servo
                * (spec.stroke * 0.001 * manual - old.x)
            let mass = (spec.mass + attachedMass[k]) * 1e-6
            // Drive toward the requested position with bounded force and a
            // braking distance. No centring spring or prescribed body pose.
            if let limit = spec.motorForce {
                let error = manual * b.limit - old.x
                let cap = sqrt(1.5 * limit * abs(error) / mass)
                let desired = clamp(error / (8 * h), -cap, cap)
                let request = mass * (desired - old.speed) / h + (spec.damping ?? 0) * desired - net
                next.motorLoad = clamp(request, -limit, limit)
                net += next.motorLoad
            }
            let momentum = mass * old.speed + h * net
            let impulse = h * (spec.friction ?? 0)
            next.speed = (momentum - clamp(momentum, -impulse, impulse)) / (mass + h * (spec.damping ?? 0))
            guard next.speed.isFinite, abs(next.speed * h) < 0.45 * design.spacing else {
                throw EngineFailure(
                    "Wall moved too far in one coupling step at " + b.id + ". Check mass and applied loads.")
            }
            let target = old.x + h * (old.speed + next.speed) * 0.5
            next.x = clamp(target, b.minimum, b.limit)
            next.contact = 0
            // Unilateral stops can push only. Never remove velocity directed
            // away from a stop, even on the step that first reaches it.
            if (target <= b.minimum && next.speed < 0) || (target >= b.limit && next.speed > 0) {
                next.contact = -next.speed * mass / h
                next.speed = 0
            }
            predicted[k] = next
        }
        // Inextensible limit of the bonded skirt. Project pair constraints
        // using inverse mass, passing the reaction to the core and its stops.
        if design.guides.contains(where: { $0.spec.material != nil && $0.parent != nil }) {
            for _ in 0..<10 {
                var applied = false
                for (i, b) in design.guides.enumerated() {
                    guard b.flex == nil, b.spec.material != nil, let j = b.parent, let bond = b.spec.bond else {
                        continue
                    }
                    let separation = predicted[i].x - predicted[j].x
                    let limit = bond.width * 0.00045
                    if abs(separation) <= limit { continue }
                    let a = b.spec.mass
                    let c = design.guides[j].spec.mass + attachedMass[j]
                    let direction = separation > 0 ? 1.0 : -1.0
                    let excess = separation - direction * limit
                    let position = clamp(predicted[j].x + excess * a / (a + c), design.guides[j].minimum, design.guides[j].limit)
                    predicted[j].x = position
                    predicted[i].x = clamp(position + direction * limit, b.minimum, b.limit)
                    if (predicted[i].speed - predicted[j].speed) * direction > 0 {
                        var v = (a * predicted[i].speed + c * predicted[j].speed) / (a + c)
                        if (position == design.guides[j].minimum && v < 0) || (position == design.guides[j].limit && v > 0) { v = 0 }
                        let reaction = (v - predicted[i].speed) * a * 1e-6 / h
                        predicted[i].elastic += reaction
                        predicted[j].elastic -= reaction
                        predicted[i].speed = v
                        predicted[j].speed = v
                    }
                    applied = true
                }
                if !applied { break }
            }
        }
        // The core constraint may have moved the rim. Carry its roots
        // with the final projected pose, including any contact impulse.
        for (k, b) in guides.enumerated() where b.flex != nil {
            if let parent = b.parent {
                predicted[k].x = predicted[parent].x
                predicted[k].speed = predicted[parent].speed
            }
        }
        for (k, b) in guides.enumerated() {
            let old = slides[k]
            let shift = old.shift
            var next = predicted[k]
            let tractions = forces[k]
            let delta = next.x - old.x
            next.work += next.force * delta
            if let parent = b.parent, let bond = b.spec.bond {
                next.shear = next.x - slides[parent].x
                guard abs(next.shear) < bond.width * 0.001 else {
                    throw EngineFailure("Bond displacement exceeds overlap at " + b.id)
                }
            }
            slides[k] = next
            if delta == 0 && old.speed == next.speed && old.bend == next.bend
                && old.angularRate == next.angularRate
            {
                continue
            }
            for (i, f) in tractions {
                let angularTravel = (next.bend - old.bend) * (b.flex?.lever(i, nx, design.spacing) ?? 0)
                gas[i].q.w -= Float(f * (delta + angularTravel) / (design.cellVolume * Double(m[i].x)))
                slides[k].work += f * angularTravel
            }
            if shift == next.shift {
                for (i, f) in b.faces {
                    let j = i + shift
                    if mask[j] != 0 { continue }
                    let v = m[j].x
                    // Compute from absolute displacement to avoid secular volume drift.
                    let w = Float(1 + f * next.offset)
                    gas[j].q *= v / w
                    gas[j].s *= v / w
                    m[j].x = w
                }
                for (i, sign) in b.faces { m[i + shift + Int(sign)].w = Float(next.speed) }
            } else {
                try remap(b, k, old, next)
            }
            if let flex = b.flex {
                let bent = b.posed(next)
                try remeshLip(b, bent, k, next)
                setLipEdge(flex, next)
            }
        }
    }

    // When a face crosses a centre, merge or split its gas with the nearest
    // surviving fluid along the normal. At a seat, follow the side gap instead.
    // Never sample the opposite side through a solid. A completely trapped
    // last cell is an under-resolved pocket, and stops the simulation.
    private func remap(_ b: Guide, _ k: Int, _ old: SlideState, _ next: SlideState) throws {
        let mask = solid
        let m = mesh
        let gas = cells
        let a = old.shift
        let z = next.shift
        let id = UInt8(k + 2)
        for i in b.grid {
            mask[i + a] = 0
            m[i + a].w = 0
        }
        for i in b.grid {
            mask[i + z] = id
            m[i + z] = .init(m[i + z].x, 0, 0, Float(next.speed))
        }
        var covered = Set<Int>()
        var opened = Set<Int>()
        for (j, sign) in b.faces {
            if mask[j + a] == id { covered.insert(j + a) }
            if mask[j + z] == 0 && j + z == j + a + Int(sign) { opened.insert(j + z) }
        }
        func donor(_ i: Int, _ sign: Int, _ layer: Set<Int>) throws -> Int {
            let forward = i - sign
            if mask[forward] == 0 && !opened.contains(forward) { return forward }
            var queue = [i]
            var visited: Set<Int> = [i]
            var index = 0
            while index < queue.count {
                let c = queue[index]
                index += 1
                for j in [c - nx, c + nx, c - 1, c + 1] {
                    if layer.contains(j) {
                        if visited.insert(j).inserted { queue.append(j) }
                    } else if mask[j] == 0 && !opened.contains(j) {
                        return j
                    }
                }
            }
            throw EngineFailure("Unresolved sealed cell at " + b.id + ". Refine the gap or shorten the stroke.")
        }
        for (j, sign) in b.faces {
            let i = j + a
            let t = j + z
            if covered.contains(i) {
                let d = try donor(i, Int(sign), covered)
                let w: Float = d == t ? Float(1 + sign * next.offset) : m[d].x
                gas[d].q = (gas[d].q * m[d].x + gas[i].q * m[i].x) / w
                gas[d].s = (gas[d].s * m[d].x + gas[i].s * m[i].x) / w
                m[d].x = w
                m[i].x = 1
            } else if opened.contains(t) {
                let d = try donor(t, Int(sign), opened)
                let w: Float = Float(1 + sign * next.offset)
                let v: Float = d == i ? 1 : m[d].x
                let scale = m[d].x / (w + v)
                gas[d].q *= scale
                gas[d].s *= scale
                gas[t] = gas[d]
                m[d].x = v
                m[t].x = w
            }
        }
    }
}
