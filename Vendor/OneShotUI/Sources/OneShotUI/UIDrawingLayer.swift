import Foundation

/// Cached local drawing. Changing local commands requires a new revision;
/// destination/rotation/group opacity are presentation and do not rerasterize.
public struct UIDrawingLayer: Codable, Sendable {
    public let id: String, revision: UInt64, width, height: Double, destination: Rect, rotation, opacity: Double,
        commands: [DrawCommand]
    public init(
        id: String, revision: UInt64, width: Double, height: Double, in destination: Rect, rotation: Double = 0,
        opacity: Double = 1, commands: [DrawCommand]
    ) {
        self.id = id
        self.revision = revision
        self.width = width
        self.height = height
        self.destination = destination
        self.rotation = rotation
        self.opacity = opacity
        self.commands = commands
    }
    public enum Limits {
        public static let maximumAxisPixels = 4096, maximumDepth = 8, maximumCommands = 100_000,
            maximumCacheEntries = 16, maximumCachedBytes = 64 * 1024 * 1024, maximumPreparedLayersPerFrame = 4096
    }
    public struct RasterPlan: Sendable, Equatable {
        public let pixelWidth, pixelHeight, bytes: Int, opacity: Double, corners: [UIChartVertex], bounds: Rect
        public func isVisible(in clip: Rect) -> Bool {
            guard opacity > 0, clip.isFiniteAndNonEmpty
            else { return false }
            let overlap = bounds.clipped(to: clip)
            return overlap.width > 0 && overlap.height > 0
        }
    }
    public struct PreparedImageStamp: Sendable, Hashable {
        public let key: String, generation: UInt64
        public init(_ key: String, generation: UInt64) {
            self.key = key
            self.generation = generation
        }
    }
    public struct CacheKey: Sendable, Hashable {
        public let id: String, revision: UInt64, widthBits, heightBits: UInt64, pixelWidth, pixelHeight: Int,
            palette: [UInt64], preparedImages: [PreparedImageStamp], materialPolicy: [UInt64]
        public init(
            layer: UIDrawingLayer, plan: RasterPlan, palette: [UInt64], preparedImages: [PreparedImageStamp] = [],
            materialPolicy: [UInt64] = []
        ) {
            id = layer.id
            revision = layer.revision
            widthBits = layer.width.bitPattern
            heightBits = layer.height.bitPattern
            pixelWidth = plan.pixelWidth
            pixelHeight = plan.pixelHeight
            self.palette = palette
            self.preparedImages = preparedImages.sorted { $0.key < $1.key }
            self.materialPolicy = materialPolicy
        }
    }
    public struct Inspection: Sendable, Equatable {
        public let commandCount, layerCount, depth: Int, preparedImageKeys: [String]
    }
    /// Pure shared planner. Rotation is radians about destination's center.
    /// Original local dimensions determine raster density; animated destination
    /// scaling never changes the canonical texture size.
    public func rasterPlan(scaleX: Double, scaleY: Double) -> RasterPlan? {
        guard !id.isEmpty,
            [
                width, height, rotation, opacity, scaleX, scaleY, destination.x, destination.y, destination.width,
                destination.height,
            ].allSatisfy(\.isFinite), width > 0, height > 0, scaleX > 0, scaleY > 0, destination.width > 0,
            destination.height > 0
        else { return nil }
        let pw = ceil(width * scaleX)
        let ph = ceil(height * scaleY)
        guard pw.isFinite, ph.isFinite, pw >= 1, ph >= 1, pw <= Double(Limits.maximumAxisPixels),
            ph <= Double(Limits.maximumAxisPixels), Float(width).isFinite, Float(height).isFinite, Float(width) > 0,
            Float(height) > 0
        else { return nil }
        let points = Self.corners(in: destination, rotation: rotation)
        guard points.allSatisfy({ Float($0.x).isFinite && Float($0.y).isFinite }) else { return nil }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let left = xs.min()!
        let top = ys.min()!
        let right = xs.max()!
        let bottom = ys.max()!
        return RasterPlan(
            pixelWidth: Int(pw), pixelHeight: Int(ph), bytes: Int(pw) * Int(ph) * 4, opacity: min(1, max(0, opacity)),
            corners: points, bounds: Rect(left, top, right - left, bottom - top))
    }
    /// Triangle-list corners in the same order as the renderer's raw quad.
    public static func corners(in rect: Rect, rotation: Double) -> [UIChartVertex] {
        let cx = rect.x + rect.width / 2
        let cy = rect.y + rect.height / 2
        let c = cos(rotation)
        let s = sin(rotation)
        return [
            (rect.x, rect.y), (rect.x + rect.width, rect.y), (rect.x, rect.y + rect.height),
            (rect.x + rect.width, rect.y), (rect.x + rect.width, rect.y + rect.height), (rect.x, rect.y + rect.height),
        ].map { x, y in
            let dx = x - cx
            let dy = y - cy
            return .init(cx + dx * c - dy * s, cy + dx * s + dy * c)
        }
    }
    /// One aggregate depth/command budget, including nested layers. Values are
    /// data only. Invalid trees fail before the renderer allocates any texture.
    public static func inspect(_ commands: [DrawCommand], startingDepth: Int = 0) -> Inspection? {
        guard startingDepth >= 0, startingDepth <= Limits.maximumDepth else { return nil }
        var stack: [([DrawCommand], Int)] = [(commands, startingDepth)]
        var count = 0
        var layers = 0
        var maximumDepth = startingDepth
        var keys = Set<String>()
        while let (items, depth) = stack.popLast() {
            guard items.count <= Limits.maximumCommands - count else { return nil }
            count += items.count
            for command in items {
                switch command {
                case .layer(let layer):
                    let next = depth + 1
                    guard next <= Limits.maximumDepth else { return nil }
                    layers += 1
                    maximumDepth = max(maximumDepth, next)
                    stack.append((layer.commands, next))
                case .preparedImage(_, let key, _): keys.insert(key)
                default: break
                }
            }
        }
        return .init(commandCount: count, layerCount: layers, depth: maximumDepth, preparedImageKeys: keys.sorted())
    }
    /// Theme closures are not identities. Resolve all semantic roles plus
    /// literal sentinels every frame; nonfinite palettes decline rendering.
    public static func paletteFingerprint(resolveInk: (Ink) -> Ink) -> [UInt64]? {
        let samples =
            ColorRole.allCases.map { Ink(0.31, 0.53, 0.79, 1, role: $0) } + [
                Ink(0, 0, 0), Ink(1, 1, 1), Ink(0.31, 0.53, 0.79, 0.61),
            ]
        var words: [UInt64] = []
        words.reserveCapacity(samples.count * 4)
        for sample in samples {
            let ink = resolveInk(sample)
            let values = [ink.r, ink.g, ink.b, ink.a]
            guard values.allSatisfy(\.isFinite) else { return nil }
            words.append(contentsOf: values.map(\.bitPattern))
        }
        return words
    }
    private enum CodingKeys: String, CodingKey {
        case id, revision, width, height, destination, rotation, opacity, commands
    }
    public init(from decoder: Decoder) throws {
        // DrawCommand's synthesized layer discriminator appears once per
        // nested layer. The pure planner additionally validates standalone roots.
        guard decoder.codingPath.filter({ $0.stringValue == "layer" }).count <= Limits.maximumDepth else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Drawing layer depth limit"))
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        revision = try c.decode(UInt64.self, forKey: .revision)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        destination = try c.decode(Rect.self, forKey: .destination)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        commands = try c.decode([DrawCommand].self, forKey: .commands)
        guard commands.count <= Limits.maximumCommands else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Drawing layer command limit"))
        }
    }
}
