import Foundation

public enum UILinkActivation: Sendable { case primary, middle, enter, space, copyAddress, openInNewContext }
public enum UILinkEffect: Sendable, Equatable {
    case route(String)
    case navigate(String, newContext: Bool, modifiers: UICompositeModifiers)
    case copyAddress(String)
}
/// Button styling composed with link behavior, rather than a nested fake button.
/// No browser, workspace opener, clipboard, router or I/O is called by this type.
public struct UILinkButton: Sendable {
    public enum Behavior: Sendable { case native, router }
    public var id: String, label: UIToolbarLabel, href: String, behavior: Behavior, enabled: Bool, loading: Bool
    public var variant: UIControls.Variant
    public init(
        _ id: String, _ label: UIToolbarLabel, href: String, behavior: Behavior = .native, enabled: Bool = true,
        loading: Bool = false, variant: UIControls.Variant = .secondary
    ) {
        self.id = id
        self.label = label
        self.href = href
        self.behavior = behavior
        self.enabled = enabled
        self.loading = loading
        self.variant = variant
    }
    public var destination: String? {
        let value = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            return nil
        }
        guard let url = URL(string: value) else { return nil }
        if let scheme = url.scheme {
            guard ["http", "https", "mailto", "tel"].contains(scheme.lowercased()) else { return nil }
        }
        return value
    }
    /// Accessible hosts retain actual link role, address, context-menu actions
    /// and native modified/middle-click routing even when the chrome is a button.
    public var accessibilityHelp: String { "Link, " + (destination ?? "unavailable destination") }
    public func activate(
        _ activation: UILinkActivation = .primary, modifiers: UICompositeModifiers = [],
        childPreventedDefault: Bool = false
    ) -> UILinkEffect? {
        guard enabled, !loading, !childPreventedDefault, let destination else { return nil }
        switch activation {
        case .space: return nil  // Space scrolls a link; Enter activates it.
        case .copyAddress: return .copyAddress(destination)
        case .openInNewContext, .middle: return .navigate(destination, newContext: true, modifiers: modifiers)
        case .primary, .enter:
            if behavior == .router, modifiers.isEmpty { return .route(destination) }
            return .navigate(
                destination, newContext: !modifiers.intersection([.command, .control, .shift]).isEmpty,
                modifiers: modifiers)
        }
    }
    public func draw<L: ControlDrawing>(
        in rect: Rect, focused: Bool = false, hovered: Bool = false, pressProgress: Double? = nil,
        hoverProgress: Double? = nil, into list: inout L
    ) {
        let begin = list.hits.count
        UIControls.button(
            label.text, in: rect, variant: variant,
            state: !enabled || loading || destination == nil
                ? .disabled : (focused ? .focused : (hovered ? .hovered : .normal)), icon: label.icon,
            pressProgress: pressProgress, hoverProgress: hoverProgress, action: .choose, value: id,
            accessibilityLabel: label.accessibilityLabel, into: &list)
        if list.hits.count == begin {
            let disabled = ControlRegion<L.Action>(
                rect, .choose, id, accessibility: .init(label: label.accessibilityLabel, enabled: false, only: true))
            list.hits.append(disabled)
        }
        list.hits[begin].accessibility.role = .link
        list.hits[begin].accessibility.url = destination
        list.hits[begin].accessibility.help = accessibilityHelp
    }
}
