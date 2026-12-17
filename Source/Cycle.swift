import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Record the actual field, mechanism and velocities from a reproducible input
// sequence. No keyframes, interpolation of body poses, or separate animation.
@MainActor
func recordCycle(_ studio: Studio, to url: URL) throws {
    let total = 92
    guard studio.e.design.spatial, let ram = studio.e.design.guides.firstIndex(where: { $0.spec.coil != nil }),
        let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, total, nil)
    else { throw EngineFailure("Use the QEV assembly and a writable GIF destination.") }
    CGImageDestinationSetProperties(
        gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    studio.reset()
    studio.field = .pressure
    studio.labels = true
    studio.arrows = true
    for step in 0..<total {
        if step > 0 { studio.run(step == 22 ? 512 : 1024) }
        if step == 0 { studio.setTarget(1) }
        if step == 22 { studio.setTarget(0) }
        if step == 40 { studio.toggleGenerator() }
        if let reason = studio.e.failure { throw EngineFailure(reason) }
        try autoreleasepool {
            let s = studio.e.sample
            let mode =
                studio.e.manual > 0.5
                ? "Supply" : (studio.e.generator.active ? "Vent  ·  Generator active" : "Vent")
            let force = studio.e.design.guides[ram].spec.springForce(s.slides[ram].x)
            let view = FieldView(s: studio)
            let frame = VStack(spacing: 0) {
                HStack {
                    Text("VALVE LAB").font(.system(size: 14, weight: .semibold)).tracking(1)
                    Text("   /   Pressure    ·    bar absolute").foregroundStyle(.secondary)
                    Spacer()
                    Text(mode).foregroundColor(Color(red: 0.46, green: 0.83, blue: 0.97))
                    Text("    " + fmt(s.time * 1e6, 1) + " µs").monospacedDigit()
                }.padding(.horizontal, 22).frame(width: 960, height: 48)
                ZStack {
                    if let img = studio.image { Image(decorative: img, scale: 1).resizable() }
                    Canvas { ctx, size in
                        view.overlay(&ctx, size)
                        view.annotations(&ctx, size)
                    }
                }.frame(width: 960, height: 960 * studio.e.design.height / studio.e.design.width)
                HStack {
                    Text("Ram spring  " + fmt(force, 1) + " N")
                    Spacer()
                    Text("Pilot  " + fmt(s.pressure[2]) + " bar")
                    Spacer()
                    Text("Cylinder  " + fmt(s.pressure[3]) + " bar")
                    Spacer()
                    Text("Piston force  " + fmt(s.slides[1].force) + " N")
                    Spacer()
                    Text("Exhaust  " + fmt(s.channels[0]) + " g/s")
                }.monospacedDigit().padding(.horizontal, 22).frame(width: 960, height: 48)
            }.font(.system(size: 15, weight: .medium)).foregroundColor(.white).background(base).environment(
                \.colorScheme, .dark)
            let renderer = ImageRenderer(content: frame)
            guard let image = renderer.cgImage else {
                throw EngineFailure("Could not rasterize the solver frame")
            }
            let delay: Double = step == 0 || step == 38 || step == total - 1 ? 0.55 : 0.08
            CGImageDestinationAddImage(
                gif, image,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
    }
    guard CGImageDestinationFinalize(gif) else { throw EngineFailure("Unable to finish the recording") }
}
