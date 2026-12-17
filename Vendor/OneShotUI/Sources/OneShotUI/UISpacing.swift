/// Shared spacing in logical points. Density moves one step along the scale.
public enum UISpacing: Int, CaseIterable, Sendable {
    case xxs, xs, sm, md, lg, xl, xxl, xxxl

    public enum Density: Int, Sendable {
        case compact = -1
        case comfortable = 0
        case spacious = 1
    }

    private static let scale: [Double] = [2, 4, 8, 16, 24, 32, 48, 64]

    public var points: Double { Self.scale[rawValue] }

    public func points(in density: Density) -> Double {
        Self.scale[min(Self.scale.count - 1, max(0, rawValue + density.rawValue))]
    }
}
