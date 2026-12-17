import Foundation

/// Wall-clock fields used by pickers.tsx's zonedParts/zonedDate helpers.
/// Gregorian date validation is shared with UICalendarDate, not Calendar's
/// historical cutover policy. Time-zone rules come from the host OS IANA data.
public struct UIZonedParts: Sendable, Equatable, Codable {
    public let date: UICalendarDate
    public let hour, minute, second: Int
    public var year: Int { date.year }
    public var month: Int { date.month }
    public var day: Int { date.day }
    public init?(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) {
        guard let date = UICalendarDate(year: year, month: month, day: day) else { return nil }
        self.init(date: date, hour: hour, minute: minute, second: second)
    }
    public init?(date: UICalendarDate, hour: Int = 0, minute: Int = 0, second: Int = 0) {
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }
        self.date = date
        self.hour = hour
        self.minute = minute
        self.second = second
    }
    private enum CodingKeys: String, CodingKey { case date, hour, minute, second }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let date = try c.decode(UICalendarDate.self, forKey: .date)
        let hour = try c.decode(Int.self, forKey: .hour)
        let minute = try c.decode(Int.self, forKey: .minute)
        let second = try c.decode(Int.self, forKey: .second)
        guard let valid = Self(date: date, hour: hour, minute: minute, second: second) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid zoned wall clock"))
        }
        self = valid
    }
    public var segmentWall: UIDateSegments.Wall {
        .init(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    }
    public init?(_ wall: UIDateSegments.Wall) {
        self.init(
            year: wall.year, month: wall.month, day: wall.day, hour: wall.hour, minute: wall.minute, second: wall.second
        )
    }
}

/// Pure native transcription of OneShot UI0.13 pickers.tsx lines42–98.
/// Every instant is supplied by the caller. No default Date.now, I/O or UI.
public enum UIZonedClock {
    public struct ParsedISO: Sendable, Equatable {
        public let wall: UIZonedParts, timeWasPresent: Bool, instant: Date?
    }
    private static let epoch = UICalendarDate(year: 1970, month: 1, day: 1)!.ordinal
    private static let cache = Cache()
    private static let knownZoneIdentifiers = TimeZone.knownTimeZoneIdentifiers
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var zones: [String: TimeZone] = [:]
        var options: [String: [UIChoice]] = [:], order: [String] = []
    }
    public static func effectiveTimeZone(_ identifier: String) -> String {
        TimeZone(identifier: identifier) == nil ? "UTC" : identifier
    }
    public static func safeTimeZone(_ identifier: String) -> TimeZone {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if let zone = cache.zones[identifier] { return zone }
        let zone = TimeZone(identifier: identifier) ?? TimeZone(secondsFromGMT: 0)!
        // Bound arbitrary invalid consumer identifiers as well as valid zones.
        if cache.zones.count >= 1024 { cache.zones.removeAll(keepingCapacity: true) }
        cache.zones[identifier] = zone
        return zone
    }
    public static func zonedParts(at: Date, timeZone: String) -> UIZonedParts? {
        let seconds = floor(at.timeIntervalSince1970)
        guard seconds.isFinite, abs(seconds) < 1e12 else { return nil }
        let local = seconds + Double(safeTimeZone(timeZone).secondsFromGMT(for: at))
        let days = Int(floor(local / 86400))
        let clock = Int(local - Double(days) * 86400)
        guard let date = UICalendarDate(ordinal: days + epoch) else { return nil }
        return UIZonedParts(date: date, hour: clock / 3600, minute: clock % 3600 / 60, second: clock % 60)
    }
    /// Source rounds minute offsets; floor(x+.5) also matches JS for negative
    /// half-minute historical offsets. Parts retain actual historical seconds.
    public static func zoneOffset(_ timeZone: String, at: Date) -> Int {
        guard at.timeIntervalSince1970.isFinite, abs(at.timeIntervalSince1970) < 1e12 else { return 0 }
        return Int(floor(Double(safeTimeZone(timeZone).secondsFromGMT(for: at)) / 60 + 0.5))
    }
    private static func wallUTC(_ wall: UIZonedParts) -> Double {
        Double(wall.date.daysSinceUnixEpoch) * 86400 + Double(wall.hour * 3600 + wall.minute * 60 + wall.second)
    }
    /// Exact two-offset candidate algorithm: skipped times advance by the gap,
    /// repeated times choose the earliest valid candidate. Deliberately does
    /// not delegate this ambiguity policy to Foundation's calendar matching.
    public static func zonedDate(_ wall: UIZonedParts, timeZone: String) -> Date {
        let u: Double = wallUTC(wall)
        let before: Int = zoneOffset(timeZone, at: Date(timeIntervalSince1970: u - 86400))
        let after: Int = zoneOffset(timeZone, at: Date(timeIntervalSince1970: u + 86400))
        let offsets: Set<Int> = [before, after]
        var candidates: [Double] = []
        for offset in offsets {
            let candidate: Double = u - Double(offset) * 60
            let actual: Int = zoneOffset(timeZone, at: Date(timeIntervalSince1970: candidate))
            let expected: Int = Int(floor((u - candidate) / 60 + 0.5))
            if actual == expected { candidates.append(candidate) }
        }
        candidates.sort()
        let fallback: Double = u - Double(before) * 60
        return Date(timeIntervalSince1970: candidates.first ?? fallback)
    }
    public static func offsetText(_ minutes: Int) -> String {
        let n = minutes.magnitude
        func pad(_ value: UInt) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, 2 - text.count)) + text
        }
        return (minutes < 0 ? "-" : "+") + pad(n / 60) + ":" + pad(n % 60)
    }
    public static func toZonedISO(_ at: Date, timeZone: String) -> String? {
        guard let w = zonedParts(at: at, timeZone: timeZone) else { return nil }
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d", w.year, w.month, w.day, w.hour, w.minute, w.second)
            + offsetText(zoneOffset(timeZone, at: at))
    }
    private static let isoPattern =
        #"^\s*(\d{4,})-(\d{1,2})-(\d{1,2})(?:[T\s](\d{1,2}):(\d{2})(?::(\d{2})(?:[.,]\d+)?)?)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?(?:\[[^\]]*\])?\s*$"#
    private static let isoRegex = try! NSRegularExpression(pattern: isoPattern, options: .caseInsensitive)
    public static func parseISO(_ text: String) -> ParsedISO? {
        // Preserve the source's optional fractional seconds, bracketed zone and
        // hour-only offset grammar. Fractions are ignored, as in datesParseISO.
        guard let match = isoRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        func part(_ i: Int) -> String? {
            guard let r = Range(match.range(at: i), in: text) else { return nil }
            return String(text[r])
        }
        guard let y = part(1).flatMap(Int.init), let m = part(2).flatMap(Int.init), let d = part(3).flatMap(Int.init),
            let wall = UIZonedParts(
                year: y, month: m, day: d, hour: part(4).flatMap(Int.init) ?? 0, minute: part(5).flatMap(Int.init) ?? 0,
                second: part(6).flatMap(Int.init) ?? 0)
        else { return nil }
        var instant: Date?
        if let offset = part(7)?.uppercased() {
            let digits = offset.dropFirst().replacingOccurrences(of: ":", with: "")
            let h = Int(digits.prefix(2)) ?? 0
            let m = Int(digits.dropFirst(2)) ?? 0
            let minutes = offset == "Z" ? 0 : (offset.first == "-" ? -1 : 1) * (h * 60 + m)
            instant = Date(timeIntervalSince1970: wallUTC(wall) - Double(minutes) * 60)
        }
        return ParsedISO(wall: wall, timeWasPresent: part(4) != nil, instant: instant)
    }
    public static func instant(_ text: String?, timeZone: String) -> Date? {
        guard let text, let parsed = parseISO(text) else { return nil }
        return parsed.instant ?? zonedDate(parsed.wall, timeZone: timeZone)
    }
    /// Lazy OS-IANA enumeration, source offset/identifier ordering and labels.
    /// Cache prepared option arrays (8 instants/zone sets); never enumerate
    /// zones, build formatters, or measure text while drawing.
    public static func timeZoneOptions(at: Date, zones: [String]? = nil) -> [UIChoice] {
        guard at.timeIntervalSince1970.isFinite, abs(at.timeIntervalSince1970) < 1e12 else { return [] }
        let names = zones ?? knownZoneIdentifiers
        let key = String(floor(at.timeIntervalSince1970)) + "|" + names.joined(separator: "\u{0}")
        cache.lock.lock()
        let hit = cache.options[key]
        cache.lock.unlock()
        if let hit { return hit }
        var identifiers: [String] = names
        if !identifiers.contains("UTC") { identifiers.insert("UTC", at: 0) }
        var ordered: [(identifier: String, offset: Int)] = []
        for identifier in identifiers {
            let offset: Int = zoneOffset(identifier, at: at)
            ordered.append((identifier: identifier, offset: offset))
        }
        let sortingLocale = Locale(identifier: "en_GB")
        ordered.sort { left, right in
            if left.offset != right.offset { return left.offset < right.offset }
            let comparison: ComparisonResult = left.identifier.compare(right.identifier, locale: sortingLocale)
            return comparison == .orderedAscending
        }
        var result: [UIChoice] = []
        for zone in ordered {
            let offsetLabel: String = offsetText(zone.offset)
            let identifierLabel: String = zone.identifier.replacingOccurrences(of: "_", with: " ")
            let title: String = "(GMT" + offsetLabel + ") " + identifierLabel
            result.append(UIChoice(title: title, value: zone.identifier))
        }
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if cache.options[key] == nil {
            if cache.order.count >= 8 { cache.options[cache.order.removeFirst()] = nil }
            cache.order.append(key)
            cache.options[key] = result
        }
        return result
    }
    /// Intl short-zone spellings are platform dependent. Foundation supplies
    /// the native abbreviation; callers cache it with the zone and instant.
    public static func shortZoneName(_ timeZone: String, at: Date) -> String {
        guard at.timeIntervalSince1970.isFinite, abs(at.timeIntervalSince1970) < 1e12 else { return "UTC" }
        return safeTimeZone(timeZone).abbreviation(for: at) ?? timeZone
    }
    public static func elsewhere(_ at: Date?, timeZone: String) -> String {
        guard let at, let p = zonedParts(at: at, timeZone: timeZone) else { return "–" }
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return String(
            format: "%@ %02d:%02d %@", weekdays[p.date.weekday], p.hour, p.minute, shortZoneName(timeZone, at: at))
    }
}
