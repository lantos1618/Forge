import Foundation

// Stable interchange data. Do not export Swift's storage layout or GPU buffers.
typealias Record = [String: Any]

private enum GridExport {
    static let freeAirLOD = "free_air_lod"
    static let sponge = "sponge_m"
    static let metresPerMM = 0.001
}

func jsonData(_ object: Any) throws -> Data {
    try JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) + Data([10])
}

extension Design {
    // Each run is [value, length]. Flattened in row-major order, x changes fastest.
    private func runs(_ grid: [Int]) -> [[Int]] {
        var result = [[Int]]()
        for n in grid {
            if result.last?.first == n { result[result.count - 1][1] += 1 } else { result.append([n, 1]) }
        }
        return result
    }

    private var driveSpec: Record {
        switch drive {
        case .manual(let a): return ["kind": "manual", "initial": a]
        case .timed(let rise): return ["kind": "timed", "rise_s": rise * 1e-6]
        case .spring(let a, let b, let force):
            return [
                "kind": "spring", "left": gases[a].name, "right": gases[b].name, "preload_N": force,
                "area_m2": 2e-5, "mass_kg": 1e-4, "stroke_m": 0.002, "stiffness_N_m": 1000,
                "damping_Ns_m": 0.25,
            ]
        case .shuttle(let a, let b, let trip):
            return [
                "kind": "shuttle", "left": gases[a].name, "right": gases[b].name, "trip_Pa": trip * 1e5,
                "travel_s": 30e-6,
            ]
        case .slider(let joint):
            return [
                "kind": "slider", "id": joint.id, "left": gases[joint.a].name, "right": gases[joint.b].name,
                "preload_N": joint.preload, "area_m2": joint.area, "mass_kg": joint.mass,
                "stroke_m": joint.stroke,
                "stiffness_N_m": joint.spring, "damping_Ns_m": joint.damping,
            ]
        }
    }
    func exchange() -> Record {
        let seeds: [Record] = gases.enumerated().map { i, g in
            [
                "id": g.name, "pressure_Pa": g.bar * 1e5, "oxygen_mass_fraction": g.oxygen,
                "marked": i == marker, "ambient_boundary": i == air,
                "temperature_K": temperature,
            ]
        }
        let slots: [Record] = ports.map { p in
            var slot: Record = [
                "id": p.name, "x_face": p.x, "center_cells": p.y, "span_cells": p.size, "route": p.route,
            ]
            if let link = links[p.name] {
                slot["binding"] = ["source": link.source, "closed": link.low, "open": link.high] as Record
            }
            return slot
        }
        let hinged: [Record] = flaps.map { f in
            [
                "id": f.part.id, "hinge": f.hinge,
                "lower_arm_m": f.lowerArm / 1000,
                "anchor_m": [Double(f.pivot.x) / 1000, Double(f.pivot.y) / 1000],
                "width_m": f.part.w / 1000, "height_m": f.part.h / 1000, "mass_kg": f.mg * 1e-6,
                "limit_rad": f.limit, "damping_per_s": f.damping,
            ]
        }
        var lattice: Record = [
            "nx": nx, "ny": ny, "dx_m": spacing, "depth_m": sectionDepth, "dt_s": stepSize,
            "controls_every": 16,
            "region_rle": runs(zone), "x_face_rle": runs(faces.map(Int.init)),
        ]
        if let ring {
            lattice["annulus"] = [
                "x": ring.x0, "axis": ring.axis, "width": ring.width, "inner": ring.inner, "radial": ring.nr,
                "rows": ring.rows, "positive_z_layers": ring.layers, "mirror": 2, "whole": ring.whole,
                "solid_rle": runs(ring.mask.map(Int.init)),
            ]
        }
        if let lod = settings.freeAirLOD { lattice[GridExport.freeAirLOD] = lod }
        if supplyWeight != 1 { lattice["supply_weight"] = supplyWeight }
        var actuator = driveSpec
        if let a = settings.device, let data = try? JSONEncoder().encode(a),
            let info = try? JSONSerialization.jsonObject(with: data)
        {
            actuator["experiment"] = info
        }

        if let a = spool {
            actuator["spool"] =
                [
                    "id": a.body.id, "x_m": a.body.x / 1000, "y_m": a.body.y / 1000, "width_m": a.body.w / 1000,
                    "groove_m": a.body.h / 1000, "stroke_m": a.stroke / 1000,
                    "bore_m": [a.top / 1000, a.bottom / 1000], "transit_s": a.transit * 1e-6,
                ] as Record
        }
        if let width = settings.sponge { actuator[GridExport.sponge] = width * scale * GridExport.metresPerMM }
        if let g = settings.gravity { actuator["gravity_m_s2"] = g }
        if let m = membrane {
            actuator["diaphragm"] =
                [
                    "id": m.id, "x_m": m.x / 1000, "y_m": m.y / 1000, "stroke_m": m.w / 1000,
                    "height_m": m.h / 1000, "mass_kg": elastomer.mass, "stiffness_N_m": elastomer.stiffness,
                    "damping_Ns_m": elastomer.damping, "friction": elastomer.mu,
                    "interference_m": elastomer.radial, "compression_m": elastomer.compression,
                    "bands": Elastomer.n,
                ] as Record
        }
        if spatial {
            let slides: [Record] = guides.map { guide in
                let data = try? JSONEncoder().encode(guide.spec)
                var body = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? Record } ?? [:]
                body["contact_limit_m"] = guide.limit
                body["profile_mm"] = guide.parts.filter { $0.polygon == nil }.map {
                    [$0.x * scale, $0.y * scale, $0.w * scale, $0.h * scale]
                }
                let polygons = guide.parts.compactMap(\.polygon)
                if !polygons.isEmpty {
                    body["polygons_mm"] = polygons.map { $0.vertices.map { [$0.x * scale, $0.y * scale] } }
                }
                return body
            }
            var info: Record = [
                "schema": "valvelab.section.v1", "grid": lattice, "regions": seeds,
                "helium_mass_fractions": gases.map(\.helium), "slides": slides, "drive": actuator,
                "gas": ["R_N2": 296.8, "R_O2": 259.84, "R_He": 2077.1, "Cv_R_diatomic": 2.5, "Cv_R_He": 1.5],
            ]
            if let turns = settings.turns, let data = try? JSONEncoder().encode(turns) {
                info["revolutions_mm"] = try? JSONSerialization.jsonObject(with: data)
            }
            if let g = settings.generator {
                info["generator"] =
                    ["region": g.region, "target_bar": g.target, "rate_g_s": g.rate, "active": g.active]
                    as Record
            }
            if let data = try? JSONEncoder().encode(signals) {
                info["probes"] = try? JSONSerialization.jsonObject(with: data)
            }
            return info
        }
        return [
            "schema": "valvelab.scene.v1", "grid": lattice, "regions": seeds, "ports": slots,
            "bodies": hinged, "drive": actuator, "trigger_s": trigger * 1e-6,
            "gas": ["gamma": 1.4, "R_N2": 296.8, "R_O2": 259.84],
        ]
    }
}

extension Sample {
    // Keep the v1 JSON contract unchanged. The interactive trace also exports density.
    func readings(_ d: Design, includeDensity: Bool = false) -> [(String, Double)] {
        var fields = [
            ("time_s", time), ("mass_kg", mass), ("oxygen_kg", species), ("energy_J", energy),
            ("tagged_kg", taggedMass),
            ("peak_mach", peak), ("travel", opening),
        ]
        if d.spatial {
            fields.removeLast()
            fields.append(("datum/servo_target", opening))
            fields.append(("datum/helium_kg", heliumMass))
            if d.settings.generator != nil {
                fields.append(("datum/generator_active", generator.active ? 1 : 0))
                fields.append(("datum/injected_kg", generator.injected))
            }
            for (i, b) in d.guides.enumerated() {
                let a = slides[i]
                fields += [
                    ("datum/travel_mm/" + b.id, 1000 * a.x), ("datum/speed_m_s/" + b.id, a.speed),
                    ("datum/gas_N/" + b.id, a.gasDrive), ("datum/work_J/" + b.id, a.work),
                    ("datum/bond_N/" + b.id, a.elastic), ("datum/deflection_um/" + b.id, 1e6 * a.shear),
                ]
                if b.flex != nil {
                    fields.append(("datum/lip_inward_mm/" + b.id, a.inward * 1000))
                    fields.append(("datum/lip_deg/" + b.id, a.bend * 180 / Double.pi))
                    fields.append(("datum/lip_torque_Nm/" + b.id, a.torque))
                }
            }
            if !includeDensity {
                for (i, g) in d.signals.enumerated() { fields.append(("datum/" + g.name, channels[i])) }
            }
        }
        for (i, g) in d.gases.enumerated() {
            fields.append(("pressure_Pa/" + g.name, pressure[i] * 1e5))
            fields.append(("inventory_kg/" + g.name, inventory[i]))
            if includeDensity { fields.append(("density_kg_m3/" + g.name, density[i])) }
        }
        for (i, p) in d.ports.enumerated() {
            fields.append(("flow_kg_s/" + p.name, flow[i] * 1e-3))
            fields.append(("aperture/" + p.name, portFractions[i]))
        }
        for (i, f) in d.flaps.enumerated() { fields.append(("angle_deg/" + f.part.id, angles[i])) }
        if d.membrane != nil {
            fields += [("seal_travel_m", sealTravel), ("seal_bow_m", sealBow), ("seal_load_N", sealLoad)]
        }
        if let device = d.settings.device, device.diagram, let names = device.plotNames {
            let axis: (String, Double) = device.indexed ? ("step", (time / dt).rounded()) : ("time_s", time)
            return [axis]
                + names.enumerated().map {
                    ("datum/" + $0.element + " (" + device.chartUnits[$0.offset] + ")", channels[$0.offset])
                }
        }
        if d.settings.device?.scene != nil {
            var readings: [(String, Double)] = [("time_s", time)]
            for (i, signal) in d.signals.enumerated() {
                readings.append(("datum/\(i)/\(signal.title ?? signal.name) (\(signal.unit))", channels[i]))
            }
            return readings
        }
        if d.settings.device?.heaterWatts != nil {
            return [
                ("time_s", time), ("stress_MPa", channels[0]), ("temperature_K", channels[1]),
                ("liquid_pct", channels[2]), ("input_J", channels[3]),
            ]
        }
        if d.settings.device?.tensile == true {
            return [
                ("time_s", time), ("stress_MPa", channels[0]), ("strain_pct", channels[1]),
                ("plastic_pct", channels[2]), ("damage_pct", channels[3]),
            ]
        }
        if d.settings.device?.activation != nil {
            fields += [("reactant_mass_fraction", 1 - opening), ("product_mass_fraction", opening)]
        }
        if includeDensity {
            for (i, g) in d.signals.enumerated() { fields.append((g.name + " (" + g.unit + ")", channels[i])) }
        }
        return fields
    }
}

extension Engine {
    func csv() -> String {
        var rows = history
        if rows.last?.time != sample.time { rows.append(sample) }
        let columns = sample.readings(design, includeDensity: true).map { $0.0 }
        let header = columns.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(
            separator: ",")
        let lines = rows.map { row in
            row.readings(design, includeDensity: true).map { String($0.1) }.joined(separator: ",")
        }
        return ([header] + lines).joined(separator: "\n") + "\n"
    }

    // Steps denote completed updates. A command at k takes effect after observing k.
    func benchmark(
        _ source: String, at targets: [Int], switchAt: Int? = nil, targetValue: Double = 1,
        initialTarget: Double? = nil
    ) throws
        -> Record
    {
        design = try Design(source)
        reset()
        var records = [Record]()
        for target in targets {
            if let initialTarget, steps == 0 && target > 0 { setManual(initialTarget) }
            if let event = switchAt, steps <= event && event < target {
                advance(event - steps)
                setManual(targetValue)
            }
            advance(target - steps)
            if let problem = failure { throw EngineFailure(problem) }
            let values = Dictionary(uniqueKeysWithValues: sample.readings(design))
            records.append(["step": steps, "values": values])
        }
        var commands = [Record]()
        if let initialTarget { commands.append(["after_step": 0, "manual": initialTarget]) }
        if let switchAt { commands.append(["after_step": switchAt, "manual": targetValue]) }
        return ["schema": "valvelab.run.v1", "commands": commands, "samples": records]
    }
}

func fileSource(_ path: String) throws -> String {
    let url = URL(fileURLWithPath: path)
    guard (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0 <= 131072 else {
        throw EngineFailure("Design exceeds 128 KB")
    }
    return try String(contentsOf: url, encoding: .utf8)
}

func runCLI(_ args: [String]) throws {
    switch args.first {
    case SolverReport.command: FileHandle.standardOutput.write(try jsonData(SolverReport.fit(args)))
    case "--check-components": try checkComponents()
    case "--spatial" where args.contains("--release"): try checkRelease(Engine(), args)
    case "--spatial" where args.contains("--hold"): try checkSustainedFlow(Engine(), args)
    case "--spatial": try checkSpatial(Engine())
    case "--profile-cycle": try profileCycle(Array(args.dropFirst()))
    case "--profile": try profileLab()
    case "--test":
        try checkComponents()
        try checkSpatial(Engine())
    case "--compile" where args.count == 2:
        let scene = try Design(fileSource(args[1]))
        FileHandle.standardOutput.write(try jsonData(scene.exchange()))
    case "--run" where args.count == 3:
        guard let n = Int(args[2]), (0...1_000_000).contains(n) else {
            throw EngineFailure("Expected 0–1000000 steps")
        }
        let run = try Engine().benchmark(fileSource(args[1]), at: n == 0 ? [0] : [0, n])
        FileHandle.standardOutput.write(try jsonData(run))
    case "--reference" where args.count == 1:
        try checkCatalog()
        let engine = try Engine()
        var cases = Record()
        for (name, text) in examples {
            let qev = name == "QEV"
            var ticks = [0, 128, 512, 1024, 2048, 4096]
            if qev { ticks += [8192, 12288] }
            let run = try engine.benchmark(
                text, at: ticks, switchAt: nil, targetValue: 0, initialTarget: qev ? 1 : nil)
            cases[name] = ["scene": engine.design.exchange(), "run": run] as Record
        }
        let result: Record = ["schema": "valvelab.reference.v1", "cases": cases]
        FileHandle.standardOutput.write(try jsonData(result))
    default:
        throw EngineFailure("Usage  ValveLab --test | --compile FILE | --run FILE STEPS | --reference")
    }
}
