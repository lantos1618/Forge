/// Hosts deliver DOM-style key strings, including printable characters.
/// Use these cases in String comparisons and switches.
public enum UIKey: String, Sendable, CaseIterable {
    case enter = "Enter"
    case escape = "Escape"
    case tab = "Tab"
    case backspace = "Backspace"
    case delete = "Delete"
    case home = "Home"
    case end = "End"
    case pageUp = "PageUp"
    case pageDown = "PageDown"
    case arrowUp = "ArrowUp"
    case arrowDown = "ArrowDown"
    case arrowLeft = "ArrowLeft"
    case arrowRight = "ArrowRight"
    /// The space bar as DOM-style hosts send it.
    case space = " "
    /// The space bar as some hosts spell it.
    case spaceName = "Space"

    public static func ~= (pattern: UIKey, key: String) -> Bool { pattern.rawValue == key }
    public static func == (key: String, named: UIKey) -> Bool { key == named.rawValue }
    public static func != (key: String, named: UIKey) -> Bool { key != named.rawValue }
}
