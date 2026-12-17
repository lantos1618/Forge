import Foundation

extension UIZonedDateTime {
    /// Draw only inline field/zone chrome. Native editors own real text input,
    /// selection and IME; command-only consumers can render the cached text.
    public func draw<L: ControlDrawing>(
        id: String = "inputs.zoned", label: String = "Date and time", in bounds: Rect, nativeEditors: Bool = true,
        nativeZoneInput: Bool = true, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let layout = layout(in: bounds) else { return }
        segments.draw(id: id + ".field", label: label, in: layout.field, nativeEditors: nativeEditors, into: &list)
        if hasPicker {
            let trigger = id + ".trigger"
            let r = layout.calendarButton
            if hovered == trigger, !locked { list.commands.append(.rounded(r, 5, .raised)) }
            list.commands.append(
                .icon(r.inset(max(0, (r.height - 15) / 2)), .calendar, .muted.opacity(disabled || readOnly ? 0.4 : 1)))
            UIControls.focus(r, state: focused == trigger ? .focused : .normal, into: &list)
            var hit = ControlRegion<L.Action>(
                r, .choose, trigger,
                accessibility: .init(
                    label: UIStrings.Accessibility.chooseDate, parentID: id + ".field.padding", role: .popup,
                    enabled: !disabled, controlsID: open ? id + ".popup" : nil, expanded: open))
            if readOnly { hit.accessibility.help = "Read-only" }
            list.hits.append(hit)
        }
        if hasTimeZonePicker {
            zonePicker.draw(
                id: id + ".zone", in: layout.zone, nativeInput: nativeZoneInput, focused: focused, hovered: hovered,
                into: &list)
        }
    }
    /// Global overlay pass, after containing-card clips. Calendar is owner B's
    /// renderer; the lower row is owner A's genuine time segments plus Done.
    public func drawPopup<L: ControlDrawing>(
        id: String = "inputs.zoned", in bounds: Rect, viewport: Rect, nativeTimeEditors: Bool = true,
        calendarFocused: UIDateCalendar.Control? = nil, focused: String? = nil, hovered: String? = nil,
        into list: inout L
    ) {
        guard let layout = layout(in: bounds) else { return }
        if let popup = popup(in: bounds, viewport: viewport), popup.opacity > 0 {
            var panel = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
            panel.commands.append(.backdrop(popup.bounds, 8, 1))
            panel.commands.append(.rounded(popup.bounds, 8, .panel))
            panel.commands.append(.roundedStroke(popup.bounds.inset(0.5), 8, 1, .line))
            let container = ControlRegion<L.Action>(
                popup.bounds, .choose, id + ".popup",
                accessibility: .init(label: "Choose date and time", role: .popup, only: true))
            panel.hits.append(container)
            panel.commands.append(.clip(popup.bounds))
            let first = panel.hits.count
            calendar.draw(
                id: id + ".calendar", in: popup.calendar, focused: calendarFocused, hovered: hovered, into: &panel)
            let lineY = popup.calendar.y + popup.calendar.height + 8
            panel.commands.append(
                .line(popup.bounds.x + 12, lineY, popup.bounds.x + popup.bounds.width - 12, lineY, 1, .line))
            if granularity != .day {
                timeSegments.draw(
                    id: id + ".time", label: "Time", in: popup.timeField, nativeEditors: nativeTimeEditors && open,
                    into: &panel)
            }
            UIControls.button(
                UIStrings.Action.done, in: popup.done, variant: .primary,
                state: focused == id + ".done" ? .focused : (hovered == id + ".done" ? .hovered : .normal),
                action: .choose, value: id + ".done", into: &panel)
            for index in first..<panel.hits.count where panel.hits[index].accessibility.parentID == nil {
                panel.hits[index].accessibility.parentID = id + ".popup"
            }
            panel.commands.append(.unclip)
            UIFeedbackDrawing.append(
                panel, dy: popup.offsetY, scale: popup.scale, anchor: .init(popup.bounds.x, popup.bounds.y),
                opacity: popup.opacity, interactive: open, clip: viewport, into: &list)
        }
        if hasTimeZonePicker {
            zonePicker.drawPopup(
                id: id + ".zone", anchor: layout.zone, viewport: viewport, focused: focused, into: &list)
        }
    }
}
