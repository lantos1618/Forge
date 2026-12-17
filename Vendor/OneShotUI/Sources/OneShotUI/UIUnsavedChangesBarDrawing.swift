import Foundation

/// Source Switch form primitive, including coarse-pointer geometry and knob pop.
public enum UIUnsavedFormSwitch {
    public static func draw<L: ControlDrawing>(
        _ title: String, on: Bool, in rect: Rect, position: Double, scale: Double = 1, coarse: Bool = false,
        focused: Bool = false, enabled: Bool = true, value: String, into list: inout L
    ) {
        let width = coarse ? 52.0 : 38.0
        let height = coarse ? 32.0 : 22.0
        let diameter = coarse ? 26.0 : 16.0
        let travel = coarse ? 20.0 : 16.0
        let track = Rect(
            rect.x + max(0, rect.width - width), rect.y + (rect.height - height) / 2, min(width, rect.width), height)
        list.text(
            title, rect.x, rect.y + (rect.height - 20.8) / 2, max(0, rect.width - width - 12), size: 13, ink: .muted)
        list.commands.append(.rounded(track, height / 2, .line))
        list.commands.append(.rounded(track, height / 2, .text.opacity(min(1, max(0, position)))))
        let size = diameter * scale
        let center = track.x + 3 + travel * position + diameter / 2
        list.commands.append(
            .rounded(Rect(center - size / 2, track.y + 3 + (diameter - size) / 2, size, size), size / 2, .panel))
        UIControls.focus(track, state: focused ? .focused : .normal, into: &list)
        let hit = ControlRegion<L.Action>(
            rect, .choose, value, accessibility: .init(label: title, role: .checkbox, checked: on, enabled: enabled))
        list.hits.append(hit)
    }
}
