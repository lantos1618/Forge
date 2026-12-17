import Foundation

public enum UIStatCard {
    public static func change(trend: [Double], compareTo: Int = 7) -> Double? {
        guard compareTo >= 0, compareTo < trend.count, let last = trend.last, last.isFinite else { return nil }
        let base = trend[trend.count - 1 - compareTo]
        guard base.isFinite, base != 0 else { return nil }
        let value = (last - base) / abs(base) * 100
        return value.isFinite ? value : nil
    }
    public static func draw<List: ControlDrawing>(
        label: String, value: Double, trend: [Double] = [], delta: Double? = nil, lowerIsBetter: Bool = false,
        id: String, in rect: Rect, previous: String? = nil, numberProgress: Double = 1, reveal: Double = 1,
        color: Ink = .accent, into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        list.commands.append(.clipRounded(rect, 8))
        defer { list.commands.append(.unclip) }
        list.commands.append(.rounded(rect, 8, .panel))
        list.commands.append(.roundedStroke(rect.inset(0.5), 8, 1, .line))
        let change = delta ?? UIStatCard.change(trend: trend)
        let badge = change.map { UIDeltaBadge($0, lowerIsBetter: lowerIsBetter) }
        let badgeText = badge?.label()
        let badgeWidth = badgeText.map { UIBadge.width($0, size: .small) } ?? 0
        let labelWidth = max(1, rect.width - 24)
        let lines = TextTypography.chunks(label, width: labelWidth, size: 12, mono: false).map(\.text)
        let labelHeight = Double(max(1, lines.count)) * 16
        for (i, line) in lines.enumerated() {
            list.text(line, rect.x + 12, rect.y + 10 + Double(i) * 16, labelWidth, size: 12, ink: .muted)
        }
        let inline = lines.count <= 1 && UIBadge.width(label, size: .medium) - 16 + badgeWidth + 8 <= labelWidth
        let firstHit = list.hits.count
        if let badge {
            badge.draw(
                id: id + ".delta",
                in: Rect(
                    inline ? rect.x + rect.width - 12 - badgeWidth : rect.x + 12,
                    inline ? rect.y + 10 : rect.y + 14 + labelHeight, badgeWidth, 18), into: &list)
        }
        list.hits.removeSubrange(firstHit..<list.hits.count)
        let numberY = rect.y + 14 + labelHeight + (inline || badgeText == nil ? 0 : 22)
        let size = rect.width < 150 ? 16.0 : 22
        let text = value.isFinite ? value.formatted(.number.precision(.fractionLength(0...1))) : "—"
        UIRollingNumber.drawFormatted(
            text, from: previous ?? text, progress: numberProgress, fontSize: size,
            in: Rect(rect.x + 12, numberY, max(0, rect.width - 24), 28), into: &list)
        if trend.count > 1 {
            UISparkline.area(
                trend, in: Rect(rect.x + 1, max(numberY + 32, rect.y + rect.height - 36), max(0, rect.width - 2), 34),
                reveal: reveal, color: color, into: &list)
        }
        let deltaDescription = badgeText.map { ", " + $0 + (badge?.isGood == true ? ", better" : ", worse") } ?? ""
        list.hits.append(
            ControlRegion(
                rect, .choose, id,
                accessibility: .init(label: label + ": " + text + deltaDescription, role: .staticText)))
    }
}

public enum UIPresence: String, Sendable, CaseIterable { case online, away, offline }
public struct UIAvatarPerson: Sendable, Equatable {
    public let name: String
    public var presence: UIPresence?
    public var imageKey: String?
    public init(_ name: String, presence: UIPresence? = nil, imageKey: String? = nil) {
        self.name = name
        self.presence = presence
        self.imageKey = imageKey
    }
    public var initials: String {
        name.split(whereSeparator: { $0.isWhitespace }).prefix(2).compactMap(\.first).map(String.init).joined()
            .uppercased()
    }
}
public enum UIAvatar {
    public static func palette(_ name: String) -> (background: Ink, foreground: Ink) {
        let colors = [
            (0xDBEAFE, 0x1E40AF), (0xFCE7F3, 0x9D174D), (0xDCFCE7, 0x166534), (0xFEF3C7, 0x92400E),
            (0xEDE9FE, 0x5B21B6), (0xE0F2FE, 0x075985),
        ]
        let hash = name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % colors.count }
        let pair = colors[hash]
        return (.hex(pair.0), .hex(pair.1))
    }
    public static func draw<List: ControlDrawing>(
        _ person: UIAvatarPerson, id: String, in rect: Rect, into list: inout List
    ) {
        let box = rect.fitting(aspectRatio: 1)
        let size = box.width
        let colors = palette(person.name)
        let font =
            size < 28
            ? (size * 0.36).rounded()
            : Double(
                [11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 40].min(by: {
                    abs(Double($0) - size * 0.36) < abs(Double($1) - size * 0.36)
                }) ?? 12)
        list.commands.append(.ellipse(box, colors.background))
        if let key = person.imageKey {
            list.commands.append(.clipRounded(box, size / 2))
            list.commands.append(.preparedImage(box, key, 1))
            list.commands.append(.unclip)
        } else {
            list.commands.append(.centerText(box, person.initials, font, colors.foreground, false))
        }
        list.commands.append(.arc(box.inset(1), 0, 2 * Double.pi, 2, .panel))
        if let presence = person.presence {
            let dot = Rect(box.x + size - 10, box.y + size - 10, 10, 10)
            let ink: Ink = presence == .online ? .success : (presence == .away ? .warning : .muted)
            list.commands.append(.ellipse(dot.inset(-2), .panel))
            list.commands.append(.ellipse(dot, ink))
        }
        list.hits.append(
            ControlRegion(
                box, .choose, id,
                accessibility: .init(
                    label: person.name + (person.presence.map { ", " + $0.rawValue } ?? ""), role: .staticText)))
    }
}
public enum UIAvatarStack {
    public static func draw<List: ControlDrawing>(
        _ people: [UIAvatarPerson], limit: Int = 4, size: Double = 32, caption: String? = nil, id: String,
        in rect: Rect, spread: Double = 0, focused: Bool = false, into list: inout List
    ) {
        guard !people.isEmpty, size > 0 else { return }
        let shown = Array(people.prefix(max(0, limit)))
        let extra = people.count - shown.count
        let count = shown.count + (extra > 0 ? 1 : 0)
        let step = max(0, size - 8) + 6 * min(1.2, max(0, spread))
        let width = size + Double(max(0, count - 1)) * step
        let x = rect.x + (rect.width - width) / 2
        for i in (0..<count).reversed() {
            let box = Rect(x + Double(i) * step, rect.y, size, size)
            if i < shown.count {
                var buffer = DrawingList<List.Action>(width: rect.width, height: rect.height)
                UIAvatar.draw(shown[i], id: id + ".\(i)", in: box, into: &buffer)
                list.commands += buffer.commands
            } else {
                list.commands.append(.ellipse(box, .raised))
                list.commands.append(.centerText(box, "+\(extra)", 12, .muted, false))
                list.commands.append(.arc(box.inset(1), 0, 2 * Double.pi, 2, .panel))
            }
        }
        let group = Rect(x, rect.y, width, size)
        if focused { list.commands.append(.roundedStroke(group.inset(-3), size / 2, 2, .accent)) }
        if let caption {
            list.commands.append(
                .centerText(Rect(rect.x, rect.y + size + 8, rect.width, 20), caption, 12, .muted, false))
        }
        list.hits.append(
            ControlRegion(
                group, .choose, id,
                accessibility: .init(
                    label: "\(people.count) people: " + people.map(\.name).joined(separator: ", "), role: .group)))
    }
}

public enum UITimelineKind: Sendable {
    case commit, comment, deploy, file, alert
    var icon: IconName {
        switch self {
        case .commit: return .code
        case .comment: return .message
        case .deploy: return .check
        case .file: return .artifact
        case .alert: return .warning
        }
    }
    var ink: Ink {
        switch self {
        case .commit: return .accent
        case .comment: return .syntaxNumber
        case .deploy: return .success
        case .file: return .muted
        case .alert: return .danger
        }
    }
}
public struct UITimelineItem: Sendable {
    public let id, title, time, day: String
    public var kind: UITimelineKind
    public var detail: String?
    public var quote: String?
    public var attachment: String?
    public var insertedAt: Double?
    public var removedAt: Double?
    public init(
        _ id: String, _ title: String, time: String, day: String = "", kind: UITimelineKind = .commit,
        detail: String? = nil, quote: String? = nil, attachment: String? = nil
    ) {
        self.id = id
        self.title = title
        self.time = time
        self.day = day
        self.kind = kind
        self.detail = detail
        self.quote = quote
        self.attachment = attachment
    }
}
public struct UITimelineState: Sendable {
    public private(set) var entries: [UITimelineItem]
    public init(_ items: [UITimelineItem]) {
        var ids = Set<String>()
        entries = items.filter { ids.insert($0.id).inserted }
    }
    public var items: [UITimelineItem] { entries.filter { $0.removedAt == nil } }
    @discardableResult public mutating func prepend(_ item: UITimelineItem, at time: Double) -> Bool {
        guard time.isFinite, !entries.contains(where: { $0.id == item.id }) else { return false }
        var copy = item
        copy.insertedAt = time
        copy.removedAt = nil
        entries.insert(copy, at: 0)
        return true
    }
    @discardableResult public mutating func remove(_ id: String, at time: Double) -> Bool {
        guard time.isFinite, let i = entries.firstIndex(where: { $0.id == id && $0.removedAt == nil }) else {
            return false
        }
        entries[i].removedAt = time
        return true
    }
    public mutating func advance(at time: Double) {
        entries.removeAll { $0.removedAt.map { time - $0 >= 0.9 } ?? false }
    }
}
public enum UIActivityTimeline {
    public struct Row: Sendable {
        public let item: UITimelineItem
        public let y, height, progress, headingProgress: Double
        public let heading: String?
    }
    public static func progress(_ item: UITimelineItem, at time: Double, reduceMotion: Bool) -> Double {
        if reduceMotion { return item.removedAt == nil ? 1 : 0 }
        func spring(_ began: Double?) -> Double {
            guard let began else { return 1 }
            var s = ControlSpring(0, style: .init(response: 0.4, damping: 0.85))
            s.retarget(1, at: 0)
            s.advance(to: max(0, time - began))
            return min(1, max(0, s.value))
        }
        return spring(item.insertedAt) * (item.removedAt == nil ? 1 : 1 - spring(item.removedAt))
    }
    public static func rows(_ state: UITimelineState, width: Double, at time: Double, reduceMotion: Bool = false)
        -> [Row]
    {
        var result: [Row] = []
        var y = 0.0
        var previous: String?
        for (index, item) in state.entries.enumerated() {
            let p = progress(item, at: time, reduceMotion: reduceMotion)
            let w = max(1, width - 40)
            let heading = item.day.isEmpty || previous == item.day ? nil : item.day
            let title = Double(TextTypography.chunks(item.title, width: w, size: 13, mono: false).count) * 18
            let detail =
                item.detail.map { Double(TextTypography.chunks($0, width: w, size: 12, mono: false).count) * 16 + 2 }
                ?? 0
            let quote =
                item.quote.map {
                    Double(TextTypography.chunks($0, width: max(1, w - 20), size: 11, mono: false).count) * 16 + 24
                } ?? 0
            let height = max(44, title + detail + quote + (item.attachment == nil ? 0 : 36) + 32)
            let headingProgress =
                heading == nil
                ? 0
                : (state.entries[index...].prefix(while: { $0.day == item.day }).map {
                    progress($0, at: time, reduceMotion: reduceMotion)
                }.max() ?? p)
            if heading != nil { y += 22 * headingProgress }
            result.append(
                Row(item: item, y: y, height: height, progress: p, headingProgress: headingProgress, heading: heading))
            y += height * p
            previous = item.day
        }
        return result
    }
    public static func contentHeight(
        _ state: UITimelineState, width: Double, at time: Double, reduceMotion: Bool = false
    ) -> Double {
        let rows = rows(state, width: width, at: time, reduceMotion: reduceMotion)
        return rows.last.map { $0.y + $0.height * $0.progress } ?? 0
    }
    public static func draw<List: ControlDrawing>(
        _ state: UITimelineState, id: String, in rect: Rect, scroll: Double = 0, at time: Double = 0,
        reduceMotion: Bool = false, into list: inout List
    ) {
        let rows = rows(state, width: rect.width, at: time, reduceMotion: reduceMotion)
        let height = contentHeight(state, width: rect.width, at: time, reduceMotion: reduceMotion)
        let offset = min(max(0, scroll), max(0, height - rect.height))
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        for (i, row) in rows.enumerated() {
            let item = row.item
            let y = rect.y + row.y - offset
            let visible = Rect(rect.x, y, rect.width, row.height * row.progress)
            if let heading = row.heading {
                list.text(
                    heading.uppercased(), rect.x, y - 22 * row.headingProgress, rect.width, size: 11,
                    ink: .muted.opacity(row.headingProgress))
            }
            guard row.progress > 0.001, visible.y < rect.y + rect.height, visible.y + visible.height > rect.y else {
                continue
            }
            list.commands.append(.clip(visible))
            let scale = row.progress
            let icon = Rect(rect.x + 14 - 14 * scale, y + 14 - 14 * scale, 28 * scale, 28 * scale)
            list.commands.append(.ellipse(icon, .panel))
            list.commands.append(.arc(icon.inset(0.5), 0, 2 * Double.pi, 1, .line))
            list.commands.append(.icon(icon.inset(7 * scale), item.kind.icon, item.kind.ink.opacity(scale)))
            if i + 1 < rows.count, rows[i + 1].item.day == item.day {
                list.commands.append(
                    .line(rect.x + 14, y + 30, rect.x + 14, y + row.height - 2, 1, .line.opacity(scale)))
            }
            let x = rect.x + 38
            let w = max(1, rect.width - 40)
            var textY = y + 3
            func text(_ value: String, size: Double, lineHeight: Double, ink: Ink) {
                for line in TextTypography.chunks(value, width: w, size: size, mono: false) {
                    list.text(line.text, x, textY, w, size: size, ink: ink.opacity(scale))
                    textY += lineHeight
                }
            }
            text(item.title, size: 13, lineHeight: 18, ink: .text)
            if let detail = item.detail {
                textY += 2
                text(detail, size: 12, lineHeight: 16, ink: .muted)
            }
            if let quote = item.quote {
                textY += 8
                let lines = TextTypography.chunks(quote, width: max(1, w - 20), size: 11, mono: false)
                let box = Rect(x, textY, w, Double(lines.count) * 16 + 16)
                list.commands.append(.roundedStroke(box, 6, 1, .line.opacity(scale)))
                for (j, line) in lines.enumerated() {
                    list.text(
                        line.text, x + 10, textY + 8 + Double(j) * 16, max(1, w - 20), size: 11,
                        ink: .muted.opacity(scale))
                }
                textY += box.height
            }
            if let attachment = item.attachment {
                textY += 6
                list.commands.append(.roundedStroke(Rect(x, textY, w, 30), 6, 1, .line.opacity(scale)))
                list.commands.append(.icon(Rect(x + 8, textY + 8, 14, 14), .artifact, .muted.opacity(scale)))
                list.text(attachment, x + 28, textY + 7, max(1, w - 36), size: 11, ink: .text.opacity(scale))
                textY += 30
            }
            textY += 4
            text(item.time, size: 11, lineHeight: 16, ink: .muted)
            list.commands.append(.unclip)
            if item.removedAt == nil, rect.contains(visible), row.progress >= 0.999 {
                list.hits.append(
                    ControlRegion(
                        visible, .choose, id + "." + item.id,
                        accessibility: .init(
                            label: [item.day, item.title, item.detail, item.quote, item.attachment, item.time]
                                .compactMap { $0 }.joined(separator: ". "), role: .staticText)))
            }
        }
    }
}
