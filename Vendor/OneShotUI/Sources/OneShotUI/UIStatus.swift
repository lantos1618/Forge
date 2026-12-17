import CoreText
import Foundation

public enum UIBadgeTone: Sendable, CaseIterable {
    case neutral, accent, success, warning, danger
    public var ink: Ink {
        switch self {
        case .neutral: return .muted
        case .accent: return .accent
        case .success: return .success
        case .warning: return .warning
        case .danger: return .danger
        }
    }
}
public enum UIBadgeSize: Sendable {
    case small, medium
    public var height: Double { self == .small ? 18 : 20 }
    public var fontSize: Double { self == .small ? 11 : 12 }
    public var padding: Double { self == .small ? 6 : 8 }
}
public enum UIBadge {
    public static func width(_ text: String, size: UIBadgeSize = .medium, dot: Bool = false) -> Double {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([StyledTextRun(text, .text)], size: size.fontSize))
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 2 * size.padding + (dot ? 10 : 0)
    }
    @discardableResult public static func draw<List: ControlDrawing>(
        _ text: String, tone: UIBadgeTone = .neutral, size: UIBadgeSize = .medium, dot: Bool = false, id: String,
        in rect: Rect, scale: Double = 1, accessibilityLabel: String? = nil, into list: inout List
    ) -> Rect {
        let w = min(max(0, rect.width), width(text, size: size, dot: dot))
        let s = scale.isFinite ? min(1.3, max(0.5, scale)) : 1
        let box = Rect(rect.x + w * (1 - s) / 2, rect.y + size.height * (1 - s) / 2, w * s, size.height * s)
        list.commands.append(.rounded(box, box.height / 2, tone == .neutral ? .raised : tone.ink.opacity(0.14)))
        if dot {
            list.commands.append(
                .ellipse(Rect(box.x + size.padding * s, box.y + (box.height - 6 * s) / 2, 6 * s, 6 * s), tone.ink))
        }
        let left = (size.padding + (dot ? 10 : 0)) * s
        list.commands.append(
            .centerText(
                Rect(box.x + left, box.y, max(0, box.width - left - size.padding * s), box.height), text,
                size.fontSize * s, tone.ink, false))
        list.hits.append(
            ControlRegion(box, .choose, id, accessibility: .init(label: accessibilityLabel ?? text, role: .staticText)))
        return box
    }
}
public struct UIDeltaBadge: Sendable {
    public let value: Double
    public let lowerIsBetter: Bool
    public let digits: Int
    public let suffix: String
    public init(_ value: Double, lowerIsBetter: Bool = false, digits: Int = 1, suffix: String = "%") {
        self.value = value
        self.lowerIsBetter = lowerIsBetter
        self.digits = min(6, max(0, digits))
        self.suffix = suffix
    }
    public var isGood: Bool { lowerIsBetter ? value < 0 : value >= 0 }
    public var motionKey: String { "\(value>=0).\(isGood)" }
    public func label(locale: Locale = .current) -> String? {
        guard value.isFinite else { return nil }
        let format = NumberFormatter()
        format.locale = locale
        format.numberStyle = .decimal
        format.minimumFractionDigits = digits
        format.maximumFractionDigits = digits
        return (value >= 0 ? "▲ " : "▼ ") + (format.string(from: NSNumber(value: abs(value))) ?? "") + suffix
    }
    public func draw<List: ControlDrawing>(
        id: String, in rect: Rect, scale: Double = 1, locale: Locale = .current, into list: inout List
    ) {
        guard let text = label(locale: locale) else { return }
        UIBadge.draw(
            text, tone: isGood ? .success : .danger, size: .small, id: id, in: rect, scale: scale,
            accessibilityLabel: text + (isGood ? ", better" : ", worse"), into: &list)
    }
}
public struct UIBannerLayout: Sendable {
    public let bounds: Rect
    public let badge: Rect?
    public let message: Rect
    public let close: Rect
    public let lines: [String]
    public init(_ text: String, badge: String? = "New", in rect: Rect) {
        let width = max(80, rect.width)
        let badgeWidth = badge.map { min(80, UIBadge.width($0)) } ?? 0
        let left = 12 + (badge == nil ? 0 : badgeWidth + 10)
        let textWidth = max(12, width - left - 48)
        lines = TextTypography.chunks(text, width: textWidth, size: 13, mono: false).map(\.text)
        let height = max(32, Double(max(1, lines.count)) * 20) + 16
        bounds = Rect(rect.x, rect.y, width, height)
        self.badge = badge == nil ? nil : Rect(rect.x + 12, rect.y + (height - 20) / 2, badgeWidth, 20)
        message = Rect(
            rect.x + left, rect.y + (height - Double(max(1, lines.count)) * 20) / 2, textWidth,
            Double(max(1, lines.count)) * 20)
        close = Rect(rect.x + width - 40, rect.y + (height - 32) / 2, 32, 32)
    }
    public func visibleHeight(_ progress: Double) -> Double {
        bounds.height * min(1, max(0, progress.isFinite ? progress : 1))
    }
}
public enum UIBanner {
    public static let motionStyle = ControlSpring.Style(response: 0.32, damping: 0.9)
    @discardableResult public static func draw<List: ControlDrawing>(
        _ text: String, badge: String? = "New", id: String, open: Bool, in rect: Rect, progress: Double? = nil,
        height: Double? = nil, focused: String? = nil, into list: inout List
    ) -> Double {
        let layout = UIBannerLayout(text, badge: badge, in: rect)
        let p = min(1, max(0, progress ?? (open ? 1 : 0)))
        let visibleHeight = max(0, height ?? layout.bounds.height) * p
        guard visibleHeight > 0.01 else { return 0 }
        list.commands.append(.clip(Rect(rect.x, rect.y, layout.bounds.width, visibleHeight)))
        let panel = Rect(rect.x, rect.y, layout.bounds.width, max(0, height ?? layout.bounds.height))
        list.commands.append(.rounded(panel, 8, .panel.opacity(p)))
        list.commands.append(.roundedStroke(panel.inset(0.5), 8, 1, .line.opacity(p)))
        if let badge, let box = layout.badge {
            var buffer = DrawingList<List.Action>(width: rect.width, height: layout.bounds.height)
            UIBadge.draw(badge, tone: .accent, id: id + ".badge", in: box, into: &buffer)
            // Badge is part of the single status announcement, rather than a second focus stop.
            list.commands += buffer.commands.map { $0.opacity(p) }
        }
        for (index, line) in layout.lines.enumerated() {
            list.text(
                line, layout.message.x, layout.message.y + Double(index) * 20, layout.message.width, size: 13,
                ink: .text.opacity(p))
        }
        list.commands.append(.icon(layout.close.inset(9), .close, .muted.opacity(p)))
        if open, p >= 0.999, panel.contains(layout.close) {
            list.hits.append(
                ControlRegion(
                    panel, .choose, id + ".status",
                    accessibility: .init(
                        label: ([badge, text].compactMap { $0 }).joined(separator: ": "), role: .staticText)))
            list.hits.append(
                ControlRegion(
                    layout.close, .choose, id + ".dismiss", accessibility: .init(label: "Dismiss announcement")))
            if focused == id + ".dismiss" { list.commands.append(.roundedStroke(layout.close.inset(1), 6, 2, .accent)) }
        }
        list.commands.append(.unclip)
        return visibleHeight
    }
}
