import SwiftUI

private enum CavityStyle {
    static let title = "Cavity"
    static let axes = "Z →   Y ↓"
    static let pressure = "Local pressure"
    static let unit = "bar abs"
    static let minimum = "Min "
    static let maximum = "Max "
    static let precise = "%.9g"
    static let pascalsPerBar = 100_000.0
    static let panelWidth = 150.0
    static let plotWidth = 135.0
    static let samplePitch = 15.0
    static let minLength = 3.0
    static let minDigits = 3, precisionLimit = 7
    static let outlineOpacity = 0.7
    static let inset = 10.0, gap = 4.0, radius = 9.0, opacity = 0.94
    static let legendHeight = 4.0
    static let titleFont = Font.system(size: 11, weight: .medium)
    static let legendFont = Font.system(size: 10).monospacedDigit()
    static let outline = StrokeStyle(lineWidth: 2.25, lineCap: .round, lineJoin: .round)
    static let shaft = StrokeStyle(lineWidth: VelocityScale.stroke, lineCap: .round, lineJoin: .round)
    static let space = CGColorSpaceCreateDeviceRGB()
}

extension Studio {
    func changeZoom(_ value: Double) {
        zoomAt(value)
    }
    func frameValve(_ size: CGSize) {
        guard let ring = e.design.ring, !ring.whole else { return }
        if model {
            orbitCenter = nil
            orbitOffset = .zero
            valveCamera = true
            zoom = 11
            yaw = -0.30
            pitch = 0.19
            renderCamera()
            return
        }
        zoom = 8
        let unit = size.width * zoom / Double(e.nx)
        pan = CGSize(
            width: Double(e.nx / 2 - ring.x0 - ring.width / 2) * unit,
            height: Double(e.ny / 2 - ring.axis) * unit)
    }
}
struct CameraTools: View {
    @ObservedObject var s: Studio
    var size: CGSize = .zero
    private func zoom(_ factor: Double) {
        s.changeZoom(s.zoom * factor)
    }
    var body: some View {
        HStack(spacing: 0) {
            if s.e.design.ring?.whole == false {
                Button("Valve") { s.frameValve(size) }.padding(.horizontal, 9).help(
                    "Frame valve   V")
                Divider().frame(height: 14)
            }
            if s.e.design.guides.contains(where: { $0.cylinder != nil }) {
                Button("Ram") { s.frameRam() }.padding(.horizontal, 8).help("Frame ram head   R")
                Divider().frame(height: 14)
            }
            Button {
                s.framePart()
            } label: {
                Image(systemName: "viewfinder").frame(width: 26, height: 26)
            }.help("Frame selection   F   ·   Fit all   0")
            if s.model {
                Menu {
                    Button("Isometric") { s.fit() }
                    Button("Front") {
                        s.yaw = 0
                        s.pitch = 0
                        s.renderCamera()
                    }
                    Button("Right") {
                        s.yaw = -.pi / 2
                        s.pitch = 0
                        s.renderCamera()
                    }
                    Button("Top") {
                        s.yaw = 0
                        s.pitch = .pi / 2
                        s.renderCamera()
                    }
                } label: {
                    Text("Camera")
                }
                .menuStyle(.borderlessButton).frame(width: 74).padding(.leading, 8)
                Divider().frame(height: 14).padding(.horizontal, 4)
            }
            Button {
                zoom(0.8)
            } label: {
                Image(systemName: "minus").frame(width: 26, height: 26)
            }.help("Zoom out")
            Button {
                s.fit()
            } label: {
                Text(fmt(s.zoom * 100, 0) + "%").frame(width: 43, height: 26)
            }.help("Fit view   ⌘0")
            Button {
                zoom(1.25)
            } label: {
                Image(systemName: "plus").frame(width: 26, height: 26)
            }.help("Zoom in")
        }.buttonStyle(.plain).font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white).background(
                Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 7))
    }
}

// The middle axial cell is pictured with +Z right and +Y down. The solver
// stores only positive Z. Pressure and Y momentum are even, Z momentum is odd.
private struct CavityFrame {
    let image: CGImage
    let low, high: String
    let colours: [Color]
    let arrows: [Path]
    let height: Double

    init?(_ studio: Studio) {
        let e = studio.e
        guard let grid = e.design.ring, !grid.whole else { return nil }
        let x = grid.x0 + grid.width / 2
        let radius = grid.layers
        let width = 2 * radius + 1
        let rows = grid.rows
        let pitch = CavityStyle.plotWidth / Double(width)
        height = Double(rows) * pitch
        let cells = e.cells
        let solid = e.solid
        var pressure = [Float](repeating: .nan, count: rows * (radius + 1))
        var lo = Float.infinity
        var hi = -Float.infinity
        for row in 0..<rows {
            let y = grid.y0 + row
            let first = grid.contains(x, y) ? 0 : 1
            for z in first...radius {
                let i = grid.index(x, y, z)
                guard solid[i] == 0 else { continue }
                // The XY plane uses s.y for a flux, not Z momentum.
                let p = z == 0 ? cells[i].pressure : cells[i].pressure3
                guard p.isFinite else { continue }
                pressure[row * (radius + 1) + z] = p
                lo = min(lo, p)
                hi = max(hi, p)
            }
        }
        guard lo.isFinite else { return nil }
        let table = studio.palette.table
        let last = table.count - 1
        let factor = hi > lo ? Double(last) / (Double(hi) - Double(lo)) : 0
        var pixels = [UInt32](repeating: 0, count: width * rows)
        var walls = [UInt8](repeating: 1, count: width * rows)
        for row in 0..<rows {
            let center = row * width + radius
            for z in 0...radius {
                let p = pressure[row * (radius + 1) + z]
                guard p.isFinite else { continue }
                let key = hi == lo ? last / 2 : Int(((Double(p) - Double(lo)) * factor).rounded())
                pixels[center - z] = table[key]
                pixels[center + z] = table[key]
                walls[center - z] = 0
                walls[center + z] = 0
            }
        }
        let bytes = pixels.withUnsafeBytes { Data($0) } as CFData
        guard let provider = CGDataProvider(data: bytes),
            let raster = CGImage(
                width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * MemoryLayout<UInt32>.stride, space: CavityStyle.space,
                bitmapInfo: .init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            )
        else { return nil }
        image = raster

        let lower = Double(lo) / CavityStyle.pascalsPerBar
        let upper = Double(hi) / CavityStyle.pascalsPerBar
        // Keep the legend unambiguous for tiny pressure differences. A uniform
        // slice gets a flat swatch, without adding an artificial pressure span.
        var digits = CavityStyle.minDigits
        while digits < CavityStyle.precisionLimit && lo != hi && fmt(lower, digits) == fmt(upper, digits) {
            digits += 1
        }
        low =
            digits < CavityStyle.precisionLimit
            ? fmt(lower, digits) : String(format: CavityStyle.precise, lower)
        high =
            digits < CavityStyle.precisionLimit
            ? fmt(upper, digits) : String(format: CavityStyle.precise, upper)
        if lo == hi {
            let mid = Int(table[last / 2])
            let tint = rgb(((mid & 255) << 16) | (mid & 0xff00) | ((mid >> 16) & 255))
            colours = [tint, tint]
        } else {
            colours = studio.palette.stops.map(rgb)
        }
        arrows = studio.arrows ? Self.vectors(e, grid, x, pitch, walls, studio.emphasizeSlowFlow) : []
    }

    private static func vectors(_ e: Engine, _ grid: RingGrid, _ x: Int, _ pitch: Double, _ walls: [UInt8], _ emphasize: Bool)
        -> [Path]
    {
        let width = 2 * grid.layers + 1
        let step = max(1, Int((CavityStyle.samplePitch / pitch).rounded()))
        let spacing = Double(step) * pitch
        let scale = VelocityScale(peak: Double(e.sample.speeds.x), emphasize: emphasize)
        var paths = [Path](repeating: Path(), count: VelocityScale.shades)
        let cells = e.cells
        walls.withUnsafeBufferPointer { mask in
            let firstRow = ((grid.rows - 1) % step) / 2
            for row in stride(from: firstRow, to: grid.rows, by: step) {
                for col in stride(from: grid.layers % step, to: width, by: step) {
                    guard mask[row * width + col] == 0 else { continue }
                    let z = col - grid.layers
                    let c = cells[grid.index(x, grid.y0 + row, abs(z))]
                    let vz = z == 0 ? 0 : Double(c.s.y / c.q.x) * (z < 0 ? -1 : 1)
                    let vy = Double(c.q.z / c.q.x)
                    let speed = hypot(vz, vy)
                    guard let strength = scale.magnitude(speed) else { continue }
                    let u = vz / speed
                    let v = vy / speed
                    let desired = VelocityScale.length(strength, spacing: spacing) / pitch
                    let length =
                        pitch * vectorSpan(col, row, u, v, desired, mask.baseAddress!, width, grid.rows)
                    guard length >= CavityStyle.minLength else { continue }
                    let arrow = VelocityArrow(
                        cell: row * width + col, direction: SIMD2(u, v), length: length, strength: strength)
                    let bin = arrow.shade
                    let mid = CGPoint(x: (Double(col) + 0.5) * pitch, y: (Double(row) + 0.5) * pitch)
                    let half = length * 0.5
                    let tip = CGPoint(x: mid.x + half * u, y: mid.y + half * v)
                    let wingWidth = arrow.wing
                    let neck = CGPoint(x: tip.x - arrow.head * u, y: tip.y - arrow.head * v)
                    paths[bin].move(to: CGPoint(x: mid.x - half * u, y: mid.y - half * v))
                    paths[bin].addLine(to: tip)
                    paths[bin].move(to: CGPoint(x: neck.x - wingWidth * v, y: neck.y + wingWidth * u))
                    paths[bin].addLine(to: tip)
                    paths[bin].addLine(to: CGPoint(x: neck.x + wingWidth * v, y: neck.y - wingWidth * u))
                }
            }
        }
        return paths
    }
}

// A hover or 2D camera change can invalidate the view between solver snapshots.
// Keep only the latest raster and paths. Never retain pointers to the live buffers.
private final class CavityCache: ObservableObject {
    private var stamp: CGImage?
    private var frame: CavityFrame?
    private var arrows = false
    private var palette: Palette?
    func read(_ s: Studio) -> CavityFrame? {
        let source = s.model ? s.surface : s.image
        if source != nil, stamp === source, arrows == s.arrows, palette == s.palette { return frame }
        stamp = source
        arrows = s.arrows
        palette = s.palette
        frame = CavityFrame(s)
        return frame
    }
}

struct RingSection: View {
    @ObservedObject var s: Studio
    @StateObject private var cache = CavityCache()
    var body: some View {
        if let frame = cache.read(s) {
            VStack(spacing: CavityStyle.gap) {
                HStack {
                    Text(CavityStyle.title)
                    Spacer()
                    Text(CavityStyle.axes).foregroundStyle(muted)
                }.font(CavityStyle.titleFont)
                Canvas { ctx, size in
                    let image = Image(decorative: frame.image, scale: 1).interpolation(.none)
                    ctx.draw(image, in: CGRect(origin: .zero, size: size))
                    for (i, path) in frame.arrows.enumerated() where !path.isEmpty {
                        let alpha = VelocityScale.opacity(Double(i) / Double(VelocityScale.shades - 1))
                        ctx.stroke(
                            path, with: .color(.black.opacity(alpha * CavityStyle.outlineOpacity)),
                            style: CavityStyle.outline)
                        ctx.stroke(path, with: .color(.white.opacity(alpha)), style: CavityStyle.shaft)
                    }
                }.frame(width: CavityStyle.plotWidth, height: frame.height)
                HStack {
                    Text(CavityStyle.pressure)
                    Spacer()
                    Text(CavityStyle.unit).foregroundStyle(muted)
                }
                LinearGradient(colors: frame.colours, startPoint: .leading, endPoint: .trailing).frame(
                    height: CavityStyle.legendHeight)
                HStack(spacing: CavityStyle.gap) {
                    Text(CavityStyle.minimum + frame.low)
                    Spacer(minLength: 0)
                    Text(CavityStyle.maximum + frame.high)
                }.lineLimit(1).minimumScaleFactor(0.75)
            }.font(CavityStyle.legendFont).foregroundStyle(.white)
                .frame(width: CavityStyle.panelWidth).padding(CavityStyle.inset)
                .background(
                    base.opacity(CavityStyle.opacity), in: RoundedRectangle(cornerRadius: CavityStyle.radius))
        }
    }
}
