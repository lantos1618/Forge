import Foundation

/// Shared active-tag state. Hosts retain keyboard focus; following an active tag never requests focus.
public struct UITimelineLink: Sendable {
    public enum Key: Sendable { case left, right, up, down, home, end, enter, escape }
    public enum Source: Sendable { case hover, focus, tap, external }
    public enum Effect: Sendable, Equatable {
        case none
        case selected(String)
        case edit(String)
        case deleted(String)
    }
    public private(set) var activeID: String?, source: Source?
    private var pointer: Pointer?, guardPointer: Pointer?, hoverGuardArmed = false
    private struct Pointer: Sendable, Equatable { var x, y: Double }
    public init(activeID: String? = nil) {
        self.activeID = activeID
        source = activeID == nil ? nil : .external
    }
    public mutating func activate(_ id: String?, via: Source = .external) {
        activeID = id
        source = id == nil ? nil : via
    }
    public mutating func pointerMoved(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        let p = Pointer(x: x, y: y)
        if hoverGuardArmed, guardPointer == nil || abs(x - guardPointer!.x) > 1 || abs(y - guardPointer!.y) > 1 {
            hoverGuardArmed = false
            guardPointer = nil
        }
        pointer = p
    }
    public mutating func guardHover() {
        guardPointer = pointer
        hoverGuardArmed = true
    }
    public mutating func hover(_ id: String?) { if !hoverGuardArmed { activate(id, via: .hover) } }
    public mutating func pointerLeave() { if source == .hover { activate(nil) } }
    public mutating func blur() { if source == .focus { activate(nil) } }
    public mutating func clearOutside() { if source == .tap { activate(nil) } }
    @discardableResult public mutating func select(_ id: String, enabled: Bool = true) -> Effect {
        activate(id, via: .tap)
        return enabled ? .selected(id) : .none
    }
    @discardableResult mutating func navigate(
        _ key: Key, rows: [[UITimeTags.Mark]], selectable: Bool, from focusedID: String? = nil,
        verticalRows: Bool = true
    ) -> Effect {
        if key == .escape {
            activate(nil)
            return .none
        }
        let origin = focusedID ?? activeID
        let current = rows.enumerated().compactMap { ri, row in
            row.firstIndex(where: { $0.tags.contains { $0.id == origin } }).map { (ri, $0) }
        }.first
        guard let first = rows.firstIndex(where: { !$0.isEmpty }) else { return .none }
        if key == .enter {
            guard let (r, c) = current, rows[r][c].tags.count == 1 else { return .none }
            return select(rows[r][c].tags[0].id, enabled: selectable)
        }
        var r = current?.0 ?? first
        var c = current?.1 ?? (key == .end ? rows[first].count - 1 : 0)
        if current != nil {
            if (key == .up || key == .down) && verticalRows {
                let step = key == .down ? 1 : -1
                let time = (rows[r][c].from + rows[r][c].to) / 2
                var next = r + step
                while rows.indices.contains(next) && rows[next].isEmpty { next += step }
                if rows.indices.contains(next) {
                    r = next
                    c =
                        rows[r].indices.min {
                            abs((rows[r][$0].from + rows[r][$0].to) / 2 - time)
                                < abs((rows[r][$1].from + rows[r][$1].to) / 2 - time)
                        } ?? 0
                }
            } else if key == .home {
                c = 0
            } else if key == .end {
                c = rows[r].count - 1
            } else if key == .left || key == .up {
                c = max(0, c - 1)
            } else if key == .right || key == .down {
                c = min(rows[r].count - 1, c + 1)
            }
        }
        activate(rows[r][c].tags[0].id, via: .focus)
        guardHover()
        return .none
    }
}

enum UITimelineSupport {
    static func sorted(_ tags: [UITimeTag]) -> [UITimeTag] {
        tags.enumerated().filter {
            $0.element.at.isFinite && abs($0.element.at) <= 8.64e12
                && ($0.element.end.map { $0.isFinite && abs($0) <= 8.64e12 } ?? true)
        }.sorted { $0.element.at == $1.element.at ? $0.offset < $1.offset : $0.element.at < $1.element.at }.map(
            \.element)
    }
    static func kinds(_ supplied: [UITimeTagKind], tags: [UITimeTag]) -> [UITimeTagKind] {
        var seen = Set<String>()
        var out = supplied.filter { seen.insert($0.id).inserted }
        for t in tags where seen.insert(t.kind).inserted { out.append(.init(t.kind, t.kind, "•", .muted)) }
        return out
    }
    static func kind(_ tag: UITimeTag, _ kinds: [UITimeTagKind]) -> UITimeTagKind {
        kinds.first { $0.id == tag.kind } ?? .init(tag.kind, tag.kind, "•", .muted)
    }
    static func mark(_ tag: UITimeTag) -> UITimeTags.Mark {
        .init(tags: [tag], from: tag.at, to: tag.end ?? tag.at, x: 0, width: 0)
    }
    static func time(_ at: Double) -> String {
        guard at.isFinite, abs(at) <= 8.64e12 else { return "Time unavailable" }
        return Date(timeIntervalSince1970: at).formatted(date: .omitted, time: .shortened)
    }
    static func duration(_ seconds: Double) -> String {
        let minutes = max(0, (seconds / 60).rounded())
        guard minutes.isFinite, minutes < Double(Int.max) else { return "Duration unavailable" }
        let m = Int(minutes)
        return m >= 60 ? "\(m/60) h" + (m % 60 > 0 ? " \(m%60) min" : "") : "\(m) min"
    }
    static func describe(_ tags: [UITimeTag]) -> String {
        let shown = tags.prefix(5).map { t in
            t.label + ", " + time(t.at) + (t.end.map { " to " + time($0) + ", " + duration($0 - t.at) } ?? "")
                + (t.detail.isEmpty ? "" : ", " + t.detail)
        }.joined(separator: ". ")
        return shown + (tags.count > 5 ? ". +\(tags.count-5) more tags" : "")
    }
    static func valid(_ r: Rect) -> Bool {
        r.isFinite && r.width > 0 && r.height > 0
    }
    static func range(_ start: Double, _ end: Double) -> (Double, Double) {
        let s = start.isFinite ? min(8.64e12 - 0.001, max(-8.64e12, start)) : 0
        return (s, end.isFinite ? max(s + 0.001, min(8.64e12, end)) : s + 0.001)
    }
    static func ticks(start: Double, end: Double, width: Double) -> [Double] {
        let step = (UITimeTags.steps.first { $0 * 60 >= (end - start) / max(1, floor(width / 64)) } ?? 1440) * 60
        let first = ceil(start / step) * step
        return Array(stride(from: first, through: end, by: step).prefix(1024))
    }
    static func axis<L: ControlDrawing>(start: Double, end: Double, in r: Rect, into list: inout L) {
        for t in ticks(start: start, end: end, width: r.width) {
            let x = r.x + UITimeTags.x(t, start: start, end: end, width: r.width)
            list.commands.append(
                .centerText(
                    Rect(min(max(r.x, x - 24), max(r.x, r.x + r.width - 48)), r.y, min(48, r.width), 18), time(t), 9,
                    .muted, false))
        }
    }
    static func group<L: ControlDrawing>(
        _ id: String, label: String, active: String?, in r: Rect, focused: String?, into list: inout L
    ) {
        let hit = ControlRegion<L.Action>(
            r, .choose, id,
            accessibility: .init(
                label: label,
                help: "Arrow keys move between tags; up and down between rows. Enter selects; Escape clears.",
                role: .group))
        list.hits.append(hit)
        if focused == id { list.commands.append(.roundedStroke(r.inset(1), 5, 1.5, .accent)) }
    }
    static func hit<L: ControlDrawing>(
        _ tags: [UITimeTag], id: String, in box: Rect, clip: Rect, coarse: Bool, active: String?, into list: inout L
    ) {
        guard let first = tags.first else { return }
        let target =
            (coarse
            ? Rect(
                box.x + (box.width - max(36, box.width)) / 2, box.y + (box.height - max(36, box.height)) / 2,
                max(36, box.width), max(36, box.height)) : box).clipped(to: clip)
        guard target.width > 0, target.height > 0 else { return }
        var hit = ControlRegion<L.Action>(
            target, .choose, id + ".tag." + first.id, accessibility: .init(label: describe(tags), role: .button))
        let parent = id.hasSuffix(".inspect") ? String(id.dropLast(8)) : id
        hit.accessibility.parentID = parent
        hit.keyboardID = parent + ".tag." + first.id
        hit.accessibility.hidden = !tags.contains { $0.id == active }
        if hit.accessibility.hidden == false, let group = list.hits.lastIndex(where: { $0.value == parent }) {
            list.hits[group].accessibility.activeDescendantID = hit.value
        }
        list.hits.append(hit)
    }
    static func glyph<L: ControlDrawing>(
        _ tag: UITimeTag, kinds: [UITimeTagKind], in box: Rect, more: Int = 0, halo: Double = 0, into list: inout L
    ) {
        let k = kind(tag, kinds)
        list.commands.append(.ellipse(box, .panel))
        list.commands.append(.arc(box, 0, 2 * Double.pi, 1.5, k.ink))
        list.commands.append(.centerText(box, k.glyph, box.height * 0.52, .text, false))
        if halo > 0 { list.commands.append(.roundedStroke(box.inset(-2), 5, 2, k.ink.opacity(halo))) }
        if more > 0 {
            let b = Rect(box.x + box.width - 4, box.y, UITimeTags.chipWidth(more), 14)
            list.commands.append(.rounded(b, 7, .text))
            list.commands.append(.centerText(b, "+\(more)", 10, .onPrimary, false))
        }
    }
    static func tip<L: ControlDrawing>(_ tags: [UITimeTag], in r: Rect, into list: inout L) {
        guard !tags.isEmpty, r.width > 12, r.height > 12 else { return }
        let width = min(320, r.width)
        let lines = TextTypography.chunks(describe(tags), width: max(1, width - 12), size: 10, mono: false).map(\.text)
        let shown = Array(lines.prefix(max(1, Int((r.height - 12) / 14))))
        let height = min(r.height, Double(shown.count) * 14 + 12)
        let box = Rect(r.x, r.y + r.height - height, width, height)
        list.commands.append(.clip(r))
        list.commands.append(.rounded(box, 5, .raised))
        for (i, line) in shown.enumerated() {
            list.text(line, box.x + 6, box.y + 6 + Double(i) * 14, max(0, box.width - 12), size: 10)
        }
        list.commands.append(.unclip)
    }
}
