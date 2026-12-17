import Foundation

extension UIPricingTable {
    /// Emits only prepared text/layout; drawing cannot advance clocks or format prices.
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard bounds.width > 0, bounds.height > 0, let g = geometry(in: bounds) else { return }
        let first = list.hits.count
        func translated(_ r: Rect, dy: Double = 0) -> Rect {
            Rect(r.x + bounds.x, r.y + bounds.y + dy, r.width, r.height)
        }
        list.commands.append(.clip(bounds))
        let toggle = translated(g.toggle)
        list.commands.append(.rounded(toggle, 9, .raised))
        if let pill = periodIndicator { list.commands.append(.rounded(translated(pill), 6, .panel)) }
        let monthly = translated(g.monthly)
        let yearlyRect = translated(g.yearly)
        list.commands.append(.centerText(monthly, "Monthly", g.fontSize, yearly ? .muted : .text, false))
        list.commands.append(
            .centerText(translated(g.yearlyLabel), "Yearly", g.fontSize, yearly ? .text : .muted, false))
        let hint = translated(g.hint)
        list.commands.append(.rounded(hint, 9, .success.opacity(0.10)))
        list.commands.append(.centerText(hint, discountHint, 11, .success, false))
        for (value, rect, selected, label) in [
            ("monthly", monthly, !yearly, "Monthly"), ("yearly", yearlyRect, yearly, "Yearly, " + discountHint),
        ] {
            if focused == id + "." + value { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
            let hit = ControlRegion<L.Action>(
                rect, .choose, id + "." + value,
                accessibility: .init(label: label, parentID: id + ".period", role: .radio, checked: selected))
            list.hits.append(hit)
        }
        let group = ControlRegion<L.Action>(
            toggle, .choose, id + ".period",
            accessibility: .init(label: "Billing period", role: .radioGroup, only: true))
        list.hits.append(group)
        for card in g.cards {
            let i = card.index
            let p = plans[i]
            let dy = hoverOffset(for: i)
            let box = translated(card.bounds, dy: dy)
            let value = id + ".plan.\(i)"
            let hover = hovered == value || hovered == id + ".card.\(i)"
            let lift = min(1, max(0, -dy / 3))
            if lift > 0 {
                list.commands.append(
                    .rounded(Rect(box.x - 2, box.y + 3, box.width + 4, box.height + 3), 10, Ink(0, 0, 0, 0.10 * lift)))
                list.commands.append(
                    .rounded(Rect(box.x - 1, box.y + 1, box.width + 2, box.height + 1), 9, Ink(0, 0, 0, 0.06 * lift)))
            }
            list.commands.append(.rounded(box, 8, .panel))
            list.commands.append(.roundedStroke(box.inset(0.5), 8, p.featured ? 2 : 1, p.featured ? .text : .line))
            let cardHit = ControlRegion<L.Action>(
                box, .choose, id + ".card.\(i)", accessibility: .init(label: p.name, role: .group, hidden: true))
            list.hits.append(cardHit)
            if p.featured {
                let badge = translated(card.badge, dy: dy)
                list.commands.append(.rounded(badge, 10, .text))
                list.commands.append(
                    .styledText(
                        Rect(badge.x + 8, badge.y, max(0, badge.width - 16), badge.height),
                        [StyledTextRun("Most popular", .onPrimary, style: TextStyle(bold: true))], 12, false))
            }
            UIFeedbackText.draw(
                card.titleLines, in: translated(card.title, dy: dy), size: 14, pitch: 20, bold: true, into: &list)
            UIFeedbackText.draw(
                card.blurbLines, in: translated(card.blurb, dy: dy), size: 13, pitch: 19.5, ink: .muted, into: &list)
            let price = translated(card.price, dy: dy)
            numbers[i].draw(in: price, ink: .text, alignment: .leading, into: &list)
            list.text(
                "/ month", price.x + numbers[i].width + 4, price.y + 10, max(0, price.width - numbers[i].width - 4),
                size: 13, ink: .muted)
            UIFeedbackText.draw(
                card.billingLines, in: translated(card.billing, dy: dy + billingY), size: 12, pitch: 16, ink: .muted,
                opacity: billingOpacity, into: &list)
            let count = list.hits.count
            UIControls.button(
                card.buttonTitle, in: translated(card.button, dy: dy), variant: p.featured ? .primary : .secondary,
                state: focused == value ? .focused : (hover ? .hovered : .normal), action: .choose, value: value,
                accessibilityLabel: card.buttonLabel, into: &list)
            if list.hits.count > count { list.hits[count].accessibility.help = card.buttonHelp }
            for feature in card.features {
                let rect = translated(feature.rect, dy: dy)
                let ink: Ink = feature.included ? .text : .muted
                if feature.included {
                    list.commands.append(.line(rect.x - 20, rect.y + 8, rect.x - 16.5, rect.y + 11.5, 2.6, .success))
                    list.commands.append(.line(rect.x - 16.5, rect.y + 11.5, rect.x - 10, rect.y + 4.5, 2.6, .success))
                } else {
                    list.commands.append(.line(rect.x - 20, rect.y + 9, rect.x - 9, rect.y + 9, 2.2, .muted))
                }
                UIFeedbackText.draw(feature.lines, in: rect, size: 13, pitch: 19.5, ink: ink, into: &list)
            }
            let semantics = ControlRegion<L.Action>(
                box, .choose, id + ".description.\(i)",
                accessibility: .init(label: card.accessibilityLabel, role: .staticText, only: true))
            list.hits.append(semantics)
        }
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: first, to: bounds, into: &list)
    }
}
