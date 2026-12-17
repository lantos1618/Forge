import Foundation

/// Squarified Treemap from OneShot UI 0.9.0 charts.tsx at
/// e264afeccfda37d0f828feabb68f981a0dc3839d. Geometry is computed on data/size
/// changes; the host supplies spring/cubic presentation progress and reveal.
public enum UITreemap {
    public enum Show: String, Sendable, CaseIterable { case value, percent }
    fileprivate struct Key: Sendable, Hashable {
        let label: String
        let occurrence: Int
    }
    public struct Tile: Sendable {
        /// Original input index, independent of descending geometry order.
        public let index: Int
        public let label: String
        /// Unit coordinates; translating the host card does not invalidate them.
        public let rect: Rect
        public let share, displayShare: Double
        fileprivate let key: Key
    }
    public struct Snapshot: Sendable {
        public let items: [UIChartSlice]
        public let tiles: [Tile]
        /// Largest first, with original input order breaking equal-value ties.
        public let order: [Int]
        public let shares: [Double]
        /// Nil when the finite values' total is not representable as a Double.
        /// Geometry remains valid because shares are calculated after scaling.
        public let total: Double?
        public let omittedCount: Int
        public var collapsed: Self { UITreemap.collapsed(self) }
    }
    public struct Mark: Sendable {
        public let index: Int
        public let rect, body: Rect
        public let showsLabel: Bool
        public let progress, displayShare: Double
    }
    public struct Layout: Sendable {
        public let marks: [Mark]
        public let bounds: Rect
    }
    private struct Area {
        let index: Int
        let value: Double
    }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 1 }

    /// UIChartSlice already converts negative/nonfinite values to zero. Zero
    /// shares are omitted without renumbering other categories. Labels identify
    /// categories during reflow; repeated labels are paired by occurrence.
    /// Only the supplied rectangle's aspect ratio is stored, not its origin.
    public static func snapshot(items: [UIChartSlice], in rect: Rect) -> Snapshot {
        let largest = items.map(\.value).max() ?? 0
        let scaled = items.map { largest > 0 ? $0.value / largest : 0 }
        let sum = scaled.reduce(0, +)
        let shares = scaled.map { sum > 0 ? $0 / sum : 0 }
        let order = items.indices.filter { shares[$0] > 0 }.sorted {
            items[$0].value == items[$1].value ? $0 < $1 : items[$0].value > items[$1].value
        }
        let rawTotal = largest * sum
        var occurrences: [String: Int] = [:]
        let keys = items.map { item in
            let n = occurrences[item.label, default: 0]
            occurrences[item.label] = n + 1
            return Key(label: item.label, occurrence: n)
        }
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0, !order.isEmpty else {
            return Snapshot(
                items: items, tiles: [], order: order, shares: shares, total: rawTotal.isFinite ? rawTotal : nil,
                omittedCount: items.count - order.count)
        }
        // Work at a maximum side of one, retaining physical aspect ratio while
        // avoiding pixel-area overflow. Normalize each output axis separately.
        let scale = max(rect.width, rect.height)
        let width = rect.width / scale
        let height = rect.height / scale
        var box = Rect(0, 0, width, height)
        var row: [Area] = []
        var out: [Tile] = []
        let sorted = order.map { Area(index: $0, value: shares[$0] * width * height) }
        func worst(_ row: [Area], side: Double) -> Double {
            let s = row.reduce(0.0) { $0 + $1.value }
            guard side > 0, s > 0 else { return .infinity }
            return row.map { a in max(side * side * a.value / (s * s), s * s / (side * side * a.value)) }.max()
                ?? .infinity
        }
        func lay(_ row: [Area], last: Bool = false) {
            let area = row.reduce(0.0) { $0 + $1.value }
            let wide = box.width >= box.height
            let side = wide ? box.height : box.width
            let available = wide ? box.width : box.height
            guard side > 0, area > 0 else { return }
            let thick = last ? available : min(available, area / side)
            guard thick > 0 else { return }
            var offset = 0.0
            for (i, a) in row.enumerated() {
                let length = i == row.count - 1 ? max(0, side - offset) : min(max(0, side - offset), a.value / thick)
                let tile =
                    wide ? Rect(box.x, box.y + offset, thick, length) : Rect(box.x + offset, box.y, length, thick)
                out.append(
                    Tile(
                        index: a.index, label: items[a.index].label,
                        rect: Rect(tile.x / width, tile.y / height, tile.width / width, tile.height / height),
                        share: shares[a.index], displayShare: shares[a.index], key: keys[a.index]))
                offset += length
            }
            box =
                wide
                ? Rect(box.x + thick, box.y, max(0, box.width - thick), box.height)
                : Rect(box.x, box.y + thick, box.width, max(0, box.height - thick))
        }
        for area in sorted {
            let side = min(box.width, box.height)
            if row.isEmpty || worst(row + [area], side: side) <= worst(row, side: side) {
                row.append(area)
            } else {
                lay(row)
                row = [area]
            }
        }
        if !row.isEmpty { lay(row, last: true) }
        return Snapshot(
            items: items, tiles: out, order: order, shares: shares, total: rawTotal.isFinite ? rawTotal : nil,
            omittedCount: items.count - order.count)
    }

    public static func collapsed(_ snapshot: Snapshot) -> Snapshot {
        let tiles = snapshot.tiles.map { tile in
            Tile(
                index: tile.index, label: tile.label,
                rect: Rect(tile.rect.x + tile.rect.width / 2, tile.rect.y + tile.rect.height / 2, 0, 0),
                share: tile.share, displayShare: 0, key: tile.key)
        }
        return Snapshot(
            items: snapshot.items, tiles: tiles, order: snapshot.order, shares: snapshot.shares, total: snapshot.total,
            omittedCount: snapshot.omittedCount)
    }
    /// Category identity follows labels across a shuffle. Target values, shares,
    /// selection indices and ordering remain exact throughout the visual morph.
    public static func interpolate(from: Snapshot, to: Snapshot, progress: Double) -> Snapshot {
        let p = unit(progress)
        let old = Dictionary(uniqueKeysWithValues: from.tiles.map { ($0.key, $0) })
        let tiles = to.tiles.map { tile -> Tile in
            let previous = old[tile.key]
            let start =
                previous?.rect ?? Rect(tile.rect.x + tile.rect.width / 2, tile.rect.y + tile.rect.height / 2, 0, 0)
            let share = previous?.displayShare ?? 0
            return Tile(
                index: tile.index, label: tile.label, rect: Rect.mix(start, tile.rect, p), share: tile.share,
                displayShare: share + (tile.displayShare - share) * p, key: tile.key)
        }
        return Snapshot(
            items: to.items, tiles: tiles, order: to.order, shares: to.shares, total: to.total,
            omittedCount: to.omittedCount)
    }
    public static func layout(_ snapshot: Snapshot, in rect: Rect, reveal: Double = 1, reducedMotion: Bool = false)
        -> Layout
    {
        let p = reducedMotion ? 1 : unit(reveal)
        let marks = snapshot.tiles.map { tile -> Mark in
            let full = Rect(
                rect.x + tile.rect.x * rect.width, rect.y + tile.rect.y * rect.height, tile.rect.width * rect.width,
                tile.rect.height * rect.height)
            let box = Rect(
                full.x + full.width * (1 - p) / 2, full.y + full.height * (1 - p) / 2, full.width * p, full.height * p
            ).clipped(to: rect)
            return Mark(
                index: tile.index, rect: box, body: box.inset(min(2 * p, min(box.width, box.height) / 2)),
                showsLabel: full.width > Double(tile.label.count) * 6.5 + 18 && full.height > 34, progress: p,
                displayShare: tile.displayShare)
        }
        return Layout(marks: marks, bounds: rect)
    }
    public static func index(atX x: Double, y: Double, layout: Layout) -> Int? {
        guard x.isFinite, y.isFinite, layout.bounds.contains(x, y) else { return nil }
        return layout.marks.reversed().first(where: {
            $0.rect.width > 0 && $0.rect.height > 0 && $0.rect.contains(x, y)
        })?.index
    }
    /// Matches the source's largest-first keyboard order while returning original
    /// input indices, so pointer and keyboard selection share the same payload.
    public static func navigate(_ selectedIndex: Int?, in snapshot: Snapshot, key: UIChartKey) -> Int? {
        let position = selectedIndex.flatMap { snapshot.order.firstIndex(of: $0) }
        return UIChartNavigation.index(position, count: snapshot.order.count, key: key).map { snapshot.order[$0] }
    }
    private static func value(_ number: Double, locale: Locale) -> String {
        number.formatted(.number.locale(locale).notation(.compactName).precision(.fractionLength(0...1)))
    }
    private static func percent(_ share: Double, locale: Locale) -> String {
        share.formatted(.percent.locale(locale).precision(.fractionLength(0)))
    }
    public static func summary(_ snapshot: Snapshot, selectedIndex: Int? = nil, locale: Locale = .current) -> String {
        if let i = selectedIndex, snapshot.order.contains(i) {
            return snapshot.items[i].label + ": " + value(snapshot.items[i].value, locale: locale) + ", "
                + percent(snapshot.shares[i], locale: locale) + " of total."
        }
        guard !snapshot.order.isEmpty else { return "Treemap. No positive values." }
        return "Treemap, \(snapshot.order.count) parts, largest first: "
            + snapshot.order.map { snapshot.items[$0].label + " " + percent(snapshot.shares[$0], locale: locale) }
            .joined(separator: ", ") + "."
    }
    public static func draw<List: ControlDrawing>(
        _ snapshot: Snapshot, id: String, in rect: Rect, selectedIndex: Int? = nil, focused: Bool = false,
        show: Show = .value, reveal: Double = 1, reducedMotion: Bool = false, locale: Locale = .current,
        into list: inout List
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let geometry = layout(snapshot, in: rect, reveal: reveal, reducedMotion: reducedMotion)
        let selected = selectedIndex.flatMap { snapshot.order.contains($0) ? $0 : nil }
        let group = ControlRegion<List.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(snapshot, selectedIndex: selected, locale: locale),
                help: "Arrow keys inspect tiles largest first. Home and End jump to the ends; Escape clears selection.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if focused { list.commands.append(.roundedStroke(rect.inset(0.5), 6, 1.5, .accent)) }
        if snapshot.order.isEmpty { list.commands.append(.centerText(rect, "No positive values", 11, .muted, false)) }
        for mark in geometry.marks where mark.rect.width > 0 && mark.rect.height > 0 && mark.progress > 0 {
            let item = snapshot.items[mark.index]
            let opacity = (selected == nil || selected == mark.index ? 1.0 : 0.7) * mark.progress
            let p = mark.progress
            if mark.body.width > 0, mark.body.height > 0 {
                list.commands.append(.rounded(mark.body, 8 * p, .text.opacity(opacity)))
                list.commands.append(.rounded(mark.body, 8 * p, item.color.opacity(0.72 * opacity)))
                if selected == mark.index {
                    list.commands.append(.roundedStroke(mark.body.inset(p), 7 * p, 2 * p, .panel))
                }
            }
            if mark.showsLabel, p > 0.05 {
                list.commands.append(.clipRounded(mark.body, 8 * p))
                list.text(
                    item.label, mark.body.x + 8 * p, mark.body.y + 6 * p, max(0, mark.body.width - 16 * p),
                    size: 12 * p, ink: .panel.opacity(opacity))
                let text =
                    show == .percent ? percent(mark.displayShare, locale: locale) : value(item.value, locale: locale)
                list.text(
                    text, mark.body.x + 8 * p, mark.body.y + 24 * p, max(0, mark.body.width - 16 * p), size: 12 * p,
                    ink: .panel.opacity(0.85 * opacity))
                list.commands.append(.unclip)
            }
            list.hits.append(
                ControlRegion(
                    mark.rect.clipped(to: rect), .choose, id + ".\(mark.index)", accessibility: .init(hidden: true)))
        }
        if let selected, let mark = geometry.marks.first(where: { $0.index == selected }), mark.progress > 0 {
            let width = min(206, max(0, rect.width - 12))
            let height = min(48, max(0, rect.height - 12))
            let anchor = mark.rect.x + mark.rect.width / 2
            let candidate = anchor + 12
            let x = max(rect.x + 6, min(rect.x + rect.width - width - 6, candidate))
            let y = max(rect.y + 6, min(rect.y + rect.height - height - 6, mark.rect.y + 8))
            let tip = Rect(x, y, width, height)
            let item = snapshot.items[selected]
            list.commands.append(.rounded(tip, 6, .raised))
            list.commands.append(.roundedStroke(tip.inset(0.5), 6, 1, .line))
            list.text(item.label, tip.x + 8, tip.y + 6, max(0, tip.width - 16), size: 11)
            list.text(
                value(item.value, locale: locale) + " · " + percent(snapshot.shares[selected], locale: locale),
                tip.x + 8, tip.y + 26, max(0, tip.width - 16), size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
    }
}
