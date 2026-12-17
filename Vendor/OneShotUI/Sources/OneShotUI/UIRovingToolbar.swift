import CoreText
import Foundation

public enum UICompositeKey: Sendable { case left, right, up, down, home, end, enter, space, tab, escape }
public enum UICompositeOrientation: Sendable { case horizontal, vertical }
public struct UICompositeModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Self(rawValue: 1), control = Self(rawValue: 2), option = Self(rawValue: 4),
        shift = Self(rawValue: 8)
    public var reservesNavigation: Bool { !intersection([.command, .control, .option]).isEmpty }
}
/// Pure equivalent of the pinned focusStep helper. Orthogonal arrows and Tab
/// are unhandled; selection and host responder changes remain separate effects.
public enum UIRovingToolbar {
    public struct Item: Sendable {
        public var id: String, enabled: Bool
        public init(_ id: String, enabled: Bool = true) {
            self.id = id
            self.enabled = enabled
        }
    }
    public static func destination(
        _ key: UICompositeKey, items: [Item], focused: String?, orientation: UICompositeOrientation = .horizontal,
        loop: Bool = true, modifiers: UICompositeModifiers = []
    ) -> String? {
        guard !modifiers.reservesNavigation else { return nil }
        let enabled = items.filter(\.enabled)
        guard !enabled.isEmpty else { return nil }
        if key == .home { return enabled.first?.id }
        if key == .end { return enabled.last?.id }
        let delta: Int
        switch (orientation, key) {
        case (.horizontal, .left), (.vertical, .up): delta = -1
        case (.horizontal, .right), (.vertical, .down): delta = 1
        default: return nil
        }
        let current = items.firstIndex { $0.id == focused }
        let from = current ?? (delta > 0 ? -1 : items.count)
        for step in 1...items.count {
            var index = from + delta * step
            if loop {
                index = (index % items.count + items.count) % items.count
            } else if !items.indices.contains(index) {
                return current.flatMap { items[$0].enabled ? items[$0].id : nil }
            }
            if items[index].enabled { return items[index].id }
        }
        return nil
    }
}
public struct UIToolbarLabel: Sendable {
    public enum Glyph: Sendable { case bold, italic, underline, alignStart, alignCenter, alignEnd, link }
    public var text, accessibilityLabel: String
    public var icon: IconName?, glyph: Glyph?
    public init(_ text: String, accessibilityLabel: String? = nil, icon: IconName? = nil, glyph: Glyph? = nil) {
        self.text = text
        self.accessibilityLabel = accessibilityLabel ?? text
        self.icon = icon
        self.glyph = glyph
    }
}
struct UIToolbarCellMotion: Sendable {
    private struct Flight: Sendable { var from, to, value: Double, at: Double }
    private var flights: [String: Flight] = [:]
    private(set) var now = 0.0, visible = false, reduced = false
    var isAnimating: Bool { visible && !reduced && flights.values.contains { $0.value != $0.to } }
    mutating func advance(at time: Double, visible: Bool, reduced: Bool) {
        guard time.isFinite, time >= now else { return }
        now = time
        self.visible = visible
        self.reduced = reduced
        for key in flights.keys {
            var f = flights[key]!
            let p = !visible || reduced ? 1 : min(1, max(0, (time - f.at) / 0.15))
            f.value = f.from + (f.to - f.from) * (1 - pow(1 - p, 3))
            if p == 1 {
                f.value = f.to
                f.from = f.to
                f.at = time
            }
            flights[key] = f
        }
    }
    mutating func set(_ target: Double, key: String, at time: Double, initial: Double? = nil) {
        guard time.isFinite, time >= now else { return }
        advance(at: time, visible: visible, reduced: reduced)
        let previous =
            flights[key] ?? Flight(from: initial ?? target, to: initial ?? target, value: initial ?? target, at: time)
        guard previous.to != target else {
            flights[key] = previous
            return
        }
        let value = !visible || reduced ? target : previous.value
        flights[key] = Flight(from: value, to: target, value: value, at: time)
    }
    func value(_ key: String, fallback: Double) -> Double { flights[key]?.value ?? fallback }
}
enum UIToolbarDrawing {
    static func clipped(_ r: Rect, to bounds: Rect) -> Rect {
        var r = r.clipped(to: bounds)
        r.x = min(bounds.x + bounds.width, max(bounds.x, r.x))
        r.y = min(bounds.y + bounds.height, max(bounds.y, r.y))
        return r
    }
    static func width(_ text: String, size: Double = 12) -> Double {
        CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(TextTypography.attributed([StyledTextRun(text, .text)], size: size)), nil,
            nil, nil)
    }
    static func cell<L: ControlDrawing>(
        _ label: UIToolbarLabel, in rect: Rect, outline: Bool = false, selected: Double = 0, hover: Double = 0,
        press: Double = 0, focused: Bool = false, enabled: Bool = true, id: String, into list: inout L
    ) {
        let first = list.hits.count
        if outline { list.commands.append(.rounded(rect, 6, .panel)) }
        if selected > 0 { list.commands.append(.rounded(rect, 6, .raised.opacity(selected))) }
        UIControls.button(
            label.glyph == nil ? label.text : "", in: rect, variant: outline ? .secondary : .ghost,
            state: !enabled ? .disabled : (focused ? .focused : .normal), icon: label.icon, pressProgress: press,
            hoverProgress: hover, action: .choose, value: id, accessibilityLabel: label.accessibilityLabel,
            fillsBackground: false, into: &list)
        if let glyph = label.glyph {
            let cx = rect.x + rect.width / 2
            let cy = rect.y + rect.height / 2
            let ink: Ink = enabled ? .text : .muted
            switch glyph {
            case .bold, .italic, .underline:
                let title = glyph == .bold ? "B" : (glyph == .italic ? "I" : "U")
                list.commands.append(
                    .styledText(
                        Rect(cx - 6, cy - 8, 12, 20),
                        [StyledTextRun(title, ink, style: TextStyle(bold: glyph == .bold, italic: glyph == .italic))],
                        13, false))
                if glyph == .underline { list.commands.append(.line(cx - 4, cy + 7, cx + 4, cy + 7, 1, ink)) }
            case .alignStart, .alignCenter, .alignEnd:
                for row in 0..<4 {
                    let width = row % 2 == 0 ? 14.0 : 9.0
                    let x = glyph == .alignStart ? cx - 7 : (glyph == .alignEnd ? cx + 7 - width : cx - width / 2)
                    list.commands.append(
                        .line(x, cy - 5 + Double(row) * 3.5, x + width, cy - 5 + Double(row) * 3.5, 1.2, ink))
                }
            case .link:
                list.commands.append(.roundedStroke(Rect(cx - 7, cy - 2, 9, 6), 3, 1.3, ink))
                list.commands.append(.roundedStroke(Rect(cx - 2, cy - 5, 9, 6), 3, 1.3, ink))
                list.commands.append(.line(cx - 2, cy + 1, cx + 3, cy - 2, 1.3, ink))
            }
        }
        if list.hits.count > first { list.hits[first].accessibility.role = .button }
    }
}
