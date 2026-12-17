import Foundation
import Metal

extension Studio {
    // File changes deliberately load a new run. Inspector, canvas and editor
    // changes instead commit a compatible candidate at the displayed step.
    @discardableResult func editInPlace(_ text: String, remember: Bool = true) -> Bool {
        if let old = e.design.settings.device?.scene {
            do {
                let updated = try Design(text)
                guard let next = updated.settings.device?.scene, next.bodies.map(\.id) == old.bodies.map(\.id),
                    next.bodies.map(\.parent) == old.bodies.map(\.parent),
                    updated.signals.map(\.property) == e.design.signals.map(\.property),
                    next.temperature == old.temperature
                else {
                    return apply(text, remember: remember)
                }
                var state = e.materialState.solids
                for i in next.bodies.indices {
                    let a = old.bodies[i]
                    let b = next.bodies[i]
                    if a.material != b.material { return apply(text, remember: remember) }
                    state[i].center += SIMD2(b.x - a.x, b.y - a.y)
                    if b.fixed { state[i].velocity = .zero }
                    // Geometry edits add/remove material at its current specific
                    // enthalpy and velocity. They are external edits, not impulses.
                    state[i].heat.joules *= b.mass / a.mass
                }
                next.placeAxles(&state)
                branch()
                if remember && text != committed { undo.append(committed) }
                e.design = updated
                e.materialState.solids = state
                e.measurePhysical()
                e.checkpoints.removeAll()
                e.history = [e.sample]
                e.cache()
                source = text
                committed = text
                hasBuild = true
                message = ""
                refreshSection()
                return true
            } catch {
                message = error.localizedDescription
                return false
            }
        }
        guard e.design.spatial && (e.steps > 0 || playing || e.manual != 0 || e.generator.active) else {
            return apply(text, remember: remember)
        }
        do {
            var next = try Design(text)
            let old = e.design
            guard next.spatial, next.nx == old.nx, next.ny == old.ny, next.scale == old.scale,
                next.sectionDepth == old.sectionDepth, next.count == old.count,
                next.ring?.nr == old.ring?.nr, next.ring?.width == old.ring?.width,
                next.ring?.mask == old.ring?.mask, next.ring?.whole == old.ring?.whole,
                next.guides.count == old.guides.count, next.gases.count == old.gases.count,
                next.signals.count == old.signals.count
            else {
                throw EngineFailure("This edit changes the grid or channel layout. Reset before building it.")
            }
            let seedChanged = zip(old.gases, next.gases).contains { a, b in
                a.bar != b.bar || a.helium != b.helium || a.oxygen != b.oxygen
            }
            next.runningStep = e.timeStep
            let candidate = try Engine(playbackFor: e)
            candidate.copyState(from: e)
            candidate.design = next
            for (k, g) in next.guides.enumerated() {
                let a = candidate.slides[k]
                guard g.id == old.guides[k].id, g.limit >= a.x, g.minimum <= a.x,
                    (g.flex == nil) == (old.guides[k].flex == nil),
                    a.bend >= (g.flex?.minAngle ?? 0), a.bend <= (g.flex?.maxAngle ?? 0)
                else {
                    throw EngineFailure("Edit would displace " + g.id + " beyond its current travel.")
                }
            }
            if let gen = next.settings.generator {
                candidate.generator.target = gen.target
                candidate.generator.rate = gen.rate
            }
            try candidate.transferGas(from: e)
            next.gasPartition?.restrictAir(candidate.cells, columns: next.nx)
            candidate.measure()
            if let failure = candidate.failure { throw EngineFailure(failure) }
            branch()
            if remember && text != committed {
                undo.append(committed)
                if undo.count > 64 { undo.removeFirst() }
            }
            candidate.history.removeAll { $0.time >= candidate.sample.time }
            candidate.history.append(candidate.sample)
            // Old checkpoints are encoded against different shapes. Keep trace
            // data, but never replay the old masks against the new geometry.
            candidate.checkpoints.removeAll()
            candidate.cache()
            e.copyState(from: candidate)
            source = text
            committed = text
            hasBuild = true
            if part == nil { pick("") }
            if next.settings.rate != old.settings.rate || next.settings.adaptive != old.settings.adaptive {
                if let rate = next.settings.rate { self.rate = rate }
                adaptive = next.settings.adaptive == true
            }
            if next.settings.mode != old.settings.mode { model = next.settings.mode == "3d" }
            if next.settings.z != old.settings.z { z = (next.settings.z ?? 0) / next.scale; clip = true }
            message = seedChanged ? "Initial fill updated for the next Reset. Current gas retained." : ""
            refreshSection()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
}

extension Engine {
    // Build in separate buffers so a rejected drag cannot corrupt a live run.
    func transferGas(from old: Engine) throws {
        rebuildMask()
        installRegions()
        let n = design.planeCount
        let w = nx
        let from = old.cells
        let into = cells
        let om = old.mesh
        let nm = mesh
        let before = old.solid
        let after = solid
        let invalid = EngineFailure(
            "The edit closes a trapped pocket or overlaps another part. Move it clear first.")
        // Move each assembly's internal gas with its housing, including gas
        // already swept by the head. Free air stays in world coordinates.
        var source = [Int](repeating: -1, count: n)
        var assigned = [Bool](repeating: false, count: n)
        var translated = [Int: Int]()
        var destinations = Set<Int>()
        for (line, group) in design.groups {
            guard let previous = old.design.groups[line], previous.0 == group.0 else { continue }
            let ox = Int(((group.1 - previous.1) * 0.001 / design.spacing).rounded())
            let oy = Int(((group.2 - previous.2) * 0.001 / design.spacing).rounded())
            if ox == 0 && oy == 0 { continue }
            let bodies = old.design.parts.filter {
                !$0.moving && $0.id.hasPrefix(group.0 + ".") && ($0.kind == "box" || $0.kind == "disk")
            }
            for part in bodies {
                let box = part.bounds
                for y in max(0, Int(box.minY * 4))..<min(ny, Int(ceil(box.maxY * 4))) {
                    for x in max(0, Int(box.minX * 4))..<min(nx, Int(ceil(box.maxX * 4))) {
                        let p = CGPoint(x: (Double(x) + 0.5) / 4, y: (Double(y) + 0.5) / 4)
                        if part.circular && hypot(p.x - part.x, p.y - part.y) > part.w { continue }
                        let i = y * w + x
                        guard x + ox >= 0, x + ox < nx, y + oy >= 0, y + oy < ny else { throw invalid }
                        let j = i + oy * w + ox
                        if translated[i] == nil {
                            guard destinations.insert(j).inserted else { throw invalid }
                            translated[i] = j
                        }
                        if before[i] != 0 {
                            if old.design.wall[i] != 0 && design.wall[j] == 0 && after[j] != 0 { throw invalid }
                            continue
                        }
                        guard after[j] == 0, source[j] == -1 || source[j] == i else { throw invalid }
                        source[j] = i
                        assigned[i] = true
                    }
                }
            }
        }
        // Close each translation chain by moving displaced external air
        // into the vacated space, preserving a uniform ambient state.
        for i in translated.keys where !destinations.contains(i) && after[i] == 0 {
            var last = i
            while let next = translated[last] { last = next }
            if before[last] == 0 && !assigned[last] {
                source[i] = last
                assigned[last] = true
            }
        }
        for i in 0..<n where before[i] == 0 && after[i] == 0 && source[i] < 0 && !assigned[i] {
            assigned[i] = true
            source[i] = i
        }
        // Locally merge gas covered by a new solid, and split conservative
        // quantities among adjacent new cells. Never walk through a fixed wall.
        var extra = [Int: [Int]]()
        var opened = [Int: [Int]]()
        func neighbor(_ i: Int, oldSide: Bool) throws -> Int {
            var q = [i]
            var visited: Set<Int> = [i]
            var cursor = 0
            while cursor < q.count {
                let c = q[cursor]
                cursor += 1
                for j in [c - 1, c + 1, c - w, c + w] {
                    guard j >= 0, j < n, abs(j % w - c % w) <= 1, visited.insert(j).inserted else { continue }
                    if oldSide ? before[j] != 0 : after[j] != 0 { continue }
                    if source[j] == j { return j }
                    if oldSide ? !assigned[j] : source[j] < 0 { q.append(j) }
                }
            }
            throw invalid
        }
        for i in 0..<n {
            if before[i] == 0 && !assigned[i] { extra[try neighbor(i, oldSide: true), default: []].append(i) }
            if after[i] == 0 && source[i] < 0 { opened[try neighbor(i, oldSide: false), default: []].append(i) }
        }
        for i in 0..<n where source[i] >= 0 {
            let j = source[i]
            if i != j || om[j].x != nm[i].x {
                let ratio = om[j].x / nm[i].x
                into[i] = Cell(q: from[j].q * ratio, s: from[j].s * ratio)
            }
            nm[i].y = om[j].y
            nm[i].z = om[j].z
        }
        for i in Set(extra.keys).union(opened.keys) {
            var q = from[i].q * om[i].x
            var s = from[i].s * om[i].x
            for j in extra[i] ?? [] {
                q += from[j].q * om[j].x
                s += from[j].s * om[j].x
            }
            let clients = opened[i] ?? []
            let capacity = clients.reduce(nm[i].x) { $0 + nm[$1].x }
            let cell = Cell(q: q / capacity, s: s / capacity)
            into[i] = cell
            for j in clients { into[j] = cell }
        }
    }
}
