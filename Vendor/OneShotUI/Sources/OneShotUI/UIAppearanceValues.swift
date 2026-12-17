import Foundation

public enum UIColorTheme: String, Codable, CaseIterable, Sendable {
    case sting, gruvbox, mirage, atomDark, light, paper, glass
    public var title: String {
        switch self {
        case .sting: "Sting"
        case .gruvbox: "Gruvbox"
        case .mirage: "Ayu Mirage"
        case .atomDark: "Atom Dark"
        case .light: "Light"
        case .paper: "Paper"
        case .glass: "Glass"
        }
    }
    public var attentionInk: Ink { .hex(isLight ? 0x0879bf : 0x70bfff) }
    public var isLight: Bool { [.light, .paper, .glass].contains(self) }
    private static let palettes = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeColors()) })
    public var colors: [Ink] { Self.palettes[self]! }
    private func makeColors() -> [Ink] {
        let base: [Ink]
        switch self {
        case .sting:
            base = [
                .background, .panel, .raised, .line, .text, .muted, .accent, .selected, .syntaxString, .syntaxNumber,
            ]
        case .light:
            base = [0xfafafa, 0xffffff, 0xf4f4f5, 0xe4e4e7, 0x09090b, 0x52525b, 0x2563eb, 0xeff4ff, 0x236629, 0x813a99]
                .map(Ink.hex)
        case .paper:
            base = [0xf0eadf, 0xfffaf1, 0xece2d2, 0xc9bda7, 0x302d27, 0x645c4d, 0x8c4d21, 0xead9b9, 0x496532, 0x814565]
                .map(Ink.hex)
        case .glass:
            base = [0xe8eeed, 0xf8faf8, 0xffffff, 0x8a9ca4, 0x15252d, 0x3e5360, 0x006b9d, 0xbddbe7, 0x27622f, 0x7f3ea1]
                .map(Ink.hex)
        case .gruvbox:
            base = [0x282828, 0x32302f, 0x3c3836, 0x504945, 0xebdbb2, 0xa89984, 0x8ec07c, 0x3b4b3a, 0xb8bb26, 0xd3869b]
                .map(Ink.hex)
        case .mirage:
            base = [0x1f2430, 0x242936, 0x2b3242, 0x3d4659, 0xcccac2, 0x8a9199, 0xffcc66, 0x444132, 0xbad17a, 0xdfbfff]
                .map(Ink.hex)
        case .atomDark:
            base = [0x282c34, 0x21252b, 0x313640, 0x3e4451, 0xabb2bf, 0x7f8898, 0x61afef, 0x2b4258, 0x98c379, 0xd19a66]
                .map(Ink.hex)
        }
        return base + (isLight ? [0x166534, 0x92400e, 0xb91c1c] : [0x4ade80, 0xfbbf24, 0xfca5a5]).map(Ink.hex) + [
            base[1], base[1],
        ] + ColorRole.allCases.compactMap { (isLight ? UISyntaxPalette.light : .dark)[$0] }
    }
    public func resolve(_ ink: Ink) -> Ink {
        guard let role = ink.role, let index = ColorRole.allCases.firstIndex(of: role) else { return ink }
        // A resolved palette colour is literal. Retaining a role here would
        // apply glass tint a second time when an opaque menu draws that colour.
        var color = colors[index]
        color.role = nil
        color.a *= ink.a
        return color
    }
}
/// Each surface uses the configured tint. Source-over blending accumulates it
/// through the window, panes, overlays, and dropdowns.
public enum UIGlassMaterial {
    public static let defaultOpacity = 0.28
    public static let opacityRange = 0.08...0.95
    public static let blurRange = 0.0...1.0
    public static let defaultBlur = 1.0
    public static let maximumBlurRadius = 40.0

}

public enum UIGlassRefreshRate: Int, Codable, CaseIterable, Sendable {
    case economical = 30
    case smooth = 60
    case adaptive = 120
    public var title: String { self == .adaptive ? "Adaptive · up to 120 FPS" : "\(rawValue) FPS" }
    public func captureLimit(displayMaximum: Int) -> Int {
        self == .adaptive ? max(1, min(120, displayMaximum)) : rawValue
    }
}

public enum UISidebarPlacement: String, Codable, CaseIterable, Sendable {
    case left, right

    public var opposite: Self { self == .left ? .right : .left }
    public var title: String { self == .left ? "Left" : "Right" }
}

public struct UIAppearanceValues: Codable, Equatable, Sendable {
    public static let paneGapRange = 0.0...32.0
    public static let outerPaddingRange = 0.0...48.0
    public static let sidebarWidthRange = 140.0...400.0
    public static let textScaleRange = 0.75...2.0
    public var syntaxColors: UISyntaxOverrides?
    public var theme: UIColorTheme = .sting
    public var glass = false
    public var rounded = true
    public var roundedPanes = true
    public var paneGap = 8.0
    public var outerPadding = 8.0
    public var sidebarWidth = 192.0
    public var sidebarPlacement: UISidebarPlacement = .left
    public var textScale = 1.0
    public mutating func adjustTextScale(by change: Double) {
        guard change.isFinite else { return }
        textScale = min(
            Self.textScaleRange.upperBound,
            max(
                Self.textScaleRange.lowerBound,
                ((textScale + change) * 100).rounded() / 100))
    }
    public var glassBlur: Bool?
    public var glassOpacity: Double?
    public var glassNativeBlur: Bool?
    public var showsWindowFPS: Bool?
    public var displaysFPS: Bool { showsWindowFPS ?? true }
    public var usesNativeBlur: Bool { glassNativeBlur == true }
    public var glassBlurAmount: Double?
    public var glassRefreshRate: UIGlassRefreshRate?
    public var blurRefreshRate: UIGlassRefreshRate { glassRefreshRate ?? .smooth }
    public static let defaultGlassOpacity = UIGlassMaterial.defaultOpacity
    public var surfaceOpacity: Double {
        guard let value = glassOpacity, value.isFinite else { return Self.defaultGlassOpacity }
        return min(UIGlassMaterial.opacityRange.upperBound, max(UIGlassMaterial.opacityRange.lowerBound, value))
    }
    public mutating func adjustGlassOpacity(by change: Double) {
        guard change.isFinite else { return }
        setGlassOpacity(surfaceOpacity + change)
    }
    public mutating func setGlassOpacity(_ opacity: Double) {
        guard opacity.isFinite else { return }
        glassOpacity = min(
            UIGlassMaterial.opacityRange.upperBound, max(UIGlassMaterial.opacityRange.lowerBound, opacity))
    }
    /// Normalized Gaussian radius, independent of the tint alpha. Legacy JSON keeps its key.
    public var blurAmount: Double {
        guard glassBlur != false else { return 0 }
        guard let amount = glassBlurAmount, amount.isFinite else { return UIGlassMaterial.defaultBlur }
        return min(1, max(0, amount))
    }
    public var blurRadius: Double { blurAmount * UIGlassMaterial.maximumBlurRadius }
    public var blursBackground: Bool { blurAmount > 0 }
    public mutating func setGlassBlurAmount(_ amount: Double) {
        guard amount.isFinite else { return }
        glassBlur = true
        glassNativeBlur = false
        glassBlurAmount = min(1, max(0, amount))
    }
    public mutating func toggleGlassBlur() {
        if blursBackground {
            glassBlur = false
            return
        }
        glassBlur = true
        if blurAmount == 0 { glassBlurAmount = nil }
    }
    public private(set) var previousTheme: UIColorTheme?
    public init() {}
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case theme, syntaxColors, glass, rounded, roundedPanes, paneGap, outerPadding, sidebarWidth, sidebarPlacement,
            textScale,
            glassBlur, glassOpacity, glassBlurAmount, glassRefreshRate, glassNativeBlur, showsWindowFPS, previousTheme
    }
    public init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        syntaxColors = try values.decodeIfPresent(UISyntaxOverrides.self, forKey: .syntaxColors)
        theme = try values.decodeIfPresent(UIColorTheme.self, forKey: .theme) ?? theme
        glass = try values.decodeIfPresent(Bool.self, forKey: .glass) ?? glass
        rounded = try values.decodeIfPresent(Bool.self, forKey: .rounded) ?? rounded
        roundedPanes = try values.decodeIfPresent(Bool.self, forKey: .roundedPanes) ?? roundedPanes
        paneGap = try values.decodeIfPresent(Double.self, forKey: .paneGap) ?? paneGap
        outerPadding = try values.decodeIfPresent(Double.self, forKey: .outerPadding) ?? outerPadding
        sidebarWidth = try values.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? sidebarWidth
        sidebarPlacement =
            try values.decodeIfPresent(UISidebarPlacement.self, forKey: .sidebarPlacement) ?? sidebarPlacement
        textScale = try values.decodeIfPresent(Double.self, forKey: .textScale) ?? textScale
        glassBlur = try values.decodeIfPresent(Bool.self, forKey: .glassBlur)
        glassOpacity = try values.decodeIfPresent(Double.self, forKey: .glassOpacity)
        glassBlurAmount = try values.decodeIfPresent(Double.self, forKey: .glassBlurAmount)
        glassNativeBlur = try values.decodeIfPresent(Bool.self, forKey: .glassNativeBlur)
        showsWindowFPS = try values.decodeIfPresent(Bool.self, forKey: .showsWindowFPS)
        glassRefreshRate = try values.decodeIfPresent(UIGlassRefreshRate.self, forKey: .glassRefreshRate)
        previousTheme = try values.decodeIfPresent(UIColorTheme.self, forKey: .previousTheme)
    }
    public mutating func selectTheme(_ next: UIColorTheme) {
        // Keep the old palette command decodable; glass is now a material, not a colour.
        if next == .glass { glass = true } else { theme = next }
    }
    public mutating func toggleGlass() { glass.toggle() }
    public mutating func migrateLegacyGlass() {
        if theme == .glass { theme = previousTheme ?? .light }
        previousTheme = nil
    }
    public func usesGlass(reduceTransparency: Bool) -> Bool { glass && !reduceTransparency }
    public func inlineBackdropBlurRadius(reduceTransparency: Bool) -> Double {
        usesGlass(reduceTransparency: reduceTransparency) ? blurRadius : 0
    }
    public func resolve(_ ink: Ink, reduceTransparency: Bool) -> Ink {
        if let role = ink.role, let palette = theme.isLight ? syntaxColors?.light : syntaxColors?.dark,
            let color = palette[role]
        {
            return color.opacity(ink.a)
        }
        var result = theme.resolve(ink)
        if usesGlass(reduceTransparency: reduceTransparency) {
            let opacity = surfaceOpacity
            switch ink.role {
            case .background, .panel: result.a *= opacity
            case .raised: result.a *= min(0.98, opacity + 0.08)
            case .selected: result.a *= max(0.85, opacity)
            default: break
            }
        }
        return result
    }
}
