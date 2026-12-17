import Foundation

/// A copy-in profile block. The host supplies typed native content instead of a
/// ReactNode; the SDK never contains showcase names, posts or messages.
public struct UIProfileCard: Sendable {
    public enum Part: Sendable {
        case text(String)
        case post(title: String, date: String, color: Ink)
        case badges([String])
        case spacer(Double)
    }
    public struct Tab: Sendable {
        public let id, title: String
        public let parts: [Part]
        public init(_ id: String, _ title: String, parts: [Part] = []) {
            self.id = id
            self.title = title
            self.parts = parts
        }
    }
    public enum Effect: Sendable, Equatable {
        case followChange(Bool)
        case message
    }
    public let name: String, bio: [Part], pro: Bool, following: Double, projects: Double, tabs: [Tab]
    public private(set) var followers: Double, defaultFollowing: Bool, on: Bool
    public private(set) var navigation: UITabNavigation, panels = UITabPanels<[Part]>()
    public private(set) var contentHeight = 0.0
    private(set) var metricRevision = 0, lastTime = 0.0
    public var height: Double { contentHeight }
    public var count: Double { followers + (on && !defaultFollowing ? 1 : (!on && defaultFollowing ? -1 : 0)) }
    public var countText: String { roller.text }
    public var mountedPanelIDs: [String] { panels.mountedIDs }
    public var isAnimating: Bool { visible && (roller.isAnimating || navigation.isAnimating || followAt != nil) }
    public var nextDeadline: Double? { nil }
    private var roller: UIAnimatedNumber
    private var effects: [Effect] = [], visible = false, reducedMotion = false, coarse = false, hasPresented = false
    private var preparedWidth = -1.0, preparedSelected: String?, preparedOn: Bool?, preparedCount = "",
        followingText: String, projectsText: String
    private var followAt: Double?, nameWidth = 0.0, nameHeight = 24.0, nameGap = 8.0, badgeWidth = 34.0, bioY = 186.0,
        followButtonWidth = 96.0, statsY = 0.0, tabsY = 0.0, panelY = 0.0
    private var nameLines: [String] = []
    private var bioLayout: [PartLayout] = [], panelLayout: [PartLayout] = [], statPositions: [Double] = [],
        statWidths: [Double] = [], statNumberWidths: [Double] = [], tabFrames: [Rect] = []
    private var statsAccessibility = ""
    private struct PartLayout: Sendable {
        let part: Part, y, height: Double, lines: [String], widths: [Double], positions: [Rect]
    }
    public init(
        name: String, bio: String? = nil, pro: Bool = false, followers: Double, following: Double, projects: Double,
        tabs: [Tab] = [], defaultFollowing: Bool = false
    ) {
        self.init(
            name: name, bio: bio.map { [.text($0)] } ?? [], pro: pro, followers: followers, following: following,
            projects: projects, tabs: tabs, defaultFollowing: defaultFollowing)
    }
    public init(
        name: String, bio: [Part], pro: Bool = false, followers: Double, following: Double, projects: Double,
        tabs: [Tab] = [], defaultFollowing: Bool = false
    ) {
        self.name = name
        self.bio = bio
        self.pro = pro
        self.followers = followers
        self.following = following
        self.projects = projects
        self.tabs = tabs
        self.defaultFollowing = defaultFollowing
        on = defaultFollowing
        navigation = UITabNavigation(ids: tabs.map(\.id), selectedID: tabs.first?.id)
        roller = UIAnimatedNumber(UIProfileChecklistMetrics.compact(followers))
        followingText = UIProfileChecklistMetrics.number(following)
        projectsText = UIProfileChecklistMetrics.number(projects)
        panels.synchronize(ids: tabs.map(\.id), selectedID: tabs.first?.id) { id in
            tabs.first { $0.id == id }?.parts ?? []
        }
        statsAccessibility =
            UIProfileChecklistMetrics.number(followers) + (followers == 1 ? " follower" : " followers") + ", "
            + followingText + " following, " + projectsText + " projects"
    }
    /// React retains useState while the latest followers/defaultFollowing props
    /// determine the offset. Updating props never sends a follow callback.
    public mutating func synchronize(followers: Double, defaultFollowing: Bool, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        self.followers = followers
        self.defaultFollowing = defaultFollowing
        refreshCount(at: now)
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    private mutating func refreshCount(at now: Double) {
        let text = UIProfileChecklistMetrics.compact(count)
        if text != roller.text {
            roller.setText(text, at: now)
            preparedCount = ""
        }
        statsAccessibility =
            UIProfileChecklistMetrics.number(count) + (count == 1 ? " follower" : " followers") + ", " + followingText
            + " following, " + projectsText + " projects"
    }
    @discardableResult public mutating func toggle(at now: Double) -> Bool {
        guard accepts(now) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        on.toggle()
        refreshCount(at: now)
        followAt = visible && !reducedMotion ? now : nil
        effects.append(.followChange(on))
        return true
    }
    @discardableResult public mutating func message(at now: Double) -> Bool {
        guard accepts(now) else { return false }
        lastTime = now
        effects.append(.message)
        return true
    }
    @discardableResult public mutating func select(_ id: String, at now: Double) -> Bool {
        guard accepts(now), navigation.ids.contains(id) else { return false }
        _ = navigation.select(id, at: now)
        lastTime = now
        synchronizePanels()
        return true
    }
    @discardableResult public mutating func key(_ key: String, focused: String?, at now: Double) -> Bool {
        guard accepts(now), let focused, focused.hasPrefix("tab."),
            navigation.ids.contains(String(focused.dropFirst(4)))
        else { return false }
        let map: [UIKey: UITabNavigation.Key] = [
            .arrowLeft: .left, .arrowRight: .right, .home: .home, .end: .end, .enter: .enter, .space: .space,
        ]
        guard let k = UIKey(rawValue: key).flatMap({ map[$0] }) else { return false }
        navigation.focus(String(focused.dropFirst(4)))
        let handled = navigation.key(k, at: now)
        lastTime = now
        if handled { synchronizePanels() }
        return handled
    }
    private mutating func synchronizePanels() {
        let source = tabs
        panels.synchronize(ids: source.map(\.id), selectedID: navigation.selectedID) { id in
            source.first { $0.id == id }?.parts ?? []
        }
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    private static func parts(_ parts: [Part], width: Double) -> ([PartLayout], Double) {
        var layouts: [PartLayout] = []
        var y = 0.0
        for (index, part) in parts.enumerated() {
            var lines: [String] = []
            var widths: [Double] = []
            var positions: [Rect] = []
            var height = 0.0
            switch part {
            case .text(let text):
                lines = UIProfileChecklistMetrics.lines(text, width: width, size: 13)
                height = Double(lines.count) * 19.5
            case .post(let title, _, _):
                lines = UIProfileChecklistMetrics.lines(title, width: max(1, width - 58), size: 13)
                height = max(48, Double(lines.count) * 19.5 + 18) + 16 + (index + 1 < parts.count ? 1 : 0)
            case .badges(let labels):
                var x = 0.0
                var row = 0.0
                for label in labels {
                    let w = min(width, UIProfileChecklistMetrics.width(label, size: 11) + 16)
                    if x > 0 && x + w > width {
                        x = 0
                        row += 30
                    }
                    positions.append(Rect(x, row, w, 22))
                    widths.append(w)
                    x += w + 8
                }
                height = labels.isEmpty ? 0 : row + 22
            case .spacer(let value): height = value.isFinite ? max(0, value) : 0
            }
            layouts.append(.init(part: part, y: y, height: height, lines: lines, widths: widths, positions: positions))
            y += height
        }
        return (layouts, y)
    }
    @discardableResult public mutating func measure(width: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, width >= 0 else { return contentHeight }
        let selected = navigation.selectedID
        let text = roller.text
        guard
            width != preparedWidth || self.coarse != coarse || preparedSelected != selected || preparedCount != text
                || preparedOn != on
        else { return contentHeight }
        roller.prepare(fontSize: 14, mono: false, style: TextStyle(bold: true))
        preparedWidth = width
        self.coarse = coarse
        preparedSelected = selected
        preparedCount = text
        preparedOn = on
        metricRevision += 1
        let inner = max(0, width - 32)
        badgeWidth = pro ? min(34, inner) : 0
        nameGap = pro ? min(8, max(0, inner - badgeWidth)) : 0
        nameWidth = min(
            max(0, inner - badgeWidth - nameGap), UIProfileChecklistMetrics.width(name, size: 16, bold: true))
        nameLines = TextTypography.chunks(
            runs: [StyledTextRun(name, .text, style: TextStyle(bold: true))], width: max(1, nameWidth), size: 16,
            mono: false
        ).map(\.text)
        nameHeight = max(24, Double(nameLines.count) * 24)
        let nameBottom = 158 + nameHeight
        let b = Self.parts(bio, width: inner)
        bioLayout = b.0
        bioY = nameBottom + (bio.isEmpty ? 0 : 4)
        statsY = (bio.isEmpty ? nameBottom : bioY + b.1) + 12
        let intrinsic =
            UIProfileChecklistMetrics.width(on ? "Following" : "Follow", size: 12) + (on ? 19 : 0) + (coarse ? 32 : 24)
            + 2
        let available = max(96, inner - (coarse ? 40 : 30) - 8)
        followButtonWidth = max(96, min(intrinsic, available))
        let labels = ["followers", "following", "projects"]
        let numbers = [text, followingText, projectsText]
        statPositions = []
        statWidths = []
        statNumberWidths = []
        var x = 0.0
        var row = 0.0
        for i in 0..<3 {
            let nw = i == 0 ? roller.width : UIProfileChecklistMetrics.width(numbers[i], size: 14, bold: true)
            let w = nw + 4 + UIProfileChecklistMetrics.width(labels[i], size: 13)
            statNumberWidths.append(nw)
            if x > 0 && x + w > inner {
                x = 0
                row += 41
            }
            statPositions.append(x)
            statPositions.append(row)
            statWidths.append(w)
            x += w + 20
        }
        tabsY = statsY + row + 21 + 4 + 10
        tabFrames = []
        x = 0
        for tab in tabs {
            let w = UIProfileChecklistMetrics.width(tab.title, size: 13, bold: true)
            tabFrames.append(Rect(x, 0, w, coarse ? 40 : 36))
            x += w + 20
        }
        let p = Self.parts(panels.visibleID.flatMap { panels.value(for: $0) } ?? [], width: inner)
        panelLayout = p.0
        panelY = tabsY + (coarse ? 40 : 36) + 12
        contentHeight = tabs.isEmpty ? statsY + row + 21 + 4 + 16 : panelY + max(78, p.1) + 16
        roller.prepare(fontSize: 14, mono: false, style: TextStyle(bold: true))
        return contentHeight
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        if visible && !hasPresented {
            hasPresented = true
            if !reducedMotion { followAt = now }
        }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        roller.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        navigation.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !visible || reducedMotion || followAt.map({ now - $0 >= 0.35 }) == true { followAt = nil }
    }
    public mutating func prepare(
        in rect: Rect, at now: Double, visible: Bool = true, reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), UIProfileChecklistMetrics.valid(rect) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        _ = measure(width: rect.width, coarse: coarse)
        navigation.prepare(frames: tabFrames, viewportLength: max(0, rect.width - 32), at: now)
    }
    private static func drawParts<List: ControlDrawing>(
        _ parts: [PartLayout], x: Double, y: Double, width: Double, opacity: Double = 1, into list: inout List
    ) {
        for layout in parts {
            let top = y + layout.y
            switch layout.part {
            case .text:
                for (i, line) in layout.lines.enumerated() {
                    list.text(line, x, top + Double(i) * 19.5, width, size: 13, ink: .muted.opacity(opacity))
                }
            case .post(_, let date, let color):
                list.commands.append(.rounded(Rect(x, top + 8, 48, 48), 6, color.opacity(0.8 * opacity)))
                for (i, line) in layout.lines.enumerated() {
                    list.commands.append(
                        .styledText(
                            Rect(x + 58, top + 8 + Double(i) * 19.5, max(0, width - 58), 20),
                            [StyledTextRun(line, .text.opacity(opacity), style: TextStyle(bold: true))], 13, false))
                }
                list.text(
                    date, x + 58, top + 8 + Double(layout.lines.count) * 19.5, max(0, width - 58), size: 12,
                    ink: .muted.opacity(opacity))
                if layout.y + layout.height < (parts.last.map { $0.y + $0.height } ?? 0) {
                    list.commands.append(
                        .line(
                            x, top + layout.height - 0.5, x + width, top + layout.height - 0.5, 1,
                            .line.opacity(opacity)))
                }
            case .badges(let labels):
                for (i, label) in labels.enumerated() {
                    let r = layout.positions[i]
                    UIControls.badge(label, in: Rect(x + r.x, top + r.y, r.width, r.height), into: &list)
                }
            case .spacer: break
            }
        }
    }
    public func draw<List: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, hovered: String? = nil, into list: inout List
    ) {
        guard rect.width == preparedWidth, rect.width > 0, rect.height > 0 else { return }
        list.commands.append(.clipRounded(rect, 10))
        list.commands.append(.rounded(rect, 10, .panel))
        let cover = Rect(rect.x, rect.y, rect.width, 110)
        let ends = UILinearGradient.endpoints(in: cover, cssAngle: 120)
        list.fill(cover, .hex(0))
        list.commands.append(
            .linearGradient(
                cover, ends.0, ends.1,
                [
                    UIGradientStop(0, .accent.opacity(0.8)), UIGradientStop(0.6, .success),
                    UIGradientStop(1, .syntaxString),
                ]))
        let x = rect.x + 16
        let w = max(0, rect.width - 32)
        let avatar = Rect(x, rect.y + 74, 76, 76)
        UIAvatar.draw(UIAvatarPerson(name), id: id + ".avatar", in: avatar, into: &list)
        list.commands.append(.arc(avatar.inset(2), 0, 2 * Double.pi, 4, .panel))
        let h = coarse ? 40.0 : 30.0
        let messageWidth = coarse ? 40.0 : 30.0
        let followWidth = followButtonWidth
        let buttonY = rect.y + 150 - h
        let followX = x + w - followWidth
        func state(_ suffix: String) -> UIControls.State {
            focused == id + suffix ? .focused : (hovered == id + suffix ? .hovered : .normal)
        }
        UIControls.button(
            "", in: Rect(max(x, followX - 8 - messageWidth), buttonY, messageWidth, h), state: state(".message"),
            icon: .message, action: .choose, value: id + ".message", accessibilityLabel: "Message " + name, into: &list)
        let scale =
            followAt.map {
                0.92 + 0.08 * UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.follow, (lastTime - $0) / 0.35)
            } ?? 1
        let button = Rect(followX, buttonY, followWidth, h)
        let drawButton = Rect(
            button.x + button.width * (1 - scale) / 2, button.y + button.height * (1 - scale) / 2, button.width * scale,
            button.height * scale)
        let first = list.hits.count
        UIControls.button(
            on ? "Following" : "Follow", in: drawButton, variant: on ? .secondary : .primary, state: state(".follow"),
            icon: on ? .check : nil, action: .toggle, value: id + ".follow", into: &list)
        if list.hits.count > first {
            list.hits[first].rect = button
            list.hits[first].accessibility.role = .toggleButton
            list.hits[first].accessibility.pressed = on
        }
        for (index, line) in nameLines.enumerated() {
            list.commands.append(
                .styledText(
                    Rect(x, rect.y + 158 + Double(index) * 24, nameWidth, 24),
                    [StyledTextRun(line, .text, style: TextStyle(bold: true))], 16, false))
        }
        if pro {
            UIControls.badge(
                "Pro", tone: .information,
                in: Rect(x + nameWidth + nameGap, rect.y + 158 + (nameHeight - 20) / 2, badgeWidth, 20), into: &list)
        }
        Self.drawParts(bioLayout, x: x, y: rect.y + bioY, width: w, into: &list)
        let numbers = [roller.text, followingText, projectsText]
        let labels = ["followers", "following", "projects"]
        for i in 0..<3 {
            let sx = x + statPositions[i * 2]
            let sy = rect.y + statsY + statPositions[i * 2 + 1]
            let nw = statNumberWidths[i]
            if i == 0 {
                roller.draw(in: Rect(sx, sy + 3, nw, 18), ink: .text, alignment: .leading, into: &list)
            } else {
                list.commands.append(
                    .styledText(
                        Rect(sx, sy, nw, 22), [StyledTextRun(numbers[i], .text, style: TextStyle(bold: true))], 14,
                        false))
            }
            list.text(labels[i], sx + nw + 4, sy + 1, max(0, w - (sx - x) - nw - 4), size: 13, ink: .muted)
        }
        let stat = ControlRegion<List.Action>(
            Rect(x, rect.y + statsY, w, 21), .choose, id + ".stats",
            accessibility: .init(label: statsAccessibility, role: .staticText, only: true))
        list.hits.append(stat)
        if !tabs.isEmpty {
            let ty = rect.y + tabsY
            let offset = navigation.scrollOffset
            list.commands.append(.clip(Rect(x, ty, w, coarse ? 40 : 36)))
            list.commands.append(.line(x, ty + (coarse ? 40 : 36), x + w, ty + (coarse ? 40 : 36), 1, .line))
            for (i, tab) in tabs.enumerated() {
                let local = tabFrames[i]
                let r = Rect(x + local.x - offset, ty, local.width, local.height)
                let value = id + ".tab." + tab.id
                list.text(
                    tab.title, r.x, r.y + 8, r.width, size: 13, ink: navigation.selectedID == tab.id ? .text : .muted)
                let target = r.clipped(to: Rect(x, ty, w, r.height))
                if target.width > 0 {
                    let hit = ControlRegion<List.Action>(
                        target, .choose, value,
                        accessibility: .init(
                            label: tab.title, role: .tab, checked: navigation.selectedID == tab.id,
                            controlsID: id + ".panel." + tab.id))
                    list.hits.append(hit)
                }
                if focused == value { list.commands.append(.roundedStroke(r.inset(1), 3, 1.5, .accent)) }
            }
            if let r = navigation.indicatorRect {
                list.commands.append(.rounded(Rect(x + r.x - offset, ty + r.height - 1, r.width, 2), 1, .text))
            }
            list.commands.append(.unclip)
            Self.drawParts(
                panelLayout, x: x, y: rect.y + panelY + navigation.panelY, width: w, opacity: navigation.panelOpacity,
                into: &list)
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(rect.inset(0.5), 10, 1, .line))
    }
}
