import Foundation

/// Accessibility metadata for one hit region. Every field is optional so
/// records serialized before a field existed remain decodable.
public struct ControlAccessibility: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case button, toggleButton, checkbox, radio, radioGroup, tab, menuItem, popup, link, toolbar, staticText, group,
            tree, row, combobox, listbox, option, spinbutton, dialog, alertDialog, progressbar, separator
    }
    public enum Orientation: String, Codable, Sendable { case horizontal, vertical }
    /// Human-facing name, independent of the ID or index needed to dispatch an action.
    public var label: String?
    public var parentID: String?
    public var level: Int?
    public var help: String?
    public var role: Role?
    public var checked: Bool?
    /// Read-only numeric progress.
    public var value: Double?
    public var minimum: Double?
    public var maximum: Double?
    /// Adjustable separators carry their axis and human-readable position while
    /// retaining numeric slider values for native increment/decrement actions.
    public var orientation: Orientation?
    public var valueDescription: String?
    public var keyShortcuts: String?
    /// A pressed toggle button differs from a checked checkbox or radio item.
    public var pressed: Bool?
    /// The actual link destination, independent of its action dispatch payload.
    public var url: String?
    public var enabled: Bool?
    /// Expose native accessibility metadata without making a pointer target or
    /// keyboard stop. Offscreen controls may still accept accessibility actions;
    /// `enabled` determines whether those actions are enabled.
    public var only: Bool?
    /// Logical relationships survive display-list transport. Native adapters
    /// resolve these IDs without moving editor or accessibility focus.
    public var controlsID: String?
    public var activeDescendantID: String?
    public var busy: Bool?
    /// Dialog containment metadata. The host owns focus trapping and input
    /// blocking; a nonmodal tour must not acquire either merely from its role.
    public var modal: Bool?
    /// Source positions are one-based, including virtual options not in view.
    public var positionInSet: Int?
    public var setSize: Int?
    public var multiselectable: Bool?
    public var expanded: Bool?
    /// Pointer-only chrome can forward to an existing native accessibility control.
    public var hidden: Bool?

    public init(
        label: String? = nil, parentID: String? = nil, level: Int? = nil, help: String? = nil, role: Role? = nil,
        checked: Bool? = nil,
        value: Double? = nil, minimum: Double? = nil, maximum: Double? = nil, orientation: Orientation? = nil,
        valueDescription: String? = nil,
        keyShortcuts: String? = nil, pressed: Bool? = nil, url: String? = nil, enabled: Bool? = nil, only: Bool? = nil,
        controlsID: String? = nil,
        activeDescendantID: String? = nil, busy: Bool? = nil, modal: Bool? = nil, positionInSet: Int? = nil,
        setSize: Int? = nil,
        multiselectable: Bool? = nil, expanded: Bool? = nil, hidden: Bool? = nil
    ) {
        self.label = label
        self.parentID = parentID
        self.level = level
        self.help = help
        self.role = role
        self.checked = checked
        self.value = value
        self.minimum = minimum
        self.maximum = maximum
        self.orientation = orientation
        self.valueDescription = valueDescription
        self.keyShortcuts = keyShortcuts
        self.pressed = pressed
        self.url = url
        self.enabled = enabled
        self.only = only
        self.controlsID = controlsID
        self.activeDescendantID = activeDescendantID
        self.busy = busy
        self.modal = modal
        self.positionInSet = positionInSet
        self.setSize = setSize
        self.multiselectable = multiselectable
        self.expanded = expanded
        self.hidden = hidden
    }

    /// Serialized keys stay flat on the region record, as before the fields were grouped.
    enum CodingKeys: String, CodingKey {
        case label = "accessibilityLabel"
        case parentID = "accessibilityParentID"
        case level = "accessibilityLevel"
        case help = "accessibilityHelp"
        case role = "accessibilityRole"
        case checked = "accessibilityChecked"
        case value = "accessibilityValue"
        case minimum = "accessibilityMinimum"
        case maximum = "accessibilityMaximum"
        case orientation = "accessibilityOrientation"
        case valueDescription = "accessibilityValueDescription"
        case keyShortcuts = "accessibilityKeyShortcuts"
        case pressed = "accessibilityPressed"
        case url = "accessibilityURL"
        case enabled = "accessibilityEnabled"
        case only = "accessibilityOnly"
        case controlsID = "accessibilityControlsID"
        case activeDescendantID = "accessibilityActiveDescendantID"
        case busy = "accessibilityBusy"
        case modal = "accessibilityModal"
        case positionInSet = "accessibilityPositionInSet"
        case setSize = "accessibilitySetSize"
        case multiselectable = "accessibilityMultiselectable"
        case expanded = "accessibilityExpanded"
        case hidden = "accessibilityHidden"
    }
}

public struct ControlRegion<Action: UIControlAction>: Codable, Sendable {
    public typealias Accessibility = ControlAccessibility
    public typealias AccessibilityRole = ControlAccessibility.Role
    public typealias AccessibilityOrientation = ControlAccessibility.Orientation
    public var rect: Rect
    public var action: Action
    public var value: String
    public var accessibility: Accessibility
    public var acceptsInput: Bool {
        accessibility.role != .progressbar && accessibility.only != true && accessibility.enabled != false
    }
    /// Stable focus identity when several controls share the same payload.
    public var keyboardID: String?
    public var slider: UISliderValue?
    public init(
        _ rect: Rect, _ action: Action, _ value: String = "", accessibility: Accessibility = .init(),
        keyboardID: String? = nil, slider: UISliderValue? = nil
    ) {
        self.rect = rect
        self.action = action
        self.value = value
        self.accessibility = accessibility
        self.keyboardID = keyboardID
        self.slider = slider
    }

    private enum CodingKeys: String, CodingKey { case rect, action, value, keyboardID, slider }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            try container.decode(Rect.self, forKey: .rect),
            try container.decode(Action.self, forKey: .action),
            try container.decode(String.self, forKey: .value),
            accessibility: try Accessibility(from: decoder),
            keyboardID: try container.decodeIfPresent(String.self, forKey: .keyboardID),
            slider: try container.decodeIfPresent(UISliderValue.self, forKey: .slider)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rect, forKey: .rect)
        try container.encode(action, forKey: .action)
        try container.encode(value, forKey: .value)
        try container.encodeIfPresent(keyboardID, forKey: .keyboardID)
        try container.encodeIfPresent(slider, forKey: .slider)
        try accessibility.encode(to: encoder)
    }

    func replacingAction<HostAction: UIControlAction>(_ action: HostAction) -> ControlRegion<HostAction> {
        ControlRegion<HostAction>(
            rect, action, value, accessibility: accessibility, keyboardID: keyboardID, slider: slider)
    }
}
