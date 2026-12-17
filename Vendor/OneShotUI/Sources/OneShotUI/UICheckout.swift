import Foundation

public struct UICheckoutItem: Sendable, Equatable {
    public var id, name, detail: String
    public var price: Double
    public var qty: Int
    /// Native equivalents of the copy-in block's optional CSS thumbnail background.
    public var swatch: [Ink]
    public init(id: String, name: String, detail: String, price: Double, qty: Int, swatch: [Ink] = []) {
        self.id = id
        self.name = name
        self.detail = detail
        self.price = price
        self.qty = qty
        self.swatch = swatch
    }
}
public struct UICheckoutDetails: Sendable, Equatable {
    public var name, email, address, vat, country: String
    public init(name: String = "", email: String = "", address: String = "", vat: String = "", country: String = "") {
        self.name = name
        self.email = email
        self.address = address
        self.vat = vat
        self.country = country
    }
}
public struct UICheckoutOrder: Sendable, Equatable {
    public let items: [UICheckoutItem], details: UICheckoutDetails, total: Double, promo: String?
    public init(items: [UICheckoutItem], details: UICheckoutDetails, total: Double, promo: String?) {
        self.items = items
        self.details = details
        self.total = total
        self.promo = promo
    }
}
/// Transient provider request data. A host must not persist this value.
public struct UICheckoutCard: Sendable, Equatable {
    public let number: String, expMonth: Int, expYear: Int, cvc: String, brand: String?
    public init(number: String, expMonth: Int, expYear: Int, cvc: String, brand: String?) {
        self.number = number
        self.expMonth = expMonth
        self.expYear = expYear
        self.cvc = cvc
        self.brand = brand
    }
}

/// Source checkout semantics with typed, host-owned asynchronous work. No network,
/// payment processing, storage, system clock, or native text-client ownership.
public struct UICheckout: Sendable {
    static let payLabelWidth = UIFeedbackText.width("Pay", size: 12)
    public enum Step: Int, Sendable { case cart, details, payment, done }
    public enum PromoOutcome: Sendable, Equatable {
        case valid(Double)
        case invalid
        case failure(String)
    }
    public enum PaymentOutcome: Sendable, Equatable {
        case success
        case failure(String)
    }
    public enum Effect: Sendable, Equatable {
        case validatePromo(id: UInt64, code: String)
        case pay(id: UInt64, order: UICheckoutOrder, card: UICheckoutCard)
        case completed(UICheckoutOrder)
        case focusReveal(String)
    }
    public struct Promo: Sendable, Equatable { public let code: String, rate: Double }
    public struct Message: Sendable, Equatable { public let ok: Bool, text: String }
    public struct Editor: Sendable {
        public let id, label, placeholder, text: String
        public let rect, clip: Rect
        public let fontSize: Double, mono: Bool, enabled: Bool
        public let opacity: Double, uppercase: Bool
    }
    public let currency: String, vatRate: Double, countries: [String], promoEnabled: Bool
    private(set) var currentYear: Int, currentMonth: Int
    public private(set) var items: [UICheckoutItem], details: UICheckoutDetails
    public private(set) var step: Step = .cart
    private(set) var displayedStep: Step = .cart, direction = 1
    public private(set) var code = "", card = "", expiry = "", cvc = ""
    public private(set) var promo: Promo?, promoMessage: Message?, emailError = false,
        paymentErrors: [String: String] = [:], paymentFailure: String?
    public private(set) var checking = false, paying = false, mounted = true
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    public private(set) var subtotal = 0.0, discount = 0.0, tax = 0.0, total = 0.0
    private(set) var subtotalText = "", discountText = "", taxText = "", totalText = "", paidText = "", vatText = ""
    private(set) var metricRevision = 0, layoutRevision = 0
    private(set) var confettiBegan: Double?, confettiSeed: UInt64 = 0
    private(set) var countryMenu: UIChoiceMenu?
    let initialItems: [UICheckoutItem], blankDetails: UICheckoutDetails
    var effects: [Effect] = [], requestSerial: UInt64 = 0, promoRequest: (id: UInt64, code: String)?,
        paymentRequest: (id: UInt64, order: UICheckoutOrder)?
    var exitAt: Double?, enterAt: Double?, confettiAt: Double?, shakeAt: Double?, shakeField: String?, brandAt: Double?,
        stepPulseAt: Double?
    var stepMotion = UIFeedbackValue(0), promoMotion = UIFeedbackValue(0), brandMotion = UIFeedbackValue(1),
        messageMotion = UIFeedbackValue(1), successMotion = UIFeedbackValue(1)
    var previousBrand: String?, preparedWidth = -1.0, preparedCoarse = false, preparedWide = true, layout: Layout?
    var subtotalNumber = UIAnimatedNumber(), discountNumber = UIAnimatedNumber(), taxNumber = UIAnimatedNumber(),
        totalNumber = UIAnimatedNumber(), payNumber = UIAnimatedNumber(), rowNumbers: [String: UIAnimatedNumber] = [:],
        quantityNumbers: [String: UIAnimatedNumber] = [:]
    var layoutSignature = "", cachedLayout: Layout?
    var moneyFormatter: NumberFormatter, wholeFormatter: NumberFormatter, percentFormatter: NumberFormatter,
        promoPercentFormatter: NumberFormatter
    public init(
        items: [UICheckoutItem], currency: String = "EUR", vatRate: Double = 0.081,
        defaultDetails: UICheckoutDetails? = nil, countries: [String] = ["Switzerland", "United Kingdom", "Germany"],
        promoEnabled: Bool = false, currentYear: Int, currentMonth: Int, localeIdentifier: String = "en-GB"
    ) {
        self.items = items
        initialItems = items
        self.currency = currency
        self.vatRate = vatRate.isFinite ? vatRate : 0
        self.countries = countries
        self.promoEnabled = promoEnabled
        var defaults = defaultDetails ?? UICheckoutDetails()
        if defaults.country.isEmpty { defaults.country = countries.first ?? "" }
        details = defaults
        blankDetails = defaults
        self.currentYear = currentYear
        self.currentMonth = min(12, max(1, currentMonth))
        let f = NumberFormatter()
        f.locale = Locale(identifier: localeIdentifier)
        f.numberStyle = .currency
        f.currencyCode = currency
        f.roundingMode = .halfUp
        moneyFormatter = f
        let w = NumberFormatter()
        w.locale = f.locale
        w.numberStyle = .currency
        w.currencyCode = currency
        w.minimumFractionDigits = 0
        w.maximumFractionDigits = 0
        w.roundingMode = .halfUp
        wholeFormatter = w
        let p = NumberFormatter()
        p.locale = f.locale
        p.numberStyle = .percent
        p.maximumFractionDigits = 2
        p.roundingMode = .halfUp
        percentFormatter = p
        let promoPercent = NumberFormatter()
        promoPercent.locale = f.locale
        promoPercent.numberStyle = .percent
        promoPercent.minimumFractionDigits = 0
        promoPercent.maximumFractionDigits = 0
        promoPercent.roundingMode = .halfUp
        promoPercentFormatter = promoPercent
        vatText = "VAT " + (p.string(from: NSNumber(value: self.vatRate)) ?? "")
        recalculate(at: 0)
    }
    public var brand: String? { Self.brand(Self.digits(card)) }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (exitAt != nil || enterAt != nil || shakeAt != nil || stepPulseAt != nil || stepMotion.isAnimating
                || confettiBegan != nil || confettiAt != nil || promoMotion.isAnimating || brandMotion.isAnimating
                || messageMotion.isAnimating || successMotion.isAnimating || subtotalNumber.isAnimating
                || discountNumber.isAnimating || taxNumber.isAnimating || totalNumber.isAnimating
                || payNumber.isAnimating || rowNumbers.values.contains { $0.isAnimating }
                || quantityNumbers.values.contains { $0.isAnimating })
    }
    /// Visual deadlines only. A host schedules its provider work separately.
    public var nextDeadline: Double? {
        guard visible, !reducedMotion else { return nil }
        let deadlines =
            [
                exitAt.map { $0 + 0.14 }, enterAt.map { $0 + 0.35 }, shakeAt.map { $0 + 0.35 },
                stepPulseAt.map { $0 + 0.8 }, confettiAt, confettiBegan.map { $0 + UIConfetti.duration },
                subtotalNumber.nextDeadline, discountNumber.nextDeadline, taxNumber.nextDeadline,
                totalNumber.nextDeadline, payNumber.nextDeadline,
            ].compactMap { $0 } + rowNumbers.values.compactMap(\.nextDeadline)
            + quantityNumbers.values.compactMap(\.nextDeadline)
        return deadlines.min()
    }
    public static func digits(_ raw: String) -> String { String(raw.filter { $0 >= "0" && $0 <= "9" }) }
    public static func isAmex(_ digits: String) -> Bool { digits.hasPrefix("34") || digits.hasPrefix("37") }
    public static func brand(_ d: String) -> String? {
        if d.hasPrefix("4") { return "VISA" }
        let n = Int(d.prefix(2)) ?? 0
        if (51...55).contains(n) || (22...27).contains(n) { return "Mastercard" }
        return isAmex(d) ? "Amex" : nil
    }
    public static func formatCard(_ raw: String) -> String {
        let d = digits(raw)
        let amex = isAmex(d)
        let limited = String(d.prefix(amex ? 15 : 16))
        let groups = amex ? [4, 6, 5] : [4, 4, 4, 4]
        var rest = limited
        var parts: [String] = []
        for size in groups where !rest.isEmpty {
            parts.append(String(rest.prefix(size)))
            rest = String(rest.dropFirst(min(size, rest.count)))
        }
        return parts.joined(separator: " ")
    }
    public static func formatExpiry(_ raw: String) -> String {
        var d = String(digits(raw).prefix(4))
        if d.count == 1, let n = Int(d), (2...9).contains(n) { d = "0" + d }
        return d.count > 2 ? String(d.prefix(2)) + " / " + String(d.dropFirst(2)) : d
    }
    func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    func money(_ value: Double, whole: Bool = false) -> String {
        (whole ? wholeFormatter : moneyFormatter).string(from: NSNumber(value: value)) ?? String(value)
    }
    mutating func recalculate(at now: Double) {
        subtotal = items.reduce(0) { $0 + $1.price * Double($1.qty) }
        discount = subtotal * (promo?.rate ?? 0)
        tax = (subtotal - discount) * vatRate
        total = subtotal - discount + tax
        subtotalText = money(subtotal)
        discountText = money(-discount)
        taxText = money(tax)
        totalText = money(total)
        paidText = totalText + " paid"
        subtotalNumber.setText(subtotalText, at: now)
        discountNumber.setText(discountText, at: now)
        taxNumber.setText(taxText, at: now)
        totalNumber.setText(totalText, at: now)
        payNumber.setText(totalText, at: now)
        var numbers: [String: UIAnimatedNumber] = [:]
        var quantities: [String: UIAnimatedNumber] = [:]
        for item in items {
            var n = rowNumbers[item.id] ?? UIAnimatedNumber()
            n.setText(money(item.price * Double(item.qty), whole: true), at: now)
            numbers[item.id] = n
            var q = quantityNumbers[item.id] ?? UIAnimatedNumber()
            q.setText(String(item.qty), at: now)
            quantities[item.id] = q
        }
        rowNumbers = numbers
        quantityNumbers = quantities
        metricRevision += 1
    }
    public mutating func setValidationDate(year: Int, month: Int, at now: Double) {
        guard accepts(now), mounted, (1...12).contains(month) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        currentYear = year
        currentMonth = month
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: false, reducedMotion: reducedMotion)
        mounted = false
        checking = false
        paying = false
        promoRequest = nil
        paymentRequest = nil
        effects = []
        countryMenu = nil
        confettiAt = nil
    }
    public mutating func setQuantity(_ id: String, quantity: Int, at now: Double) {
        guard accepts(now), mounted, let index = items.firstIndex(where: { $0.id == id }) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let next = min(20, max(1, quantity))
        guard items[index].qty != next else {
            shake("qty." + id, at: now)
            return
        }
        items[index].qty = next
        recalculate(at: now)
        layout = nil
    }
    /// Controlled hosts can remove cart rows; the source demo has no remove button.
    public mutating func removeItem(_ id: String, at now: Double) {
        guard accepts(now), mounted, items.contains(where: { $0.id == id }) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        items.removeAll { $0.id == id }
        recalculate(at: now)
        layout = nil
    }
    mutating func shake(_ field: String, at now: Double, focus: Bool = false) {
        shakeField = field
        shakeAt = visible && !reducedMotion ? now : nil
        if focus { effects.append(.focusReveal(field)) }
    }
    mutating func go(_ next: Step, at now: Double) {
        guard next != step else { return }
        direction = next.rawValue > step.rawValue ? 1 : -1
        step = next
        countryMenu = nil
        stepPulseAt = visible && !reducedMotion ? now : nil
        stepMotion.retarget(
            Double(next.rawValue), at: now, duration: 0.4, curve: .soft, snap: !visible || reducedMotion)
        if visible && !reducedMotion {
            exitAt = now
            enterAt = nil
        } else {
            displayedStep = next
            exitAt = nil
            enterAt = nil
        }
        layout = nil
        if next == .done {
            confettiAt = now + (visible && !reducedMotion ? 0.14 : 0) + 0.12
            successMotion.reset(0.4)
            successMotion.retarget(
                1, at: now + (visible && !reducedMotion ? 0.14 : 0), duration: 0.5, curve: .pop,
                snap: reducedMotion || !visible)
        }
    }
    public mutating func activate(_ action: String, at now: Double) {
        guard accepts(now), mounted else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch action {
        case "next":
            if step == .cart {
                go(.details, at: now)
            } else if step == .details {
                if details.email.range(of: #"^\S+@\S+\.\S+$"#, options: .regularExpression) == nil {
                    emailError = true
                    shake("email", at: now, focus: true)
                    layout = nil
                } else {
                    go(.payment, at: now)
                }
            } else if step == .payment {
                startPayment(at: now)
            }
        case "pay": if step == .payment { startPayment(at: now) }
        case "back": if step == .details { go(.cart, at: now) } else if step == .payment { go(.details, at: now) }
        case "apply": startPromo(at: now)
        case "restart": if step == .done { restart(at: now) }
        case "dismissCountry": countryMenu = nil
        case "country":
            if step == .details {
                countryMenu =
                    countryMenu == nil
                    ? UIChoiceMenu(countries.map { UIChoice(title: $0, selected: $0 == details.country, value: $0) })
                    : nil
            }
        default:
            if action.hasPrefix("country."), let index = Int(action.dropFirst(8)), var menu = countryMenu,
                menu.canChoose(index)
            {
                details.country = menu.choices[index].value
                menu.highlight(index)
                countryMenu = nil
            } else if action.hasPrefix("qty."), let split = action.dropFirst(4).lastIndex(of: ".") {
                let rest = action.dropFirst(4)
                let id = String(rest[..<split])
                let delta = rest[rest.index(after: split)...]
                if let item = items.first(where: { $0.id == id }) {
                    setQuantity(id, quantity: item.qty + (delta == "plus" ? 1 : -1), at: now)
                }
            }
        }
    }
    public mutating func key(_ key: String, focused: String? = nil, at now: Double) -> Bool {
        guard accepts(now), mounted else { return false }
        if let focused, focused.hasPrefix("qty."),
            let item = items.first(where: { $0.id == String(focused.dropFirst(4)) })
        {
            let quantity: Int
            switch key {
            case .arrowUp, .arrowRight: quantity = item.qty + 1
            case .arrowDown, .arrowLeft: quantity = item.qty - 1
            case .home: quantity = 1
            case .end: quantity = 20
            default: return false
            }
            setQuantity(item.id, quantity: quantity, at: now)
            return true
        }
        guard var menu = countryMenu else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        switch key {
        case .escape:
            countryMenu = nil
            return true
        case .arrowDown: menu.move(1)
        case .arrowUp: menu.move(-1)
        case .home: menu.jump(toLast: false)
        case .end: menu.jump(toLast: true)
        case .enter, .space:
            if let index = menu.highlighted { activate("country.\(index)", at: now) }
            return true
        default: return false
        }
        countryMenu = menu
        return true
    }
    mutating func startPromo(at now: Double) {
        guard promoEnabled, !checking, step != .done else { return }
        let captured = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !captured.isEmpty else {
            promoMessage = Message(ok: false, text: "Enter a promo code")
            shake("promo", at: now)
            layout = nil
            return
        }
        checking = true
        requestSerial &+= 1
        promoRequest = (requestSerial, captured)
        effects.append(.validatePromo(id: requestSerial, code: captured))
    }
    public mutating func resolvePromo(id: UInt64, outcome: PromoOutcome, at now: Double) {
        guard accepts(now), mounted, let request = promoRequest, request.id == id else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        checking = false
        promoRequest = nil
        switch outcome {
        case .valid(let proposed) where proposed > 0:
            let rate = min(1, proposed)
            promo = Promo(code: request.code, rate: rate)
            let text = (promoPercentFormatter.string(from: NSNumber(value: rate)) ?? "") + " off applied"
            promoMessage = Message(ok: true, text: text)
            promoMotion.retarget(1, at: now, duration: 0.25, curve: .soft, snap: !visible || reducedMotion)
            recalculate(at: now)
        case .failure(let message):
            promoMessage = Message(ok: false, text: message.isEmpty ? "Couldn’t check that code. Try again." : message)
            shake("promo", at: now)
        default:
            promoMessage = Message(ok: false, text: "That code isn’t valid")
            shake("promo", at: now)
        }
        messageMotion.reset(0)
        messageMotion.retarget(1, at: now, duration: 0.15, curve: .ease, snap: !visible || reducedMotion)
        layout = nil
    }
    mutating func startPayment(at now: Double) {
        guard !paying else { return }
        let d = Self.digits(card)
        let e = Self.digits(expiry)
        let month = Int(e.prefix(2)) ?? 0
        let year = 2000 + (Int(e.dropFirst(2)) ?? 0)
        let amex = Self.isAmex(d)
        paymentErrors = [:]
        if d.count < (amex ? 15 : 16) { paymentErrors["card"] = "Enter the full card number" }
        if e.count < 4 || month < 1 || month > 12 {
            paymentErrors["expiry"] = "Use MM / YY"
        } else if year < currentYear || (year == currentYear && month < currentMonth) {
            paymentErrors["expiry"] = "This card has expired"
        }
        if cvc.count < (amex ? 4 : 3) { paymentErrors["cvc"] = amex ? "4 digits on the front" : "3 digits on the back" }
        if let first = ["card", "expiry", "cvc"].first(where: { paymentErrors[$0] != nil }) {
            shake(first, at: now, focus: true)
            layout = nil
            return
        }
        let order = UICheckoutOrder(items: items, details: details, total: total, promo: promo?.code)
        paying = true
        paymentFailure = nil
        requestSerial &+= 1
        paymentRequest = (requestSerial, order)
        effects.append(
            .pay(
                id: requestSerial, order: order,
                card: UICheckoutCard(number: d, expMonth: month, expYear: year, cvc: cvc, brand: brand)))
        layout = nil
    }
    public mutating func resolvePayment(id: UInt64, outcome: PaymentOutcome, at now: Double) {
        guard accepts(now), mounted, let request = paymentRequest, request.id == id else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        paying = false
        paymentRequest = nil
        switch outcome {
        case .success:
            go(.done, at: now)
            effects.append(.completed(request.order))
        case .failure(let message):
            paymentFailure =
                message.isEmpty ? "The payment didn’t go through. Check the card details and try again." : message
            layout = nil
        }
    }
    mutating func restart(at now: Double) {
        items = initialItems
        details = blankDetails
        promo = nil
        code = ""
        promoMessage = nil
        card = ""
        expiry = ""
        cvc = ""
        paymentErrors = [:]
        paymentFailure = nil
        emailError = false
        promoRequest = nil
        paymentRequest = nil
        checking = false
        paying = false
        confettiAt = nil
        confettiBegan = nil
        promoMotion.reset(0)
        brandMotion.reset(1)
        recalculate(at: now)
        go(.cart, at: now)
    }
    /// Selection is in UTF-16, matching native AppKit text clients. Marked text is
    /// left untouched until commit. ASCII digits match the JavaScript regex.
    public mutating func input(
        field: String, text: String, selection: NSRange, isComposing: Bool = false, at now: Double
    ) -> UIFormattedEdit {
        guard accepts(now), mounted, !(field == "promo" && step == .done) else {
            return UIFormattedEdit(text, selection: selection, accepted: false)
        }
        let valid = ["name", "email", "address", "vat", "card", "expiry", "cvc", "promo"].contains(field)
        guard valid else { return UIFormattedEdit(text, selection: selection, accepted: false) }
        guard !isComposing else { return UIFormattedEdit(text, selection: selection) }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let clamped = UIEditingText.range(selection, in: text)
        let oldBrand = brand
        let result: String
        switch field {
        case "card":
            result = Self.formatCard(text)
            card = result
            paymentErrors["card"] = nil
            paymentFailure = nil
        case "expiry":
            result = text.count < expiry.count && expiry.hasSuffix(" / ") ? text : Self.formatExpiry(text)
            expiry = result
            paymentErrors["expiry"] = nil
        case "cvc":
            result = String(Self.digits(text).prefix(4))
            cvc = result
            paymentErrors["cvc"] = nil
        case "name":
            result = text
            details.name = text
        case "email":
            result = text
            details.email = text
            emailError = false
        case "address":
            result = text
            details.address = text
        case "vat":
            result = text
            details.vat = text
        default:
            result = text
            code = text
            if promoMessage?.ok == false { promoMessage = nil }
        }
        if oldBrand != brand {
            previousBrand = oldBrand
            brandAt = visible && !reducedMotion ? now : nil
            brandMotion.reset(0)
            brandMotion.retarget(1, at: now, duration: 0.3, curve: .pop, snap: !visible || reducedMotion)
        }
        layout = nil
        guard result != text, ["card", "expiry", "cvc"].contains(field) else {
            return UIFormattedEdit(result, selection: UIEditingText.range(clamped, in: result))
        }
        let left = Self.digits(UIEditingText.prefix(text, at: clamped.location)).count
        let right = Self.digits(UIEditingText.prefix(text, at: clamped.location + clamped.length)).count
        let start = UIEditingText.afterDigits(left, in: result)
        let end = UIEditingText.afterDigits(right, in: result)
        return UIFormattedEdit(result, selection: NSRange(location: start, length: max(0, end - start)))
    }
    mutating func bumpLayoutRevision() { layoutRevision += 1 }
    public mutating func scrollCountry(pixels: Double, at now: Double) {
        guard accepts(now), mounted, pixels.isFinite, countryMenu != nil else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        countryMenu?.scroll(pixels: pixels)
    }
    public mutating func takeEffects() -> [Effect] {
        let result = effects
        effects = []
        return result
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now), mounted else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        if snap {
            displayedStep = step
            exitAt = nil
            enterAt = nil
            shakeAt = nil
            stepPulseAt = nil
            confettiBegan = nil
            confettiAt = nil
        } else if let at = exitAt, now >= at + 0.14 {
            displayedStep = step
            exitAt = nil
            enterAt = at + 0.14
            layout = nil
        }
        if let at = enterAt, now >= at + 0.35 { enterAt = nil }
        if let at = shakeAt, now >= at + 0.35 { shakeAt = nil }
        if let at = confettiAt, now >= at {
            confettiAt = nil
            if !snap && now < at + UIConfetti.duration {
                confettiBegan = at
                confettiSeed &+= 1
            }
        }
        if let at = confettiBegan, now >= at + UIConfetti.duration { confettiBegan = nil }
        if let at = stepPulseAt, now >= at + 0.8 { stepPulseAt = nil }
        if snap || brandAt.map({ now >= $0 + 0.1 }) == true {
            previousBrand = nil
            brandAt = nil
        }
        stepMotion.advance(at: now, snap: snap)
        promoMotion.advance(at: now, snap: snap)
        brandMotion.advance(at: now, snap: snap)
        messageMotion.advance(at: now, snap: snap)
        successMotion.advance(at: now, snap: snap)
        subtotalNumber.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        discountNumber.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        taxNumber.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        totalNumber.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        payNumber.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        for id in Array(rowNumbers.keys) {
            rowNumbers[id]?.advance(at: now, visible: visible, reducedMotion: reducedMotion)
            quantityNumbers[id]?.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        }
    }
}
