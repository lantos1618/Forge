import Foundation

/// Native choropleth with source country identity, measured labels and explicit
/// clocks. Construct/prepare outside draw; immutable geometry is shared by copies.
public struct UIWorldMap: Sendable {
    public struct Country: Sendable {
        /// The exact authored ISO value, including empty or duplicate values.
        public let id, name, path: String, geometry: UIGeographyPath
        /// Stable UI identity assigned by WorldData independently of raw ISO.
        public fileprivate(set) var interactionID: String
        public init(id: String, name: String, path: String) {
            self.id = id
            self.name = name
            self.path = path
            interactionID = id.isEmpty ? name : id
            geometry = UIGeographyPath(svg: path)
        }
    }
    public struct WorldData: Sendable {
        public let width, height: Double, countries: [Country]
        public init(width: Double, height: Double, countries: [Country]) {
            self.width = width.isFinite && width > 0 ? width : 600
            self.height = height.isFinite && height > 0 ? height : 263
            let counts = Dictionary(countries.map { ($0.id, 1) }, uniquingKeysWith: +)
            // Reserve every unique authored ISO before assigning fallbacks so
            // a country name cannot shadow a later country's explicit ID.
            var assigned = Set(counts.filter { !$0.key.isEmpty && $0.value == 1 }.keys)
            self.countries = countries.map { country in
                var entry = country
                if !country.id.isEmpty, counts[country.id] == 1 {
                    entry.interactionID = country.id
                    return entry
                }
                let base = country.name.isEmpty ? "country" : country.name
                var identity = base
                var suffix = 1
                while assigned.contains(identity) {
                    identity = base + "#\(suffix)"
                    suffix += 1
                }
                assigned.insert(identity)
                entry.interactionID = identity
                return entry
            }
        }
    }
    public struct Hub: Sendable, Equatable {
        public let name: String, x, y: Double
        public init(_ name: String, _ x: Double, _ y: Double) {
            self.name = name
            self.x = x
            self.y = y
        }
    }
    public enum Format: Sendable, Equatable {
        case number(multiplier: Double = 1, suffix: String = "")
        case compact(multiplier: Double = 1, suffix: String = "")
        case currencyCompact(multiplier: Double = 1, symbol: String = "€")
        case percent
        private static let compactOne: FloatingPointFormatStyle<Double> = .number.locale(Locale(identifier: "en_GB"))
            .notation(.compactName).precision(.fractionLength(0...1)).rounded(rule: .toNearestOrAwayFromZero)
        private static let compactZero: FloatingPointFormatStyle<Double> = .number.locale(Locale(identifier: "en_GB"))
            .notation(.compactName).precision(.fractionLength(0...0)).rounded(rule: .toNearestOrAwayFromZero)
        public func string(_ value: Double) -> String {
            guard value.isFinite else { return UIStrings.Status.noData }
            func number(_ n: Double, _ digits: Int = 3) -> String {
                let f = NumberFormatter()
                f.locale = Locale(identifier: "en_GB")
                f.numberStyle = .decimal
                f.roundingMode = .halfUp
                f.maximumFractionDigits = digits
                return f.string(from: NSNumber(value: n)) ?? "0"
            }
            func compact(_ n: Double, _ digits: Int = 1) -> String {
                n.formatted(digits == 0 ? Self.compactZero : Self.compactOne)
            }
            switch self {
            case .number(let m, let suffix): return number(value * m) + suffix
            case .compact(let m, let suffix): return compact(value * m) + suffix
            case .currencyCompact(let m, let symbol):
                let n = value * m
                return (n < 0 ? "-" : "") + symbol + compact(abs(n), 0)
            case .percent: return (value > 0 ? "+" : "") + number(value, 0) + "%"
            }
        }
    }
    public struct Metric: Sendable, Equatable {
        public let key, label: String, format: Format, short: Format?
        public init(_ key: String, _ label: String, format: Format = .number(), short: Format? = nil) {
            self.key = key
            self.label = label
            self.format = format
            self.short = short
        }
    }
    public struct Ranked: Sendable, Equatable { public let country, name, valueText: String, value, fraction: Double }
    public enum Control: Sendable, Equatable {
        case metric(String)
        case country(String)
        case row(String)
        case hub(Int)
    }
    public enum Effect: Sendable, Equatable { case focus(String) }
    public enum Key: Sendable { case left, right, up, down, home, end, enter, space, escape }
    public struct Layout: Sendable {
        public let bounds, controls, map, legend, list: Rect, metrics, rows: [Rect]
        public let stacked: Bool, scale: Double
    }
    struct Prepared: Sendable {
        var width, viewportWidth, controlHeight, rowHeight, height, mapWidth, mapHeight, listHeight, legendHeight,
            headerHeight, maximumValue: Double
        var stacked, coarse: Bool
        var metricWidths: [Double], ranked: [Ranked], tooltips: [String: String], rowTexts: [String],
            rowValueWidths: [Double], headerLines: [String], tooltipWidths: [String: Double]
    }
    public let world: WorldData, data: [String: [String: Double]], metrics: [Metric], hubs: [Hub],
        names: [String: String], top: Int
    public private(set) var metric: String
    private(set) var hoveredCountry: String?, hoveredCountryIdentity: String?, spotlightCountry: String?,
        tooltip: Control?, lastTime = 0.0, visible = false, reducedMotion = false, hasRevealed = false
    private(set) var geometryRevision = 0, metricRevision = 0, pulseTime = 0.0
    var effects: [Effect] = []
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    var prepared: Prepared?, entranceAt: Double?, barsAt: Double?, fills: [UIFeedbackValue], spot: [UIFeedbackValue],
        tooltipPoint = UIChartVertex(0, 0), tooltipTouch = false, tooltipMotion = UIFeedbackValue(0),
        lastTooltip: Control?
    public init(
        data: [String: [String: Double]], metrics: [Metric], hubs: [Hub] = [], names: [String: String] = [:],
        top: Int = 8, map: WorldData? = nil
    ) {
        let chosenWorld = map ?? UIGeographyData.world
        world = chosenWorld
        self.data = data.mapValues { $0.filter { $0.value.isFinite } }
        var keys = Set<String>()
        self.metrics = metrics.filter { keys.insert($0.key).inserted }
        self.hubs = hubs.filter { $0.x.isFinite && $0.y.isFinite }
        self.names = names
        self.top = max(0, top)
        metric = self.metrics.first?.key ?? ""
        let chosenMetric = self.metrics.first?.key ?? ""
        let maximum = Self.maximum(data, chosenMetric)
        fills = chosenWorld.countries.map { country in
            UIFeedbackValue(Self.band(data[country.name]?[chosenMetric], maxValue: maximum))
        }
        spot = chosenWorld.countries.map { _ in UIFeedbackValue(1) }
    }
    static func maximum(_ data: [String: [String: Double]], _ key: String) -> Double {
        max(1, data.values.compactMap { $0[key] }.filter(\.isFinite).max() ?? 1)
    }
    public static func band(_ value: Double?, maxValue: Double) -> Double {
        guard let value, value.isFinite else { return 0 }
        let t = value / max(1, maxValue)
        return t < 0.1 ? 0.12 : t < 0.25 ? 0.28 : t < 0.45 ? 0.46 : t < 0.7 ? 0.66 : 0.88
    }
    public var currentMetric: Metric { metrics.first { $0.key == metric } ?? .init("", "Value") }
    public var ranked: [Ranked] { prepared?.ranked ?? [] }
    public var contentSize: (width: Double, height: Double) { (prepared?.width ?? 0, prepared?.height ?? 0) }
    public var nextDeadline: Double? { nil }
    public var preferredFrameInterval: Double { prepared?.coarse == true ? 1.0 / 30 : 1.0 / 60 }
    public var isAnimating: Bool {
        visible
            && ((!reducedMotion && !hubs.isEmpty) || entranceAt != nil || barsAt != nil
                || fills.contains(where: \.isAnimating) || spot.contains(where: \.isAnimating)
                || tooltipMotion.isAnimating)
    }
    func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false, inView: Bool? = nil) {
        guard accepts(now) else { return }
        let dt = self.visible && visible ? max(0, now - lastTime) : 0
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if visible, inView ?? visible, !hasRevealed {
            hasRevealed = true
            entranceAt = reducedMotion ? nil : now
            barsAt = reducedMotion ? nil : now
        }
        if visible && !reducedMotion { pulseTime += dt }
        if !visible || reducedMotion {
            entranceAt = nil
            barsAt = nil
        }
        if let start = entranceAt, now - start >= 1.2 { entranceAt = nil }
        if let start = barsAt, now - start >= 0.6 + Double(max(0, min(top, data.count) - 1)) * 0.04 { barsAt = nil }
        for i in fills.indices {
            fills[i].advance(at: now, snap: !visible || reducedMotion)
            spot[i].advance(at: now, snap: !visible || reducedMotion)
        }
        tooltipMotion.advance(at: now, snap: !visible)
        if !visible {
            tooltip = nil
            lastTooltip = nil
            tooltipMotion.reset(0)
            hoveredCountry = nil
            hoveredCountryIdentity = nil
        }
    }
    @discardableResult public mutating func selectMetric(_ key: String, at now: Double) -> Bool {
        guard accepts(now), metrics.contains(where: { $0.key == key }), key != metric else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        metric = key
        let maxValue = Self.maximum(data, key)
        for i in world.countries.indices {
            fills[i].retarget(
                Self.band(data[world.countries[i].name]?[key], maxValue: maxValue), at: now, duration: 0.35,
                curve: .ease, snap: !visible || reducedMotion)
        }
        barsAt = visible && !reducedMotion ? now : nil
        metricRevision += 1
        let width = prepared?.width
        let vw = prepared?.viewportWidth
        let coarse = prepared?.coarse ?? false
        prepared = nil
        if let width { prepare(width: width, viewportWidth: vw, coarse: coarse) }
        return true
    }
    public func id(for control: Control, id: String = "worldmap") -> String {
        switch control {
        case .metric(let k): return id + ".metric." + k
        case .country(let n): return id + ".country." + n
        case .row(let n): return id + ".row." + n
        case .hub(let i): return id + ".hub.\(i)"
        }
    }
    public func control(for value: String, id: String = "worldmap") -> Control? {
        for m in metrics where value == id + ".metric." + m.key { return .metric(m.key) }
        for c in world.countries {
            if value == id + ".country." + c.interactionID { return .country(c.interactionID) }
            if value == id + ".row." + c.interactionID { return .row(c.interactionID) }
        }
        if value.hasPrefix(id + ".hub."), let n = Int(value.dropFirst((id + ".hub.").count)), hubs.indices.contains(n) {
            return .hub(n)
        }
        return nil
    }
    public func countryID(at point: UIChartVertex, in bounds: Rect) -> String? {
        guard point.x.isFinite, point.y.isFinite, let g = layout(in: bounds), g.map.contains(point.x, point.y),
            g.scale > 0
        else { return nil }
        let local = UIChartVertex((point.x - g.map.x) / g.scale, (point.y - g.map.y) / g.scale)
        return world.countries.reversed().first { $0.geometry.contains(local) }?.interactionID
    }
    public func hubIndex(at point: UIChartVertex, in bounds: Rect) -> Int? {
        guard let g = layout(in: bounds), g.scale > 0 else { return nil }
        return hubs.indices.reversed().first {
            hypot(point.x - g.map.x - hubs[$0].x * g.scale, point.y - g.map.y - hubs[$0].y * g.scale) <= 7 * g.scale
        }
    }
    public mutating func hover(_ control: Control?, point: UIChartVertex? = nil, touch: Bool = false, at now: Double) {
        guard accepts(now), point == nil || (point!.x.isFinite && point!.y.isFinite) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        if let point {
            tooltipPoint = point
            tooltipTouch = touch
        }
        switch control {
        case .country(let id):
            let country = world.countries.first { $0.interactionID == id }
            hoveredCountry = country?.name
            hoveredCountryIdentity = country?.interactionID
            tooltip = country == nil ? nil : control
        case .hub(let i):
            hoveredCountry = nil
            hoveredCountryIdentity = nil
            tooltip = hubs.indices.contains(i) ? control : nil
        case .row(let id):
            setSpotlight(world.countries.first { $0.interactionID == id }?.name, at: now)
            tooltip = nil
            hoveredCountry = nil
            hoveredCountryIdentity = nil
        default:
            hoveredCountry = nil
            hoveredCountryIdentity = nil
            tooltip = nil
            setSpotlight(nil, at: now)
        }
        if let tooltip {
            lastTooltip = tooltip
            tooltipMotion.reset(1)
        } else {
            tooltipMotion.retarget(0, at: now, duration: 0.15, curve: .linear, snap: !visible)
        }
    }
    public mutating func focus(_ control: Control?, at now: Double) {
        guard accepts(now) else { return }
        hover(control, at: now)
    }
    private mutating func setSpotlight(_ country: String?, at now: Double) {
        guard spotlightCountry != country else { return }
        spotlightCountry = country
        for i in spot.indices {
            spot[i].retarget(
                country == nil || world.countries[i].name == country ? 1 : 0.35, at: now, duration: 0.4, curve: .ease,
                snap: !visible || reducedMotion)
        }
    }
    public mutating func hideTooltip(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
        tooltip = nil
        tooltipMotion.retarget(0, at: now, duration: 0.15, curve: .linear, snap: !visible)
    }
    public mutating func outside(at now: Double) {
        guard accepts(now) else { return }
        hover(nil, at: now)
    }
    @discardableResult public mutating func activate(
        _ value: String, id: String = "worldmap", at now: Double, touch: Bool = false
    ) -> Bool {
        guard accepts(now), let c = control(for: value, id: id) else { return false }
        switch c {
        case .metric, .row: hideTooltip(at: now)
        default: break
        }
        switch c {
        case .metric(let key): _ = selectMetric(key, at: now)
        case .row(let id):
            let n = world.countries.first { $0.interactionID == id }?.name
            advance(at: now, visible: visible, reducedMotion: reducedMotion, inView: false)
            setSpotlight(touch && spotlightCountry == n ? nil : n, at: now)
        default: hover(c, at: now)
        }
        return true
    }
    @discardableResult public mutating func key(
        _ key: Key, from value: String, id: String = "worldmap", at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), !modifiers.reservesNavigation else { return false }
        if key == .escape {
            outside(at: now)
            return true
        }
        if key == .enter || key == .space { return activate(value, id: id, at: now) }
        guard let control = control(for: value, id: id), case .metric(let current) = control,
            let i = metrics.firstIndex(where: { $0.key == current }), !metrics.isEmpty
        else { return false }
        let next: Int
        switch key {
        case .left, .up: next = (i + metrics.count - 1) % metrics.count
        case .right, .down: next = (i + 1) % metrics.count
        case .home: next = 0
        case .end: next = metrics.count - 1
        default: return false
        }
        _ = selectMetric(metrics[next].key, at: now)
        effects.append(.focus(self.id(for: .metric(metrics[next].key), id: id)))
        return true
    }
    public func opacity(country index: Int) -> Double {
        guard hasRevealed, world.countries.indices.contains(index) else { return 0 }
        let delay = world.countries[index].geometry.bounds.x + world.countries[index].geometry.bounds.width / 2
        let reveal =
            entranceAt.map { UIFeedbackCurve.ease.value((lastTime - $0 - delay / world.width * 0.8) / 0.4) } ?? 1
        return reveal * spot[index].value
    }
    public func barProgress(row: Int) -> Double {
        guard hasRevealed else { return 0 }
        guard let start = barsAt else { return 1 }
        return UIFeedbackCurve.easeOut.value((lastTime - start - Double(row) * 0.04) / 0.6)
    }
}

extension UIWorldMap {
    mutating func recordGeometryPreparation() { geometryRevision += 1 }
}
