import Foundation

/// Code colours have their own roles so editing the syntax palette never recolours UI chrome.
public struct UISyntaxPalette: Sendable, Equatable, Codable {
    private var colors: [ColorRole: Int]

    public static let light = Self(colors: [
        .keyword: 0xa3228f, .string: 0x0f7a3d, .function: 0x2457c5, .number: 0xb45309,
        .type: 0x0e7490, .comment: 0x8a8d99, .punctuation: 0x5b5e6b,
    ])
    public static let dark = Self(colors: [
        .keyword: 0xff7ad9, .string: 0x8be0a4, .function: 0x7fb0ff, .number: 0xffb86b,
        .type: 0x67e8f9, .comment: 0x6b6f82, .punctuation: 0xabb2bf,
    ])

    private init(colors: [ColorRole: Int]) { self.colors = colors }

    public subscript(role: ColorRole) -> Ink? { colors[role].map(Ink.hex) }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let entries = try container.decode([String: String].self)
        colors = [:]
        for (key, hex) in entries {
            guard let role = ColorRole(rawValue: key), Self.dark.colors[role] != nil,
                hex.utf8.count == 7, hex.first == "#",
                hex.dropFirst().utf8.allSatisfy({
                    (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
                }),
                let value = Int(hex.dropFirst(), radix: 16)
            else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription:
                        "Invalid syntax colour for '\(key)'. Use a token name and #RRGGBB.")
            }
            colors[role] = value
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(
            Dictionary(
                uniqueKeysWithValues: colors.map {
                    ($0.key.rawValue, String(format: "#%06x", $0.value))
                }))
    }
}

public struct UISyntaxOverrides: Sendable, Equatable, Codable {
    public var light: UISyntaxPalette?
    public var dark: UISyntaxPalette?

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let modes = try container.decode([String: UISyntaxPalette].self)
        if let key = modes.keys.first(where: { $0 != "light" && $0 != "dark" }) {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown syntax colour mode '\(key)'. Use light or dark.")
        }
        light = modes["light"]
        dark = modes["dark"]
    }
}

extension Ink {
    public static func source(_ role: ColorRole) -> Ink {
        var ink = UISyntaxPalette.dark[role] ?? .text
        ink.role = role
        return ink
    }
}
