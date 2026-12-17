import Foundation

// One rotational mode per half-skirt. Positive rotation folds the free
// edge downstream and inward. The root edge stays bonded to the pad.
struct LipFlex {
    struct Pose {
        let part: Part
        let grid: [Int]
        let faces: [(Int, Double)]
        let inward: Double
        // Outermost solid run. Its uncovered fraction is a shared gas face.
        let tip: ClosedRange<Int>
        let openFraction: Double
    }
    let root: Double, span: Double, inertia: Double, stiffness: Double, damping: Double
    let minAngle, maxAngle: Double
    let poses: [Pose]
    init(_ piece: Part, axis: Double, spec: SlideSpec, bond: SlideSpec.Bond, degrees: Double, design d: Design)
        throws
    {
        guard (1...60).contains(degrees), let poly = piece.polygon else {
            throw EngineFailure("Use 1–60 degrees of elastic lip travel.")
        }
        let box = piece.bounds
        let sign = box.midY > axis ? 1.0 : -1.0
        let y = sign > 0 ? box.minY : box.maxY
        let roots = poly.vertices.filter { abs($0.y - y) < 1e-7 }
        guard roots.count == 2, sign * (y - axis) > 0 else {
            throw EngineFailure("A lip needs a horizontal root facing its axis.")
        }
        let x = (roots[0].x + roots[1].x) / 2
        let unit = d.scale * 0.001
        root = y * unit
        span = box.height * unit
        maxAngle = degrees * .pi / 180
        // Integrate the angular mass moment over triangles using degree-3
        // quadrature. Include the radius factor of the turned half-profile.
        var moment = 0.0
        var volume = 0.0
        for (a, b, c) in poly.triangles {
            let A = poly.vertices[a]
            let B = poly.vertices[b]
            let C = poly.vertices[c]
            let area = abs((B.x - A.x) * (C.y - A.y) - (C.x - A.x) * (B.y - A.y)) / 2
            let samples: [(Double, Double, Double)] = [
                (1.0 / 3, 1.0 / 3, -27.0 / 48), (0.6, 0.2, 25.0 / 48), (0.2, 0.6, 25.0 / 48),
                (0.2, 0.2, 25.0 / 48),
            ]
            for (u, v, w) in samples {
                let px = u * A.x + v * B.x + (1 - u - v) * C.x
                let py = u * A.y + v * B.y + (1 - u - v) * C.y
                let weight = w * area * abs(py - axis)
                moment += weight * ((px - x) * (px - x) + (py - y) * (py - y))
                volume += weight
            }
        }
        inertia = spec.mass * 1e-6 * unit * unit * moment / volume
        // Distributed shear mode with displacement proportional to distance from the root.
        let area = Double.pi * abs(y - axis) * unit * bond.width * 0.001
        stiffness = bond.material.shear * 1e5 * area / (bond.thickness * 0.001) * span * span / 3
        damping = bond.material.damping * span * span
        guard inertia.isFinite && inertia > 0 && stiffness.isFinite else {
            throw EngineFailure("Invalid lip inertia or stiffness.")
        }
        // The terminal band translates with the arm and stays parallel to
        // the bore. Its offset and thickness come from the free edge.
        let tipLever = (box.maxX - x) / 2
        let shoulder = box.height - bond.thickness / d.scale
        guard shoulder > 0 else { throw EngineFailure("The lip needs an arm longer than its terminal band.") }
        var table = [Pose]()
        let n = Int(ceil(degrees * 2))
        // Reverse pressure bends the arm back along the bore. Outward radial
        // movement is constrained by contact, not axial movement of the arm.
        let reverse = Int(floor(min(20.0, degrees) * 2))
        minAngle = -maxAngle * Double(reverse) / Double(n)
        for step in -reverse...n {
            let theta = maxAngle * Double(step) / Double(n)
            let vertices = poly.vertices.map { p -> CGPoint in
                let r = (p.y - y) * sign
                if abs(r) < 1e-7 { return p }
                let arm = min(r, shoulder)
                let fraction = arm / shoulder
                let axial = arm * sin(theta) + tipLever * fraction * (cos(theta) - 1)
                let inward = max(0, arm * (1 - cos(theta)) + tipLever * fraction * sin(theta))
                return CGPoint(x: p.x + axial, y: p.y - sign * inward)
            }
            let outline = try PolygonProfile(vertices, width: d.width, height: d.height)
            let b = outline.bounds
            guard b.minX >= 0.5 && b.maxX <= d.width - 0.5 && b.minY >= 0.5 && b.maxY <= d.height - 0.5 else {
                throw EngineFailure("Lip leaves the section.")
            }
            var part = piece
            part.polygon = outline
            part.x = b.minX
            part.y = b.minY
            part.w = b.width
            part.h = b.height
            var grid = [Int]()
            var faces = [(Int, Double)]()
            // Keep the part of the terminal band that still intersects the tip
            // row, even when lift exceeds half a cell. Remove the row only at
            // full clearance. Sample within the rubber portion of that row.
            let edge = (sign < 0 ? b.minY : b.maxY) * 4
            let outer = sign < 0 ? Int(floor(edge)) : Int(ceil(edge)) - 1
            let gap = sign < 0 ? edge - Double(outer) : Double(outer + 1) - edge
            var tip: ClosedRange<Int>?
            for j in Int(b.minY * 4)..<Int(ceil(b.maxY * 4)) {
                let sampleY = (Double(j) + 0.5 - (j == outer ? sign * gap * 0.5 : 0)) / 4
                let row = (Int(b.minX * 4)..<Int(ceil(b.maxX * 4))).filter {
                    outline.contains(CGPoint(x: (Double($0) + 0.5) / 4, y: sampleY))
                }
                guard let first = row.first, let last = row.last else {
                    throw EngineFailure("A lip has an empty grid row. Refine the grid or thicken the arm.")
                }
                guard last - first + 1 == row.count else {
                    throw EngineFailure("Use a continuous lip profile in each row.")
                }
                // A steep thin arm can jump across a column after rounding.
                // Keep successive rows at least corner-connected so a four-
                // neighbour fluid stencil cannot leak through the rubber.
                var left = j * d.nx + first
                var right = j * d.nx + last
                if let priorEnd = faces.last?.0 {
                    let priorStart = faces[faces.count - 2].0 + 1
                    left = min(left, priorEnd + d.nx)
                    right = max(right, priorStart - 1 + d.nx)
                }
                if j == outer { tip = left...right }
                grid.append(contentsOf: left...right)
                faces.append((left - 1, 1))
                faces.append((right + 1, -1))
            }
            guard let tip else { throw EngineFailure("Lip is thinner than the grid.") }
            table.append(
                Pose(
                    part: part, grid: grid, faces: faces,
                    inward: (box.height - b.height) * unit, tip: tip, openFraction: gap))
        }
        poses = table
    }
    func index(_ angle: Double) -> Int {
        Int((clamp((angle - minAngle) / (maxAngle - minAngle)) * Double(poses.count - 1)).rounded())
    }
    func lever(_ i: Int, _ nx: Int, _ spacing: Double) -> Double {
        abs((Double(i / nx) + 0.5) * spacing - root)
    }
}

extension Guide {
    func posed(_ state: SlideState) -> Guide {
        guard let flex else { return self }
        let p = flex.poses[flex.index(state.bend)]
        return Guide(
            spec: spec, parts: [p.part], grid: p.grid, faces: p.faces, parent: parent, limit: limit, flex: flex)
    }
}

extension Engine {
    // Only solid cells use y/z as edge metadata. Fluid cells retain the
    // ordinary pressure accumulators. Rebuild on rewind and every pose change.
    func setLipEdge(_ flex: LipFlex, _ state: SlideState) {
        let pose = flex.poses[flex.index(state.bend)]
        let shift = state.shift
        let first = pose.tip.lowerBound + shift
        let last = pose.tip.upperBound + shift
        let fraction = solid[first - 1] == 0 && solid[last + 1] == 0 ? Float(pose.openFraction) : 0
        let wall = mesh
        for i in pose.grid {
            let j = i + shift
            let end = j == first || j == last
            let speed = state.speed + state.angularRate * flex.lever(i, nx, design.spacing)
            wall[j] = .init(1, end ? Float(pose.tip.count) : 0, end ? fraction : 0, Float(speed))
        }
    }

    // Reassign swept cells locally on the same side of the moving interface.
    // Split or merge all conserved densities, including energy and tracer.
    func remeshLip(_ old: Guide, _ new: Guide, _ index: Int, _ state: SlideState) throws {
        guard old.grid != new.grid else { return }
        let shift = state.shift
        let tag = UInt8(index + 2)
        let before = Set(old.grid.map { $0 + shift })
        let after = Set(new.grid.map { $0 + shift })
        let covered = after.subtracting(before).sorted()
        let opened = before.subtracting(after).sorted()
        let gas = cells
        let m = mesh
        let mask = solid
        func resize(_ i: Int, _ v: Float) {
            gas[i].q *= m[i].x / v
            gas[i].s *= m[i].x / v
            m[i].x = v
        }
        for (j, _) in old.faces where mask[j + shift] == 0 { resize(j + shift, 1) }
        func neighbor(_ i: Int) throws -> Int {
            // Prefer forward continuation away from the solid. A deposit may
            // never use another covered cell or cross the moving lip.
            let ds = [-1, 1, -nx, nx]
            for dir in ds
            where (before.contains(i - dir) || after.contains(i - dir)) && !after.contains(i + dir)
                && mask[i + dir] == 0
            { return i + dir }
            for dir in ds where !after.contains(i + dir) && mask[i + dir] == 0 { return i + dir }
            // When a whole row opens against a housing, the middle cells
            // can communicate only along the swept strip. Walk to a surviving
            // fluid cell without tunnelling through the next row of rubber.
            let layer = before.contains(i) ? before.subtracting(after) : after.subtracting(before)
            var ends = [i, i]
            for distance in 1..<nx {
                var walking = false
                for k in 0...1 where ends[k] == i {
                    let j = i + (k == 0 ? -distance : distance)
                    if layer.contains(j) {
                        walking = true
                        continue
                    }
                    ends[k] = j
                    if mask[j] == 0 && !before.contains(j) && !after.contains(j) { return j }
                }
                if !walking { break }
            }
            throw EngineFailure("Unresolved lip pocket at " + old.id)
        }
        let deposits = try covered.map { try neighbor($0) }
        let donors = try opened.map { try neighbor($0) }
        for (i, j) in zip(covered, deposits) {
            let ratio = m[i].x / m[j].x
            gas[j].q += gas[i].q * ratio
            gas[j].s += gas[i].s * ratio
            mask[i] = tag
            m[i] = .init(1, 0, 0, Float(state.speed))
        }
        for (i, j) in zip(opened, donors) {
            let ratio = m[j].x / (1 + m[j].x)
            gas[j].q *= ratio
            gas[j].s *= ratio
            gas[i] = gas[j]
            mask[i] = 0
            m[i] = .init(1, 0, 0, 0)
        }
        for (j, sign) in new.faces where mask[j + shift] == 0 {
            resize(j + shift, Float(1 + sign * state.offset))
        }
    }
}
