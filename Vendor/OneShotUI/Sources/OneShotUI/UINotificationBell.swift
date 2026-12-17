import Foundation

/// Controlled NotificationBell from the pinned overlay source. Actions emit a
/// proposed item list; the owner applies it with synchronize(items:at:).
public struct UINotificationBell: Sendable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String, title: [StyledTextRun], body: [StyledTextRun], time: String, read: Bool
        public init(id: String, title: [StyledTextRun], body: [StyledTextRun] = [], time: String, read: Bool = false) {
            self.id = id
            self.title = title
            self.body = body
            self.time = time
            self.read = read
        }
        public init(id: String, title: String, body: String? = nil, time: String, read: Bool = false) {
            self.init(
                id: id, title: [StyledTextRun(title, .text)], body: body.map { [StyledTextRun($0, .muted)] } ?? [],
                time: time, read: read)
        }
        public var plainTitle: String { title.map(\.text).joined() }
    }
    public enum Effect: Sendable {
        case itemsChanged([Item])
        case focus(String)
        case revealPopup(Rect)
    }
    public enum Key: Sendable { case enter, space, escape, tab }
    public struct RowLayout: Sendable {
        public var id: String, bounds: Rect, title: [[StyledTextRun]], body: [[StyledTextRun]], time: [String]
    }
    private struct Digit: Sendable { var value, from, target, began: Double }
    private var digits: [Digit] = [], countText = ""
    private struct Row: Sendable { var item: Item, entered: Double, exit: Double?, dot: UIFeedbackValue }
    public private(set) var items: [Item], maximum: Int, isOpen = false, mounted = false
    private(set) var lastTime = 0.0
    private(set) var geometryRevision = 0, metricRevision = 0, popup: Rect?, rows: [RowLayout] = []
    private(set) var panelOpacity = 0.0, panelScale = 0.97, panelOffsetY = -4.0
    private var rowStates: [Row] = [], effects: [Effect] = [], width = -1.0, metricsItems: [Item] = []
    private var measuredRows: [RowLayout] = []
    private var visible = false, reduced = false, above = false, sideLocked = false, needsReveal = false
    private var panel = UIFeedbackValue(0), shakeAt: Double?, numberAt: Double?, badge = UIFeedbackValue(0),
        previousCount: Int, initialBadgePending = true
    private var cascadeAt: Double?, lastAnchor: Rect?, lastViewport: Rect?
    public init(items: [Item] = [], maximum: Int = 5) {
        self.items = items
        self.maximum = max(0, maximum)
        previousCount = items.filter { !$0.read }.count
        countText = String(previousCount)
        digits = countText.compactMap { $0.wholeNumberValue }.map {
            Digit(value: Double($0), from: Double($0), target: Double($0), began: 0)
        }
    }
    public var unread: Int { items.filter { !$0.read }.count }
    public var shown: [Item] { Array(items.prefix(maximum)) }
    public var isAnimating: Bool {
        visible
            && (panel.isAnimating || badge.isAnimating || shakeAt != nil || numberAt != nil
                || rowStates.contains {
                    $0.dot.isAnimating
                        || ($0.exit.map { lastTime - $0 < (reduced ? 0.001 : 0.15) }
                            ?? (mounted && lastTime - $0.entered < (reduced ? 0.001 : 0.35)))
                })
    }
    public var preferredFrameInterval: Double { 1 / 60 }
    public var nextDeadline: Double? {
        guard visible else { return nil }
        return cascadeAt.map { $0 + Double(shown.count) * 0.06 + 0.2 }.flatMap { $0 > lastTime ? $0 : nil }
    }
    public var bellRotation: Double {
        guard let at = shakeAt else { return 0 }
        let t = min(5, max(0, UIReactionMotion.easeOut((lastTime - at) / 0.5) * 5))
        let i = min(4, Int(t))
        let a = [0.0, -14, 12, -8, 6, 0]
        return (a[i] + (a[i + 1] - a[i]) * (t - Double(i))) * Double.pi / 180
    }
    public var displayedDigits: [Double] { digits.map(\.value) }
    public var numberProgress: Double {
        guard let at = numberAt else { return 1 }
        return min(1, max(0, (lastTime - at) / 0.6))
    }
    public var badgeProgress: Double { badge.value }
    public func dotScale(for id: String) -> Double? { rowStates.first { $0.item.id == id }?.dot.value }
    public func rowEntrance(for id: String) -> Double {
        guard let r = rowStates.first(where: { $0.item.id == id }) else { return 1 }
        return reduced
            ? (lastTime < r.entered ? 0 : 1)
            : UIFeedbackCurve.spring.value(min(1, max(0, (lastTime - r.entered) / 0.35)))
    }
    public mutating func synchronize(items: [Item], at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        advance(at: now, visible: visible, reducedMotion: reduced)
        let oldCount = unread
        self.items = items
        if unread != oldCount {
            if unread > 0 { retargetDigits(unread, at: now, snap: oldCount == 0 || !visible || reduced) }
            previousCount = oldCount
            numberAt = unread > 0 && visible && !reduced && digits.contains { $0.value != $0.target } ? now : nil
            badge.retarget(
                unread > 0 ? 1 : 0, at: now, duration: unread > 0 ? 0.4 : (reduced ? 0.1 : 0.15),
                curve: reduced ? .linear : .pop, snap: !visible || (reduced && unread > 0))
            if unread > oldCount { shakeAt = visible && !reduced ? now : nil }
        }
        reconcileRows(at: now)
        rebuildMetricsIfNeeded()
        updateRowGeometry()
    }
    private mutating func reconcileRows(at now: Double) {
        guard mounted, !items.isEmpty else {
            rowStates = []
            return
        }
        let selected = shown
        let ids = Set(selected.map(\.id))
        let old = rowStates
        var entering = Set<String>()
        var changedRead = Set<String>()
        let next: [Row] = selected.map { item in
            if var row = old.first(where: { $0.item.id == item.id }) {
                if row.item.read != item.read { changedRead.insert(item.id) }
                if row.exit != nil { entering.insert(item.id) }
                row.item = item
                row.exit = nil
                return row
            }
            entering.insert(item.id)
            return Row(item: item, entered: now, exit: nil, dot: UIFeedbackValue(item.read ? 0 : 1))
        }
        // Same merge order as motion.tsx presenceMerge: removed rows retain
        // their original place until their grid-row exit has completed.
        var out: [Row] = []
        var placed = Set<String>()
        var j = 0
        for var row in old {
            if !ids.contains(row.item.id) {
                if row.exit == nil { row.exit = now + Double(out.count) * 0.04 }
                out.append(row)
                continue
            }
            if placed.contains(row.item.id) { continue }
            while j < next.count {
                let n = next[j]
                j += 1
                out.append(n)
                placed.insert(n.item.id)
                if n.item.id == row.item.id { break }
            }
        }
        for n in next.dropFirst(j) where !placed.contains(n.item.id) { out.append(n) }
        for i in out.indices {
            if entering.contains(out[i].item.id) { out[i].entered = now + Double(i) * 0.04 }
            if changedRead.contains(out[i].item.id) {
                let target = out[i].item.read ? 0.0 : 1.0
                out[i].dot.retarget(
                    target, at: now + (cascadeAt == nil ? 0 : Double(i) * 0.06), duration: 0.3, curve: .spring,
                    snap: reduced || !visible)
            }
        }
        rowStates = out
    }
    public mutating func advance(at now: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        self.visible = visible
        reduced = reducedMotion
        if initialBadgePending {
            initialBadgePending = false
            badge.retarget(unread > 0 ? 1 : 0, at: now, duration: 0.4, curve: .pop, snap: !visible || reducedMotion)
        }
        panel.advance(at: now, snap: !visible)
        badge.advance(at: now, snap: !visible || (reducedMotion && badge.target > 0))
        if !visible || reducedMotion || shakeAt.map({ now - $0 >= 0.5 }) == true { shakeAt = nil }
        if !visible || reducedMotion || numberAt.map({ now - $0 >= 0.6 }) == true {
            numberAt = nil
            previousCount = unread
        }
        if let at = cascadeAt, now >= at + Double(shown.count) * 0.06 + 0.2 { cascadeAt = nil }
        for i in digits.indices {
            if !visible || reducedMotion {
                digits[i].value = digits[i].target
                digits[i].from = digits[i].target
                digits[i].began = now
            } else {
                let p = UIFeedbackCurve.easeOut.value((now - digits[i].began) / 0.6)
                digits[i].value = digits[i].from + (digits[i].target - digits[i].from) * p
            }
        }
        for i in rowStates.indices {
            rowStates[i].dot.advance(at: now, snap: !visible || reducedMotion)
            if !visible { rowStates[i].entered = now - 0.35 }
        }
        rowStates.removeAll { row in
            if let at = row.exit { return !visible || now - at >= (reducedMotion ? 0.001 : 0.15) }
            return false
        }
        if !isOpen && !panel.isAnimating {
            mounted = false
            rowStates = []
        }
        panelOpacity = max(0, min(1, panel.value))
        panelScale = reduced ? 1 : 0.97 + 0.03 * panel.value
        panelOffsetY = reduced ? 0 : (above ? 4 : -4) * (1 - panel.value)
        rebuildMetricsIfNeeded()
        updateRowGeometry()
    }
    private mutating func retargetDigits(_ count: Int, at now: Double, snap: Bool) {
        let next = String(count)
        let old = digits
        digits = Array(next).enumerated().compactMap { i, c in
            guard let target = c.wholeNumberValue else { return nil }
            let oldIndex = old.count - next.count + i
            let value = oldIndex >= 0 ? old[oldIndex].value : Double(target)
            return Digit(
                value: snap ? Double(target) : value, from: snap ? Double(target) : value, target: Double(target),
                began: now)
        }
        countText = next
    }
    public mutating func setOpen(_ open: Bool, id: String, at now: Double, restoreFocus: Bool = true) {
        guard now.isFinite, now >= lastTime, open != isOpen else { return }
        advance(at: now, visible: visible, reducedMotion: reduced)
        isOpen = open
        if open {
            mounted = true
            sideLocked = false
            needsReveal = true
            rowStates = []
            reconcileRows(at: now)
            effects.append(
                .focus(unread > 0 ? id + ".all" : shown.first.map { id + ".item." + $0.id } ?? id + ".panel"))
        } else if restoreFocus {
            effects.append(.focus(id + ".trigger"))
        }
        panel.retarget(
            open ? 1 : 0, at: now, duration: open ? (reduced ? 0.15 : 0.3) : (reduced ? 0.1 : 0.12),
            curve: reduced ? .linear : (open ? .spring : .ease), snap: !visible)
        advance(at: now, visible: visible, reducedMotion: reduced)
    }
    @discardableResult public mutating func activate(_ value: String, id: String, at now: Double) -> Bool {
        guard visible, now.isFinite, now >= lastTime else { return false }
        if value == id + ".trigger" {
            setOpen(!isOpen, id: id, at: now)
            return true
        }
        guard isOpen else { return false }
        if value == id + ".all", unread > 0 {
            cascadeAt = now
            effects.append(
                .itemsChanged(
                    items.map {
                        var n = $0
                        n.read = true
                        return n
                    }))
            return true
        }
        guard let n = shown.first(where: { value == id + ".item." + $0.id }) else { return false }
        effects.append(
            .itemsChanged(
                items.map {
                    var x = $0
                    if x.id == n.id { x.read = true }
                    return x
                }))
        return true
    }
    @discardableResult public mutating func key(_ key: Key, from value: String, id: String, at now: Double) -> Bool {
        guard visible, now.isFinite, now >= lastTime else { return false }
        switch key {
        case .escape:
            guard isOpen else { return false }
            setOpen(false, id: id, at: now)
            return true
        case .enter, .space: return activate(value, id: id, at: now)
        case .tab: return false
        }
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public func focusOrder(id: String) -> [String] {
        [id + ".trigger"] + (isOpen ? (unread > 0 ? [id + ".all"] : []) + shown.map { id + ".item." + $0.id } : [])
    }
    public mutating func preparePopup(anchor: Rect, viewport: Rect) {
        guard anchor.x.isFinite, anchor.y.isFinite, viewport.width.isFinite, viewport.height.isFinite else { return }
        let w = max(0, min(300, viewport.width - 32))
        if width != w {
            width = w
            metricsItems = []
            metricRevision += 1
        }
        rebuildMetricsIfNeeded()
        updateRowGeometry()
        let h = 40 + (items.isEmpty ? 116 : rows.reduce(0) { $0 + $1.bounds.height })
        let below = viewport.y + viewport.height - (anchor.y + anchor.height) - 6
        let top = anchor.y - viewport.y - 8
        if !sideLocked {
            above = below < h && top >= h
            sideLocked = isOpen
        }
        let next = Rect(
            max(viewport.x + 16, min(viewport.x + viewport.width - 16 - w, anchor.x)),
            above ? anchor.y - h - 8 : anchor.y + anchor.height + 6, w, h)
        if popup != next || lastAnchor != anchor || lastViewport != viewport {
            geometryRevision += 1
            popup = next
            lastAnchor = anchor
            lastViewport = viewport
        }
        if needsReveal, isOpen {
            effects.append(.revealPopup(next))
            needsReveal = false
        }
    }
    private mutating func rebuildMetricsIfNeeded() {
        let metricItems = rowStates.map(\.item)
        guard width >= 0, metricsItems != metricItems || measuredRows.count != metricItems.count else { return }
        metricsItems = metricItems
        metricRevision += 1
        var y = 40.0
        measuredRows = metricItems.map { item in
            let title = Self.wrap(item.title, width: max(1, width - 41.5), size: 13)
            let body = item.body.isEmpty ? [] : Self.wrap(item.body, width: max(1, width - 41.5), size: 12)
            let time = UIFeedbackText.lines(item.time, width: max(1, width - 41.5), size: 12)
            let h = 20 + Double(title.count) * 18 + Double(body.count + time.count) * 17
            defer { y += h }
            return RowLayout(id: item.id, bounds: Rect(0, y, width, h), title: title, body: body, time: time)
        }
    }
    private func exitProgress(_ row: Row) -> Double {
        guard let at = row.exit else { return 1 }
        return 1 - UIFeedbackCurve.easeOut.value((lastTime - at) / (reduced ? 0.001 : 0.15))
    }
    private mutating func updateRowGeometry() {
        var y = 40.0
        rows = measuredRows.map { base in
            var row = base
            let factor = rowStates.first { $0.item.id == base.id }.map { exitProgress($0) } ?? 1
            row.bounds.y = y
            row.bounds.height *= factor
            y += row.bounds.height
            return row
        }
    }
    private static func wrap(_ runs: [StyledTextRun], width: Double, size: Double) -> [[StyledTextRun]] {
        let lines = TextTypography.chunks(runs: runs, width: width, size: size, mono: false)
        return lines.map { line in
            let target = NSRange(location: line.start, length: (line.text as NSString).length)
            var offset = 0
            return runs.compactMap { run in
                let ns = run.text as NSString
                defer { offset += ns.length }
                let r = NSIntersectionRange(target, NSRange(location: offset, length: ns.length))
                guard r.length > 0 else { return nil }
                var result = run
                result.text = ns.substring(with: NSRange(location: r.location - offset, length: r.length))
                return result
            }
        }
    }
    public func drawTrigger<L: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        let value = id + ".trigger"
        let state: UIControls.State = focused == value ? .focused : (hovered == value ? .hovered : .normal)
        let first = list.hits.count
        UIControls.button("", in: rect, variant: .secondary, state: state, action: .choose, value: value, into: &list)
        let angle = bellRotation
        let icon = Rect(
            rect.x + (rect.width - 16) / 2 - 8 * sin(angle), rect.y + (rect.height - 16) / 2 + 8 * (cos(angle) - 1), 16,
            16)
        list.commands.append(.rotatedIcon(icon, .bell, .text, angle))
        if list.hits.count > first {
            list.hits[first].accessibility.label = "Notifications, \(unread) unread"
            list.hits[first].accessibility.expanded = isOpen
            list.hits[first].accessibility.controlsID = id + ".panel"
        }
        if badge.value > 0 {
            let text = countText
            let bw = max(20, Double(text.count) * 7.2 + 8)
            let scale = reduced ? 1 : max(0, badge.value)
            let r = Rect(rect.x + rect.width - bw / 2, rect.y - 6, bw, 20)
            var b = DrawingList<L.Action>(width: bw, height: 20)
            b.commands.append(.rounded(r, 10, .danger))
            b.commands.append(.roundedStroke(r.inset(1), 10, 2, .panel))
            // Right-keyed columns preserve each currently displayed fractional
            // position across rapid updates, matching CSS transform transitions.
            let number = Rect(r.x + (bw - Double(text.count) * 7.2) / 2, r.y + 4, Double(text.count) * 7.2, 11)
            for (i, d) in digits.enumerated() {
                var column = DrawingList<L.Action>(width: 7.2, height: 11)
                UIRollingNumber.drawFormatted(
                    "9", from: "0", interpolation: min(1, max(0, d.value / 9)), fontSize: 11,
                    in: Rect(number.x + Double(i) * 7.2, number.y, 7.2, 11), into: &column)
                for command in column.commands {
                    if case .centerText(let rect, let value, let size, _, let mono) = command {
                        b.commands.append(.centerText(rect, value, size, .panel, mono))
                    } else {
                        b.commands.append(command)
                    }
                }
            }
            UIFeedbackDrawing.append(
                b, scale: scale, anchor: .init(r.x + r.width / 2, r.y + r.height / 2),
                opacity: reduced ? badge.value : 1, interactive: false, clip: r, into: &list)
        }
    }
    public func drawPopup<L: ControlDrawing>(
        id: String, viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard mounted, visible, let popup, popup.width > 0, panelOpacity > 0 else { return }
        var b = DrawingList<L.Action>(width: popup.width, height: popup.height)
        b.commands.append(.backdrop(popup, 8, 1))
        b.commands.append(.rounded(popup, 8, .panel))
        b.commands.append(.roundedStroke(popup.inset(0.5), 8, 1, .line))
        b.commands.append(.clipRounded(popup, 8))
        let group = ControlRegion<L.Action>(
            popup, .choose, id + ".panel", accessibility: .init(label: "Notifications", role: .group, only: true))
        b.hits.append(group)
        b.commands.append(
            .styledText(
                Rect(popup.x + 12, popup.y + 11, max(0, popup.width - 132), 20),
                [StyledTextRun("Notifications", .text, style: TextStyle(bold: true))], 13, false))
        let all = id + ".all"
        let state: UIControls.State =
            unread == 0 ? .disabled : (focused == all ? .focused : (hovered == all ? .hovered : .normal))
        UIControls.button(
            "Mark all read", in: Rect(popup.x + max(0, popup.width - 116), popup.y + 6, min(108, popup.width), 28),
            variant: .ghost, state: state, action: .choose, value: all, into: &b)
        for i in b.hits.indices where b.hits[i].value == all { b.hits[i].accessibility.parentID = id + ".panel" }
        if unread == 0 {
            let disabled = ControlRegion<L.Action>(
                Rect(popup.x + max(0, popup.width - 116), popup.y + 6, min(108, popup.width), 28), .choose, all,
                accessibility: .init(
                    label: "Mark all read", parentID: id + ".panel", role: .button, enabled: false, only: true))
            b.hits.append(disabled)
        }
        b.commands.append(.line(popup.x, popup.y + 40, popup.x + popup.width, popup.y + 40, 1, .line))
        if items.isEmpty {
            b.commands.append(.icon(Rect(popup.x + popup.width / 2 - 12, popup.y + 60, 24, 24), .bell, .muted))
            b.commands.append(
                .centerText(
                    Rect(popup.x + 8, popup.y + 94, max(0, popup.width - 16), 22), "You’re all caught up", 13, .muted,
                    false))
        }
        for row in rows {
            guard let s = rowStates.first(where: { $0.item.id == row.id }) else { continue }
            let exit = exitProgress(s)
            let p = rowEntrance(for: row.id)
            let r = Rect(popup.x, popup.y + row.bounds.y, popup.width, row.bounds.height)
            let value = id + ".item." + row.id
            var rowList = DrawingList<L.Action>(width: r.width, height: r.height)
            rowList.commands.append(.clip(r))
            if hovered == value { rowList.commands.append(.fill(r, .raised)) }
            if focused == value { rowList.commands.append(.roundedStroke(r.inset(2), 4, 1.5, .accent)) }
            let d = max(0, s.dot.value)
            let dot = Rect(r.x + 12 + 3.5 * (1 - d), r.y + 14 + 3.5 * (1 - d), 7 * d, 7 * d)
            rowList.commands.append(.ellipse(dot, .accent))
            var y = r.y + 10
            for runs in row.title {
                rowList.commands.append(.styledText(Rect(r.x + 29.5, y, max(0, r.width - 41.5), 20), runs, 13, false))
                y += 18
            }
            for runs in row.body {
                rowList.commands.append(.styledText(Rect(r.x + 29.5, y, max(0, r.width - 41.5), 19), runs, 12, false))
                y += 17
            }
            for line in row.time {
                rowList.text(line, r.x + 29.5, y, max(0, r.width - 41.5), size: 12, ink: .muted)
                y += 17
            }
            let hit = ControlRegion<L.Action>(
                r, .choose, value,
                accessibility: .init(
                    label: s.item.plainTitle + (s.item.body.isEmpty ? "" : ", " + s.item.body.map(\.text).joined())
                        + ", " + s.item.time + (s.item.read ? ", read" : ", unread"), parentID: id + ".panel",
                    role: .button))
            rowList.hits.append(hit)
            rowList.commands.append(.unclip)
            UIFeedbackDrawing.append(
                rowList, dx: reduced ? 0 : -6 * (1 - p), opacity: max(0, min(1, p)) * exit,
                interactive: s.exit == nil && isOpen, clip: popup.clipped(to: viewport), into: &b)
            b.commands.append(.line(r.x, r.y + r.height, r.x + r.width, r.y + r.height, 1, .line))
        }
        b.commands.append(.unclip)
        list.commands.append(.clip(viewport))
        UIFeedbackDrawing.append(
            b, dy: panelOffsetY, scale: panelScale, anchor: .init(popup.x, popup.y + (above ? popup.height : 0)),
            opacity: panelOpacity, interactive: isOpen, clip: viewport, into: &list)
        list.commands.append(.unclip)
    }
}
