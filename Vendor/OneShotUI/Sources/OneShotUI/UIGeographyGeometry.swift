import Foundation

/// Parsed country geometry. Nonzero-winding scanline slabs preserve concavity,
/// disjoint islands and opposite-winding holes. No centroid fan is used.
public struct UIGeographyPath: Sendable {
    public let contours: [[UIChartVertex]], strip: [UIChartVertex], bounds: Rect
    /// Cached independent butt-ended border quads, joined only by degenerate
    /// strip vertices. Widths are source map units; draw transforms them once.
    public let borderStrip: [UIChartVertex], highlightBorderStrip: [UIChartVertex]
    public init(svg: String) {
        let expression = try! NSRegularExpression(pattern: "[MLZmlz]|-?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)")
        let ns = svg as NSString
        let tokens = expression.matches(in: svg, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range)
        }
        var paths: [[UIChartVertex]] = []
        var current: [UIChartVertex] = []
        var i = 0
        var command = ""
        func finish() {
            if current.count >= 3 {
                if current.first == current.last { current.removeLast() }
                if current.count >= 3 { paths.append(current) }
            }
            current = []
        }
        var valid = svg.range(of: "[^MLZ0-9,.\\s-]", options: .regularExpression) == nil
        while valid && i < tokens.count {
            let token = tokens[i]
            if token == "M" || token == "L" || token == "Z" {
                command = token
                i += 1
                if command == "Z" {
                    finish()
                    continue
                }
                if command == "M", !current.isEmpty { finish() }
            } else if token == "m" || token == "l" || token == "z" {
                valid = false
                break
            }
            guard i + 1 < tokens.count, command == "M" || command == "L", let x = Double(tokens[i]),
                let y = Double(tokens[i + 1]), x.isFinite, y.isFinite
            else {
                valid = false
                break
            }
            current.append(.init(x, y))
            i += 2
            if command == "M" { command = "L" }
        }
        if !current.isEmpty { finish() }
        if !valid { paths = [] }
        contours = paths
        borderStrip = Self.strokeStrip(contours: paths, width: 0.5)
        highlightBorderStrip = Self.strokeStrip(contours: paths, width: 0.9)
        let points = paths.flatMap { $0 }
        let minX = points.map(\.x).min() ?? 0
        let maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0
        let maxY = points.map(\.y).max() ?? 0
        bounds = Rect(minX, minY, maxX - minX, maxY - minY)
        struct Edge {
            let a, b: UIChartVertex
            var sign: Int { b.y > a.y ? 1 : -1 }
            func x(_ y: Double) -> Double { a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y) }
        }
        var edges: [Edge] = []
        for ring in paths {
            for j in ring.indices {
                let a = ring[j]
                let b = ring[(j + 1) % ring.count]
                if a.y != b.y { edges.append(Edge(a: a, b: b)) }
            }
        }
        let levels = Array(Set(points.map(\.y))).sorted()
        var mesh: [UIChartVertex] = []
        if levels.count > 1 {
            for j in 0..<(levels.count - 1) {
                let y0 = levels[j]
                let y1 = levels[j + 1]
                let mid = (y0 + y1) / 2
                let active = edges.filter { min($0.a.y, $0.b.y) < mid && max($0.a.y, $0.b.y) > mid }.sorted {
                    $0.x(mid) < $1.x(mid)
                }
                var winding = 0
                var left: Edge?
                for edge in active {
                    let prior = winding
                    winding += edge.sign
                    if prior == 0 && winding != 0 { left = edge }
                    if prior != 0 && winding == 0, let start = left {
                        let quad: [UIChartVertex] = [
                            .init(start.x(y0), y0), .init(edge.x(y0), y0), .init(start.x(y1), y1),
                            .init(edge.x(y1), y1),
                        ]
                        if let end = mesh.last {
                            mesh.append(end)
                            mesh.append(quad[0])
                        }
                        mesh.append(contentsOf: quad)
                        left = nil
                    }
                }
            }
        }
        strip = mesh
    }
    /// Same two triangles as MetalRenderer.stroke: [a+,b+,a-] and
    /// [b+,b-,a-]. Every segment is independent, including contour closures;
    /// neither adjacent edges nor separate islands acquire a bridging triangle.
    private static func strokeStrip(contours: [[UIChartVertex]], width: Double) -> [UIChartVertex] {
        var vertices: [UIChartVertex] = []
        for ring in contours {
            guard ring.count >= 2 else { continue }
            for index in ring.indices {
                let a = ring[index]
                let b = ring[(index + 1) % ring.count]
                let x = b.x - a.x
                let y = b.y - a.y
                let length = hypot(x, y)
                guard [a.x, a.y, b.x, b.y, x, y, length].allSatisfy(\.isFinite), length > 0 else { continue }
                let dx = -y / length * width / 2
                let dy = x / length * width / 2
                let quad: [UIChartVertex] = [
                    .init(a.x + dx, a.y + dy), .init(b.x + dx, b.y + dy), .init(a.x - dx, a.y - dy),
                    .init(b.x - dx, b.y - dy),
                ]
                guard quad.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { continue }
                if let previous = vertices.last {
                    vertices.append(previous)
                    vertices.append(quad[0])
                }
                vertices.append(contentsOf: quad)
            }
        }
        return vertices
    }
    public func contains(_ point: UIChartVertex) -> Bool {
        guard bounds.contains(point.x, point.y) else { return false }
        var winding = 0
        for ring in contours {
            for i in ring.indices {
                let a = ring[i]
                let b = ring[(i + 1) % ring.count]
                let cross = (b.x - a.x) * (point.y - a.y) - (point.x - a.x) * (b.y - a.y)
                if a.y <= point.y {
                    if b.y > point.y && cross > 0 { winding += 1 }
                } else if b.y <= point.y && cross < 0 {
                    winding -= 1
                }
            }
        }
        return winding != 0
    }
}

/// Source geo.tsx coordinate system and lifted great-circle samples.
public enum UIGeographyProjection {
    public struct Vector: Sendable, Equatable {
        public let x, y, z: Double
        public init(_ x: Double, _ y: Double, _ z: Double) {
            self.x = x
            self.y = y
            self.z = z
        }
    }
    public static func vector(lon: Double, lat: Double) -> Vector {
        let r = Double.pi / 180
        return .init(cos(lat * r) * sin(lon * r), sin(lat * r), cos(lat * r) * cos(lon * r))
    }
    public static func project(_ v: Vector, yaw: Double, pitch: Double, center: UIChartVertex, radius: Double) -> Vector
    {
        let x = v.x * cos(yaw) + v.z * sin(yaw)
        let z = -v.x * sin(yaw) + v.z * cos(yaw)
        let y = v.y * cos(pitch) - z * sin(pitch)
        let depth = v.y * sin(pitch) + z * cos(pitch)
        return .init(center.x + x * radius, center.y - y * radius, depth)
    }
    public static func arc(from a: Vector, to b: Vector) -> [Vector] {
        let dot = min(1, max(-1, a.x * b.x + a.y * b.y + a.z * b.z))
        let distance = acos(dot)
        // Source slerp is undefined at antipodes. A deterministic perpendicular
        // basis supplies the limiting great circle without NaNs or collapsed arcs.
        var tangent = Vector(b.x - a.x * dot, b.y - a.y * dot, b.z - a.z * dot)
        var length = sqrt(tangent.x * tangent.x + tangent.y * tangent.y + tangent.z * tangent.z)
        if length < 1e-10 {
            let axis = abs(a.x) < 0.8 ? Vector(1, 0, 0) : Vector(0, 1, 0)
            tangent = Vector(a.y * axis.z - a.z * axis.y, a.z * axis.x - a.x * axis.z, a.x * axis.y - a.y * axis.x)
            length = sqrt(tangent.x * tangent.x + tangent.y * tangent.y + tangent.z * tangent.z)
        }
        tangent = Vector(tangent.x / length, tangent.y / length, tangent.z / length)
        return (0...48).map { k in
            let t = Double(k) / 48
            let h = 1 + sin(t * Double.pi) * distance * 0.18
            let c = cos(t * distance)
            let s = sin(t * distance)
            if k == 0 { return a }
            if k == 48 { return b }
            return Vector((a.x * c + tangent.x * s) * h, (a.y * c + tangent.y * s) * h, (a.z * c + tangent.z * s) * h)
        }
    }
}
