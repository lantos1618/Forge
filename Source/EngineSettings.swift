import Foundation

/// Declarative settings cross the worker boundary as data. No JS runs in a solver tick.
struct EngineSettings: Codable {
    struct PiGroup: Codable {
        var powers: [String: Double]
        var value: Double
    }
    var signals: [Gauge]?, actions: [ActionControl]?, draggables: [String]?
    var pitch: Double?
    var domain: [Double]?
    var sectionDepth: Double?
    var annulus: Annulus?
    var volume3D: Bool?
    var turns: [Turn]?
    var generator: AirGenerator?
    var slides: [SlideSpec]?, fills: [FillSpec]?
    var pi: [PiGroup]?
    var device: Experiment?
    var defaults: [String: [Int]]?
    var increments: [String: Double]?
    var titles: [String: String]?
    var units: [String: String]?
    var sponge: Double?
    var freeAirLOD: Int?
    var gravity: Double?, ambient: Double?, kelvin: Double?, oxygen: Double?
    var rate: Int?, steps: Int?, playing: Bool?, adaptive: Bool?
    var mode: String?, field: String?, palette: String?, labels: Bool?, vectors: Bool?, z: Double?,
        boundaries: String?
    var quantity: Field? { Field.allCases.first { $0.rawValue.lowercased() == field } }
    var colours: Palette? { Palette.allCases.first { $0.rawValue.lowercased() == palette } }
    func validate(_ design: Design) throws {
        if pitch != nil && pitch != 0.25 && (pitch != 0.5 || !design.spatial) {
            throw EngineFailure("The 0.5 mm grid requires a spatial design.")
        }
        if generator != nil && !design.spatial { throw EngineFailure("An air generator needs a spatial fill.") }
        guard (1...128).contains(rate ?? 16), (0...8192).contains(steps ?? 0) else {
            throw EngineFailure("Use 1–128 steps per tick and up to 8192 initial steps.")
        }
        guard abs(gravity ?? 9.81) <= 100, (0.5...2).contains(ambient ?? 1.01325),
            (220...360).contains(kelvin ?? 288.15), (0...1).contains(oxygen ?? 0.23)
        else {
            throw EngineFailure(
                "Check gravity (±100 m/s²), ambient pressure (0.5–2 bar), gas fractions and temperature (220–360 K)."
            )
        }
        if let freeAirLOD, !AirGrid.supported.contains(freeAirLOD) || (freeAirLOD > 1 && (design.air == nil || design.ring?.whole == true)) {
            throw EngineFailure(AirGrid.invalid)
        }
        if let sponge, design.air == nil || !(0.25...8).contains(sponge) {
            throw EngineFailure("Use an ambient air region and a sponge width of 0.25–8 mm.")
        }
        if let boundaries, boundaries != (design.air == nil ? "closed" : "open") {
            throw EngineFailure("An open world requires one freeAir seed. A closed world requires none.")
        }
        if let z, !(design.levels.first!..<design.levels.last!).contains(z / design.scale) {
            throw EngineFailure("Section Z is outside the model.")
        }
        if field != nil && quantity == nil || palette != nil && colours == nil
            || !["section", "3d"].contains(mode ?? "section")
        {
            throw EngineFailure("Unknown viewport setting.")
        }
    }
}
