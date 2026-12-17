import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

private enum Cycle {
    static let frames = 92, vent = 22, refill = 40, pause = 38
    static let ticks = 1_024, ventTicks = 512
    static let frameSeconds = 0.08, holdSeconds = 0.55
    static let width = 960.0, height = 408.0, barHeight = 54.0, footerHeight = 70.0
    static let fieldWidthMM = 500.0, fieldTopMM = 24.0
    static let padding = 22.0, gap = 5.0, legendWidth = 102.0, legendHeight = 6.0
    static let bodySize = 15.0, labelSize = 13.0, readingSize = 19.0
    static let msPerSecond = 1_000.0, commandThreshold = 0.5
    static let pilotID = "QEV.Pilot", pistonID = "QEV.Piston"
    static let outletID = "Exhaust", flux = "flux"
    static let title = "VALVE LAB", subject = "Quick exhaust valve", curved = "Asinh"
    static let supply = "Supply", discharge = "Vent pilot", filling = "Vent pilot + refill"
    static let pilot = "Pilot", barrel = "Cylinder", outlet = "Exhaust"
    static let spring = "Ram spring", piston = "Piston gas load"
    static let bar = " bar abs", flow = " g/s", force = " N", time = " ms"
    static let invalid = "Use the QEV assembly and a writable GIF destination."
    static let rasterError = "Could not rasterize the pressure section."
    static let writeError = "Unable to finish the recording."
}

private func reading(_ name: String, _ value: String, _ unit: String) -> some View {
    VStack(alignment: .leading, spacing: Cycle.gap) {
        Text(name).font(.system(size: Cycle.labelSize, weight: .medium)).foregroundStyle(muted)
        Text(value + unit).font(.system(size: Cycle.readingSize, weight: .semibold)).monospacedDigit()
    }.frame(maxWidth: .infinity, alignment: .leading)
}

// The recorder uses the XY field image and the same vectors and outlines as
// Section view. The camera crop affects only the output, never the solver grid.
@MainActor
func recordCycle(_ studio: Studio, to url: URL) throws {
    let engine = studio.e
    let design = engine.design
    guard design.spatial, let ram = design.guides.firstIndex(where: { $0.cylinder != nil }),
        let piston = design.guides.firstIndex(where: { $0.id == Cycle.pistonID }),
        let pilot = design.gases.firstIndex(where: { $0.name == Cycle.pilotID }),
        let barrel = engine.headRegion,
        let outlet = design.signals.firstIndex(where: { $0.name == Cycle.outletID && $0.field == Cycle.flux }),
        let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, Cycle.frames, nil)
    else { throw EngineFailure(Cycle.invalid) }
    CGImageDestinationSetProperties(
        gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    studio.reset()
    studio.setView(false)
    studio.field = .pressure
    studio.labels = true
    studio.arrows = true
    let pointsPerMM = Cycle.width / Cycle.fieldWidthMM
    let scale = design.scale * pointsPerMM
    for step in 0..<Cycle.frames {
        if step > 0 { studio.run(step == Cycle.vent ? Cycle.ventTicks : Cycle.ticks) }
        if step == 0 { studio.setTarget(1) }
        if step == Cycle.vent { studio.setTarget(0) }
        if step == Cycle.refill { studio.toggleGenerator() }
        if let reason = engine.failure { throw EngineFailure(reason) }
        try autoreleasepool {
            guard let image = studio.image else { throw EngineFailure(Cycle.rasterError) }
            let sample = engine.sample
            let mode = engine.manual > Cycle.commandThreshold
                ? Cycle.supply : (engine.generator.active ? Cycle.filling : Cycle.discharge)
            let spring = design.guides[ram].spec.springForce(sample.slides[ram].x)
            let view = FieldView(s: studio)
            let (lo, hi, _) = studio.fieldScale
            let frame = VStack(spacing: 0) {
                HStack {
                    Text(Cycle.title).fontWeight(.bold).tracking(1)
                    Text(Cycle.subject).foregroundStyle(muted)
                    Spacer()
                    if studio.curved { Text(Cycle.curved).foregroundStyle(muted) }
                    Text(fmt(lo, 1))
                    LinearGradient(colors: studio.palette.stops.map(rgb), startPoint: .leading, endPoint: .trailing)
                        .frame(width: Cycle.legendWidth, height: Cycle.legendHeight).clipShape(Capsule())
                    Text(fmt(hi, 0) + Cycle.bar)
                    Spacer()
                    Text(mode).foregroundStyle(accentBlue)
                    Text(fmt(sample.time * Cycle.msPerSecond) + Cycle.time)
                }.monospacedDigit().padding(.horizontal, Cycle.padding).frame(width: Cycle.width, height: Cycle.barHeight)
                ZStack {
                    Image(decorative: image, scale: 1).resizable()
                    Canvas { ctx, size in
                        view.overlay(&ctx, size)
                        view.annotations(&ctx, size)
                    }
                }.frame(width: design.width * scale, height: design.height * scale)
                    .offset(y: -Cycle.fieldTopMM * pointsPerMM)
                    .frame(width: Cycle.width, height: Cycle.height, alignment: .topLeading).clipped()
                HStack(spacing: 0) {
                    reading(Cycle.pilot, fmt(sample.pressure[pilot]), Cycle.bar)
                    reading(Cycle.barrel, fmt(sample.pressure[barrel]), Cycle.bar)
                    reading(Cycle.outlet, TurnReadout.signed(sample.channels[outlet]), Cycle.flow)
                    reading(Cycle.piston, TurnReadout.signed(sample.slides[piston].gasDrive), Cycle.force)
                    reading(Cycle.spring, TurnReadout.signed(spring), Cycle.force)
                }.padding(.horizontal, Cycle.padding).frame(width: Cycle.width, height: Cycle.footerHeight)
            }.font(.system(size: Cycle.bodySize, weight: .medium)).foregroundColor(.white)
                .background(base).environment(\.colorScheme, .dark)
            guard let rendered = ImageRenderer(content: frame).cgImage else {
                throw EngineFailure(Cycle.rasterError)
            }
            let hold = step == 0 || step == Cycle.pause || step == Cycle.frames - 1
            let delay = hold ? Cycle.holdSeconds : Cycle.frameSeconds
            CGImageDestinationAddImage(
                gif, rendered,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
    }
    guard CGImageDestinationFinalize(gif) else { throw EngineFailure(Cycle.writeError) }
}
