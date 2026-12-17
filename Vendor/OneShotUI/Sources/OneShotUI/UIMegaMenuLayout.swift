import Foundation

extension UIMegaMenu {
    /// Providers return LOCAL content geometry, excluding the shared 16pt padding.
    /// revision must change when their content changes; theme-aware commands retain
    /// semantic inks and are re-resolved by the drawing layer's palette identity.
    public mutating func prepare(
        in rect: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard accepts(time), Self.valid(rect), Self.valid(viewport) else { return }
        lastTime = time
        bounds = rect
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        if let current, !items.indices.contains(current) || items[current].panel == nil {
            self.current = nil
            shown = nil
            closeAt = nil
            dropAt = nil
            pendingEntry = nil
            pendingFocus = nil
            outgoing = nil
            alphaTarget = 0
            alphaDuration = 0
        }
        if let outgoing, !items.indices.contains(outgoing.index) { self.outgoing = nil }
        let seen = rect.clipped(to: viewport)
        visible = available && seen.width > 0 && seen.height > 0
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if preparedChromeGeneration != chromeGeneration {
            for (key, commands) in [
                ("brand", brand?.commands ?? []), ("actions", actions?.commands ?? []), ("underlay", underlay),
            ] {
                var fingerprint = UIContentFingerprint("mega.native.chrome." + key)
                if let data = try? encoder.encode(commands) { fingerprint.append(data) }
                chromeRevisions[key] = fingerprint.value
            }
            preparedChromeGeneration = chromeGeneration
        }
        if !visible {
            pendingFocus = nil
            pendingEntry = nil
            pending.removeAll {
                if case .focus = $0 { return true }
                if case .reveal = $0 { return true }
                return false
            }
        }
        let useChrome = viewport.width >= 640
        let brandWidth = useChrome ? (brand?.width ?? 0) : 0
        let actionsWidth = useChrome ? (actions?.width ?? 0) : 0
        let key =
            items.map { $0.id + "/" + $0.label + "/" + String($0.panel != nil) }.joined(separator: "|") + "/"
            + String(coarse)
        if key != topMetricKey {
            topMetricKey = key
            topWidths = items.map {
                max(36, UIFeedbackText.width($0.label, size: 13) + 24 + ($0.panel == nil ? 0 : 16))
            }
            topTotal = topWidths.reduce(0, +) + Double(max(0, items.count - 1)) * 2
            metricRevision += 1
        }
        let left = rect.x + 16 + (brandWidth > 0 ? brandWidth + 20 : 0)
        let right = max(left, rect.x + rect.width - 16 - (actionsWidth > 0 ? actionsWidth + 8 : 0))
        navRect = Rect(left, rect.y + 8, max(0, right - left), 40)
        topScroll = min(max(0, topTotal - navRect.width), max(0, topScroll))
        var x = left - topScroll
        topRects = topWidths.map { width in
            defer { x += width + 2 }
            return Rect(x, rect.y + (coarse ? 8 : 10), width, coarse ? 40 : 36)
        }
        for (index, item) in items.enumerated() {
            for (suffix, target, duration) in [
                (".selected", current == index ? 1.0 : 0.0, 0.2),
                (".hover", hovered == id(for: .top(index)) ? 1.0 : 0.0, 0.15),
            ] {
                let key = item.id + suffix
                var motion = topMotion[key] ?? UIFeedbackValue(target)
                motion.retarget(target, at: time, duration: duration, curve: .standard, snap: !visible || reducedMotion)
                motion.advance(at: time, snap: !visible || reducedMotion)
                topMotion[key] = motion
            }
        }
        let maxWidth = max(200, rect.width - 16)
        let inner = max(0, maxWidth - 32)
        for (index, item) in items.enumerated() {
            guard let panel = item.panel else {
                content[index] = nil
                contentKeys[index] = nil
                continue
            }
            let width = min(maxWidth, max(32, panel.preferredWidth))
            let cacheKey = "\(item.id)/\(width)/\(viewport.width)/\(coarse)/\(panel.revision)"
            if contentKeys[index] != cacheKey {
                let proposed = panel.measure(min(inner, max(0, width - 32)), viewport.width, coarse)
                guard proposed.width.isFinite, proposed.height.isFinite, proposed.width >= 0, proposed.height >= 0,
                    proposed.links.allSatisfy({ Self.valid($0.rect) })
                else {
                    content[index] = nil
                    continue
                }
                content[index] = Content(
                    width: min(inner, proposed.width), height: proposed.height, commands: proposed.commands,
                    links: proposed.links)
                contentKeys[index] = cacheKey
                // Content identity includes payload bytes, not a revision counter
                // that can restart on another mounted component with the same ID.
                var fingerprint = UIContentFingerprint("mega.native.panel")
                fingerprint.append(item.id)
                fingerprint.append(panel.revision)
                fingerprint.append(width.bitPattern)
                fingerprint.append(viewport.width.bitPattern)
                fingerprint.append(coarse ? 1 : 0)
                if let data = try? encoder.encode(proposed.commands) { fingerprint.append(data) }
                contentRevisions[index] = fingerprint.value
                metricRevision += 1
            }
        }
        if let shown, items.indices.contains(shown), let prepared = content[shown] {
            let width = min(maxWidth, prepared.width + 32)
            let height = min(max(0, rect.height - 72), prepared.height + 32)
            let triggerLeft = topRects.indices.contains(shown) ? topRects[shown].x - rect.x : 0
            let left = max(8, min(rect.width - width - 8, triggerLeft - 20))
            let target = Rect(rect.x + left, rect.y + 64, width, height)
            if panelTarget != target {
                if !morph { rectFrom = target }
                panelTarget = target
            }
            panelScroll = min(max(0, prepared.height + 32 - height), max(0, panelScroll))
            let p =
                morph && !reducedMotion && visible
                ? UIFeedbackCurve.soft.value(min(1, max(0, (time - rectAt) / 0.4))) : 1
            panelRect = Rect.mix(rectFrom, panelTarget, p)
        } else {
            panelTarget = Rect(rect.x + 8, rect.y + 64, 0, 0)
            panelRect = panelTarget
        }
        if reducedMotion || !visible {
            alphaFrom = alphaTarget
            alphaDuration = 0
            morph = false
            outgoing = nil
            panelRect = panelTarget
        }
        if visible, available, let entry = pendingEntry, current == entry.0, let prepared = content[entry.0],
            let link = (entry.1 ? prepared.links.last : prepared.links.first)
        {
            pendingEntry = nil
            requestFocus(.link(entry.0, link.id))
        }
    }
    public mutating func advance(at time: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        self.visible = visible && available
        self.reducedMotion = reducedMotion
        if let closeAt, time >= closeAt {
            self.closeAt = nil
            propose(nil, at: time)
        }
        if let dropAt, time >= dropAt {
            self.dropAt = nil
            if current == nil {
                shown = nil
                outgoing = nil
            }
        }
        if let outgoing, time >= outgoing.at + 0.2 { self.outgoing = nil }
        if !visible || reducedMotion {
            alphaFrom = alphaTarget
            alphaDuration = 0
            morph = false
            outgoing = nil
            for key in topMotion.keys {
                if var motion = topMotion[key] {
                    motion.reset(motion.target)
                    topMotion[key] = motion
                }
            }
        }
        refresh()
        self.visible =
            visible && available && bounds.clipped(to: viewport).height > 0 && bounds.clipped(to: viewport).width > 0
    }
    public var tabStops: [String] {
        guard visible else { return [] }
        var result = items.indices.map { id(for: .top($0)) }
        if viewport.width >= 640 { result += orderedActionIDs.map { id(for: .action($0)) } }
        if let current { result += content[current]?.links.map { id(for: .link(current, $0.id)) } ?? [] }
        return result
    }
    public var panelContentHeight: Double { shown.flatMap { content[$0]?.height }.map { $0 + 32 } ?? 0 }
    public var orderedActionIDs: [String] {
        var known = Set<String>()
        var result: [String] = []
        for key in actionOrder where actionRegions[key] != nil && known.insert(key).inserted { result.append(key) }
        let remainder = actionRegions.keys.filter { !known.contains($0) }.sorted { a, b in
            let ar = actionRegions[a]!
            let br = actionRegions[b]!
            if ar.y != br.y { return ar.y < br.y }
            if ar.x != br.x { return ar.x < br.x }
            return a < b
        }
        result += remainder
        return result
    }
    public static func valid(_ rect: Rect) -> Bool {
        rect.isFinite && rect.width >= 0 && rect.height >= 0
    }
    public mutating func revealTop(_ index: Int) {
        guard topRects.indices.contains(index) else { return }
        let rect = topRects[index]
        if rect.x < navRect.x {
            topScroll = max(0, topScroll - (navRect.x - rect.x))
        } else if rect.x + rect.width > navRect.x + navRect.width {
            topScroll = min(
                max(0, topTotal - navRect.width), topScroll + rect.x + rect.width - navRect.x - navRect.width)
        }
    }
    public mutating func scrollResult(by delta: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double)
        -> ScrollResult
    {
        let dy = delta.isFinite ? delta : 0
        let dx = horizontal.isFinite ? horizontal : 0
        guard accepts(time), visible, x.isFinite, y.isFinite else {
            return .init(remainderVertical: dy, remainderHorizontal: dx)
        }
        lastTime = time
        if current != nil, panelRect.contains(x, y) {
            let old = panelScroll
            let result = UIScrollTransfer(delta: dy, offset: old, maximum: panelContentHeight - panelTarget.height)
            panelScroll = result.offset
            return .init(
                consumedVertical: panelScroll - old, remainderVertical: result.remainder, remainderHorizontal: dx)
        }
        if navRect.contains(x, y) {
            let old = topScroll
            let result = UIScrollTransfer(delta: dx, offset: old, maximum: topTotal - navRect.width)
            topScroll = result.offset
            refresh()
            return .init(
                consumedHorizontal: topScroll - old, remainderVertical: dy, remainderHorizontal: result.remainder)
        }
        return .init(remainderVertical: dy, remainderHorizontal: dx)
    }
}
