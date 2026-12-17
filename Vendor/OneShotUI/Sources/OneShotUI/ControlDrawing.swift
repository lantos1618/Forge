import Foundation

/// Small UI semantics shared by controls; an app may supply its own action type.
public protocol UIControlAction: Codable, Sendable {
    static var choose: Self { get }
    static var toggle: Self { get }
    static var reset: Self { get }
}
public enum ControlAction: String, UIControlAction { case activate, choose, toggle, reset }

extension ControlAction {
    func translated<HostAction: UIControlAction>(to _: HostAction.Type) -> HostAction {
        switch self {
        case .activate, .choose: .choose
        case .toggle: .toggle
        case .reset: .reset
        }
    }
}

public protocol ControlDrawing {
    associatedtype Action: UIControlAction
    var commands: [DrawCommand] { get set }
    var hits: [ControlRegion<Action>] { get set }
    /// Hosts with a dedicated status action can preserve their dispatch and accessibility semantics.
    static func statusRegion(_ rect: Rect, _ value: String, accessibilityLabel: String)
        -> ControlRegion<Action>
}
extension ControlDrawing {
    public static func statusRegion(_ rect: Rect, _ value: String, accessibilityLabel: String)
        -> ControlRegion<Action>
    {
        let label = value == accessibilityLabel ? value : accessibilityLabel + ". " + value
        var region = ControlRegion<Action>(
            rect, .choose, value, accessibility: .init(label: label, role: .staticText))
        region.accessibility.only = true
        return region
    }

    public mutating func fill(_ rect: Rect, _ ink: Ink) { commands.append(.fill(rect, ink)) }
    public mutating func drawRowHighlight(
        in rect: Rect, selected: Bool = false, hovered: Bool = false, focused: Bool = false
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        if selected {
            commands.append(.rounded(rect, 6, .text.opacity(0.07)))
        } else if hovered {
            commands.append(.rounded(rect, 6, .text.opacity(0.035)))
        }
        if UIControls.showsFocusOutlines, focused {
            commands.append(.roundedStroke(rect.inset(1), 5, 1.5, .accent))
        }
    }
    public mutating func text(
        _ text: String, _ x: Double, _ y: Double, _ width: Double, size: Double = 12, ink: Ink = .text,
        mono: Bool = false
    ) {
        guard width > 0 else { return }
        commands.append(.text(Rect(x, y, width, size * 1.6), text, size, ink, mono))
    }
}

/// A standalone component buffer. App-owned buffers can conform without exposing their domain metadata.
public struct DrawingList<Action: UIControlAction>: ControlDrawing, Codable, Sendable {
    public var width, height: Double
    public var commands: [DrawCommand] = []
    public var hits: [ControlRegion<Action>] = []
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}
