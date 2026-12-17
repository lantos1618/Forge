import Foundation

/// Native timeline data. Times are epoch seconds; duration marks have an end.
public struct UITimeTag: Sendable, Equatable {
    public var id, kind, label, detail: String
    public var at: Double, end: Double?
    public init(_ id: String, at: Double, end: Double? = nil, kind: String, label: String, detail: String = "") {
        self.id = id
        self.at = at
        self.end = end
        self.kind = kind
        self.label = label
        self.detail = detail
    }
}
public struct UITimeTagKind: Sendable {
    public var id, label, glyph: String
    public var ink: Ink
    public init(_ id: String, _ label: String, _ glyph: String, _ ink: Ink) {
        self.id = id
        self.label = label
        self.glyph = glyph
        self.ink = ink
    }
}
public enum UITimeTags {
    public enum Style: String, CaseIterable, Sendable { case auto, pins, rug, flags, dots, rollup }
    public struct Point: Sendable {
        public var tag: UITimeTag, x: Double, row: Int = 0, hidden = false, more: [String] = [], flag = false,
            bin: Int? = nil
    }
    public struct Bin: Sendable { public var from, to: Double, kind: String, ids: [String], x, width: Double, row: Int }
    public struct Layout: Sendable {
        public var style: Style, points: [Point], spans: [UITimeTag], bins: [Bin], rows: Int, hidden: Int
    }
    public struct Mark: Sendable {
        public var tags: [UITimeTag], from, to, x, width: Double, mixed = false
        public var id: String { tags[0].id }
    }
    public static let steps: [Double] = [1, 2, 5, 10, 15, 20, 30, 60, 120, 180, 360, 720, 1440]
    public static func x(_ time: Double, start: Double, end: Double, width: Double) -> Double {
        (time - start) / max(0.001, end - start) * max(0, width)
    }
    public static func chipWidth(_ count: Int) -> Double { Double(String(count).count + 1) * 6.5 + 10 }
    private static func stacked(_ points: [Point], rows: Int, need: Double) -> (points: [Point], hidden: Int, rows: Int)
    {
        var out = points
        var last = Array(repeating: -Double.infinity, count: rows)
        var hosts = [Int?](repeating: nil, count: rows)
        var hidden = 0
        var used = 0
        for i in out.indices {
            if let row = last.firstIndex(where: { out[i].x - $0 >= need }) {
                out[i].row = row
                last[row] = out[i].x
                hosts[row] = i
                used = max(used, row + 1)
            } else if let host = hosts[rows - 1] ?? hosts.compactMap({ $0 }).first {
                let row = out[host].row
                out[i].hidden = true
                out[i].row = row
                hidden += 1
                out[host].more.append(out[i].tag.id)
                last[row] = max(last[row], out[host].x + chipWidth(out[host].more.count) - 4)
            }
        }
        return (out, hidden, used)
    }
    /// Source annotate.tsx greedy stacks and clock-aligned density rollups.
    public static func layout(
        _ tags: [UITimeTag], start: Double, end: Double, width: Double, style: Style = .auto, maxStack: Int = 3,
        pinStack: Int = 2, size: Double = 20, minGap: Double = 2, dayStart: Double = 0
    ) -> Layout {
        let width = width.isFinite ? max(0, width) : 0
        let rows = min(32, max(1, maxStack))
        let sorted = tags.enumerated().filter { $0.element.at.isFinite && ($0.element.end?.isFinite ?? true) }.sorted {
            $0.element.at == $1.element.at ? $0.offset < $1.offset : $0.element.at < $1.element.at
        }.map(\.element)
        let points = sorted.filter { $0.end == nil }.map {
            Point(tag: $0, x: x($0.at, start: start, end: end, width: width))
        }
        let spans = sorted.filter { $0.end != nil }
        func result(_ s: Style, _ p: [Point], _ n: Int, _ h: Int = 0, _ b: [Bin] = []) -> Layout {
            Layout(style: s, points: p, spans: spans, bins: b, rows: n, hidden: h)
        }
        if style == .dots { return result(.dots, points, points.isEmpty ? 0 : 1) }
        if style == .flags {
            var edge = -Double.infinity
            let out = points.map { p -> Point in
                var p = p
                let w = Double(p.tag.label.count) * 6.5 + 14
                p.flag = p.x >= edge + minGap && p.x + w <= width + 1
                if p.flag { edge = p.x + w }
                return p
            }
            return result(.flags, out, points.isEmpty ? 0 : 1, out.filter { !$0.flag }.count)
        }
        if style == .pins || style == .rug {
            let s = stacked(points, rows: rows, need: size + minGap)
            return result(style, s.points, s.rows, s.hidden)
        }
        if style == .auto {
            let a = stacked(points, rows: min(32, max(1, pinStack)), need: size + minGap)
            if a.hidden == 0 { return result(.pins, a.points, a.rows) }
            let b = stacked(points, rows: rows, need: size + minGap)
            if b.hidden == 0 { return result(.rug, b.points, b.rows) }
        }
        let perMinute = width / max(1, (end - start) / 60)
        let step = (steps.first { $0 * perMinute >= 34 } ?? 1440) * 60
        var groups: [Double: [String: [String]]] = [:]
        var kindOrder: [Double: [String]] = [:]
        for p in points {
            let from = dayStart + floor((p.tag.at - dayStart) / step) * step
            if groups[from]?[p.tag.kind] == nil { kindOrder[from, default: []].append(p.tag.kind) }
            groups[from, default: [:]][p.tag.kind, default: []].append(p.tag.id)
        }
        var bins: [Bin] = []
        var byID: [String: Int] = [:]
        for from in groups.keys.sorted() {
            let group = groups[from]!
            let order = kindOrder[from]!
            let kinds = order.sorted {
                group[$0]!.count == group[$1]!.count
                    ? order.firstIndex(of: $0)! < order.firstIndex(of: $1)! : group[$0]!.count > group[$1]!.count
            }
            let keep = kinds.count > rows ? Array(kinds.prefix(rows - 1)) : kinds
            let rest = Array(kinds.dropFirst(keep.count))
            func append(_ kind: String, _ ids: [String], _ row: Int) {
                for id in ids { byID[id] = bins.count }
                bins.append(
                    Bin(
                        from: from, to: from + step, kind: kind, ids: ids,
                        x: x(from + step / 2, start: start, end: end, width: width),
                        width: step / max(0.001, end - start) * width, row: row))
            }
            for (r, k) in keep.enumerated() { append(k, group[k]!, r) }
            if !rest.isEmpty { append("*", rest.flatMap { group[$0]! }, keep.count) }
        }
        return result(
            .rollup,
            points.map {
                var p = $0
                p.bin = byID[p.tag.id]
                return p
            }, (bins.map(\.row).max().map { $0 + 1 }) ?? 0, 0, bins)
    }
    /// Closest-pair merging, recomputing grown chip overlap after each merge.
    public static func clusters(
        _ tags: [UITimeTag], start: Double, end: Double, width: Double, size: Double = 10, gap: Double = 6
    ) -> [Mark] {
        var out = tags.sorted { $0.at < $1.at }.map {
            Mark(tags: [$0], from: $0.at, to: $0.at, x: x($0.at, start: start, end: end, width: width), width: size)
        }
        while out.count > 1 {
            var best: Int?
            var room = 0.0
            for i in 0..<(out.count - 1) {
                let d = out[i + 1].x - out[i].x - (out[i].width + out[i + 1].width) / 2 - gap
                if d < room {
                    best = i
                    room = d
                }
            }
            guard let i = best else { break }
            let a = out[i]
            let b = out[i + 1]
            let tags = a.tags + b.tags
            out.replaceSubrange(
                i...i + 1,
                with: [
                    Mark(
                        tags: tags, from: a.from, to: b.to,
                        x: (a.x * Double(a.tags.count) + b.x * Double(b.tags.count)) / Double(tags.count),
                        width: chipWidth(tags.count))
                ])
        }
        return out
    }
    public static func ribbon(_ states: [UITimeTag], start: Double, end: Double, width: Double, minPx: Double = 4)
        -> [Mark]
    {
        let sorted = states.sorted { $0.at < $1.at }
        let raw = sorted.enumerated().compactMap { i, t -> Mark? in
            let from = max(start, t.at)
            let to = min(end, t.end ?? (i + 1 < sorted.count ? sorted[i + 1].at : end))
            guard to > from else { return nil }
            return Mark(
                tags: [t], from: from, to: to, x: x(from, start: start, end: end, width: width),
                width: (to - from) / max(0.001, end - start) * width)
        }
        var out: [Mark] = []
        var i = 0
        while i < raw.count {
            if width <= 0 || raw[i].width >= minPx {
                out.append(raw[i])
                i += 1
                continue
            }
            var j = i
            while j + 1 < raw.count && raw[j + 1].width < minPx { j += 1 }
            let run = Array(raw[i...j])
            let from = run[0].from
            let to = run.last!.to
            let tw = (to - from) / max(0.001, end - start) * width
            let w = max(minPx, tw)
            out.append(
                Mark(
                    tags: run.flatMap(\.tags), from: from, to: to,
                    x: min(max(0, run[0].x + tw / 2 - w / 2), max(0, width - w)), width: w, mixed: run.count > 1))
            i = j + 1
        }
        return out
    }
    public static func room(style: Style, rows: Int) -> (top: Double, bottom: Double) {
        let rows = Double(max(1, rows))
        switch style {
        case .auto: return (54, 75)
        case .pins: return (8 + rows * 23, 0)
        case .rug, .rollup: return (6, rows * 23 + 6)
        case .flags: return (24, 0)
        case .dots: return (6, 0)
        }
    }
}
