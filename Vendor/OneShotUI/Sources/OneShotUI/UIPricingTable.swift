import Foundation

/// The source block's original plan payload. Choosing a plan returns this value unchanged.
public struct UIPricingPlan: Sendable, Equatable {
    public var name, blurb: String
    public var monthly: Double
    public var features: [String]
    public var missing: [String]
    public var featured: Bool
    public var cta: String?
    public init(
        name: String, blurb: String, monthly: Double, features: [String], missing: [String] = [],
        featured: Bool = false, cta: String? = nil
    ) {
        self.name = name
        self.blurb = blurb
        self.monthly = monthly
        self.features = features
        self.missing = missing
        self.featured = featured
        self.cta = cta
    }
    public var buttonTitle: String { cta ?? (monthly == 0 ? "Get started" : "Start free trial") }
}
public struct UIPricingChoice: Sendable, Equatable {
    public let plan: UIPricingPlan, yearly: Bool
    public init(plan: UIPricingPlan, yearly: Bool) {
        self.plan = plan
        self.yearly = yearly
    }
}

/// Native copy-in PricingTable. Currency and both periods are formatted only when
/// data changes; text wrapping and geometry are cached independently of the clock.
public struct UIPricingTable: Sendable {
    public struct Price: Sendable, Equatable {
        public let value: Double, text, billing: String
    }
    public struct FeatureLayout: Sendable {
        public let text: String, included: Bool, lines: [String], rect: Rect
    }
    public struct CardLayout: Sendable {
        public let index: Int, bounds, title, blurb, price, billing, button, badge: Rect
        public let titleLines, blurbLines, billingLines: [String]
        public let buttonTitle, buttonLabel, buttonHelp, accessibilityLabel: String
        public let features: [FeatureLayout]
    }
    public struct Layout: Sendable {
        public let bounds, toggle, monthly, yearly, yearlyLabel, hint: Rect
        public let fontSize: Double
        public let columns: Int, cards: [CardLayout]
    }
    public private(set) var plans: [UIPricingPlan], currency: String, yearlyDiscount: Double
    public private(set) var yearly = false
    private(set) var displayedYearly = false, visible = false, reducedMotion = false, lastTime = 0.0
    private(set) var layoutRevision = 0, formatRevision = 0
    private(set) var monthlyPrices: [Price] = [], yearlyPrices: [Price] = []
    private(set) var discountHint = ""
    private(set) var numbers: [UIAnimatedNumber] = []
    private var layouts: [Bool: Layout] = [:], preparedWidth = -1.0, preparedCoarse = false
    private var hoverValues: [PricingHover] = []
    private var periodNavigation = UITabNavigation(ids: ["monthly", "yearly"], selectedID: "monthly")
    public var periodIndicator: Rect? { periodNavigation.indicatorRect }
    private var labelExitAt: Double?, labelEnterAt: Double?, labelFromOpacity = 1.0, labelFromY = 0.0
    public init(plans: [UIPricingPlan], currency: String = "EUR", yearlyDiscount: Double = 0.2) {
        self.plans = plans
        self.currency = currency
        self.yearlyDiscount = yearlyDiscount.isFinite ? yearlyDiscount : 0.2
        refreshPrices(at: 0)
    }
    /// JavaScript Math.round rounds exact negative halves toward positive infinity.
    public static func sourceRound(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let lower = floor(value)
        let rounded = value - lower < 0.5 ? lower : lower + 1
        return rounded == 0 && value < 0 ? -0.0 : rounded
    }
    public func price(for index: Int, yearly: Bool) -> Price? {
        let values = yearly ? yearlyPrices : monthlyPrices
        return values.indices.contains(index) ? values[index] : nil
    }
    private mutating func refreshPrices(at now: Double) {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.roundingMode = .halfUp
        func money(_ n: Double, whole: Bool) -> String {
            formatter.minimumFractionDigits = whole ? 0 : 2
            formatter.maximumFractionDigits = whole ? 0 : 2
            return formatter.string(from: NSNumber(value: n.isFinite ? n : 0)) ?? ""
        }
        func totalMoney(_ n: Double) -> String { money(n, whole: n.rounded(.towardZero) == n) }
        monthlyPrices = plans.map { p in
            let n = p.monthly.isFinite ? p.monthly : 0
            return Price(
                value: n, text: money(n, whole: true), billing: p.monthly == 0 ? "Free forever" : "Billed monthly")
        }
        yearlyPrices = plans.map { p in
            let n = p.monthly.isFinite ? p.monthly : 0
            let price = Self.sourceRound(n * (1 - yearlyDiscount))
            return Price(
                value: price, text: money(price, whole: true),
                billing: p.monthly == 0
                    ? "Free forever" : "\(totalMoney(price*12)) billed yearly · save \(totalMoney((n-price)*12))")
        }
        let percent = NumberFormatter()
        percent.locale = Locale(identifier: "en_GB")
        percent.numberStyle = .percent
        percent.maximumFractionDigits = 0
        percent.minimumFractionDigits = 0
        discountHint = percent.string(from: NSNumber(value: -yearlyDiscount)) ?? ""
        let prices = yearly ? yearlyPrices : monthlyPrices
        if numbers.count != plans.count {
            numbers = prices.map { UIAnimatedNumber($0.text) }
        } else {
            for i in numbers.indices { numbers[i].setText(prices[i].text, at: now) }
        }
        for i in numbers.indices {
            numbers[i].advance(at: now, visible: visible, reducedMotion: reducedMotion)
            numbers[i].prepare(fontSize: 28, mono: false, style: TextStyle(bold: true))
        }
        hoverValues = plans.map { _ in PricingHover() }
        layouts = [:]
        formatRevision += 1
    }
    /// Replacing data is explicit; original payloads remain available to the host callback.
    public mutating func setPlans(
        _ plans: [UIPricingPlan], currency: String? = nil, yearlyDiscount: Double? = nil, at now: Double
    ) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let nextCurrency = currency ?? self.currency
        let nextDiscount = yearlyDiscount.flatMap { $0.isFinite ? $0 : nil } ?? self.yearlyDiscount
        guard plans != self.plans || nextCurrency != self.currency || nextDiscount != self.yearlyDiscount else {
            return
        }
        self.plans = plans
        self.currency = nextCurrency
        self.yearlyDiscount = nextDiscount
        displayedYearly = yearly
        labelExitAt = nil
        labelEnterAt = nil
        refreshPrices(at: now)
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (numbers.contains { $0.isAnimating } || hoverValues.contains { $0.isAnimating }
                || periodNavigation.isAnimating || labelExitAt != nil || labelEnterAt != nil)
    }
    public var nextDeadline: Double? {
        guard visible, !reducedMotion else { return nil }
        return
            (numbers.compactMap(\.nextDeadline)
            + [labelExitAt.map { $0 + 0.15 }, labelEnterAt.map { $0 + 0.15 }].compactMap { $0 }).filter {
                $0 > lastTime
            }.min()
    }
    public var billingOpacity: Double {
        if let at = labelExitAt {
            return labelFromOpacity * (1 - UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.15))
        }
        if let at = labelEnterAt {
            return labelFromOpacity + (1 - labelFromOpacity) * UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.15)
        }
        return 1
    }
    public var billingY: Double {
        if let at = labelExitAt {
            return labelFromY + (-3 - labelFromY) * UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.15)
        }
        if let at = labelEnterAt { return labelFromY * (1 - UIFeedbackCurve.easeInOut.value((lastTime - at) / 0.15)) }
        return 0
    }
    public var isBillingExiting: Bool { labelExitAt != nil }
    public func hoverOffset(for index: Int) -> Double {
        hoverValues.indices.contains(index) ? hoverValues[index].value : 0
    }
    @discardableResult public mutating func setYearly(_ value: Bool, at now: Double) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        guard value != yearly else { return false }
        yearly = value
        _ = periodNavigation.setValue(value ? "yearly" : "monthly", at: now)
        let values = value ? yearlyPrices : monthlyPrices
        for i in numbers.indices {
            numbers[i].setText(values[i].text, at: now)
            numbers[i].advance(at: now, visible: visible, reducedMotion: reducedMotion)
            numbers[i].prepare(fontSize: 28, mono: false, style: TextStyle(bold: true))
        }
        if !visible || reducedMotion {
            displayedYearly = value
            labelExitAt = nil
            labelEnterAt = nil
        } else if displayedYearly == value {
            labelFromOpacity = billingOpacity
            labelFromY = billingY
            labelExitAt = nil
            labelEnterAt = now
        } else if labelExitAt == nil {
            labelFromOpacity = billingOpacity
            labelFromY = billingY
            labelEnterAt = nil
            labelExitAt = now
        }
        return true
    }
    @discardableResult public mutating func activatePlan(at index: Int, at now: Double) -> UIPricingChoice? {
        guard accepts(now), plans.indices.contains(index) else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        return UIPricingChoice(plan: plans[index], yearly: yearly)
    }
    public mutating func hover(plan index: Int?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        for i in hoverValues.indices {
            hoverValues[i].retarget(index == i ? -3 : 0, at: now, snap: !visible || reducedMotion)
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        periodNavigation.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if snap {
            displayedYearly = yearly
            labelExitAt = nil
            labelEnterAt = nil
        } else if let at = labelExitAt, now >= at + 0.15 {
            displayedYearly = yearly
            labelExitAt = nil
            labelFromOpacity = 0
            labelFromY = 3
            labelEnterAt = at + 0.15
        }
        if let at = labelEnterAt, now >= at + 0.15 { labelEnterAt = nil }
        for i in numbers.indices { numbers[i].advance(at: now, visible: visible, reducedMotion: reducedMotion) }
        for i in hoverValues.indices { hoverValues[i].advance(at: now, snap: snap) }
    }
    /// Both period layouts are prepared once per width/coarse/data change. No clocks
    /// or availability are touched by measurement; scroll translation is draw-only.
    public mutating func prepare(width: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0 else { return }
        guard layouts.isEmpty || width != preparedWidth || coarse != preparedCoarse else { return }
        preparedWidth = width
        preparedCoarse = coarse
        layouts[false] = makeLayout(width: width, coarse: coarse, yearly: false)
        layouts[true] = makeLayout(width: width, coarse: coarse, yearly: true)
        layoutRevision += 1
        if let g = layouts[false] {
            periodNavigation.prepare(frames: [g.monthly, g.yearly], viewportLength: width, at: lastTime)
        }
    }
    public var contentHeight: Double { layouts[displayedYearly]?.bounds.height ?? 0 }
    public func geometry(in bounds: Rect) -> Layout? {
        guard let layout = layouts[displayedYearly], bounds.width == preparedWidth else { return nil }
        return layout
    }
    private func makeLayout(width: Double, coarse: Bool, yearly: Bool) -> Layout {
        let fontSize = coarse ? 11.0 : 13.0
        let hintWidth = UIFeedbackText.width(discountHint, size: 11) + 12
        let monthlyWidth = UIFeedbackText.width("Monthly", size: fontSize) + 24
        let yearlyWidth = UIFeedbackText.width("Yearly", size: fontSize) + 24 + 6 + hintWidth
        let toggleWidth = min(width, monthlyWidth + yearlyWidth + 8)
        let toggleHeight = coarse ? 48.0 : 36.0
        let toggle = Rect((width - toggleWidth) / 2, 0, toggleWidth, toggleHeight)
        let scale = max(0, toggle.width - 8) / (monthlyWidth + yearlyWidth)
        let monthly = Rect(toggle.x + 4, 4, monthlyWidth * scale, toggle.height - 8)
        let annual = Rect(monthly.x + monthly.width, 4, yearlyWidth * scale, monthly.height)
        let labelWidth = UIFeedbackText.width("Yearly", size: fontSize)
        let groupWidth = labelWidth + 6 + hintWidth
        let yearlyLabel = Rect(annual.x + (annual.width - groupWidth) / 2, annual.y, labelWidth, annual.height)
        let hint = Rect(yearlyLabel.x + labelWidth + 6, annual.y + (annual.height - 18) / 2, hintWidth, 18)
        let columns =
            plans.isEmpty
            ? 0 : min(plans.count, max(1, Int(min(Double(max(1, plans.count)), floor((width + 12) / 232)))))
        let columnWidth = columns > 0 ? max(220, (width - Double(columns - 1) * 12) / Double(columns)) : 0
        let prices = yearly ? yearlyPrices : monthlyPrices
        let buttonHeight = coarse ? 40.0 : 36.0
        struct Content {
            let title, blurb, billing: [String], features: [[String]]
            let height, titleHeight, blurbHeight, billingHeight: Double
        }
        let content: [Content] = plans.enumerated().map { i, p in
            let inner = max(1, columnWidth - 40)
            let title = UIFeedbackText.lines(p.name, width: inner, size: 14, bold: true)
            let blurb = UIFeedbackText.lines(p.blurb, width: inner, size: 13)
            let billing = UIFeedbackText.lines(prices[i].billing, width: inner, size: 12)
            let features = (p.features + p.missing).map {
                UIFeedbackText.lines($0, width: max(1, inner - 22), size: 13)
            }
            let titleHeight = max(20, Double(title.count) * 20)
            let blurbHeight = max(38, Double(blurb.count) * 19.5)
            let billingHeight = max(18, Double(billing.count) * 16)
            let featureHeight =
                features.reduce(0) { $0 + Double(max(1, $1.count)) * 19.5 } + Double(max(0, features.count - 1)) * 8
            return Content(
                title: title, blurb: blurb, billing: billing, features: features,
                height: 40 + titleHeight + 2 + blurbHeight + 12 + 28 + billingHeight + 12 + buttonHeight + 12
                    + featureHeight, titleHeight: titleHeight, blurbHeight: blurbHeight, billingHeight: billingHeight)
        }
        var cards: [CardLayout] = []
        var y = toggleHeight + 16
        if columns > 0 {
            for start in stride(from: 0, to: plans.count, by: columns) {
                let end = min(plans.count, start + columns)
                let rowHeight = content[start..<end].map(\.height).max() ?? 0
                for i in start..<end {
                    let c = content[i]
                    let p = plans[i]
                    let x = Double(i - start) * (columnWidth + 12)
                    let inner = max(0, columnWidth - 40)
                    let title = Rect(x + 20, y + 20, inner, c.titleHeight)
                    let blurb = Rect(x + 20, title.y + title.height + 2, inner, c.blurbHeight)
                    let price = Rect(x + 20, blurb.y + blurb.height + 12, inner, 28)
                    let billing = Rect(x + 20, price.y + 28, inner, c.billingHeight)
                    let button = Rect(x + 20, billing.y + billing.height + 12, inner, buttonHeight)
                    var featureY = button.y + button.height + 12
                    var features: [FeatureLayout] = []
                    for (j, text) in (p.features + p.missing).enumerated() {
                        let lines = c.features[j]
                        let height = Double(max(1, lines.count)) * 19.5
                        features.append(
                            FeatureLayout(
                                text: text, included: j < p.features.count, lines: lines,
                                rect: Rect(x + 42, featureY, max(0, inner - 22), height)))
                        featureY += height + 8
                    }
                    let missingDescription =
                        p.missing.isEmpty ? "" : ". Not included: " + p.missing.joined(separator: ". Not included: ")
                    let featureDescription = p.features.joined(separator: ". ") + missingDescription
                    let help = prices[i].text + " per month. " + prices[i].billing
                    let label =
                        p.name + (p.featured ? ", Most popular" : "") + ". " + p.blurb + ". " + help + ". "
                        + featureDescription
                    cards.append(
                        CardLayout(
                            index: i, bounds: Rect(x, y, columnWidth, rowHeight), title: title, blurb: blurb,
                            price: price, billing: billing, button: button,
                            badge: Rect(
                                x + 20, y - 10, min(inner, UIFeedbackText.width("Most popular", size: 12) + 16), 20),
                            titleLines: c.title, blurbLines: c.blurb, billingLines: c.billing,
                            buttonTitle: p.buttonTitle, buttonLabel: p.buttonTitle + ", " + p.name, buttonHelp: help,
                            accessibilityLabel: label, features: features))
                }
                y += rowHeight + 12
            }
        }
        return Layout(
            bounds: Rect(0, 0, width, plans.isEmpty ? toggleHeight : max(toggleHeight, y - 12)), toggle: toggle,
            monthly: monthly, yearly: annual, yearlyLabel: yearlyLabel, hint: hint, fontSize: fontSize,
            columns: columns, cards: cards)
    }
}

/// A cached finite source spring(bounce:0.3,duration:0.3) for the −3px card hover.
private struct PricingHover: Sendable {
    var value = 0.0, target = 0.0, from = 0.0, began: Double?
    var isAnimating: Bool { began != nil }
    static let curve = UISpringCurve(0.3)
    mutating func retarget(_ value: Double, at now: Double, snap: Bool) {
        advance(at: now, snap: snap)
        guard value != target else { return }
        from = self.value
        target = value
        began = now
        if snap {
            self.value = value
            began = nil
        }
    }
    mutating func advance(at now: Double, snap: Bool) {
        guard let at = began else { return }
        let progress = (now - at) / 0.3
        if snap || progress >= 1 {
            value = target
            began = nil
            return
        }
        value = from + (target - from) * Self.curve.value(progress)
    }
}
