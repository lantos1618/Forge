import Foundation

extension UICheckout {
    public struct Field: Sendable {
        public let id, label, placeholder, text: String
        public let labelRect, box, editor: Rect
        public let error: [String], errorRect: Rect
        public let mono: Bool
    }
    public struct CartRow: Sendable {
        public let item: UICheckoutItem
        public let bounds, swatch, title, detail, stepper, amount: Rect
        public let titleLines, detailLines: [String]
    }
    public struct Layout: Sendable {
        public let bounds, main, summary, steps, pane, nav, back, next, successRing, successTitle, successPaid,
            restart: Rect
        public let rows: [CartRow], fields: [Field]
        public let countryLabel, country, promoField, promoEditor, apply, summaryTitle, subtotal, promo, tax, total,
            message, payFailure: Rect
        public let messageLines, paymentFailureLines: [String]
        public let wide, coarse, showStepLabels: Bool
    }
    public var contentHeight: Double {
        guard let g = layout else { return 330 }
        let collapse = promo == nil ? 0 : 30 * (1 - min(1, max(0, promoMotion.value)))
        return g.wide ? max(g.main.height, g.summary.height - collapse) : g.bounds.height - collapse
    }
    public var height: Double { contentHeight }
    /// Pure measurement lets a catalog lay out the card before preparing it.
    public func measure(width: Double, viewportWidth: Double, coarse: Bool = false) -> Double {
        var copy = self
        copy.prepare(width: width, viewportWidth: viewportWidth, coarse: coarse)
        return copy.contentHeight
    }
    public mutating func prepare(width: Double, viewportWidth: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else { return }
        prepareNumbers()
        let wide = width == 0 || width >= 720
        let showLabels = viewportWidth >= 640
        let signature =
            "\(payNumber.width)|\(width)|\(coarse)|\(wide)|\(showLabels)|\(displayedStep.rawValue)|\(emailError)|\(["card","expiry","cvc"].map{paymentErrors[$0] ?? ""})|\(paymentFailure ?? "")|\(promo != nil)|\(promoMessage?.text ?? "")|"
            + items.map { "\($0.id):\($0.name):\($0.detail)" }.joined(separator: "|")
        // Input values and rolling totals do not change metrics. Rebuild only
        // when geometry, errors, content, or the container breakpoint changes.
        if signature == layoutSignature, let cached = cachedLayout {
            layout = cached
            return
        }
        layoutSignature = signature
        preparedWidth = width
        preparedCoarse = coarse
        preparedWide = wide
        let gap = 16.0
        let pad = 16.0
        let summaryWidth = wide ? min(300, max(0, width - gap)) : width
        let mainWidth = wide ? max(0, width - summaryWidth - gap) : width
        let bodyWidth = max(0, mainWidth - pad * 2)
        let inputHeight = coarse ? 40.0 : 36.0
        let buttonHeight = wide ? 36.0 : 44.0
        let font = coarse ? 16.0 : 13.0
        let steps = Rect(pad, pad, bodyWidth, 22)
        let paneX = pad
        let paneY = 54.0
        var y = paneY
        var fields: [Field] = []
        var rows: [CartRow] = []
        var countryLabel = Rect(0, 0, 0, 0)
        var country = Rect(0, 0, 0, 0)
        func field(
            _ id: String, _ label: String, _ placeholder: String, _ text: String, x: Double, y: Double, w: Double,
            mono: Bool = false, error: String? = nil
        ) -> Field {
            let lines = error.map { UIFeedbackText.lines($0, width: max(1, w), size: 12) } ?? []
            let box = Rect(x, y + 22, w, inputHeight)
            return Field(
                id: id, label: label, placeholder: placeholder, text: text, labelRect: Rect(x, y, w, 18), box: box,
                editor: Rect(x + 12, box.y + (box.height - 22) / 2, max(0, w - 24 - (id == "card" ? 92 : 0)), 22),
                error: lines, errorRect: Rect(x, box.y + box.height + 4, w, Double(lines.count) * 17), mono: mono)
        }
        func fieldHeight(_ f: Field) -> Double {
            22 + inputHeight + (f.error.isEmpty ? 0 : 4 + Double(f.error.count) * 17)
        }
        switch displayedStep {
        case .cart:
            for item in items {
                let wrap = bodyWidth < 44 + 120 + 130 + 80 + 36
                let rowHeight = wrap ? 112.0 : 65.0
                let titleWidth = max(0, bodyWidth - 56 - (wrap ? 0 : 234))
                let title = UIFeedbackText.lines(item.name, width: max(1, titleWidth), size: 13, bold: true)
                let detail = UIFeedbackText.lines(item.detail, width: max(1, titleWidth), size: 12)
                let textHeight = Double(title.count) * 18 + Double(detail.count) * 17
                let h = max(rowHeight, textHeight + 20 + (wrap ? 46 : 0))
                let stepY = wrap ? y + h - 44 : y + (h - 34) / 2
                rows.append(
                    CartRow(
                        item: item, bounds: Rect(paneX, y, bodyWidth, h), swatch: Rect(paneX, y + 10, 44, 44),
                        title: Rect(paneX + 56, y + 10, titleWidth, Double(title.count) * 18),
                        detail: Rect(
                            paneX + 56, y + 10 + Double(title.count) * 18, titleWidth, Double(detail.count) * 17),
                        stepper: Rect(wrap ? paneX : paneX + bodyWidth - 222, stepY, 130, 34),
                        amount: Rect(paneX + max(0, bodyWidth - 80), stepY, 80, 34), titleLines: title,
                        detailLines: detail))
                y += h
            }
            y += 12
        case .details:
            let col = wide ? max(0, (bodyWidth - 10) / 2) : bodyWidth
            let name = field("name", "Full name", "", details.name, x: paneX, y: y, w: col)
            let email = field(
                "email", "Email", "", details.email, x: wide ? paneX + col + 10 : paneX,
                y: wide ? y : y + fieldHeight(name) + 10, w: col,
                error: emailError ? "Enter a valid email, like name@company.com" : nil)
            fields += [name, email]
            y = wide ? y + max(fieldHeight(name), fieldHeight(email)) + 10 : email.labelRect.y + fieldHeight(email) + 10
            let address = field("address", "Company address", "", details.address, x: paneX, y: y, w: bodyWidth)
            fields.append(address)
            y += fieldHeight(address) + 10
            let vat = field("vat", "VAT number", "CHE-123.456.789", details.vat, x: paneX, y: y, w: col)
            fields.append(vat)
            countryLabel = Rect(wide ? paneX + col + 10 : paneX, wide ? y : y + fieldHeight(vat) + 10, col, 18)
            country = Rect(countryLabel.x, countryLabel.y + 22, col, inputHeight)
            y = wide ? y + max(fieldHeight(vat), 22 + inputHeight) + 12 : country.y + country.height + 12
        case .payment:
            let card = field(
                "card", "Card number", "1234 1234 1234 1234", self.card, x: paneX, y: y, w: bodyWidth, mono: true,
                error: paymentErrors["card"])
            fields.append(card)
            y += fieldHeight(card) + 10
            let col = max(0, (bodyWidth - 10) / 2)
            let exp = field(
                "expiry", "Expiry", "MM / YY", expiry, x: paneX, y: y, w: col, mono: true,
                error: paymentErrors["expiry"])
            let cvc = field(
                "cvc", "CVC", "123", self.cvc, x: paneX + col + 10, y: y, w: col, mono: true,
                error: paymentErrors["cvc"])
            fields += [exp, cvc]
            y += max(fieldHeight(exp), fieldHeight(cvc)) + 12
        case .done: y += 250
        }
        let failLines = paymentFailure.map { UIFeedbackText.lines($0, width: max(1, bodyWidth), size: 13) } ?? []
        let failure = Rect(paneX, y, bodyWidth, Double(failLines.count) * 18)
        if displayedStep == .payment, !failLines.isEmpty { y += failure.height + 12 }
        let needsNav = displayedStep != .done
        let backWidth = min(80, bodyWidth)
        let nextLabel =
            displayedStep == .cart
            ? "Continue to details" : (displayedStep == .details ? "Continue to payment" : "Pay " + totalText)
        let measuredNext =
            displayedStep == .payment
            ? 24 + Self.payLabelWidth + 8 + payNumber.width : UIFeedbackText.width(nextLabel, size: 12) + 24
        let nextWidth =
            wide
            ? min(bodyWidth, max(110, measuredNext)) : max(0, bodyWidth - (displayedStep == .cart ? 0 : backWidth + 8))
        let navY = needsNav ? y : 0
        let nav = Rect(paneX, navY, bodyWidth, needsNav ? buttonHeight : 0)
        let back = Rect(paneX, navY, backWidth, buttonHeight)
        let next = Rect(paneX + max(0, bodyWidth - nextWidth), navY, nextWidth, buttonHeight)
        if needsNav { y += buttonHeight }
        let paneHeight = max(250, y - paneY)
        let mainHeight = paneY + paneHeight + pad
        let main = Rect(0, 0, mainWidth, mainHeight)
        let pane = Rect(paneX, paneY, bodyWidth, paneHeight)
        let summaryX = wide ? mainWidth + gap : 0
        let summaryY = wide ? 0 : mainHeight + gap
        let sx = summaryX + pad
        let sw = max(0, summaryWidth - pad * 2)
        let summaryTitle = Rect(sx, summaryY + pad, sw, 20)
        let sub = Rect(sx, summaryTitle.y + 30, sw, 20)
        let promo = Rect(sx, sub.y + 30, sw, 20)
        let tax = Rect(sx, sub.y + 30 + (self.promo == nil ? 0 : 30), sw, 20)
        let total = Rect(sx, tax.y + 30, sw, 30)
        let promoField = Rect(sx, total.y + total.height + 10, max(0, sw - 66), coarse ? 40 : 32)
        let apply = Rect(promoField.x + promoField.width + 6, promoField.y, min(60, sw), promoField.height)
        let msgLines = promoMessage.map { UIFeedbackText.lines($0.text, width: max(1, sw), size: 12) } ?? []
        let msgY = promoEnabled ? promoField.y + promoField.height + 10 : total.y + total.height
        let message = Rect(sx, msgY, sw, Double(msgLines.count) * 17)
        let summaryBottom =
            (promoEnabled ? promoField.y + promoField.height : total.y + total.height)
            + (msgLines.isEmpty ? 0 : 10 + message.height) + pad
        let summary = Rect(summaryX, summaryY, summaryWidth, max(0, summaryBottom - summaryY))
        let bounds = Rect(0, 0, width, wide ? max(mainHeight, summary.height) : summaryBottom)
        let ring = Rect(pane.x + max(0, (pane.width - 64) / 2), pane.y + 33, 64, 64)
        let successTitle = Rect(pane.x, ring.y + 74, pane.width, 24)
        let successPaid = Rect(pane.x, successTitle.y + 34, pane.width, 20)
        let restart = Rect(pane.x + max(0, (pane.width - 120) / 2), successPaid.y + 30, min(120, pane.width), 32)
        layout = Layout(
            bounds: bounds, main: main, summary: summary, steps: steps, pane: pane, nav: nav, back: back, next: next,
            successRing: ring, successTitle: successTitle, successPaid: successPaid, restart: restart, rows: rows,
            fields: fields, countryLabel: countryLabel, country: country, promoField: promoField,
            promoEditor: Rect(
                promoField.x + 12, promoField.y + (promoField.height - 22) / 2, max(0, promoField.width - 24), 22),
            apply: apply, summaryTitle: summaryTitle, subtotal: sub, promo: promo, tax: tax, total: total,
            message: message, payFailure: failure, messageLines: msgLines, paymentFailureLines: failLines, wide: wide,
            coarse: coarse, showStepLabels: showLabels)
        cachedLayout = layout
        bumpLayoutRevision()
        _ = font
    }
    public mutating func prepareNumbers() {
        subtotalNumber.prepare(fontSize: 13, mono: true, style: nil)
        discountNumber.prepare(fontSize: 13, mono: true, style: nil)
        taxNumber.prepare(fontSize: 13, mono: true, style: nil)
        totalNumber.prepare(fontSize: 14, mono: false, style: TextStyle(bold: true))
        payNumber.prepare(fontSize: 12, mono: true, style: nil)
        for id in Array(rowNumbers.keys) {
            rowNumbers[id]?.prepare(fontSize: 13, mono: true, style: TextStyle(bold: true))
            quantityNumbers[id]?.prepare(fontSize: 16, mono: false, style: TextStyle(bold: true))
        }
    }
    public func geometry(in rect: Rect) -> Layout? {
        guard rect.width == preparedWidth, let g = layout else { return nil }
        return g.translated(x: rect.x, y: rect.y)
    }
    public func editors(id: String = "pages.checkout", in bounds: Rect) -> [Editor] {
        guard mounted, let g = geometry(in: bounds) else { return [] }
        var result: [Editor] = []
        if displayedStep == step, exitAt == nil {
            for field in g.fields {
                result.append(
                    Editor(
                        id: id + "." + field.id, label: field.label, placeholder: field.placeholder,
                        text: value(field.id),
                        rect: Rect(
                            field.editor.x + paneOffset + shakeOffset(field.id), field.editor.y, field.editor.width,
                            field.editor.height),
                        clip: Rect(
                            field.box.x + paneOffset + shakeOffset(field.id), field.box.y, field.box.width,
                            field.box.height
                        ).clipped(to: bounds), fontSize: g.coarse ? 16 : 13, mono: field.mono, enabled: true,
                        opacity: paneOpacity, uppercase: false))
            }
        }
        if promoEnabled {
            let dy = promo == nil ? 0 : -30 * (1 - min(1, max(0, promoMotion.value)))
            let dx = shakeOffset("promo")
            result.append(
                Editor(
                    id: id + ".promo", label: "Promo code", placeholder: "Promo code", text: code,
                    rect: Rect(g.promoEditor.x + dx, g.promoEditor.y + dy, g.promoEditor.width, g.promoEditor.height),
                    clip: Rect(g.promoField.x + dx, g.promoField.y + dy, g.promoField.width, g.promoField.height)
                        .clipped(to: bounds), fontSize: g.coarse ? 16 : 13, mono: false, enabled: step != .done,
                    opacity: 1, uppercase: true))
        }
        return result
    }
    public func value(_ field: String) -> String {
        switch field {
        case "name": details.name
        case "email": details.email
        case "address": details.address
        case "vat": details.vat
        case "card": card
        case "expiry": expiry
        case "cvc": cvc
        default: code
        }
    }
}
extension UICheckout.Layout {
    fileprivate func translated(x: Double, y: Double) -> Self {
        func r(_ box: Rect) -> Rect { Rect(box.x + x, box.y + y, box.width, box.height) }
        let fields = fields.map {
            UICheckout.Field(
                id: $0.id, label: $0.label, placeholder: $0.placeholder, text: $0.text, labelRect: r($0.labelRect),
                box: r($0.box), editor: r($0.editor), error: $0.error, errorRect: r($0.errorRect), mono: $0.mono)
        }
        let rows = rows.map {
            UICheckout.CartRow(
                item: $0.item, bounds: r($0.bounds), swatch: r($0.swatch), title: r($0.title), detail: r($0.detail),
                stepper: r($0.stepper), amount: r($0.amount), titleLines: $0.titleLines, detailLines: $0.detailLines)
        }
        return Self(
            bounds: r(bounds), main: r(main), summary: r(summary), steps: r(steps), pane: r(pane), nav: r(nav),
            back: r(back), next: r(next), successRing: r(successRing), successTitle: r(successTitle),
            successPaid: r(successPaid), restart: r(restart), rows: rows, fields: fields, countryLabel: r(countryLabel),
            country: r(country), promoField: r(promoField), promoEditor: r(promoEditor), apply: r(apply),
            summaryTitle: r(summaryTitle), subtotal: r(subtotal), promo: r(promo), tax: r(tax), total: r(total),
            message: r(message), payFailure: r(payFailure), messageLines: messageLines,
            paymentFailureLines: paymentFailureLines, wide: wide, coarse: coarse, showStepLabels: showStepLabels)
    }
}
