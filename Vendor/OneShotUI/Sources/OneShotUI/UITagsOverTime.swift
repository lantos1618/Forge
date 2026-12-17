import Foundation

/// Shared, native controller for the eight reference views. No timers or I/O.
public struct UITagsOverTime: Sendable {
    public enum View: String, CaseIterable, Sendable {
        case auto, pins, rug, flags, dots, rollup, ribbon, journal
        public var label: String {
            switch self {
            case .auto: "Auto"
            case .pins: "Pins"
            case .rug: "Rug"
            case .flags: "Flags"
            case .dots: "Bands"
            case .rollup: "Counts"
            case .ribbon: "State ribbon"
            case .journal: "Chart + journal"
            }
        }
        public var isChart: Bool { self != .ribbon && self != .journal }
        public var style: UITimeTags.Style { UITimeTags.Style(rawValue: rawValue) ?? .dots }
    }
    public enum Key: Sendable { case left, right, up, down, home, end, enter, escape }
    public enum Source: Sendable { case hover, focus, tap }
    public enum Effect: Sendable, Equatable {
        case none
        case selected(String)
        case edit(String)
        case deleted(String)
        case undone(String)
    }
    public struct LegendItem: Sendable { public var kind: UITimeTagKind, x, y, width: Double }
    public struct JournalRow: Sendable {
        public var tag: UITimeTag? = nil
        public var hour: Double? = nil
        public var y, height: Double
    }
    public struct Geometry: Sendable {
        public var chart, plot, lanes, journal: Rect, annotation: UITimeTags.Layout, laneRows: [[UITimeTags.Mark]],
            journalRows: [JournalRow], contentHeight: Double
    }
    public private(set) var view: View = .auto, busy = false, lanes = true
    private(set) var widthPercent = 100.0, byHour = false
    public private(set) var picked: String?, active: String?, removed = Set<String>(), lastDeleted: String?
    private(set) var journalScroll = 0.0, laneScroll = 0.0
    public private(set) var source: Source?
    private(set) var crosshair: Int?
    private(set) var visible = false, reducedMotion = false, coarseInput = false
    private let lightDay, busyDay: UITagsDay
    private let lightValues, busyValues: [Double], lightDomain, busyDomain: UIPlotDomain
    private struct LayoutKey: Equatable, Sendable {
        var width: Double, busy: Bool, view: View, lanes: Bool, percent: Double, hours: Bool, removed: Int, coarse: Bool
    }
    private var removalRevision = 0, preparedKey: LayoutKey?
    private(set) var layoutRevision = 0, glyphTargetRevision = 0
    private var cachedAnnotation: UITimeTags.Layout?, cachedAnnotationWidth = -1.0
    private var cachedLaneRows: [[UITimeTags.Mark]] = [], cachedLanes: [UITimeTagKind] = [],
        cachedJournalRows: [JournalRow] = [], cachedJournalTags: [UITimeTag] = [],
        cachedAnnotationTags: [UITimeTag] = []
    private var cachedLegend: [LegendItem] = []
    private var cachedRibbonHeight = 144.0
    private var cachedRegularPins: UITimeTags.Layout?, cachedCompactPins: UITimeTags.Layout?,
        cachedRegularStates: [UITimeTags.Mark] = [], cachedCompactStates: [UITimeTags.Mark] = []
    private var cachedGlyphTargets: [String: UITagGlyphMotion.Frame] = [:], cachedGlyphMembers: [String: [String]] = [:]
    private var preparedActive: String?, preparedCrosshair: Int?, hasPreparedActive = false
    private var cachedTipLines: [String: [String]] = [:]
    private func layoutKey(width: Double) -> LayoutKey {
        LayoutKey(
            width: width, busy: busy, view: view, lanes: lanes, percent: widthPercent, hours: byHour,
            removed: removalRevision, coarse: coarseInput)
    }
    private var cacheValid: Bool { preparedKey == layoutKey(width: preparedWidth) }
    public var plotDomain: UIPlotDomain { busy ? busyDomain : lightDomain }
    private(set) var descriptionLines: [String] = [], goodLines: [String] = [], breakLines: [String] = []
    private(set) var glyphMotion = UITagGlyphMotion()
    private var pickedTag: UITimeTag?
    private var proseKey = ""
    private var preparedWidth = 0.0, heightTarget = 0.0, heightFrom = 0.0, heightAt: Double?, lastTime = 0.0
    private var oldPoints: [Double] = [], spring = ControlSpring(1, style: .init(response: 0.6, damping: 0.9)),
        revealAt: Double?, seen = false
    private var hoverGuard: (Double, Double)?, lastPointer: (Double, Double)?
    private(set) var roomTop = 54.0, roomBottom = 75.0
    private var oldTop = 54.0, oldBottom = 75.0, roomAt: Double?
    public init(light: UITagsDay, busy: UITagsDay) {
        lightDay = light
        busyDay = busy
        lightValues = light.points.map(\.value)
        busyValues = busy.points.map(\.value)
        lightDomain = UIPlotDomain(lightValues, includeZero: true)
        busyDomain = UIPlotDomain(busyValues, includeZero: true)
        oldPoints = lightValues
    }
    public init(timeZone: TimeZone = .current) {
        self.init(light: .example(timeZone: timeZone), busy: .example(busy: true, timeZone: timeZone))
    }
    public var day: UITagsDay { busy ? busyDay : lightDay }
    public var journalTags: [UITimeTag] {
        if cacheValid { return cachedJournalTags }
        return day.tags.filter { Self.eventKinds.contains($0.kind) && !removed.contains($0.id) }
    }
    public static let eventKinds = ["water", "snack", "pushups", "smoke", "lunch"]
    public var kinds: [UITimeTagKind] { day.kinds }
    public var announcement: String { pickedTag.map { "Selected: " + $0.label + ", " + time($0.at) } ?? "" }
    public var isAnimating: Bool {
        visible && !reducedMotion
            && (spring.isAnimating || heightAt != nil || roomAt != nil || revealAt != nil || glyphMotion.isAnimating)
    }
    /// No live data interval. Host frame demand is finite and only while visible.
    public var nextDeadline: Double? { nil }
    public func time(_ seconds: Double) -> String {
        Date(timeIntervalSince1970: seconds).formatted(date: .omitted, time: .shortened)
    }
    public func describe(_ tag: UITimeTag) -> String {
        tag.label + ", " + time(tag.at) + (tag.end.map { " to " + time($0) + ", \(Int(($0-tag.at)/60)) min" } ?? "")
            + (tag.detail.isEmpty ? "" : ", " + tag.detail)
    }
    private mutating func invalidate(at now: Double) {
        prepare(width: preparedWidth, at: now, visible: visible, reducedMotion: reducedMotion, coarse: coarseInput)
    }
    public mutating func setView(_ next: View, at now: Double) {
        guard view != next else { return }
        view = next
        picked = nil
        pickedTag = nil
        active = nil
        source = nil
        crosshair = nil
        seen = false
        revealAt = nil
        glyphMotion = UITagGlyphMotion()
        invalidate(at: now)
    }
    public mutating func setBusy(_ next: Bool, at now: Double) {
        guard busy != next else { return }
        oldPoints = shownPoints()
        busy = next
        spring = ControlSpring(0, time: now, style: .init(response: 0.6, damping: 0.9))
        spring.retarget(1, at: now, reducedMotion: reducedMotion || !visible)
        active = nil
        source = nil
        crosshair = nil
        invalidate(at: now)
    }
    public mutating func setLanes(_ next: Bool, at now: Double) {
        guard view.isChart else { return }
        lanes = next
        invalidate(at: now)
    }
    public mutating func setWidth(_ value: Double, at now: Double) {
        guard value.isFinite else { return }
        widthPercent = min(100, max(35, value.rounded()))
        invalidate(at: now)
    }
    public mutating func setByHour(_ next: Bool, at now: Double) {
        byHour = next
        journalScroll = 0
        invalidate(at: now)
    }
    public mutating func activate(_ id: String?, via: Source = .focus) {
        guard id == nil || (day.tags + day.states).contains(where: { $0.id == id }) else { return }
        active = id
        source = id == nil ? nil : via
        crosshair = nil
        if view == .journal, let id { follow(id) }
    }
    @discardableResult public mutating func select(_ id: String) -> Effect {
        guard day.tags.contains(where: { $0.id == id }) else { return .none }
        picked = id
        pickedTag = day.tags.first { $0.id == id }
        activate(id, via: .tap)
        return .selected(id)
    }
    @discardableResult public mutating func delete(_ id: String) -> Effect {
        guard journalTags.contains(where: { $0.id == id }) else { return .none }
        removed.insert(id)
        removalRevision += 1
        lastDeleted = id
        if active == id { active = nil }
        clampScroll()
        return .deleted(id)
    }
    @discardableResult public mutating func undo() -> Effect {
        guard let id = lastDeleted else { return .none }
        removed.remove(id)
        removalRevision += 1
        lastDeleted = nil
        return .undone(id)
    }
    @discardableResult public mutating func edit(_ id: String) -> Effect {
        journalTags.contains(where: { $0.id == id }) ? .edit(id) : .none
    }
    public mutating func clearOutside() {
        if source == .tap {
            active = nil
            source = nil
        }
        crosshair = nil
    }
    public mutating func blur() {
        if source == .focus {
            active = nil
            source = nil
        }
    }
    public mutating func pointerLeave() {
        if source == .hover {
            active = nil
            source = nil
        }
        crosshair = nil
    }
    public mutating func pointerMoved(x: Double, y: Double) {
        if let guardAt = hoverGuard, guardAt.0 != x || guardAt.1 != y { hoverGuard = nil }
        lastPointer = (x, y)
    }
    public mutating func hover(_ id: String?) {
        guard hoverGuard == nil else { return }
        activate(id, via: .hover)
    }
    public mutating func inspectPoint(x: Double, in rect: Rect) {
        let g = geometry(in: rect)
        guard g.plot.width > 0 else { return }
        crosshair = min(
            day.points.count - 1, max(0, Int(((x - g.plot.x) / g.plot.width * Double(day.points.count - 1)).rounded())))
        active = nil
    }
    public mutating func scrollJournal(by delta: Double) {
        guard delta.isFinite else { return }
        journalScroll += delta
        clampScroll()
        hoverGuard = lastPointer
    }
    public mutating func scrollLanes(by delta: Double) {
        guard delta.isFinite else { return }
        laneScroll = min(0, max(0, laneScroll + delta))
    }
    private mutating func clampScroll() {
        let rows = journalRows()
        journalScroll = min(max(0, (rows.last.map { $0.y + $0.height } ?? 0) - 250), max(0, journalScroll))
    }
    private mutating func follow(_ id: String) {
        guard let row = journalRows().first(where: { $0.tag?.id == id }) else { return }
        if row.y < journalScroll { journalScroll = row.y }
        if row.y + row.height > journalScroll + 250 { journalScroll = row.y + row.height - 250 }
        hoverGuard = lastPointer
    }
    public func journalRows() -> [JournalRow] {
        if cacheValid { return cachedJournalRows }
        return makeJournalRows()
    }
    private func makeJournalRows() -> [JournalRow] {
        var rows: [JournalRow] = []
        var y = 0.0
        var hour: Double?
        for t in journalTags {
            let h = day.dayStart + floor((t.at - day.dayStart) / 3600) * 3600
            if byHour && hour != h {
                rows.append(JournalRow(hour: h, y: y, height: 28))
                y += 28
                hour = h
            }
            let rowHeight = coarseInput ? 40.0 : 36.0
            rows.append(JournalRow(tag: t, y: y, height: rowHeight))
            y += rowHeight
        }
        return rows
    }
    public func annotationTags() -> [UITimeTag] {
        if cacheValid { return cachedAnnotationTags }
        return view == .journal ? journalTags : day.tags.filter { view == .dots || $0.end == nil }
    }
    public func laneKinds() -> [UITimeTagKind] {
        if cacheValid { return cachedLanes }
        return kinds.filter {
            Self.eventKinds.contains($0.id) || (view == .dots && ["slouching", "moving", "lying"].contains($0.id))
        }
    }
    public func annotation(width: Double) -> UITimeTags.Layout {
        if cacheValid, width == cachedAnnotationWidth, let a = cachedAnnotation { return a }
        return UITimeTags.layout(
            annotationTags(), start: day.start, end: day.end, width: width, style: view.style, dayStart: day.dayStart)
    }
    public func targetHeight(width: Double) -> Double {
        let tabRows = ceil(Double(View.allCases.count) / Double(max(1, Int(max(0, width) / 94))))
        let description = Double(max(1, descriptionLines.count)) * 16 + 12
        let base = 76 + tabRows * 34 + description
        if view == .ribbon { return base + ribbonHeight(width: width) + 124 + notesHeight(width: width) }
        if view == .journal { return base + 36 + (width < 640 ? 512 : 250) + notesHeight(width: width) }
        let actual = width * (view == .auto ? widthPercent / 100 : 1)
        let left = lanes ? (actual < 480 ? 84.0 : 112.0) : 40
        let a =
            (cacheValid && width == preparedWidth)
            ? cachedAnnotation! : annotation(width: max(0, actual - left - (lanes ? 16 : 10)))
        let room = UITimeTags.room(style: view == .auto ? .auto : a.style, rows: view == .auto ? 3 : a.rows)
        return base + (view == .auto ? 52 : 0) + 220 + room.bottom + (lanes ? Double(laneKinds().count) * 26 + 16 : 0)
            + 10 + legendHeight(width: width) + notesHeight(width: width)
    }
    public func ribbonHeight(width: Double) -> Double {
        if cacheValid, width == preparedWidth { return cachedRibbonHeight }
        return makeRibbonHeight(width: width)
    }
    private func makeRibbonHeight(width: Double) -> Double {
        var x = 0.0
        var row = 0
        for k in kinds where ["posture", "slouching", "moving", "lying"].contains(k.id) {
            let minutes = day.states.filter { $0.kind == k.id }.reduce(0) { $0 + Int((($1.end ?? $1.at) - $1.at) / 60) }
            let label = k.label + " \(minutes) min"
            let w = Double(label.count) * 5.5 + 14
            if x > 0 && x + w > width {
                x = 0
                row += 1
            }
            x += w + 10
        }
        return 144 + Double(row) * 18
    }
    public func notesHeight(width: Double) -> Double {
        width < 640
            ? Double(goodLines.count + breakLines.count) * 16 + 138
            : Double(max(goodLines.count, breakLines.count)) * 16 + 100
    }
    public func legendItems(width: Double) -> [LegendItem] {
        if cacheValid, width == preparedWidth { return cachedLegend }
        return makeLegend(width: width)
    }
    public func legendHeight(width: Double) -> Double { legendItems(width: width).last.map { $0.y + 22 } ?? 0 }
    private func makeLegend(width: Double) -> [LegendItem] {
        guard view.isChart else { return [] }
        let legendKinds = kinds.filter {
            ["water", "snack", "pushups", "smoke"].contains($0.id)
                || (view == .dots && ["slouching", "moving", "lying", "lunch"].contains($0.id))
        }
        var x = 0.0
        var y = 0.0
        var out: [LegendItem] = []
        for k in legendKinds {
            let w = min(width, Double(k.label.count) * 6 + 26)
            if x > 0 && x + w > width {
                x = 0
                y += 22
            }
            out.append(LegendItem(kind: k, x: x, y: y, width: w))
            x += w + 12
        }
        return out
    }
    public func height(at now: Double) -> Double {
        guard let t = heightAt else { return heightTarget }
        return heightFrom + (heightTarget - heightFrom) * UIFeedbackCurve.easeOut.value((now - t) / 0.22)
    }
    /// Call once before drawing and after input. Lifecycle unavailability settles all finite motion.
    public mutating func prepare(
        width: Double, at now: Double, visible: Bool, reducedMotion: Bool, coarse: Bool = false
    ) {
        guard width.isFinite, now.isFinite else { return }
        let wasVisible = self.visible
        self.visible = visible
        self.reducedMotion = reducedMotion
        coarseInput = coarse
        lastTime = now
        preparedWidth = max(0, width)
        let changedLayout = preparedKey != layoutKey(width: preparedWidth)
        let changedActive = !hasPreparedActive || preparedActive != active
        let changedInspection = preparedCrosshair != crosshair
        if visible && reducedMotion { seen = true }
        let unfinished =
            spring.isAnimating || heightAt != nil || roomAt != nil || revealAt != nil || glyphMotion.isAnimating
        if !changedLayout && !changedActive && !changedInspection && !unfinished && (seen || !visible || reducedMotion)
        {
            return
        }
        let key = view.rawValue + "/\(preparedWidth)"
        if key != proseKey {
            proseKey = key
            let prose = view.prose
            let noteWidth = preparedWidth < 640 ? preparedWidth : max(1, (preparedWidth - 16) / 2)
            descriptionLines = TextTypography.chunks(
                prose.description, width: max(1, preparedWidth), size: 11, mono: false
            ).map(\.text)
            goodLines = TextTypography.chunks(prose.good, width: max(1, noteWidth - 20), size: 11, mono: false).map(
                \.text)
            breakLines = TextTypography.chunks(prose.breaks, width: max(1, noteWidth - 20), size: 11, mono: false).map(
                \.text)
        }
        if visible && reducedMotion { seen = true }
        if !visible || reducedMotion {
            spring.retarget(1, at: now, reducedMotion: true)
            heightAt = nil
            roomAt = nil
            revealAt = nil
            if wasVisible { seen = true }
        } else if !seen && view != .ribbon {
            seen = true
            oldPoints = Array(repeating: 0, count: day.points.count)
            spring = ControlSpring(0, time: now, style: .init(response: 0.6, damping: 0.9))
            spring.retarget(1, at: now)
            revealAt = now
        }
        spring.advance(to: now)
        if let t = revealAt, now - t >= 0.3 { revealAt = nil }
        if changedLayout { rebuildLayoutCache() }
        let a = cachedAnnotation!
        let room = UITimeTags.room(style: view == .auto ? .auto : a.style, rows: view == .auto ? 3 : a.rows)
        let ht = targetHeight(width: preparedWidth)
        if ht != heightTarget {
            let current = height(at: now)
            heightFrom = current
            heightTarget = ht
            heightAt = visible && !reducedMotion && current > 0 ? now : nil
        }
        if room.top != roomTop || room.bottom != roomBottom {
            let r = shownRoom()
            oldTop = r.top
            oldBottom = r.bottom
            roomTop = room.top
            roomBottom = room.bottom
            roomAt = visible && !reducedMotion && view != .auto ? now : nil
        }
        if let t = heightAt, now - t >= 0.22 { heightAt = nil }
        if let t = roomAt, now - t >= 0.25 { roomAt = nil }
        if !visible || reducedMotion {
            heightAt = nil
            roomAt = nil
        }
        if changedLayout {
            cachedGlyphTargets = glyphTargets()
            cachedGlyphMembers = [:]
            for p in cachedAnnotation!.points { cachedGlyphMembers["chart." + p.tag.id] = [p.tag.id] + p.more }
            for (prefix, pins) in [("ribbon.", cachedRegularPins), ("compact.", cachedCompactPins)] {
                for p in pins?.points ?? [] { cachedGlyphMembers[prefix + p.tag.id] = [p.tag.id] + p.more }
            }
            for tag in day.tags + day.states { cachedGlyphMembers["mark." + tag.id] = [tag.id] }
            glyphTargetRevision += 1
        }
        if changedLayout || changedActive {
            var targets = cachedGlyphTargets
            for key in targets.keys {
                let lit = cachedGlyphMembers[key]?.contains(active ?? "") == true
                targets[key]!.halo = lit ? 1 : 0
                targets[key]!.scale =
                    key.hasPrefix("mark.") ? 1 : (lit ? (key.hasPrefix("chart.") && a.style == .dots ? 1.5 : 1.18) : 1)
            }
            glyphMotion.prepare(targets, at: now, snap: !visible || reducedMotion)
            preparedActive = active
            hasPreparedActive = true
        } else {
            glyphMotion.advance(at: now, snap: !visible || reducedMotion)
        }
        if changedLayout || changedActive || changedInspection {
            prepareTips()
            preparedCrosshair = crosshair
        }
    }
    private static func tipKey(_ text: String, width: Double) -> String { "\(min(280,max(0,width)))|" + text }
    public func tooltipLines(_ text: String, width: Double) -> [String] {
        cachedTipLines[Self.tipKey(text, width: width)] ?? [text]
    }
    public func markDescription(_ tags: [UITimeTag]) -> String {
        tags.prefix(5).map(describe).joined(separator: "; ") + (tags.count > 5 ? "; +\(tags.count-5) more" : "")
    }
    private mutating func prepareTips() {
        let g = geometry(in: Rect(0, 0, preparedWidth, max(1, heightTarget)))
        var texts: [(String, Double)] = []
        if let i = crosshair, day.points.indices.contains(i) {
            texts.append((time(day.points[i].time) + ": Points " + String(day.points[i].value), g.plot.width))
        }
        if let active {
            if let tag = annotationTags().first(where: { $0.id == active }) {
                let extra =
                    g.annotation.bins.first { $0.ids.contains(tag.id) }.map {
                        ", \($0.ids.count) tags, " + time($0.from) + " to " + time($0.to)
                    } ?? ""
                texts.append((describe(tag) + extra, g.plot.width))
            }
            if let mark = g.laneRows.flatMap({ $0 }).first(where: { $0.tags.contains { $0.id == active } }) {
                texts.append((markDescription(mark.tags), g.lanes.width))
            }
            if view == .ribbon, let selected = (day.tags + day.states).first(where: { $0.id == active }) {
                for compact in [false, true] {
                    let w = compact ? max(0, min(320, preparedWidth) - 24) : preparedWidth
                    let states = ribbonStates(compact: compact, width: w)
                    let pins = ribbonPins(compact: compact, width: w)
                    let members =
                        states.first(where: { $0.tags.contains { $0.id == selected.id } })?.tags ?? pins.points.first(
                            where: { $0.tag.id == selected.id || $0.more.contains(selected.id) }).map { p in
                            [p.tag] + p.more.compactMap { a in day.tags.first { $0.id == a } }
                        } ?? [selected]
                    texts.append((markDescription(members), w))
                }
            }
        }
        cachedTipLines = [:]
        for (text, width) in texts {
            cachedTipLines[Self.tipKey(text, width: width)] = TextTypography.chunks(
                text, width: max(1, min(280, width) - 16), size: 11, mono: false
            ).map(\.text)
        }
    }
    private mutating func rebuildLayoutCache() {
        // Cache keys exclude hover, focus, scroll, lifecycle and finite motion clocks.
        let actual = preparedWidth * (view == .auto ? widthPercent / 100 : 1)
        let column = view == .journal && preparedWidth >= 640 ? max(0, preparedWidth * 0.64 - 16) : actual
        let left = lanes && view.isChart ? (actual < 480 ? 84.0 : 112.0) : 40
        let right = lanes && view.isChart ? 16.0 : 10.0
        let w = max(0, column - left - right)
        cachedJournalTags = day.tags.filter { Self.eventKinds.contains($0.kind) && !removed.contains($0.id) }
        cachedAnnotationTags = view == .journal ? cachedJournalTags : day.tags.filter { view == .dots || $0.end == nil }
        cachedLanes = kinds.filter {
            Self.eventKinds.contains($0.id) || (view == .dots && ["slouching", "moving", "lying"].contains($0.id))
        }
        cachedAnnotationWidth = w
        cachedAnnotation = UITimeTags.layout(
            cachedAnnotationTags, start: day.start, end: day.end, width: w, style: view.style, dayStart: day.dayStart)
        cachedLaneRows = view.isChart && lanes ? makeLaneRows(width: w, kinds: cachedLanes) : []
        cachedJournalRows = makeJournalRows()
        if view == .ribbon {
            for compact in [false, true] {
                let width = compact ? max(0, min(320, preparedWidth) - 24) : preparedWidth
                let pins = UITimeTags.layout(
                    day.tags.filter { $0.end == nil }, start: day.start, end: day.end, width: width, style: .rug,
                    maxStack: compact ? 1 : 2, size: compact ? 14 : 18, minGap: 10, dayStart: day.dayStart)
                let states = UITimeTags.ribbon(day.states, start: day.start, end: day.end, width: width)
                if compact {
                    cachedCompactPins = pins
                    cachedCompactStates = states
                } else {
                    cachedRegularPins = pins
                    cachedRegularStates = states
                }
            }
        } else {
            cachedRegularPins = nil
            cachedCompactPins = nil
            cachedRegularStates = []
            cachedCompactStates = []
        }
        cachedLegend = makeLegend(width: preparedWidth)
        cachedRibbonHeight = makeRibbonHeight(width: preparedWidth)
        preparedKey = layoutKey(width: preparedWidth)
        layoutRevision += 1
        clampScroll()
    }
    private func makeLaneRows(width: Double, kinds: [UITimeTagKind]) -> [[UITimeTags.Mark]] {
        kinds.map { k in
            let tags = day.tags.filter { $0.kind == k.id }
            let p = UITimeTags.clusters(tags.filter { $0.end == nil }, start: day.start, end: day.end, width: width)
            return
                (p
                + tags.filter { $0.end != nil }.map {
                    UITimeTags.Mark(
                        tags: [$0], from: $0.at, to: $0.end!,
                        x: UITimeTags.x($0.at, start: day.start, end: day.end, width: width),
                        width: max(8, ($0.end! - $0.at) / (day.end - day.start) * width))
                }).sorted { $0.from < $1.from }
        }
    }
    public func ribbonPins(compact: Bool, width: Double) -> UITimeTags.Layout {
        if cacheValid, width == (compact ? max(0, min(320, preparedWidth) - 24) : preparedWidth),
            let pins = compact ? cachedCompactPins : cachedRegularPins
        {
            return pins
        }
        return UITimeTags.layout(
            day.tags.filter { $0.end == nil }, start: day.start, end: day.end, width: width, style: .rug,
            maxStack: compact ? 1 : 2, size: compact ? 14 : 18, minGap: 10, dayStart: day.dayStart)
    }
    public func ribbonStates(compact: Bool, width: Double) -> [UITimeTags.Mark] {
        if cacheValid, width == (compact ? max(0, min(320, preparedWidth) - 24) : preparedWidth) {
            return compact ? cachedCompactStates : cachedRegularStates
        }
        return UITimeTags.ribbon(day.states, start: day.start, end: day.end, width: width)
    }
    private func glyphTargets() -> [String: UITagGlyphMotion.Frame] {
        let rect = Rect(0, 0, preparedWidth, max(1, heightTarget))
        let g = geometry(in: rect, roomOverride: (roomTop, roomBottom))
        var targets: [String: UITagGlyphMotion.Frame] = [:]
        func append(_ key: String, _ x: Double, _ y: Double, _ lit: Bool, _ dot: Bool = false) {
            targets[key] = .init(x: x, y: y, scale: lit ? (dot ? 1.5 : 1.18) : 1, halo: lit ? 1 : 0)
        }
        if view == .ribbon {
            for compact in [false, true] {
                let size = compact ? 14.0 : 18.0
                let stack = compact ? 1 : 2
                let w = compact ? max(0, min(320, preparedWidth) - 24) : preparedWidth
                let h = Double(stack) * (size + 6) + 4
                let pins = ribbonPins(compact: compact, width: w)
                for p in pins.points where !p.hidden {
                    append(
                        (compact ? "compact." : "ribbon.") + p.tag.id, p.x,
                        h - size / 2 - 4 - Double(p.row) * (size + 6),
                        active == p.tag.id || p.more.contains(active ?? ""))
                }
            }
        } else {
            let domain = plotDomain
            func lineY(_ t: Double) -> Double {
                let f = min(Double(day.points.count - 1), max(0, (t - day.start) / 60))
                let i = Int(f)
                let j = min(i + 1, day.points.count - 1)
                let v = day.points[i].value + (day.points[j].value - day.points[i].value) * (f - Double(i))
                return g.plot.y + (1 - domain.fraction(v)) * g.plot.height
            }
            for p in g.annotation.points
            where !p.hidden && g.annotation.style != .flags && g.annotation.style != .rollup {
                let y: Double
                if g.annotation.style == .pins {
                    y = max(g.chart.y + 10, lineY(p.tag.at) - 17 - Double(p.row) * 23)
                } else if g.annotation.style == .rug {
                    y = g.chart.y + (view == .journal ? 250 : 220) + 15.5 + Double(p.row) * 23
                } else {
                    y = lineY(p.tag.at)
                }
                append(
                    "chart." + p.tag.id, g.plot.x + p.x, y, active == p.tag.id || p.more.contains(active ?? ""),
                    g.annotation.style == .dots)
            }
        }
        for tag in day.tags + day.states {
            targets["mark." + tag.id] = .init(x: 0, y: 0, scale: 1, halo: active == tag.id ? 1 : 0)
        }
        return targets
    }
    public func shownRoom() -> (top: Double, bottom: Double) {
        guard let t = roomAt else { return (roomTop, roomBottom) }
        let p = min(1, max(0, (lastTime - t) / 0.25))
        let e = 1 - pow(1 - p, 3)
        return (oldTop + (roomTop - oldTop) * e, oldBottom + (roomBottom - oldBottom) * e)
    }
    public func shownPoints() -> [Double] {
        if !spring.isAnimating { return busy ? busyValues : lightValues }
        let p = spring.value
        return day.points.enumerated().map { i, t in
            let old = oldPoints.indices.contains(i) ? oldPoints[i] : t.value
            return old + (t.value - old) * p
        }
    }
    public func annotationOpacity() -> Double { revealAt.map { min(1, max(0, (lastTime - $0) / 0.3)) } ?? 1 }
    public func geometry(in rect: Rect) -> Geometry { geometry(in: rect, roomOverride: nil) }
    private func geometry(in rect: Rect, roomOverride: (Double, Double)?) -> Geometry {
        let tabRows = ceil(Double(View.allCases.count) / Double(max(1, Int(max(0, rect.width) / 94))))
        let base =
            rect.y + 76 + tabRows * 34 + (Double(max(1, descriptionLines.count)) * 16 + 12) + (view == .auto ? 52 : 0)
            + (view == .journal ? 36 : 0)
        let actual = rect.width * (view == .auto ? widthPercent / 100 : 1)
        let column = view == .journal && rect.width >= 640 ? max(0, rect.width * 0.64 - 16) : actual
        let left = lanes && view.isChart ? (actual < 480 ? 84.0 : 112.0) : 40
        let right = lanes && view.isChart ? 16.0 : 10.0
        let r = roomOverride.map { (top: $0.0, bottom: $0.1) } ?? shownRoom()
        let chartHeight = view == .journal ? 250.0 : 220.0
        let chart = Rect(rect.x, base, column, chartHeight + r.bottom)
        let plot = Rect(
            rect.x + min(column, left), base + 10 + r.top, max(0, column - left - right),
            max(0, chartHeight - 24 - 10 - r.top))
        let a = annotation(width: plot.width)
        let lane = Rect(
            rect.x, chart.y + chart.height + 12, actual, lanes && view.isChart ? Double(laneKinds().count) * 26 + 4 : 0)
        let laneRows =
            cacheValid && rect.width == preparedWidth
            ? cachedLaneRows : makeLaneRows(width: plot.width, kinds: laneKinds())
        let journal =
            rect.width >= 640
            ? Rect(rect.x + column + 16, base, max(0, rect.width - column - 16), 250)
            : Rect(rect.x, base + 262, rect.width, 250)
        return Geometry(
            chart: chart, plot: plot, lanes: lane, journal: journal, annotation: a, laneRows: laneRows,
            journalRows: journalRows(), contentHeight: height(at: lastTime))
    }
    /// One roving stop per plot. Vertical lane moves choose the nearest mark in time.
    @discardableResult public mutating func key(_ key: Key, group: String, in rect: Rect) -> Effect {
        if key == .escape {
            active = nil
            source = nil
            crosshair = nil
            return .none
        }
        if group == "views" {
            let all = View.allCases
            let i = all.firstIndex(of: view)!
            if key == .home {
                setView(all[0], at: lastTime)
            } else if key == .end {
                setView(all.last!, at: lastTime)
            } else if key == .left || key == .right {
                setView(all[(i + (key == .right ? 1 : all.count - 1)) % all.count], at: lastTime)
            }
            return .none
        }
        if group == "series" {
            if crosshair == nil && (key == .left || key == .right || key == .up || key == .down) {
                crosshair = 0
                active = nil
                return .none
            }
            let old = crosshair ?? 0
            switch key {
            case .home: crosshair = 0
            case .end: crosshair = day.points.count - 1
            case .left, .down: crosshair = max(0, old - 1)
            case .right, .up: crosshair = min(day.points.count - 1, old + 1)
            default: break
            }
            active = nil
            return .none
        }
        let g = geometry(in: rect)
        let rows: [[UITimeTags.Mark]]
        func singleton(_ tag: UITimeTag) -> UITimeTags.Mark {
            .init(tags: [tag], from: tag.at, to: tag.end ?? tag.at, x: 0, width: 0)
        }
        if group == "lanes" {
            rows = g.laneRows
        } else if group.hasPrefix("ribbon") {
            let compact = group.contains("compact")
            let w = compact ? max(0, min(320, rect.width) - 24) : rect.width
            let pins = ribbonPins(compact: compact, width: w)
            let marks = pins.points.filter { !$0.hidden }.map { p -> UITimeTags.Mark in
                let members = [p.tag] + p.more.compactMap { a in day.tags.first { $0.id == a } }
                return .init(tags: members, from: p.tag.at, to: members.map(\.at).max() ?? p.tag.at, x: p.x, width: 0)
            }
            rows = [
                marks, ribbonStates(compact: compact, width: w),
                compact ? [] : day.tags.filter { $0.kind == "lunch" }.map(singleton),
            ]
        } else {
            rows = [(group == "journal" ? journalTags : annotationTags()).map(singleton)]
        }
        let current = rows.enumerated().compactMap { ri, row in
            row.firstIndex(where: { $0.tags.contains { $0.id == active } }).map { (ri, $0) }
        }.first
        if key == .enter {
            if group.hasPrefix("ribbon") { return .none }
            if group == "lanes", let at = current, rows[at.0][at.1].tags.count > 1 { return .none }
            return active.map { select($0) } ?? .none
        }
        guard let first = rows.firstIndex(where: { !$0.isEmpty }) else { return .none }
        var ri = current?.0 ?? first
        var ci = current?.1 ?? (key == .end ? rows[first].count - 1 : 0)
        if current != nil {
            if (key == .up || key == .down) && rows.count > 1 {
                let step = key == .down ? 1 : -1
                let mark = rows[ri][ci]
                let time = (mark.from + mark.to) / 2
                var next = ri + step
                while rows.indices.contains(next) && rows[next].isEmpty { next += step }
                if rows.indices.contains(next) {
                    ri = next
                    ci =
                        rows[ri].indices.min(by: {
                            abs((rows[ri][$0].from + rows[ri][$0].to) / 2 - time)
                                < abs((rows[ri][$1].from + rows[ri][$1].to) / 2 - time)
                        }) ?? 0
                }
            } else if key == .home {
                ci = 0
            } else if key == .end {
                ci = rows[ri].count - 1
            } else if key == .left || key == .up {
                ci = max(0, ci - 1)
            } else if key == .right || key == .down {
                ci = min(rows[ri].count - 1, ci + 1)
            }
        }
        activate(rows[ri][ci].tags[0].id, via: .focus)
        return .none
    }
}
