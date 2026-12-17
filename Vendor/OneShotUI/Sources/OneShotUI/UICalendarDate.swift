import Foundation

/// A validated proleptic Gregorian civil day, independent of Foundation's
/// historical cutover, locale, timezone and clock. Years are exactly1...9999.
public struct UICalendarDate: Sendable, Hashable, Comparable, Codable, Identifiable {
    public let year, month, day: Int
    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month),
            (1...Self.daysInMonth(year: year, month: month)).contains(day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }
    public static let minimum = UICalendarDate(year: 1, month: 1, day: 1)!,
        maximum = UICalendarDate(year: 9999, month: 12, day: 31)!
    public static func isLeapYear(_ year: Int) -> Bool { year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) }
    public static func daysInMonth(year: Int, month: Int) -> Int {
        guard (1...9999).contains(year), (1...12).contains(month) else { return 0 }
        if month == 2 { return isLeapYear(year) ? 29 : 28 }
        return [4, 6, 9, 11].contains(month) ? 30 : 31
    }
    /// Zero-based days since0001-01-01 (a Monday).
    public var ordinal: Int {
        let y = year - 1
        return y * 365 + y / 4 - y / 100 + y / 400
            + (1..<month).reduce(0) { $0 + Self.daysInMonth(year: year, month: $1) } + day - 1
    }
    public init?(ordinal: Int) {
        guard (0...3_652_058).contains(ordinal) else { return nil }
        let cycles = ordinal / 146097
        let rem = ordinal % 146097
        let centuries = min(3, rem / 36524)
        let rest = rem - centuries * 36524
        let fours = rest / 1461
        let remaining = rest % 1461
        let years = min(3, remaining / 365)
        let year = cycles * 400 + centuries * 100 + fours * 4 + years + 1
        var day = remaining - years * 365
        var month = 1
        while day >= Self.daysInMonth(year: year, month: month) {
            day -= Self.daysInMonth(year: year, month: month)
            month += 1
        }
        self.init(year: year, month: month, day: day + 1)
    }
    public init?(iso8601: String) {
        let scalars = Array(iso8601.utf8)
        guard scalars.count == 10, scalars[4] == 45, scalars[7] == 45,
            scalars.enumerated().allSatisfy({ $0.offset == 4 || $0.offset == 7 || (48...57).contains($0.element) }),
            let y = Int(iso8601.prefix(4)), let m = Int(iso8601.dropFirst(5).prefix(2)), let d = Int(iso8601.suffix(2))
        else { return nil }
        self.init(year: y, month: m, day: d)
    }
    public var id: String { String(format: "%04d-%02d-%02d", year, month, day) }
    public var weekday: Int { (ordinal + 1) % 7 }
    public var weekdayMonday: Int { ordinal % 7 }
    public var daysSinceUnixEpoch: Int { ordinal - 719162 }
    public var startOfMonth: Self { Self(year: year, month: month, day: 1)! }
    public func addingDays(_ days: Int) -> Self? {
        let (result, overflow) = ordinal.addingReportingOverflow(days)
        return overflow ? nil : Self(ordinal: result)
    }
    public func addingMonths(_ months: Int, clampDay: Bool = true) -> Self? {
        let (index, overflow) = ((year - 1) * 12 + month - 1).addingReportingOverflow(months)
        guard !overflow, (0..<119988).contains(index) else { return nil }
        let y = index / 12 + 1
        let m = index % 12 + 1
        let d = clampDay ? min(day, Self.daysInMonth(year: y, month: m)) : day
        return Self(year: y, month: m, day: d)
    }
    public func distance(to other: Self) -> Int { other.ordinal - ordinal }
    public static func < (_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
    private enum CodingKeys: String, CodingKey { case year, month, day }
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let y = try container.decode(Int.self, forKey: .year)
        let m = try container.decode(Int.self, forKey: .month)
        let d = try container.decode(Int.self, forKey: .day)
        guard let value = Self(year: y, month: m, day: d) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid Gregorian date"))
        }
        self = value
    }
}
