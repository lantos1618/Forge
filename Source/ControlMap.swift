import AppKit
import OneShotUI

extension Experiment {
    var title: String {
        switch kind {
        case "jet": return "Free jet   /   Low-Mach 2D"
        case "wake": return "Cylinder wake   /   Low-Mach 2D"
        case "mixing": return "Parallel streams   /   Low-Mach 2D"
        case "wave": return "Annular wave    /    Steady ZND profile    ·    Dimensionless"
        case "venturi": return "Venturi    /    Steady 1D    ·    Matched inlet speed and density"
        default: return "Closed inventory    /    Prescribed conversion"
        }
    }
    var sensorTitle: String {
        if wave { return "Probe   ·   126°" }
        if venturi { return "Moving probe" }
        if viscous { return "Fixed probe   ·   D2Q9" }
        return "Species balance"
    }
}
// The same group IDs drive context help and the layout regression checks.
enum WorkspaceMap {
    static func expanded(_ width: Double) -> Bool { width >= 800 }
    static let groups: [(String, [String], String)] = [
        ("Project", ["folder", "refresh", "new", "files."], "Open, refresh and create files"),
        (
            "Inspector",
            [
                "inspect", "pressureUnit", "generatorActive", "motorTarget", "parts.", "rename", "delete",
                "knob", "input", "remove", "user",
                "manual", "route",

            ],
            "Parts, joints, measurements and inputs"
        ),
        ("Source", ["build", "revert"], "Build ⌘Return or revert"),
        ("Edit", ["toolStrip", "ramp"], "Tools for the active section"),
        ("Viewport", ["field", "display", "depth", "vectors", "clip"], "Section plane, colours and overlays"),
        (
            "Playback",
            [
                "run", "start", "back", "latest", "step", "seek", "reset", "marker", "rate", "timeZoom",
                "moreTime", "lessTime",
            ], "Space to play, drag to seek, M to mark"
        ),
        ("Measurements", ["plot", "solid", "signals", "port"], "Select a quantity and its source"),
        (
            "Conversation", ["send", "apply", "suggest", "discard", "chat", "sign"],
            "Request edits and review changes"
        ),
    ]
    static func home(_ id: String) -> String? {
        groups.first { group in group.1.contains { id.hasPrefix($0) } }?.0
    }
}
extension Workspace {
    func modelInfo() {
        let d = e.design.settings.device
        let info: String
        if let ring = e.design.ring {
            info =
                "Centre section and annular flow · Metal\n\nThe XY grid spans \(fmt(e.design.width*e.design.scale,0)) × \(fmt(e.design.height*e.design.scale,0)) mm. Metal solves the Cartesian volume on \(ring.width) × \(ring.rows) × \(2 * ring.layers + 1) cells with mirror symmetry about Z = 0. Outside this block, the solver uses a planar section.\n\nOff-centre slices show geometry. The ideal gas and linear lip model exclude viscosity, sub-grid leaks, and structural failure."
        } else if e.design.spatial {
            info =
                "Moving solids · XY compressible Euler\n\nLocal wall pressure drives guided rigid bodies. Gas volume and energy change with the swept faces. Only the external actuator has a command. Clearances are resolved on a \(fmt(e.design.spacing*1000)) mm grid.\n\nIdeal N₂, O₂ and helium mixture. Lip segments use a linear rubber shear law. No continuum elasticity, viscosity, sub-grid leakage or 3D flow. The depth view extrudes this section."
        } else if d?.wave == true {
            info =
                "Steady ZND reference · dimensionless\n\nThe profile is computed once. Its position, rotation rate and fresh sector are prescribed. The animation does not solve ignition or wave formation."
        } else if d?.venturi == true {
            info =
                "Steady one-dimensional comparison\n\nThe Mach input sets two steady speed profiles. Playback moves a probe through these profiles."
        } else if d?.viscous == true {
            info =
                "D2Q9 lattice Boltzmann · Metal\n\nThe app evolves a low-speed isothermal 2D field in lattice units with preset geometry and inlet conditions."
        } else if d?.reactor == true {
            info =
                d?.fuel != nil
                ? "Closed inventory · prescribed conversion\n\nMass fractions are calculated from a chosen time law. Ignition and chemical kinetics are outside this example."
                : "Uniform gas cell · reduced reaction law\n\nThe app uses a prescribed energy budget and rate law. No flame propagation."
        } else if d?.tensile == true {
            info =
                "Uniaxial constitutive model\n\nThe grip or a ramp sets strain. A scalar material law updates stress, plastic strain and damage. The visible gap illustrates the damage threshold."
        } else if d?.isRam == true {
            info =
                "Two uniform adiabatic chambers\n\nA moving piston couples the pressures. See Assemblies for spatial models."
        } else {
            info =
                "2D compressible Euler · Metal · 80 ns\n\nFinite volumes evolve mass, momentum and energy. Mechanical parts use reduced equations. The 3D view extrudes geometry and shows planar data. Viscosity, heat transfer and fuel chemistry are excluded."
        }
        showInfo(info)
    }
    func controlMap() {
        let active = Set(
            (Array(links.keys) + Array(drags.keys) + Array(regions.keys)).compactMap { WorkspaceMap.home($0) })
        let lines = WorkspaceMap.groups.compactMap { active.contains($0.0) ? $0.0 + "    " + $0.2 : nil }
        showInfo(
            ([
                "File   ⌘S Save   ·   ⌘O Open",
                "View   ⌘2 Section   ·   ⌘3 3D   ·   ⌘E Code   ·   ⌘B Files   ·   ⌘J Chat",
            ] + lines).joined(separator: "\n\n"))
    }
}
