import Foundation

struct Knob {
    var name: String, value: Double, lo: Double, hi: Double, line: Int
    var unit = ""
    var offsets: [Int]?
}
struct Gas {
    var name: String, x: Double, y: Double, bar: Double, oxygen: Double, helium: Double = 0
}
struct Port {
    var name: String, x: Int, y: Double, size: Double, route: String
}
struct SliderJoint {
    var id: String, a: Int, b: Int, area: Double, mass: Double, stroke: Double, spring: Double, damping: Double,
        preload: Double
}
struct Link {
    var source: String, low: Double, high: Double
}
enum Drive {
    case slider(SliderJoint)
    case manual(Double)
    case spring(Int, Int, Double)
    case shuttle(Int, Int, Double)
    case timed(Double)
    var name: String {
        switch self {
        case .slider: return "Slider"
        case .manual: return "Manual"
        case .spring: return "Spring"
        case .shuttle: return "Shuttle"
        case .timed: return "Timed"
        }
    }
}
struct Design {
    var groups = [Int: (String, Double, Double)]()
    var links = [String: Link]()
    var parts = [Part](), flaps = [Flap](), spans = [Int: ClosedRange<Double>]()
    var nx = 256, ny = 112
    var planeCount: Int { nx * ny }
    var count: Int { planeCount + (ring?.extra ?? 0) }
    var width: Double { Double(nx) / 4 }
    var height: Double { Double(ny) / 4 }
    var sectionDepth: Double { (settings.sectionDepth ?? 10) * 0.001 }
    var ring: RingGrid?
    var gasPartition: GasPartition?
    var runningStep: Double?
    var supplyWeight: Float = 1
    var scale: Double { (settings.pitch ?? 0.25) * 4 }
    var spacing: Double { dx * scale }
    var cellVolume: Double { spacing * spacing * sectionDepth }
    let turned = TurnCache()
    var supplyCells = [Int]()
    var guides = [Guide]()
    var spatial: Bool { settings.slides != nil || settings.fills != nil }
    var settings = EngineSettings()
    var warning = ""
    var temperature: Double { settings.kelvin ?? (air == nil ? initialT : 288.15) }
    var spool: Spool?
    var membrane: Part?
    var elastomer = Elastomer()
    var air: Int?
    var marker: Int? { gases.indices.first { $0 != air } }
    var knobs = [Knob](), gases = [Gas](), ports = [Port](), seats = [Int]()
    var wall = [UInt8](repeating: 0, count: 256 * 112)
    var zone = [Int](repeating: -1, count: 256 * 112)
    var faces = [UInt8](repeating: 0, count: 256 * 112)
    var drive = Drive.manual(1), trigger = 0.0
    init(_ source: String) throws {
        guard source.utf8.count <= 131072, source.components(separatedBy: "\n").count <= 512 else {
            throw EngineFailure("Maximum design size is 512 lines or 128 KB.")
        }
        var names = Set<String>()
        let compiled = try TSCompiler.shared.build(source)
        settings = compiled.settings ?? EngineSettings()
        let factor = (settings.pitch ?? 0.25) * 4
        if let size = settings.domain {
            let dx = factor / 4
            guard size.count == 2, spatial, settings.turns != nil, (1...100).contains(sectionDepth * 1000),
                (256...1536).contains(size[0] / dx), (112...768).contains(size[1] / dx),
                size[0] * size[1] / (dx * dx) <= 800000,
                size.allSatisfy({ ($0 / dx).rounded() == $0 / dx })
            else {
                throw EngineFailure("Use an aligned domain with turned spatial bodies and up to 800,000 cells.")
            }
            nx = Int(size[0] / dx)
            ny = Int(size[1] / dx)
            faces = [UInt8](repeating: 0, count: planeCount)
        }
        if settings.annulus != nil || settings.volume3D == true {
            guard spatial, settings.turns != nil else {
                throw EngineFailure("Annular flow needs revolved geometry.")
            }
            ring = try RingGrid(settings.annulus, spacing: spacing * 1000, depth: sectionDepth * 1000, nx: nx, ny: ny)
        }
        let lineCount = source.components(separatedBy: "\n").count
        for g in compiled.groups where (0..<lineCount).contains(g.row) {
            groups[g.row] = (g.name, g.x, g.y)
        }
        if factor != 1 {
            settings.fills = settings.fills?.map { f in
                FillSpec(
                    id: f.id, x: f.x / factor, y: f.y / factor, width: f.width / factor,
                    height: f.height / factor, pressure: f.pressure, helium: f.helium, oxygen: f.oxygen,
                    capacityMM3: f.capacityMM3)
            }
            settings.signals = settings.signals?.map { signal in
                var g = signal
                g.x = g.x.map { $0 / factor }
                g.y = g.y.map { $0 / factor }
                g.height = g.height.map { $0 / factor }
                return g
            }
            settings.sponge = settings.sponge.map { $0 / factor }
        }
        for item in compiled.rows {
            let row = item.row
            let id = item.id
            let op = item.kind
            let values = item.values
            func bad(_ why: String) -> EngineFailure { EngineFailure("Line \(row+1) · \(id) · " + why) }
            guard (0..<lineCount).contains(row), id.split(separator: ".").allSatisfy({ String($0).identifier }),
                !id.isEmpty, names.insert(id).inserted, values.allSatisfy({ $0.isFinite })
            else { throw bad("Invalid or duplicate component") }
            if op == "input" {
                guard values.count == 3, values[1] < values[2], (values[1]...values[2]).contains(values[0])
                else {
                    throw bad("Invalid control range")
                }
                knobs.append(
                    .init(
                        name: id, value: values[0], lo: values[1], hi: values[2], line: row,
                        unit: settings.units?[id] ?? "", offsets: settings.defaults?[id]))
                continue
            }
            let v = values.map { $0 / factor }
            guard v.allSatisfy({ abs($0) <= 100000 }) else { throw bad("Invalid dimension") }
            switch op {
            case "air":
                guard air == nil, v.count == 2, (0..<width).contains(v[0]), (0..<height).contains(v[1])
                else { throw bad("Place one free air seed inside the domain") }
                air = gases.count
                gases.append(
                    .init(
                        name: id, x: v[0], y: v[1], bar: settings.ambient ?? 1.01325,
                        oxygen: settings.oxygen ?? 0.23))
            case "polygon":
                guard v.count >= 6, v.count <= 192, v.count.isMultiple(of: 2) else {
                    throw bad("Use 3–96 points")
                }
                let points = stride(from: 0, to: v.count, by: 2).map { CGPoint(x: v[$0], y: v[$0 + 1]) }
                let polygon = try PolygonProfile(points, width: width, height: height)
                let r = polygon.bounds
                parts.append(
                    Part(
                        id: id, kind: op, line: row, x: r.minX, y: r.minY, w: r.width, h: r.height,
                        polygon: polygon))
            case "box", "cut", "disk", "bore":
                let round = op == "disk" || op == "bore"
                guard v.count == (round ? 3 : 4), v[2] > 0, round || v[3] > 0 else {
                    throw bad("Use positive dimensions")
                }
                parts.append(
                    Part(id: id, kind: op, line: row, x: v[0], y: v[1], w: v[2], h: round ? v[2] : v[3]))
            default: throw bad("Unsupported feature")
            }
        }
        guard parts.count <= 160 else { throw EngineFailure("Use at most 160 section features.") }
        try settings.validate(self)
        drive = .manual(0)
        if spatial {
            try buildSpatial()
            if settings.turns != nil { turned.prepare(self) }
        } else {
            guard let device = settings.device, device.scene != nil, parts.isEmpty, gases.isEmpty else {
                throw EngineFailure("Declare a scene of solids or a section domain.")
            }
            try device.validate(self)
        }
        try checkPanel()
    }
}

extension Knob {
    func replacing(in source: String, with value: Double) -> String? {
        if unit == "1", let pos = offsets, pos.count == 2, pos[0] >= 0, pos[1] <= source.utf16.count,
            pos[1] > pos[0],
            let span = Range(NSRange(location: pos[0], length: pos[1] - pos[0]), in: source),
            source[span].hasPrefix("ratio(")
        {
            return source.replacingCharacters(in: span, with: "ratio(" + String(value) + ")")
        }
        if !unit.isEmpty {
            let canonical = [
                "bar": "bar", "MPa": "MPa", "mm": "mm", "µs": "microseconds", "N/m": "NPerM", "mg": "mg",
                "N": "newtons", "g/s": "gramsPerSecond", "W": "watts",
            ]
            guard let ctor = canonical[unit], let pos = offsets, pos.count == 2,
                pos[0] >= 0, pos[1] > pos[0], pos[1] <= source.utf16.count,
                let span = Range(NSRange(location: pos[0], length: pos[1] - pos[0]), in: source),
                source[span].range(
                    of:
                        #"^(watts|m|mm|cm|metres|inches|bar|Pa|kPa|MPa|psi|atm|mg|grams|kg|microseconds|milliseconds|seconds|newtons|gramsPerSecond|NPerM)\(\s*[-+\d.eE]+\s*\)$"#,
                    options: .regularExpression) != nil
            else { return nil }
            return source.replacingCharacters(in: span, with: ctor + "(" + String(value) + ")")
        }
        return nil
    }
}
