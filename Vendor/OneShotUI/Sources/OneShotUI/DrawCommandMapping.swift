/// Exhaustive mappings make new drawing commands choose how they transform.
extension DrawCommand {
    /// `alpha` rewrites the non-ink alpha channels (backdrop strength and
    /// prepared-image opacity). A layer's cached commands are keyed by its
    /// revision, so `layer` decides how the group itself changes.
    func mapInks(_ ink: (Ink) -> Ink, alpha: (Double) -> Double, layer: (UIDrawingLayer) -> UIDrawingLayer)
        -> DrawCommand
    {
        func stops(_ stops: [UIGradientStop]) -> [UIGradientStop] {
            stops.map { UIGradientStop($0.location, ink($0.ink)) }
        }
        switch self {
        case .backdrop(let r, let radius, let a): return .backdrop(r, radius, alpha(a))
        case .layer(let l): return .layer(layer(l))
        case .fill(let r, let c): return .fill(r, ink(c))
        case .linearGradient(let r, let from, let to, let s): return .linearGradient(r, from, to, stops(s))
        case .radialGradient(let r, let from, let fromRadius, let to, let toRadius, let s):
            return .radialGradient(r, from, fromRadius, to, toRadius, stops(s))
        case .marks(let marks, let shape, let c): return .marks(marks, shape, ink(c))
        case .ellipse(let r, let c): return .ellipse(r, ink(c))
        case .rounded(let r, let radius, let c): return .rounded(r, radius, ink(c))
        case .roundedStroke(let r, let radius, let width, let c): return .roundedStroke(r, radius, width, ink(c))
        case .text(let r, let t, let size, let c, let mono): return .text(r, t, size, ink(c), mono)
        case .wordmark(let r, let t, let c): return .wordmark(r, t, ink(c))
        case .rightText(let r, let t, let size, let c, let mono): return .rightText(r, t, size, ink(c), mono)
        case .centerText(let r, let t, let size, let c, let mono): return .centerText(r, t, size, ink(c), mono)
        case .styledText(let r, let runs, let size, let mono):
            return .styledText(r, runs.map { StyledTextRun($0.text, ink($0.ink), style: $0.style) }, size, mono)
        case .line(let x1, let y1, let x2, let y2, let width, let c): return .line(x1, y1, x2, y2, width, ink(c))
        case .arc(let r, let start, let end, let width, let c): return .arc(r, start, end, width, ink(c))
        case .triangle(let x1, let y1, let x2, let y2, let x3, let y3, let c):
            return .triangle(x1, y1, x2, y2, x3, y3, ink(c))
        case .triangleStrip(let vertices, let c): return .triangleStrip(vertices, ink(c))
        case .preparedImage(let r, let key, let a): return .preparedImage(r, key, alpha(a))
        case .tintedImage(let r, let name, let c): return .tintedImage(r, name, ink(c))
        case .imageGlow(let r, let name, let radius, let c): return .imageGlow(r, name, radius, ink(c))
        case .icon(let r, let icon, let c): return .icon(r, icon, ink(c))
        case .rotatedIcon(let r, let icon, let c, let angle): return .rotatedIcon(r, icon, ink(c), angle)
        case .image, .mediaPreview, .imagePreview, .clip, .clipRounded, .unclip: return self
        }
    }
    /// Gradient endpoints and radii are normalized to their rect, and a layer
    /// keeps its raster size; `length` maps radii, strokes, font and mark sizes.
    func mapRects(_ rect: (Rect) -> Rect, point: (UIChartVertex) -> UIChartVertex, length: (Double) -> Double)
        -> DrawCommand
    {
        func p(_ x: Double, _ y: Double) -> UIChartVertex { point(UIChartVertex(x, y)) }
        switch self {
        case .backdrop(let r, let radius, let a): return .backdrop(rect(r), length(radius), a)
        case .layer(let l):
            return .layer(
                UIDrawingLayer(
                    id: l.id, revision: l.revision, width: l.width, height: l.height, in: rect(l.destination),
                    rotation: l.rotation, opacity: l.opacity, commands: l.commands))
        case .fill(let r, let c): return .fill(rect(r), c)
        case .linearGradient(let r, let from, let to, let s): return .linearGradient(rect(r), from, to, s)
        case .radialGradient(let r, let from, let fromRadius, let to, let toRadius, let s):
            return .radialGradient(rect(r), from, fromRadius, to, toRadius, s)
        case .marks(let marks, let shape, let c):
            return .marks(
                marks.map {
                    let a = p($0.x, $0.y)
                    return UIBatchMark(a.x, a.y, length($0.size), opacity: $0.opacity)
                }, shape, c)
        case .ellipse(let r, let c): return .ellipse(rect(r), c)
        case .rounded(let r, let radius, let c): return .rounded(rect(r), length(radius), c)
        case .roundedStroke(let r, let radius, let width, let c):
            return .roundedStroke(rect(r), length(radius), length(width), c)
        case .text(let r, let t, let size, let c, let mono): return .text(rect(r), t, length(size), c, mono)
        case .wordmark(let r, let t, let c): return .wordmark(rect(r), t, c)
        case .rightText(let r, let t, let size, let c, let mono): return .rightText(rect(r), t, length(size), c, mono)
        case .centerText(let r, let t, let size, let c, let mono): return .centerText(rect(r), t, length(size), c, mono)
        case .styledText(let r, let runs, let size, let mono): return .styledText(rect(r), runs, length(size), mono)
        case .line(let x1, let y1, let x2, let y2, let width, let c):
            let a = p(x1, y1)
            let b = p(x2, y2)
            return .line(a.x, a.y, b.x, b.y, length(width), c)
        case .arc(let r, let start, let end, let width, let c): return .arc(rect(r), start, end, length(width), c)
        case .triangle(let x1, let y1, let x2, let y2, let x3, let y3, let c):
            let a = p(x1, y1)
            let b = p(x2, y2)
            let d = p(x3, y3)
            return .triangle(a.x, a.y, b.x, b.y, d.x, d.y, c)
        case .triangleStrip(let vertices, let c): return .triangleStrip(vertices.map(point), c)
        case .image(let r, let name): return .image(rect(r), name)
        case .mediaPreview(let r, let name, let kind): return .mediaPreview(rect(r), name, kind)
        case .imagePreview(let r, let name, let selected): return .imagePreview(rect(r), name, selected)
        case .preparedImage(let r, let key, let a): return .preparedImage(rect(r), key, a)
        case .tintedImage(let r, let name, let c): return .tintedImage(rect(r), name, c)
        case .imageGlow(let r, let name, let radius, let c): return .imageGlow(rect(r), name, length(radius), c)
        case .icon(let r, let icon, let c): return .icon(rect(r), icon, c)
        case .rotatedIcon(let r, let icon, let c, let angle): return .rotatedIcon(rect(r), icon, c, angle)
        case .clip(let r): return .clip(rect(r))
        case .clipRounded(let r, let radius): return .clipRounded(rect(r), length(radius))
        case .unclip: return .unclip
        }
    }
    /// Group alpha for one command; plain images carry no alpha and stay opaque.
    func opacity(_ value: Double) -> DrawCommand {
        let alpha = value.isFinite ? min(1, max(0, value)) : 1
        return mapInks(
            { $0.opacity(alpha) }, alpha: { $0 * alpha },
            layer: {
                UIDrawingLayer(
                    id: $0.id, revision: $0.revision, width: $0.width, height: $0.height, in: $0.destination,
                    rotation: $0.rotation, opacity: $0.opacity * alpha, commands: $0.commands)
            })
    }
}
