import CoreText
import Foundation

/// MediaCard and skeleton, pinned media.tsx (OneShot UI 0.13.0,
/// 83a885a0c3893547752ca8f33aea8c3add2ede92). The article is not actionable.
public struct UIMediaCard: Sendable {
    public struct Content: Codable, Equatable, Sendable {
        public let imageKey, title, description, tag, duration, date, author: String?
        public init(
            imageKey: String? = nil, title: String? = nil, description: String? = nil, tag: String? = nil,
            duration: String? = nil, date: String? = nil, author: String? = nil
        ) {
            func bounded(_ text: String?) -> String? { text.map { String($0.prefix(4096)) } }
            self.imageKey = bounded(imageKey)
            self.title = bounded(title)
            self.description = bounded(description)
            self.tag = bounded(tag)
            self.duration = bounded(duration)
            self.date = bounded(date)
            self.author = bounded(author)
        }
        private enum CodingKeys: String, CodingKey { case imageKey, title, description, tag, duration, date, author }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                imageKey: try c.decodeIfPresent(String.self, forKey: .imageKey),
                title: try c.decodeIfPresent(String.self, forKey: .title),
                description: try c.decodeIfPresent(String.self, forKey: .description),
                tag: try c.decodeIfPresent(String.self, forKey: .tag),
                duration: try c.decodeIfPresent(String.self, forKey: .duration),
                date: try c.decodeIfPresent(String.self, forKey: .date),
                author: try c.decodeIfPresent(String.self, forKey: .author))
        }
    }
    public enum Effect: Equatable, Sendable { case bookmarkChange(Bool) }
    public struct Layout: Sendable {
        public let bounds, image, body, bookmark: Rect
        public let titleLines, descriptionLines: [String]
        public let dateY, titleY, descriptionY, authorY: Double
    }
    public private(set) var content: Content, loading: Bool, index: Int
    private(set) var controlledBookmark: Bool?, lastTime = 0.0, height = 0.0, metricRevision = 0, visible = false,
        reducedMotion = false, coarse = false
    public var bookmarked: Bool { controlledBookmark ?? ownBookmark }
    public var bookmarkLabel: String { content.title.map { "Bookmark " + $0 } ?? "Bookmark" }
    public var isAnimating: Bool {
        visible && !reducedMotion && ((loading) || entranceAt != nil || hoverAt != nil || popAt != nil)
    }
    public var nextDeadline: Double? {
        guard visible, !reducedMotion else { return nil }
        return [
            entranceAt.map { $0 + max(0.35, 0.4 + Double(index) * 0.07) }, hoverAt.map { $0 + 0.35 },
            popAt.map { $0 + 0.4 },
        ].compactMap { $0 }.min()
    }
    public var presentationOpacity: Double {
        guard let start = entranceAt else { return 1 }
        return UIFeedbackCurve.easeOut.value((lastTime - start - Double(index) * 0.07) / 0.4)
    }
    public var presentationY: Double {
        let entrance = entranceAt.map { 10 * (1 - Self.liftCurve.value((lastTime - $0) / 0.35)) } ?? 0
        return entrance + hoverValue
    }
    public var bookmarkScale: Double {
        guard let start = popAt else { return 1 }
        let value = Self.popCurve.value((lastTime - start) / 0.4) * 2
        return value <= 1 ? 0.7 + 0.45 * value : 1.15 - 0.15 * (value - 1)
    }
    private var ownBookmark: Bool, effects: [Effect] = [], hasPresented = false, entranceAt: Double?, hoverAt: Double?,
        popAt: Double?, hoverFrom = 0.0, hoverValue = 0.0, hoverTarget = 0.0, shimmerTime = 0.0
    private var measuredWidth = -1.0, measuredHeight = -1.0, measuredCoarse = false, preparedLoading: Bool?,
        local: [DrawCommand] = [], bones: [Rect] = [], titleLines: [String] = [], descriptionLines: [String] = [],
        dateY = 0.0, titleY = 0.0, descriptionY = 0.0, minimumFooterY = 0.0, articleLabel = "", contentSeed: UInt64 = 0
    public init(
        content: Content = Content(), loading: Bool = false, index: Int = 0, bookmarked: Bool? = nil,
        defaultBookmarked: Bool = false
    ) {
        self.content = content
        self.loading = loading
        self.index = max(0, min(128, index))
        controlledBookmark = bookmarked
        ownBookmark = defaultBookmarked
        fingerprint()
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, rect.x + rect.width, rect.y + rect.height].allSatisfy(\.isFinite)
            && rect.width >= 0 && rect.height >= 0
    }
    private mutating func fingerprint() {
        var hash = UIContentFingerprint("media-card.v1")
        for text in [
            content.imageKey, content.title, content.description, content.tag, content.duration, content.date,
            content.author,
        ] {
            hash.append(text == nil ? 0 : 1)
            if let text { hash.append(text) }
        }
        contentSeed = hash.value
        articleLabel = [content.date, content.title, content.description, content.author].compactMap { $0 }.joined(
            separator: " · ")
    }
    public mutating func replaceContent(_ next: Content, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        guard next != content else { return }
        content = next
        fingerprint()
        measuredWidth = -1
        local = []
    }
    public mutating func synchronize(bookmarked: Bool?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        controlledBookmark = bookmarked
    }
    public mutating func setLoading(_ value: Bool, at now: Double) {
        guard accepts(now), value != loading else { return }
        lastTime = now
        loading = value
        preparedLoading = nil
        local = []
        if value {
            hasPresented = false
            entranceAt = nil
            popAt = nil
            hoverAt = nil
            hoverValue = 0
            hoverTarget = 0
            hoverFrom = 0
        } else if visible {
            hasPresented = true
            entranceAt = reducedMotion ? nil : now
        }
    }
    @discardableResult public mutating func toggleBookmark(at now: Double) -> Bool {
        guard accepts(now), !loading else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let next = !bookmarked
        ownBookmark = next
        effects.append(.bookmarkChange(next))
        popAt = visible && !reducedMotion ? now : nil
        return true
    }
    @discardableResult public mutating func activate(_ value: String, id: String, at now: Double) -> Bool {
        guard value == id + ".bookmark" else { return false }
        return toggleBookmark(at: now)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, id: String, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard modifiers.isEmpty, focused == id + ".bookmark", key == .enter || key == .space else { return false }
        return toggleBookmark(at: now)
    }
    public mutating func hover(_ value: Bool, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let target = value && !loading ? -4.0 : 0
        guard target != hoverTarget else { return }
        hoverFrom = hoverValue
        hoverTarget = target
        hoverAt = visible && !reducedMotion ? now : nil
        if hoverAt == nil { hoverValue = target }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        let delta = visible && self.visible ? now - lastTime : 0
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible {
            shimmerTime = 0
            entranceAt = nil
            hoverAt = nil
            popAt = nil
            hoverValue = hoverTarget
            return
        }
        if loading {
            if !reducedMotion { shimmerTime += delta }
            return
        }
        if !hasPresented {
            hasPresented = true
            entranceAt = reducedMotion ? nil : now
        }
        if reducedMotion {
            entranceAt = nil
            hoverAt = nil
            popAt = nil
            hoverValue = hoverTarget
            return
        }
        if let start = entranceAt, now - start >= max(0.35, 0.4 + Double(index) * 0.07) { entranceAt = nil }
        if let start = hoverAt {
            if now - start >= 0.35 {
                hoverValue = hoverTarget
                hoverAt = nil
            } else {
                hoverValue = hoverFrom + (hoverTarget - hoverFrom) * Self.liftCurve.value((now - start) / 0.35)
            }
        }
        if let start = popAt, now - start >= 0.4 { popAt = nil }
    }
    private static let liftCurve = UISpringCurve(0.3), popCurve = UISpringCurve(0.5)
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    @discardableResult public mutating func measure(width: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, width >= 0, width <= 16384 else { return height }
        guard width != measuredWidth || coarse != measuredCoarse || preparedLoading != loading else { return height }
        measuredWidth = width
        measuredCoarse = coarse
        self.coarse = coarse
        preparedLoading = loading
        metricRevision += 1
        let inner = max(1, width - 26)
        let image = width * 0.75
        titleLines = content.title.map { UIFeedbackText.lines($0, width: inner, size: 14, bold: true) } ?? []
        descriptionLines = content.description.map { UIFeedbackText.lines($0, width: inner, size: 12) } ?? []
        var y = image + 12
        dateY = y
        if content.date != nil { y += 16.5 + 6 }
        titleY = y
        y += max(17.5, Double(titleLines.count) * 17.5)
        if content.description != nil { y += 6 }
        descriptionY = y
        y += Double(descriptionLines.count) * 17.4
        minimumFooterY = y + 6
        let loadedHeight = minimumFooterY + (coarse ? 34.0 : 28.0) + 12
        height = loading ? image + 139 : loadedHeight
        measuredHeight = -1
        local = []
        return height
    }
    public mutating func prepare(
        in bounds: Rect, at now: Double, visible: Bool = true, reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), Self.valid(bounds), bounds.width <= 16384, bounds.height <= 16384 else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        _ = measure(width: bounds.width, coarse: coarse)
        guard measuredHeight != bounds.height || local.isEmpty else { return }
        measuredHeight = bounds.height
        buildCommands()
    }
    public func layout(in bounds: Rect) -> Layout? {
        guard Self.valid(bounds), bounds.width == measuredWidth, bounds.height == measuredHeight else { return nil }
        let footerHeight = coarse ? 34.0 : 28.0
        let footerY = max(minimumFooterY, bounds.height - 12 - footerHeight)
        let tap = coarse ? 36.0 : 24.0
        return .init(
            bounds: bounds, image: Rect(bounds.x, bounds.y, bounds.width, bounds.width * 0.75),
            body: Rect(
                bounds.x, bounds.y + bounds.width * 0.75, bounds.width, max(0, bounds.height - bounds.width * 0.75)),
            bookmark: Rect(
                bounds.x + bounds.width - 12 - tap + (coarse ? 6 : 0),
                bounds.y + footerY + 6 + (footerHeight - 6 - tap) / 2, tap, tap), titleLines: titleLines,
            descriptionLines: descriptionLines, dateY: bounds.y + dateY, titleY: bounds.y + titleY,
            descriptionY: bounds.y + descriptionY, authorY: bounds.y + footerY + 6)
    }
    private mutating func buildCommands() {
        let bounds = Rect(0, 0, measuredWidth, measuredHeight)
        let image = Rect(0, 0, measuredWidth, measuredWidth * 0.75)
        let inner = max(0, measuredWidth - 26)
        var list = DrawingList<ControlAction>(width: bounds.width, height: bounds.height)
        list.commands = [.clipRounded(bounds, 12), .rounded(bounds, 12, .panel)]
        bones = []
        if loading {
            let y = image.height + 12
            bones = [
                image, Rect(13, y + 3, inner * 0.4, 10), Rect(13, y + 16.5 + 6 + 2, inner * 0.85, 14),
                Rect(13, y + 16.5 + 6 + 17.5 + 6 + 3, inner * 0.95, 10),
                Rect(13, y + 16.5 + 6 + 17.5 + 6 + 22, inner * 0.6, 10), Rect(13, bounds.height - 34, 22, 22),
                Rect(43, bounds.height - 28, inner / 3, 10),
            ]
            for (i, bone) in bones.enumerated() {
                list.commands.append(.rounded(bone, i == 5 ? 11 : i == 0 ? 0 : 4, .raised))
            }
        } else {
            list.commands.append(.fill(image, .raised))
            if let key = content.imageKey { list.commands.append(.preparedImage(image, key, 1)) }
            if let tag = content.tag {
                let width = min(max(0, bounds.width - 20), UIFeedbackText.width(tag, size: 11) + 12)
                let r = Rect(10, 10, width, 20)
                list.commands.append(.backdrop(r, 4, 0.5))
                list.commands.append(.rounded(r, 4, Ink(0, 0, 0, 0.5)))
                list.commands.append(.centerText(r, tag, 11, Ink(1, 1, 1), false))
            }
            if let duration = content.duration {
                let width = min(max(0, bounds.width - 20), Self.monoWidth(duration, size: 11) + 12)
                let r = Rect(bounds.width - 10 - width, image.height - 10 - 20.5, width, 20.5)
                list.commands.append(.rounded(r, 4, Ink(0, 0, 0, 0.65)))
                list.commands.append(.centerText(r, duration, 11, Ink(1, 1, 1), true))
            }
            if let date = content.date { list.text(date, 13, dateY, inner, size: 11, ink: .muted) }
            UIFeedbackText.draw(
                titleLines, in: Rect(13, titleY, inner, Double(titleLines.count) * 17.5), size: 14, pitch: 17.5,
                bold: true, into: &list)
            UIFeedbackText.draw(
                descriptionLines, in: Rect(13, descriptionY, inner, Double(descriptionLines.count) * 17.4), size: 12,
                pitch: 17.4, ink: .muted, into: &list)
            if let author = content.author, let layout = layout(in: bounds) {
                let r = Rect(13, layout.authorY, 22, 22)
                Self.avatar(author, in: r, coarse: coarse, into: &list)
                list.text(author, 43, r.y + 5, max(0, inner - 30 - (coarse ? 36 : 24) - 8), size: 12, ink: .muted)
            }
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(bounds.inset(0.5), 12, 1, .line))
        local = list.commands
    }
    private static func avatar<L: ControlDrawing>(_ name: String, in r: Rect, coarse: Bool, into list: inout L) {
        let hash = name.unicodeScalars.reduce(0) { sum, scalar in
            sum + Int(scalar.value > 0xFFFF ? (scalar.value - 0x10000) / 1024 + 0xD800 : scalar.value)
        }
        let index = hash % 6
        let tint: Ink = [.accent, .success, .warning, .danger, .syntaxString, .muted][index]
        let initials = name.split(separator: " ", omittingEmptySubsequences: false).prefix(2).compactMap(\.first).map(
            String.init
        ).joined().uppercased()
        let font = coarse ? 11.0 : 8.0
        list.commands.append(.ellipse(r, index == 5 ? .raised : .panel))
        if index != 5 { list.commands.append(.ellipse(r, tint.opacity(0.14))) }
        // Semantic inks retain palette dependence. Two same-glyph passes mix
        // source foreground colors without baking a fixed light/dark palette.
        list.commands.append(.centerText(r, initials, font, .text, false))
        list.commands.append(
            .centerText(r, initials, font, tint.opacity(index < 4 ? 0.78 : index == 4 ? 0.6 : 1), false))
    }
    private static func monoWidth(_ text: String, size: Double) -> Double {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([StyledTextRun(text, .text)], size: size, mono: true))
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
    private func bookmarkCommands() -> [DrawCommand] {
        // Exact icons.tsx bookmark path M6 3h12v18l-6-4-6 4z, viewBox24.
        let s = 15.0 / 24
        let points = [
            UIChartVertex(6 * s, 3 * s), .init(18 * s, 3 * s), .init(18 * s, 21 * s), .init(12 * s, 17 * s),
            .init(6 * s, 21 * s),
        ]
        let ink: Ink = bookmarked ? .text : .muted
        if bookmarked {
            return [
                .triangle(6 * s, 3 * s, 18 * s, 3 * s, 12 * s, 17 * s, ink),
                .triangle(18 * s, 3 * s, 18 * s, 21 * s, 12 * s, 17 * s, ink),
                .triangle(6 * s, 3 * s, 12 * s, 17 * s, 6 * s, 21 * s, ink),
            ]
        }
        let lines: [DrawCommand] = points.indices.map { i in
            let a = points[i]
            let b = points[(i + 1) % points.count]
            return .line(a.x, a.y, b.x, b.y, 2 * s, ink)
        }
        return lines + points.map { .ellipse(Rect($0.x - s, $0.y - s, 2 * s, 2 * s), ink) }
    }
    public func draw<L: ControlDrawing>(
        id: String, in bounds: Rect, focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard let geometry = layout(in: bounds), bounds.width > 0, bounds.height > 0, !local.isEmpty else { return }
        let y = presentationY
        let shown = Rect(bounds.x, bounds.y + y, bounds.width, bounds.height)
        let revision = UIContentFingerprint.mixed(contentSeed, UInt64(max(0, metricRevision)) * 2 + (loading ? 1 : 0))
        if !loading, hoverTarget != 0 {
            list.commands.append(
                .rounded(
                    Rect(shown.x, shown.y + 4, shown.width, shown.height), 12, Ink(0, 0, 0, 0.10 * presentationOpacity))
            )
        }
        list.commands.append(
            .layer(
                UIDrawingLayer(
                    id: id + ".body", revision: revision, width: bounds.width, height: bounds.height, in: shown,
                    opacity: presentationOpacity, commands: local)))
        if loading {
            if visible, !reducedMotion {
                let phase = (shimmerTime.truncatingRemainder(dividingBy: 1.3)) / 1.3
                let progress = UIFeedbackCurve.ease.value(phase)
                for bone in bones {
                    let r = Rect(bounds.x + bone.x, bounds.y + bone.y, bone.width, bone.height)
                    let shift = (progress * 2 - 1) * r.width
                    list.commands.append(.clipRounded(r, min(4, r.height / 2)))
                    list.commands.append(
                        .linearGradient(
                            Rect(r.x + shift, r.y, r.width, r.height), .init(0, 0), .init(1, 0),
                            [.init(0, .panel.opacity(0)), .init(0.5, .panel.opacity(0.7)), .init(1, .panel.opacity(0))])
                    )
                    list.commands.append(.unclip)
                }
            }
            let hit = ControlRegion<L.Action>(
                bounds, .choose, id + ".loading",
                accessibility: .init(label: "Loading", role: .group, only: true, busy: true))
            list.hits.append(hit)
            return
        }
        let article = ControlRegion<L.Action>(
            shown, .choose, id + ".article", accessibility: .init(label: articleLabel, role: .group, only: true))
        list.hits.append(article)
        let target = Rect(
            geometry.bookmark.x, geometry.bookmark.y + y, geometry.bookmark.width, geometry.bookmark.height)
        let scale = bookmarkScale
        let icon = Rect(
            target.x + (target.width - 15 * scale) / 2, target.y + (target.height - 15 * scale) / 2, 15 * scale,
            15 * scale)
        let value = id + ".bookmark"
        if hovered == value { list.commands.append(.rounded(target, 6, .raised)) }
        if focused == value { list.commands.append(.roundedStroke(target.inset(-2), 6, 2, .accent)) }
        list.commands.append(
            .layer(
                UIDrawingLayer(
                    id: id + ".bookmark-glyph", revision: bookmarked ? 1 : 0, width: 15, height: 15, in: icon,
                    opacity: presentationOpacity, commands: bookmarkCommands())))
        let hit = ControlRegion<L.Action>(
            target, .choose, value,
            accessibility: .init(
                label: bookmarkLabel, parentID: id + ".article", role: .toggleButton, pressed: bookmarked),
            keyboardID: value)
        list.hits.append(hit)
    }
}
