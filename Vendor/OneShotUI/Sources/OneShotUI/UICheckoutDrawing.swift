import Foundation

extension UICheckout {
    public var paneOpacity: Double {
        if let at = exitAt { return max(0, 1 - (lastTime - at) / 0.14) }
        if let at = enterAt { return min(1, max(0, UIFeedbackCurve.spring.value((lastTime - at) / 0.35))) }
        return 1
    }
    public var paneOffset: Double {
        if let at = exitAt { return -20 * Double(direction) * UIFeedbackCurve.ease.value((lastTime - at) / 0.14) }
        if let at = enterAt {
            return 20 * Double(direction) * (1 - UIFeedbackCurve.spring.value((lastTime - at) / 0.35))
        }
        return 0
    }
    public func shakeOffset(_ field: String) -> Double {
        guard field == shakeField, let at = shakeAt, !reducedMotion, visible else { return 0 }
        let progress = min(1, max(0, (lastTime - at) / 0.35))
        let keyframePosition = UIFeedbackCurve.cssEaseOut.value(progress) * 5
        let index = min(4, Int(keyframePosition))
        let offsets = [0.0, -5, 5, -2.5, 2.5, 0]
        return offsets[index] + (offsets[index + 1] - offsets[index]) * (keyframePosition - Double(index))
    }
    public func draw<L: ControlDrawing>(
        id: String = "pages.checkout", in bounds: Rect, viewport: Rect? = nil, nativeInputs: Set<String> = [],
        focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard mounted, let g = geometry(in: bounds), bounds.width > 0, bounds.height > 0 else { return }
        func state(_ value: String, disabled: Bool = false) -> UIControls.State {
            disabled ? .disabled : (focused == value ? .focused : (hovered == value ? .hovered : .normal))
        }
        func panel(_ box: Rect, summary: Bool = false) {
            list.commands.append(.rounded(box, 10, summary ? .raised : .panel))
            list.commands.append(.roundedStroke(box.inset(0.5), 10, 1, .line))
        }
        panel(g.main)
        let collapse = promo == nil ? 0 : 30 * (1 - min(1, max(0, promoMotion.value)))
        let summary = Rect(g.summary.x, g.summary.y, g.summary.width, max(0, g.summary.height - collapse))
        panel(summary, summary: true)
        drawSteps(in: g.steps, showLabels: g.showStepLabels, into: &list)
        var pane = DrawingList<L.Action>(width: bounds.width, height: bounds.height)
        pane.commands.append(.clip(g.pane.inset(-8)))
        let interactive = displayedStep == step && exitAt == nil
        if displayedStep == .cart {
            for row in g.rows {
                let item = items.first(where: { $0.id == row.item.id }) ?? row.item
                pane.commands.append(.clipRounded(row.swatch, 8))
                if item.swatch.count >= 2 {
                    let endpoints = UILinearGradient.endpoints(in: row.swatch, cssAngle: 135)
                    let a = endpoints.0
                    let b = endpoints.1
                    let count = max(1, item.swatch.count - 1)
                    let stops = item.swatch.enumerated().map {
                        UIGradientStop(Double($0.offset) / Double(count), $0.element)
                    }
                    pane.commands.append(.linearGradient(row.swatch, a, b, stops))
                } else {
                    pane.commands.append(.fill(row.swatch, item.swatch.first ?? .raised))
                }
                pane.commands.append(.unclip)
                UIFeedbackText.draw(row.titleLines, in: row.title, size: 13, pitch: 18, bold: true, into: &pane)
                UIFeedbackText.draw(row.detailLines, in: row.detail, size: 12, pitch: 17, ink: .muted, into: &pane)
                pane.commands.append(
                    .line(
                        row.bounds.x, row.bounds.y + row.bounds.height, row.bounds.x + row.bounds.width,
                        row.bounds.y + row.bounds.height, 1, .line))
                let decrease = id + ".qty." + item.id + ".minus"
                let increase = id + ".qty." + item.id + ".plus"
                let stepper = Rect(
                    row.stepper.x + shakeOffset("qty." + item.id), row.stepper.y, row.stepper.width, row.stepper.height)
                pane.commands.append(.rounded(stepper, 8, .panel))
                pane.commands.append(.roundedStroke(stepper, 8, 1, .line))
                let quantityID = id + ".qty." + item.id
                if focused == quantityID { UIControls.focus(stepper, state: .focused, into: &pane) }
                if interactive {
                    let spin = ControlRegion<L.Action>(
                        stepper, .choose, quantityID,
                        accessibility: .init(
                            label: item.name + " quantity, \(item.qty)",
                            help: "Use arrow keys, Home, and End. Minimum 1, maximum 20.", role: .spinbutton))
                    pane.hits.append(spin)
                }
                UIControls.button(
                    "−", in: Rect(stepper.x, stepper.y, 36, stepper.height), variant: .ghost, state: state(decrease),
                    action: interactive ? .choose : nil, value: decrease,
                    accessibilityLabel: "Decrease " + item.name + " quantity", into: &pane)
                quantityNumbers[item.id]?.draw(
                    in: Rect(stepper.x + 36, stepper.y, max(0, stepper.width - 72), stepper.height), ink: .text,
                    alignment: .center, into: &pane)
                UIControls.button(
                    "+", in: Rect(stepper.x + stepper.width - 36, stepper.y, 36, stepper.height), variant: .ghost,
                    state: state(increase), action: interactive ? .choose : nil, value: increase,
                    accessibilityLabel: "Increase " + item.name + " quantity", into: &pane)
                if interactive, pane.hits.count >= 2 {
                    pane.hits[pane.hits.count - 2].accessibility.hidden = true
                    pane.hits[pane.hits.count - 1].accessibility.hidden = true
                }
                rowNumbers[item.id]?.draw(in: row.amount, ink: .text, alignment: .trailing, into: &pane)
            }
        }
        for field in g.fields {
            let value = id + "." + field.id
            let dx = shakeOffset(field.id)
            let box = Rect(field.box.x + dx, field.box.y, field.box.width, field.box.height)
            pane.text(field.label, field.labelRect.x, field.labelRect.y, field.labelRect.width, size: 13)
            if field.id == "vat" { pane.commands.append(.rightText(field.labelRect, "Optional", 11, .muted, false)) }
            UIControls.field(in: box, state: state(value), invalid: !field.error.isEmpty, into: &pane)
            if !nativeInputs.contains(value) {
                let text = self.value(field.id)
                let editor = Rect(field.editor.x + dx, field.editor.y, field.editor.width, field.editor.height)
                pane.commands.append(.clip(editor))
                pane.commands.append(
                    .text(
                        editor, text.isEmpty ? field.placeholder : text, g.coarse ? 16 : 13,
                        text.isEmpty ? .muted : .text, field.mono))
                pane.commands.append(.unclip)
                if interactive {
                    let hit = ControlRegion<L.Action>(
                        box, .choose, value,
                        accessibility: .init(
                            label: field.label + (text.isEmpty ? "" : ", " + text),
                            help: field.error.joined(separator: " ")))
                    pane.hits.append(hit)
                }
            }
            UIFeedbackText.draw(field.error, in: field.errorRect, size: 12, pitch: 17, ink: .danger, into: &pane)
            if field.id == "card" {
                if let previousBrand, let at = brandAt {
                    let progress = min(1, max(0, (lastTime - at) / 0.1))
                    drawBrand(previousBrand, box: box, scale: 1 - 0.3 * progress, opacity: 1 - progress, into: &pane)
                }
                if let brand {
                    drawBrand(
                        brand, box: box, scale: max(0, 0.7 + 0.3 * brandMotion.value),
                        opacity: min(1, max(0, brandMotion.value)), into: &pane)
                }
            }
        }
        if displayedStep == .details {
            pane.text("Country", g.countryLabel.x, g.countryLabel.y, g.countryLabel.width, size: 13)
            UIControls.select(
                details.country, in: g.country, state: state(id + ".country"), action: interactive ? .choose : nil,
                value: id + ".country", accessibilityLabel: "Country", into: &pane)
            if let index = pane.hits.indices.last {
                pane.hits[index].accessibility.expanded = countryMenu != nil
                pane.hits[index].accessibility.controlsID = id + ".country.options"
            }
        }
        if displayedStep == .payment {
            UIFeedbackText.draw(g.paymentFailureLines, in: g.payFailure, size: 13, pitch: 18, ink: .danger, into: &pane)
        }
        if displayedStep == .done {
            let scale = successMotion.value
            let r = Rect(
                g.successRing.x + g.successRing.width * (1 - scale) / 2,
                g.successRing.y + g.successRing.height * (1 - scale) / 2, g.successRing.width * scale,
                g.successRing.height * scale)
            pane.commands.append(.ellipse(r, .success.opacity(0.15)))
            pane.commands.append(
                .icon(Rect(r.x + (r.width - 30) / 2, r.y + (r.height - 30) / 2, 30, 30), .check, .success))
            pane.commands.append(.centerText(g.successTitle, "Payment successful", 16, .text, false))
            pane.commands.append(.centerText(g.successPaid, paidText, 13, .muted, false))
            UIControls.button(
                UIStrings.Action.startOver, in: g.restart, state: state(id + ".restart"), icon: .refresh,
                action: interactive ? .choose : nil, value: id + ".restart", into: &pane)
            let status = ControlRegion<L.Action>(
                g.pane, .choose, id + ".success",
                accessibility: .init(label: "Payment successful, " + paidText, role: .staticText, only: true))
            pane.hits.append(status)
        } else {
            let pinnedY =
                !g.wide
                ? max(g.pane.y, min(g.nav.y, viewport.map { $0.y + $0.height - g.nav.height - 12 } ?? g.nav.y))
                : g.nav.y
            let navDy = pinnedY - g.nav.y
            let back = Rect(g.back.x, g.back.y + navDy, g.back.width, g.back.height)
            let next = Rect(g.next.x, g.next.y + navDy, g.next.width, g.next.height)
            if !g.wide {
                pane.commands.append(
                    .fill(Rect(g.nav.x - 16, pinnedY - 12, g.nav.width + 32, g.nav.height + 28), .panel))
                pane.commands.append(
                    .line(g.nav.x - 16, pinnedY - 12, g.nav.x + g.nav.width + 16, pinnedY - 12, 1, .line))
            }
            if displayedStep != .cart {
                UIControls.button(
                    UIStrings.Action.back, in: back, state: state(id + ".back"), action: interactive ? .choose : nil,
                    value: id + ".back", into: &pane)
            }
            if displayedStep == .payment {
                UIControls.button(
                    paying ? "Processing" : "", in: next, variant: .primary, state: state(id + ".pay"), loading: paying,
                    action: interactive ? .choose : nil, value: id + ".pay",
                    accessibilityLabel: paying ? "Processing" : "Pay " + totalText, into: &pane)
                if !paying {
                    let width = Self.payLabelWidth + 8 + payNumber.width
                    let x = next.x + (next.width - width) / 2
                    pane.commands.append(.clip(next))
                    pane.text("Pay", x, next.y + (next.height - 20) / 2, Self.payLabelWidth, size: 12, ink: .onPrimary)
                    payNumber.draw(
                        in: Rect(x + Self.payLabelWidth + 8, next.y, payNumber.width, next.height), ink: .onPrimary,
                        into: &pane)
                    pane.commands.append(.unclip)
                }
            } else {
                UIControls.button(
                    displayedStep == .cart ? "Continue to details" : "Continue to payment", in: next, variant: .primary,
                    state: state(id + ".next"), action: interactive ? .choose : nil, value: id + ".next", into: &pane)
            }
        }
        pane.commands.append(.unclip)
        appendPane(pane, dx: paneOffset, opacity: paneOpacity, interactive: interactive, clip: bounds, into: &list)
        list.text("Order summary", g.summaryTitle.x, g.summaryTitle.y, g.summaryTitle.width, size: 14)
        list.text("Subtotal", g.subtotal.x, g.subtotal.y, g.subtotal.width, size: 13, ink: .muted)
        subtotalNumber.draw(in: g.subtotal, ink: .muted, alignment: .trailing, into: &list)
        if promo != nil, promoMotion.value > 0 {
            let clip = Rect(g.promo.x, g.promo.y, g.promo.width, max(0, 30 * promoMotion.value))
            list.commands.append(.clip(clip))
            list.text("Promo " + (promo?.code ?? ""), g.promo.x, g.promo.y, g.promo.width, size: 13, ink: .success)
            discountNumber.draw(in: g.promo, ink: .success, alignment: .trailing, into: &list)
            list.commands.append(.unclip)
        }
        func collapsed(_ box: Rect) -> Rect { Rect(box.x, box.y - collapse, box.width, box.height) }
        let tax = collapsed(g.tax)
        let total = collapsed(g.total)
        list.text(vatText, tax.x, tax.y, tax.width, size: 13, ink: .muted)
        taxNumber.draw(in: tax, ink: .muted, alignment: .trailing, into: &list)
        list.commands.append(.line(total.x, total.y, total.x + total.width, total.y, 1, .line))
        list.text("Total", total.x, total.y + 10, total.width, size: 14)
        totalNumber.draw(
            in: Rect(total.x, total.y + 10, total.width, 20), ink: .text, alignment: .trailing, into: &list)
        if promoEnabled {
            let dx = shakeOffset("promo")
            let field = collapsed(g.promoField)
            let input = Rect(field.x + dx, field.y, field.width, field.height)
            let apply = collapsed(g.apply)
            let value = id + ".promo"
            UIControls.field(
                in: input, state: state(value, disabled: step == .done), invalid: promoMessage?.ok == false, into: &list
            )
            if !nativeInputs.contains(value) {
                let editor = collapsed(g.promoEditor)
                list.commands.append(
                    .text(
                        Rect(editor.x + dx, editor.y, editor.width, editor.height),
                        code.isEmpty ? "Promo code" : code.uppercased(), g.coarse ? 16 : 13,
                        code.isEmpty ? .muted : .text, false))
                if step != .done {
                    list.hits.append(ControlRegion(input, .choose, value, accessibility: .init(label: "Promo code")))
                }
            }
            UIControls.button(
                "Apply", in: Rect(apply.x + dx, apply.y, apply.width, apply.height),
                state: state(id + ".apply", disabled: step == .done), loading: checking, action: .choose,
                value: id + ".apply", into: &list)
        }
        UIFeedbackText.draw(
            g.messageLines, in: collapsed(g.message), size: 12, pitch: 17,
            ink: promoMessage?.ok == true ? .success : .danger, opacity: messageMotion.value, into: &list)
    }
    public func drawBrand<L: ControlDrawing>(
        _ brand: String, box: Rect, scale: Double, opacity: Double, into list: inout L
    ) {
        let w = brand == "Mastercard" ? 83.0 : (brand == "VISA" ? 44.0 : 46.0)
        let badge = Rect(box.x + box.width - w - 10, box.y + (box.height - 20) / 2, w, 20)
        let color: Ink = brand == "VISA" ? .hex(0x1A1F71) : (brand == "Mastercard" ? .hex(0xEB001B) : .hex(0x2E77BC))
        let r = Rect(
            badge.x + badge.width * (1 - scale) / 2, badge.y + badge.height * (1 - scale) / 2, badge.width * scale,
            badge.height * scale)
        list.commands.append(.rounded(r, 4, color.opacity(opacity)))
        list.commands.append(.centerText(r, brand.uppercased(), 11, Ink.hex(0xFFFFFF).opacity(opacity), true))
    }
    public func drawSteps<L: ControlDrawing>(in rect: Rect, showLabels: Bool, into list: inout L) {
        let labels = ["Cart", "Details", "Payment"]
        let cell = rect.width / 3
        for i in 0..<3 {
            let x = rect.x + Double(i) * cell
            let active = i == step.rawValue
            let done = i < step.rawValue
            let ink: Ink = i <= step.rawValue ? .text : .muted
            let pulse: Double =
                active
                ? (stepPulseAt.map { at in
                    let p = min(1, max(0, (lastTime - at) / 0.8))
                    let phase = p < 0.5 ? p * 2 : (p - 0.5) * 2
                    let eased = UIFeedbackCurve.easeInOut.value(phase)
                    return 1 + 0.15 * (p < 0.5 ? eased : 1 - eased)
                } ?? 1) : 1
            let ring = Rect(x + 11 - 11 * pulse, rect.y + 11 - 11 * pulse, 22 * pulse, 22 * pulse)
            if i < 2 {
                let start = x + (showLabels ? 82 : 28)
                let end = x + cell - 6
                list.commands.append(.rounded(Rect(start, rect.y + 10, max(0, end - start), 2), 1, .line))
                list.commands.append(
                    .rounded(
                        Rect(start, rect.y + 10, max(0, end - start) * min(1, max(0, stepMotion.value - Double(i))), 2),
                        1, .text))
            }
            list.commands.append(.ellipse(ring, done ? .text : (active ? .selected : .raised)))
            if done {
                list.commands.append(.icon(Rect(x + 5, rect.y + 5, 12, 12), .check, .onPrimary))
            } else {
                list.commands.append(.centerText(ring, String(i + 1), 11, ink, false))
            }
            if showLabels || active { list.text(labels[i], x + 28, rect.y + 2, max(0, cell - 32), size: 12, ink: ink) }
        }
    }
    /// Select popup is prepared against the viewport, then drawn above the card.
    public func countryPopup(in bounds: Rect, viewport: Rect) -> Rect? {
        guard let menu = countryMenu, let g = geometry(in: bounds), displayedStep == .details,
            [
                viewport.x, viewport.y, viewport.width, viewport.height, viewport.x + viewport.width,
                viewport.y + viewport.height, g.country.x, g.country.y, g.country.width, g.country.height,
            ].allSatisfy(\.isFinite), viewport.width > 16, viewport.height > 16
        else { return nil }
        let h = min(menu.layout(headerHeight: 0).height, viewport.height - 16)
        let w = min(viewport.width - 16, max(180, g.country.width))
        guard h > 0, w > 0 else { return nil }
        let minimumX = viewport.x + 8
        let maximumX = viewport.x + viewport.width - w - 8
        let minimumY = viewport.y + 8
        let maximumY = viewport.y + viewport.height - h - 8
        let below = g.country.y + g.country.height + 6
        let preferredY = below + h <= viewport.y + viewport.height - 8 ? below : g.country.y - h - 6
        return Rect(min(maximumX, max(minimumX, g.country.x)), min(maximumY, max(minimumY, preferredY)), w, h)
    }
    public func drawOverlay<L: ControlDrawing>(
        id: String = "pages.checkout", in bounds: Rect, viewport: Rect, into list: inout L
    ) {
        guard let menu = countryMenu, let popup = countryPopup(in: bounds, viewport: viewport) else { return }
        list.commands.append(.backdrop(popup, 8, 1))
        list.commands.append(.rounded(popup, 8, .panel))
        list.commands.append(.roundedStroke(popup.inset(0.5), 8, 1, .line))
        var overlay = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
        menu.draw(in: popup, headerHeight: 0, into: &overlay)
        for command in overlay.commands { list.commands.append(command) }
        for var hit in overlay.hits {
            hit.value = id + ".country." + hit.value
            hit.accessibility.parentID = id + ".country.options"
            list.hits.append(hit)
        }
    }
    public func appendPane<L: ControlDrawing>(
        _ pane: DrawingList<L.Action>, dx: Double, opacity: Double, interactive: Bool, clip: Rect, into list: inout L
    ) {
        // Endpoints are normalized: the shared transform moves only the rect
        // and multiplies stop opacity, preserving the gradient during a slide.
        UIFeedbackDrawing.append(pane, dx: dx, opacity: opacity, interactive: false, clip: clip, into: &list)
        if interactive {
            for var hit in pane.hits {
                hit.rect = Rect(hit.rect.x + dx, hit.rect.y, hit.rect.width, hit.rect.height).clipped(to: clip)
                if hit.rect.width > 0, hit.rect.height > 0 { list.hits.append(hit) }
            }
        }
    }
    public func drawConfetti<L: ControlDrawing>(in bounds: Rect, viewport: Rect, into list: inout L) {
        guard let g = geometry(in: bounds) else { return }
        UIConfetti.draw(
            x: g.successRing.x + 32, y: g.successRing.y + 32, began: confettiBegan, at: lastTime, seed: confettiSeed,
            viewport: viewport, reduceMotion: reducedMotion || !visible, count: 90, into: &list)
    }
}
