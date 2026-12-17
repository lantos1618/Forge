import Foundation

extension UIDateSegments {
    /// ISO dates, ISO wall times, or source-ordered dd/mm/yyyy / hh:mm[:ss] tokens.
    /// Offset interpretation belongs to the zoned owner via paste(parser:).
    public static func parse(_ text: String, configuration c: Configuration) -> Values? {
        let text = UIDateSegmentsPresentation.normalized(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !text.unicodeScalars.contains(where: {
                $0.properties.numericType != nil && $0.properties.numericType != .decimal
            })
        else { return nil }
        func captures(_ pattern: String) -> [String?]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
        }
        let iso =
            "^\\s*(\\d{4,})-(\\d{1,2})-(\\d{1,2})(?:[T\\s](\\d{1,2}):(\\d{2})(?::(\\d{2})(?:[.,]\\d+)?)?)?\\s*(Z|[+-]\\d{2}(?::?\\d{2})?)?(?:\\[[^\\]]*\\])?\\s*$"
        if let m = captures(iso), let y = Int(m[0] ?? ""), let mo = Int(m[1] ?? ""), let d = Int(m[2] ?? ""),
            UICalendarDate(year: y, month: mo, day: d) != nil
        {
            let h = Int(m[3] ?? "0") ?? -1
            let mi = Int(m[4] ?? "0") ?? -1
            let s = Int(m[5] ?? "0") ?? -1
            guard (0...23).contains(h), (0...59).contains(mi), (0...59).contains(s) else { return nil }
            if m[3] != nil || !c.showDate {
                return values(
                    from: .init(year: y, month: mo, day: d, hour: h, minute: mi, second: s), hourCycle: c.hourCycle)
            }
            return .init(year: y, month: mo, day: d)
        }
        var tokens: [String]
        if !c.showDate, let m = captures("^\\s*T?(\\d{1,2}):(\\d{2})(?::(\\d{2})(?:[.,]\\d+)?)?\\s*$") {
            tokens = [m[0] ?? "", m[1] ?? "", m[2] ?? "0"]
        } else {
            let re = try! NSRegularExpression(pattern: "[0-9]+")
            tokens = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range, in: text).map { String(text[$0]) }
            }
        }
        guard !tokens.isEmpty else { return nil }
        let model = Self(configuration: c, seed: .init(year: 2000, month: 1, day: 1))
        var v = Values()
        var i = 0
        for t in model.shown where t != .dayPeriod {
            if i < tokens.count, let n = Int(tokens[i]) { v[t] = t == .year && tokens[i].count <= 2 ? 2000 + n : n }
            i += 1
        }
        if c.hourCycle == 12, let h = v.hour {
            let periods = c.presentation.pastedDayPeriods(in: text)
            guard periods.count <= 1 else { return nil }
            if h > 12 {
                v.hour = h - 12
                v.dayPeriod = 1
            } else if h == 0 {
                v.hour = 12
                v.dayPeriod = 0
            } else {
                v.dayPeriod = periods.first ?? (h == 12 ? 1 : 0)
            }
        }
        for t in model.shown { if let n = v[t], !range(t, values: v, configuration: c).contains(n) { return nil } }
        return v
    }
}
