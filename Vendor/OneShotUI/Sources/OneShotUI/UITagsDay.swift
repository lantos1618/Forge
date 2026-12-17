import Foundation

public struct UITagsDay: Sendable {
    public struct Point: Sendable { public var time, value: Double }
    public var start, end, dayStart: Double, tags, states: [UITimeTag], points: [Point], kinds: [UITimeTagKind]
    public static let kinds: [UITimeTagKind] = [
        .init("water", "Water", "💧", .accent), .init("snack", "Snack", "🍎", .danger),
        .init("pushups", "Push-ups", "💪", .syntaxNumber),
        .init("smoke", "Smoke", "🚬", .muted), .init("lunch", "Lunch", "🍽️", .warning),
        .init("posture", "Good posture", "🧍", .success),
        .init("slouching", "Slouching", "🙇", .danger), .init("moving", "Moving", "🚶", .syntaxNumber),
        .init("lying", "Lying down", "🛌", .accent),
    ]
    private struct Raw {
        var time: String, kind: String, label: String?, end: String?, detail: String
        init(_ time: String, _ kind: String, _ label: String? = nil, _ end: String? = nil, _ detail: String = "") {
            self.time = time
            self.kind = kind
            self.label = label
            self.end = end
            self.detail = detail
        }
    }
    private static let light: [Raw] = [
        .init("9:40", "water", "Water", nil, "250 ml"),
        .init("10:50", "snack", "Snack", nil, "Apple"),
        .init("11:05", "water", "Water", nil, "250 ml"),
        .init("11:30", "pushups", "Push-ups ×15", nil, "15 reps"),
        .init("12:30", "lunch", "Lunch", "13:05", "Salad at the canteen"),
        .init("14:20", "water", "Water", nil, "500 ml"),
        .init("15:05", "smoke", "Smoke", nil, "Outside, 6 min"),
        .init("15:30", "snack", "Snack", nil, "Banana"),
        .init("16:10", "water", "Water", nil, "250 ml"),
    ]
    private static let lightPosture: [Raw] = [
        .init("9:35", "slouching", "Slouching", "9:48", ""),
        .init("10:27", "slouching", "Slouching", "10:45", ""),
        .init("11:10", "moving", "Moving", "11:25", ""),
        .init("11:55", "lying", "Lying down", "12:20", ""),
        .init("14:00", "moving", "Moving", "14:16", ""),
        .init("14:58", "slouching", "Slouching", "15:12", ""),
        .init("15:50", "moving", "Moving", "16:06", ""),
    ]
    private static let busyPosture: [Raw] = [
        .init("9:05", "slouching", "Slouching", "9:14", ""),
        .init("9:30", "moving", "Moving", "9:38", ""),
        .init("9:52", "slouching", "Slouching", "10:08", ""),
        .init("10:20", "moving", "Moving", "10:26", ""),
        .init("10:44", "slouching", "Slouching", "10:58", ""),
        .init("11:15", "moving", "Moving", "11:24", ""),
        .init("11:50", "lying", "Lying down", "12:10", ""),
        .init("12:15", "slouching", "Slouching", "12:28", ""),
        .init("13:15", "slouching", "Slouching", "13:40", ""),
        .init("13:52", "moving", "Moving", "14:02", ""),
        .init("14:20", "slouching", "Slouching", "14:31", ""),
        .init("14:48", "moving", "Moving", "14:57", ""),
        .init("15:10", "slouching", "Slouching", "15:26", ""),
        .init("15:40", "lying", "Lying down", "15:55", ""),
        .init("16:12", "moving", "Moving", "16:22", ""),
        .init("16:40", "slouching", "Slouching", "16:58", ""),
        .init("17:10", "moving", "Moving", "17:20", ""),
    ]
    private struct Seed {
        var a: UInt32 = 17
        mutating func next() -> Double {
            a &+= 0x6d2b_79f5
            var t = (a ^ (a >> 15)) &* (1 | a)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }
    private static func busy() -> [Raw] {
        var r = Seed()
        var out: [Raw] = []
        func hm(_ minute: Int) -> String { "\(minute/60):" + String(format: "%02d", minute % 60) }
        func add(_ minute: Int, _ kind: String) {
            let detail: String
            switch kind {
            case "water": detail = "\([150,250,330,500][Int(r.next()*4)]) ml"
            case "snack": detail = ["Apple", "Banana", "Nuts", "Yoghurt", "Crackers"][Int(r.next() * 5)]
            case "pushups": detail = "\(10+Int(r.next()*3)*5) reps"
            default: detail = "Outside, \(4+Int(r.next()*5)) min"
            }
            let label = kind == "pushups" ? "Push-ups ×" + detail.components(separatedBy: " ")[0] : nil
            out.append(Raw(hm(minute), kind, label, nil, detail))
        }
        let clusters: [(Int, String, Int, Int)] = [
            (552, "water", 3, 1), (587, "snack", 2, 2), (603, "pushups", 4, 2), (691, "water", 3, 2),
            (704, "pushups", 3, 1), (792, "snack", 3, 1), (820, "water", 4, 1), (849, "smoke", 2, 2),
            (875, "pushups", 3, 2), (902, "water", 2, 1), (928, "snack", 2, 3), (965, "water", 3, 1),
            (1025, "smoke", 2, 4),
        ]
        for (start, kind, n, gap) in clusters { for i in 0..<n { add(start + i * gap, kind) } }
        let kinds = ["water", "water", "snack", "pushups", "smoke"]
        var minute = 565
        while minute < 1045 {
            if !(minute >= 745 && minute <= 790) { add(minute, kinds[Int(r.next() * 5)]) }
            minute += 40 + Int(r.next() * 20)
        }
        out.append(Raw("12:30", "lunch", "Lunch", "13:05", "Burrito at the desk"))
        out.append(Raw("16:45", "snack", "Snack", nil, "Cake (birthday)"))
        return out
    }
    /// Source date is local 9 November 2026. Supply a timezone to reproduce fixtures in tests.
    public static func example(busy: Bool = false, timeZone: TimeZone = .current) -> Self {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 9))!.timeIntervalSince1970
        func time(_ hm: String) -> Double {
            let parts = hm.split(separator: ":").compactMap { Int($0) }
            return day + Double(parts[0] * 3600 + parts[1] * 60)
        }
        func build(_ prefix: String, _ rows: [Raw]) -> [UITimeTag] {
            rows.enumerated().map { i, r in
                UITimeTag(
                    prefix + "-\(i+1)", at: time(r.time), end: r.end.map(time), kind: r.kind,
                    label: r.label ?? kinds.first { $0.id == r.kind }!.label, detail: r.detail)
            }.sorted { $0.at < $1.at }
        }
        let posture = busy ? busyPosture : lightPosture
        let tags = build(busy ? "b" : "l", (busy ? Self.busy() : light) + posture)
        let spells = build(busy ? "bs" : "ls", posture)
        let start = time("9:00")
        let end = time("17:30")
        var states: [UITimeTag] = []
        var at = start
        for s in spells {
            if s.at > at {
                states.append(
                    UITimeTag(
                        (busy ? "bs" : "ls") + "-g\(states.count)", at: at, end: s.at, kind: "posture",
                        label: "Good posture"))
            }
            states.append(s)
            at = s.end!
        }
        if at < end {
            states.append(
                UITimeTag(
                    (busy ? "bs" : "ls") + "-g\(states.count)", at: at, end: end, kind: "posture", label: "Good posture"
                ))
        }
        var points: [Point] = []
        var v = 10.0
        let step: [String: Double] = ["water": 3, "pushups": 4, "snack": 1.5, "smoke": -3.5]
        func span(_ t: Double, _ kind: String) -> Bool {
            tags.contains { $0.kind == kind && $0.end != nil && t >= $0.at && t < $0.end! }
        }
        for minute in 0...510 {
            let t = start + Double(minute) * 60
            if !span(t, "lying") && !span(t, "lunch") { v += 0.035 + 0.05 * sin(t * 1000 / 1_100_000) }
            if span(t, "slouching") { v -= 0.12 }
            if span(t, "moving") { v += 0.2 }
            for tag in tags where tag.end == nil {
                let d = (t - tag.at) / 60
                if let s = step[tag.kind], d > 0 && d <= 2 { v += s / 2 }
            }
            points.append(Point(time: t, value: (max(0, v) * 10).rounded() / 10))
        }
        return Self(start: start, end: end, dayStart: day, tags: tags, states: states, points: points, kinds: kinds)
    }
}
