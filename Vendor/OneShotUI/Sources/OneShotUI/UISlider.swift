import Foundation

public enum UISlider {
    public static func draw<List: ControlDrawing>(
        _ value: UISliderValue, label: String, id: String, layout: UISliderLayout,
        focused: Bool = false, emphasis: Double = 0, trackColors: [Ink]? = nil,
        action: List.Action, into list: inout List
    ) {
        guard layout.hitRect.width >= 40, layout.hitRect.height >= 28 else { return }
        if let colors = trackColors, !colors.isEmpty {
            list.commands.append(.clipRounded(layout.track, layout.track.height / 2))
            let width = layout.track.width / Double(colors.count)
            for (index, color) in colors.enumerated() {
                list.fill(
                    Rect(
                        layout.track.x + Double(index) * width, layout.track.y, width + 0.5,
                        layout.track.height), color)
            }
            list.commands.append(.unclip)
        } else {
            track(layout, from: 0, to: value.fraction, into: &list)
        }
        thumb(
            x: layout.x(for: value.fraction), layout: layout, focused: focused, emphasis: emphasis,
            into: &list)
        hit(value, label: label, id: id, rect: layout.hitRect, action: action, into: &list)
    }
    public static func drawRange<List: ControlDrawing>(
        _ value: UIRangeSliderValue, label: String, id: String, layout: UISliderLayout,
        focused: String? = nil,
        emphasis: [String: Double] = [:], action: List.Action, into list: inout List
    ) {
        guard layout.hitRect.width >= 40, layout.hitRect.height >= 28 else { return }
        let low = value.bounds.setting(value.lower).fraction
        let high = value.bounds.setting(value.upper).fraction
        track(layout, from: low, to: high, into: &list)
        for (part, configuration, fraction) in [
            ("lower", value.lowerControl, low), ("upper", value.upperControl, high),
        ] {
            let key = "slider:\(id).\(part)"
            let x = layout.x(for: fraction)
            thumb(
                x: x, layout: layout, focused: focused == key, emphasis: emphasis[key] ?? 0,
                into: &list)
            let left = max(
                layout.hitRect.x, min(x - 16, layout.hitRect.x + layout.hitRect.width - 32))
            hit(
                configuration, label: (part == "lower" ? "Minimum " : "Maximum ") + label,
                id: id + "." + part,
                rect: Rect(left, layout.hitRect.y, 32, layout.hitRect.height),
                action: action, into: &list)
        }
    }
    private static func track<List: ControlDrawing>(
        _ layout: UISliderLayout, from: Double, to: Double, into list: inout List
    ) {
        list.commands.append(.rounded(layout.track, layout.track.height / 2, .line))
        let x = layout.x(for: from)
        let end = layout.x(for: to)
        if end > x {
            list.commands.append(
                .rounded(
                    Rect(x, layout.track.y, end - x, layout.track.height), layout.track.height / 2,
                    .accent))
        }
    }
    private static func thumb<List: ControlDrawing>(
        x: Double, layout: UISliderLayout, focused: Bool, emphasis: Double,
        into list: inout List
    ) {
        let center = layout.track.y + layout.track.height / 2
        let size =
            layout.thumbDiameter * (1 + 0.12 * min(1, max(0, emphasis.isFinite ? emphasis : 0)))
        if focused {
            list.commands.append(
                .ellipse(
                    Rect(x - size / 2 - 4, center - size / 2 - 4, size + 8, size + 8), .selected))
        }
        list.commands.append(.ellipse(Rect(x - size / 2, center - size / 2, size, size), .text))
    }
    private static func hit<List: ControlDrawing>(
        _ value: UISliderValue, label: String, id: String, rect: Rect, action: List.Action,
        into list: inout List
    ) {
        guard value.maximum > value.minimum else { return }
        var hit = ControlRegion<List.Action>(
            rect, action, String(value.value), accessibility: .init(label: label))
        hit.keyboardID = "slider:" + id
        hit.slider = value
        list.hits.append(hit)
    }
}
