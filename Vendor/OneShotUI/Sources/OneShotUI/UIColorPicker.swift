import Foundation

public struct UIRGBColor: Sendable, Equatable, Hashable, Codable {
    public let red, green, blue: UInt8
    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard [3, 6].contains(text.count),
            text.unicodeScalars.allSatisfy({
                (48...57).contains($0.value) || (65...70).contains($0.value)
                    || (97...102).contains($0.value)
            })
        else { return nil }
        if text.count == 3 { text = text.map { String(repeating: String($0), count: 2) }.joined() }
        guard let value = UInt32(text, radix: 16) else { return nil }
        self.init(UInt8((value >> 16) & 255), UInt8((value >> 8) & 255), UInt8(value & 255))
    }
    public var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    public var ink: Ink { Ink(Double(red) / 255, Double(green) / 255, Double(blue) / 255) }
    public var hue: Double {
        let r = Double(red) / 255
        let g = Double(green) / 255
        let b = Double(blue) / 255
        let high = max(r, max(g, b))
        let low = min(r, min(g, b))
        let delta = high - low
        guard delta > 0 else { return 0 }
        let sector =
            high == r ? (g - b) / delta : (high == g ? (b - r) / delta + 2 : (r - g) / delta + 4)
        return (sector * 60 + 360).truncatingRemainder(dividingBy: 360)
    }
    public static func hue(_ value: Double) -> Self {
        let hue = min(360, max(0, value.isFinite ? value : 0))
        let saturation = 0.83
        let lightness = 0.53
        let amplitude = saturation * min(lightness, 1 - lightness)
        func channel(_ n: Double) -> UInt8 {
            let k = (n + hue / 30).truncatingRemainder(dividingBy: 12)
            let value = lightness - amplitude * max(-1, min(min(k - 3, 9 - k), 1))
            return UInt8(min(255, max(0, (value * 255).rounded())))
        }
        return Self(channel(0), channel(8), channel(4))
    }
    public static let swatches = [
        "#18181B", "#2563EB", "#0891B2", "#16A34A", "#CA8A04", "#F97316", "#DC2626", "#DB2777",
    ].map { Self(hex: $0)! }
    public static let hueTrack = (0..<360).map { Self.hue(Double($0) * 360 / 359).ink }
}
public struct UIColorPickerLayout: Sendable {
    public let preview, field, editor, help: Rect
    public let hue: UISliderLayout
    public let swatches: [Rect]
    public init(in rect: Rect) {
        preview = Rect(rect.x, rect.y, 40, 40)
        field = Rect(rect.x + 52, rect.y, max(0, rect.width - 52), 40)
        editor = Rect(field.x + 12, field.y + 9, max(0, field.width - 24), 22)
        hue = UISliderLayout(in: Rect(rect.x, rect.y + 50, rect.width, 40))
        let side = min(32, max(1, (rect.width - 28) / 8))
        swatches = (0..<8).map { Rect(rect.x + Double($0) * (side + 4), rect.y + 96, side, 32) }
        help = Rect(rect.x, rect.y + 140, rect.width, 20)
    }
}
public enum UIColorPicker {
    public static func draw<List: ControlDrawing>(
        _ color: UIRGBColor, draft: String, hue: Double, id: String, in rect: Rect,
        nativeEditor: Bool = false, focused: String? = nil,
        invalid: Bool = false, pop: Double = 1, editAction: List.Action, swatchAction: List.Action,
        hueAction: List.Action, into list: inout List
    ) {
        let layout = UIColorPickerLayout(in: rect)
        let scale = min(1.05, max(0.8, pop))
        let preview = Rect(
            layout.preview.x + 20 * (1 - scale), layout.preview.y + 20 * (1 - scale), 40 * scale,
            40 * scale)
        list.commands.append(.rounded(preview, 8, color.ink))
        list.commands.append(.roundedStroke(preview, 8, 1, .line))
        UIControls.field(
            in: layout.field, state: focused == "color.hex" ? .focused : .normal, invalid: invalid,
            into: &list)
        if !nativeEditor {
            list.text(
                draft, layout.editor.x, layout.editor.y, layout.editor.width, size: 13, mono: true)
        }
        var edit = ControlRegion<List.Action>(
            Rect(layout.field.x, layout.field.y, layout.field.width, 40), editAction, id,
            accessibility: .init(label: "Hex colour", hidden: nativeEditor))
        edit.keyboardID = "color.hex"
        list.hits.append(edit)
        UISlider.draw(
            UISliderValue(hue, range: 0...360), label: "Hue", id: "input.hue", layout: layout.hue,
            focused: focused == "slider:input.hue", trackColors: UIRGBColor.hueTrack,
            action: hueAction, into: &list)
        for (index, swatch) in UIRGBColor.swatches.enumerated() {
            let box = layout.swatches[index]
            list.commands.append(.rounded(box, 6, swatch.ink))
            if swatch == color {
                let light =
                    0.2126 * Double(swatch.red) + 0.7152 * Double(swatch.green) + 0.0722
                    * Double(swatch.blue) > 140
                list.commands.append(
                    .icon(box.inset(8), .check, light ? Ink(0, 0, 0) : Ink(1, 1, 1)))
            }
            if focused == "swatch:" + swatch.hex {
                list.commands.append(.roundedStroke(box.inset(-2), 8, 2, .accent))
            }
            var hit = ControlRegion<List.Action>(
                box, swatchAction, swatch.hex,
                accessibility: .init(
                    label: "Choose " + swatch.hex,
                    checked: swatch == color))
            hit.keyboardID = "swatch:" + swatch.hex
            list.hits.append(hit)
        }
        let text = invalid ? "Enter a 3- or 6-digit hex colour." : "Selected colour: " + color.hex
        list.text(
            text, layout.help.x, layout.help.y, layout.help.width, size: 11,
            ink: invalid ? .danger : .muted)
        list.hits.append(
            List.statusRegion(layout.help, text, accessibilityLabel: "Colour status"))
    }
}
