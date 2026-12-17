import Foundation

public struct TextStyle: Codable, Sendable, Equatable {
    public var bold = false
    public var italic = false
    public var code = false
    public var link: String?
    public var math: Bool?
    public init(bold: Bool = false, italic: Bool = false, code: Bool = false, link: String? = nil) {
        self.bold = bold
        self.italic = italic
        self.code = code
        self.link = link
    }
}

public enum ColorRole: String, Codable, CaseIterable, Sendable {
    case background, panel, raised, line, text, muted, accent, selected, syntaxString, syntaxNumber, success, warning,
        danger, onPrimary, opaquePanel
    case keyword, string, function, number, type, comment, punctuation
}
public struct Ink: Codable, Equatable, Sendable {
    public var r, g, b, a: Double
    public var role: ColorRole?
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1, role: ColorRole? = nil) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
        self.role = role
    }
    public static let background = Ink(0.035, 0.035, 0.043, role: .background)
    public static let panel = Ink(0.067, 0.067, 0.075, role: .panel)
    public static let raised = Ink(0.102, 0.102, 0.114, role: .raised)
    public static let line = Ink(0.153, 0.153, 0.165, role: .line)
    public static let text = Ink(0.98, 0.98, 0.98, role: .text)
    public static let muted = Ink(0.63, 0.63, 0.67, role: .muted)
    public static let accent = Ink(0.32, 0.81, 0.76, role: .accent)
    public static let selected = Ink(0.13, 0.26, 0.29, role: .selected)
    public static let syntaxString = Ink(0.82, 0.68, 0.48, role: .syntaxString)
    public static let syntaxNumber = Ink(0.70, 0.76, 0.95, role: .syntaxNumber)
    public static let success = Ink(0.29, 0.87, 0.50, role: .success)
    public static let warning = Ink(0.98, 0.75, 0.14, role: .warning)
    public static let danger = Ink(0.97, 0.44, 0.44, role: .danger)
    public static let onPrimary = Ink(0.067, 0.067, 0.075, role: .onPrimary)
    /// A moving row masks the glyphs behind it, including on glass surfaces.
    public static let opaquePanel = Ink(0.067, 0.067, 0.075, role: .opaquePanel)
}
public struct StyledTextRun: Codable, Sendable, Equatable {
    public var text: String
    public var ink: Ink
    public var style: TextStyle?
    public init(_ text: String, _ ink: Ink, style: TextStyle? = nil) {
        self.text = text
        self.ink = ink
        self.style = style
    }
}
/// A normalized position on a linear gradient. Duplicate locations form hard stops.
public struct UIGradientStop: Codable, Sendable, Equatable {
    public var location: Double, ink: Ink
    public init(_ location: Double, _ ink: Ink) {
        self.location = location
        self.ink = ink
    }
    public init(location: Double, ink: Ink) { self.init(location, ink) }
}
public enum DrawCommand: Codable, Sendable {
    /// Blur the scene already drawn behind this rounded region. Hosts opt into
    /// the effect through the renderer's material policy; zero opacity is inert.
    case backdrop(Rect, Double, Double)
    /// Cached local commands; destination transform and group alpha are composited once.
    case layer(UIDrawingLayer)
    case fill(Rect, Ink)
    /// Endpoints are normalized to the rectangle and may extend outside 0...1
    /// for CSS magic-corner angles. Stops interpolate in premultiplied RGBA.
    case linearGradient(Rect, UIChartVertex, UIChartVertex, [UIGradientStop])
    /// Centers are normalized per rect axis; radii use min(rect.width, rect.height).
    case radialGradient(Rect, UIChartVertex, Double, UIChartVertex, Double, [UIGradientStop])
    /// One batch, one draw; positions are centers, sizes are full side/diameter.
    case marks([UIBatchMark], UIBatchMark.Shape, Ink)
    case ellipse(Rect, Ink)
    case rounded(Rect, Double, Ink)
    case roundedStroke(Rect, Double, Double, Ink)
    case text(Rect, String, Double, Ink, Bool)
    case wordmark(Rect, String, Ink)
    case rightText(Rect, String, Double, Ink, Bool)
    case centerText(Rect, String, Double, Ink, Bool)
    case styledText(Rect, [StyledTextRun], Double, Bool)
    case line(Double, Double, Double, Double, Double, Ink)
    /// Centre-line ellipse bounds, start/end angles in radians, stroke width.
    case arc(Rect, Double, Double, Double, Ink)
    case triangle(Double, Double, Double, Double, Double, Double, Ink)
    /// Alternating vertices on the two edges of a connected filled strip.
    case triangleStrip([UIChartVertex], Ink)
    case image(Rect, String)
    case mediaPreview(Rect, String, MediaPreviewKind)
    case imagePreview(Rect, String, Bool)
    case preparedImage(Rect, String, Double)
    case tintedImage(Rect, String, Ink)
    case imageGlow(Rect, String, Double, Ink)
    case icon(Rect, IconName, Ink)
    case rotatedIcon(Rect, IconName, Ink, Double)
    case clip(Rect)
    case clipRounded(Rect, Double)
    case unclip
}

public enum MediaPreviewKind: String, Codable, Sendable { case video, audio }

extension Ink {
    public func opacity(_ value: Double) -> Ink {
        var ink = self
        ink.a *= value.isFinite ? min(1, max(0, value)) : 1
        return ink
    }
}

extension Ink {
    public static func hex(_ value: Int) -> Ink {
        Ink(Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }
}
