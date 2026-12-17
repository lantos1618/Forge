import SwiftUI

private enum SectionGridStyle {
    static let minimumSpacing = 6.0
    static let mmPerMetre = 1_000.0
    static let rulerWidth = 80.0, minimumPoints = 0.01
    static let rulerSteps = [1, 2, 4, 8, 10, 20, 40, 80, 100, 200, 400]
    static let fine = "Fine  ", air = "Far air  ", cells = "Cells  "
    static let millimetres = " mm", cellUnit = " mm/cell"
    static let status = "Solver cells   ·   ", times = " × ", pitchFormat = "%g"
    static let moving = "   ·   Teal = moving solid"
}

// Camera units are points. Section geometry uses the original design coordinates
// (four cells per unit). Keep the drawing surface the size of the window.
struct SectionViewport {
    let size: CGSize
    let zoom: Double
    let pan: CGSize

    var offset: CGPoint {
        CGPoint(
            x: (1 - zoom) * size.width / 2 + pan.width,
            y: (1 - zoom) * size.height / 2 + pan.height)
    }
    var visible: CGRect {
        CGRect(
            x: -offset.x / zoom, y: -offset.y / zoom,
            width: size.width / zoom, height: size.height / zoom
        )
        .intersection(CGRect(origin: .zero, size: size))
    }
    func sampleStep(_ pitch: Double, target: Double) -> Int {
        // Powers of two keep every other sample anchored as detail changes.
        var n = 1
        while n < 4096 && Double(n) * pitch * zoom < target { n *= 2 }
        return n
    }
    func indices(_ lo: Double, _ hi: Double, pitch: Double, every n: Int) -> StrideThrough<Int> {
        let first = Int(ceil(lo / pitch / Double(n))) * n
        return stride(from: first, through: Int(floor(hi / pitch)), by: n)
    }
}

extension Design {
    var sectionTileSide: Int {
        guard let plan = gasPartition, plan.tileCount > 0 else { return AirGrid.fine }
        return plan.tileSide
    }
    var sectionPitchMM: Double { spacing * SectionGridStyle.mmPerMetre }
    var cellStatus: String {
        let width = String(format: SectionGridStyle.pitchFormat, Double(nx) * sectionPitchMM)
        let height = String(format: SectionGridStyle.pitchFormat, Double(ny) * sectionPitchMM)
        return SectionGridStyle.status + width + SectionGridStyle.times + height
            + SectionGridStyle.millimetres + SectionGridStyle.moving
    }

    // A coarse block shares one state across its fine-grid pixels. Scan
    // visible tile runs once per line instead of stroking a box per cell.
    func cellEdges(_ camera: SectionViewport, pitch: Double) -> Path {
        let side = sectionTileSide
        let points = pitch * camera.zoom
        let box = camera.visible
        guard !box.isEmpty, points * Double(side) >= SectionGridStyle.minimumSpacing else { return Path() }
        let fineVisible = points >= SectionGridStyle.minimumSpacing
        let mask = gasPartition?.coarseMask ?? []
        var path = Path()
        func lines(vertical: Bool) {
            let across = vertical ? nx : ny
            let along = vertical ? ny : nx
            let lower = vertical ? box.minY : box.minX
            let upper = vertical ? box.maxY : box.maxX
            let first = max(0, Int(lower / pitch) / side * side)
            let last = min(along, Int(ceil(upper / pitch)))
            let cuts = camera.indices(vertical ? box.minX : box.minY, vertical ? box.maxX : box.maxY,
                                      pitch: pitch, every: fineVisible ? 1 : side)
            func merged(_ lane: Int, _ position: Int) -> Bool {
                guard lane >= 0, lane < across else { return false }
                return mask[vertical ? position * nx + lane : lane * nx + position]
            }
            for cut in cuts where cut >= 0 && cut <= across {
                let coordinate = Double(cut) * pitch
                func point(_ distance: Double) -> CGPoint {
                    vertical ? CGPoint(x: coordinate, y: distance) : CGPoint(x: distance, y: coordinate)
                }
                // Both grids share every tile-aligned line at high zoom.
                if fineVisible && cut.isMultiple(of: side) {
                    path.move(to: point(lower))
                    path.addLine(to: point(upper))
                    continue
                }
                var start: Double?
                for pos in stride(from: first, to: last, by: side) {
                    // At intermediate zoom show only actual coarse edges,
                    // including the seam on either side of a fine region.
                    let visible = fineVisible ? !merged(cut, pos) : merged(cut, pos) || merged(cut - 1, pos)
                    if visible && start == nil {
                        start = max(lower, Double(pos) * pitch)
                    } else if !visible, let begin = start {
                        path.move(to: point(begin))
                        path.addLine(to: point(Double(pos) * pitch))
                        start = nil
                    }
                }
                if let start {
                    path.move(to: point(start))
                    path.addLine(to: point(upper))
                }
            }
        }
        lines(vertical: true)
        lines(vertical: false)
        return path
    }

    // Cache the ordered sketch booleans once per section, independent of zoom.
    // A turned section away from its centre is defined by its sliced mask.
    func sectionOutline(_ z: Double) -> CGPath? {
        guard z == 0 || turned.bodies.isEmpty else { return nil }
        let features = parts.filter { !$0.moving && $0.active(z) }
        guard features.count <= 256 else { return nil }
        var result: CGPath = CGMutablePath()
        for p in features {
            let shape: CGPath
            if let poly = p.polygon {
                shape = poly.path(in: p.bounds)
            } else if p.circular {
                shape = CGPath(ellipseIn: p.bounds, transform: nil)
            } else {
                shape = CGPath(rect: p.bounds, transform: nil)
            }
            if p.kind == "cut" || p.kind == "bore" {
                if !result.isEmpty { result = result.subtracting(shape) }
            } else {
                result = result.isEmpty ? shape : result.union(shape)
            }
        }
        return result
    }
}

extension FieldView {
    var inspectCells: Bool { s.inspectCells }
    func sectionCanvas(_ context: inout GraphicsContext, _ size: CGSize, _ image: CGImage) {
        let camera = SectionViewport(size: size, zoom: s.zoom, pan: s.pan)
        guard !camera.visible.isEmpty else { return }
        context.translateBy(x: camera.offset.x, y: camera.offset.y)
        context.scaleBy(x: camera.zoom, y: camera.zoom)
        let bounds = CGRect(origin: .zero, size: size)
        context.clip(to: Path(bounds))
        let layer = Image(decorative: image, scale: 1)
            .interpolation(inspectCells ? .none : (s.zoom > 1 ? .low : .high))
        context.draw(layer, in: bounds)
        overlay(&context, size)
    }

    func sectionGrid(_ c: inout GraphicsContext, _ camera: SectionViewport, _ pitch: Double) {
        let box = camera.visible
        guard !box.isEmpty else { return }
        let spacing = pitch * s.zoom
        let ink = rgb(0x263f56)
        if inspectCells {
            let path = e.design.cellEdges(camera, pitch: pitch)
            guard !path.isEmpty else { return }
            c.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 1.1 / s.zoom)
            c.stroke(path, with: .color(ink.opacity(0.48)), lineWidth: 0.55 / s.zoom)
        } else if spacing < 8 {
            let n = camera.sampleStep(pitch, target: 21)
            let r = 0.72 / s.zoom
            var dots = Path()
            for j in camera.indices(box.minY, box.maxY, pitch: pitch, every: n) {
                for i in camera.indices(box.minX, box.maxX, pitch: pitch, every: n) {
                    dots.addEllipse(
                        in: .init(
                            x: Double(i) * pitch - r, y: Double(j) * pitch - r, width: 2 * r, height: 2 * r))
                }
            }
            c.fill(dots, with: .color(ink.opacity(0.18 * min(1, (8 - spacing) / 3))))
        }
    }
}

struct SectionScale: View {
    let pitch, points: Double
    let tileSide: Int
    let raw: Bool
    var body: some View {
        let span = max(1, Int(SectionGridStyle.rulerWidth / max(points, SectionGridStyle.minimumPoints)))
        let n = SectionGridStyle.rulerSteps.last { $0 <= span } ?? 1
        let mm = String(format: SectionGridStyle.pitchFormat, pitch * Double(n))
        let step = String(format: SectionGridStyle.pitchFormat, pitch)
        HStack(spacing: 8) {
            VStack(spacing: 1) {
                Text(mm + SectionGridStyle.millimetres)
                Canvas { c, sz in
                    var rule = Path()
                    rule.addLines([
                        .init(x: 0, y: 0), .init(x: 0, y: sz.height - 1), .init(x: sz.width, y: sz.height - 1),
                        .init(x: sz.width, y: 0),
                    ])
                    c.stroke(rule, with: .color(.white), lineWidth: 1.5)
                }.frame(width: Double(n) * points, height: 5)
            }
            if tileSide > AirGrid.fine {
                let coarse = String(format: SectionGridStyle.pitchFormat, pitch * Double(tileSide))
                VStack(alignment: .leading, spacing: 1) {
                    Text(SectionGridStyle.fine + step + SectionGridStyle.millimetres)
                    Text(SectionGridStyle.air + coarse + SectionGridStyle.millimetres)
                }
            } else {
                Text((raw ? SectionGridStyle.cells : "") + step + SectionGridStyle.cellUnit)
            }
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 5)
        .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 7))
    }
}
