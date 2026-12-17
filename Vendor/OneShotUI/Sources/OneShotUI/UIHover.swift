import Foundation

/// Deterministic hover/focus intent. Escape suppresses reopening until the trigger is left.
public struct UIHoverIntent: Sendable {
    public private(set) var isOpen = false
    public private(set) var pinned = false
    public private(set) var active = false
    public private(set) var deadline: Double?
    private var opening = false
    private var suppressed = false
    private var changedAt = 0.0, from = 0.0, to = 0.0
    public let openDelay, closeDelay: Double
    public init(openDelay: Double = 0.4, closeDelay: Double = 0) {
        self.openDelay = max(0, openDelay)
        self.closeDelay = max(0, closeDelay)
    }
    public func opacity(at time: Double, reduceMotion: Bool = false) -> Double {
        if reduceMotion { return isOpen ? 1 : 0 }
        let t = min(1, max(0, (time - changedAt) / 0.12))
        let p = 1 - pow(1 - t, 3)
        return from + (to - from) * p
    }
    public func isAnimating(at time: Double) -> Bool { time - changedAt < 0.12 && from != to }
    private mutating func show(_ shown: Bool, at time: Double) {
        guard isOpen != shown else { return }
        from = opacity(at: time)
        to = shown ? 1 : 0
        changedAt = time
        isOpen = shown
    }
    @discardableResult public mutating func update(active: Bool, at time: Double) -> Bool {
        guard time.isFinite else { return false }
        let before = isOpen
        advance(at: time)
        guard active != self.active else { return before != isOpen }
        self.active = active
        if !active { suppressed = false }
        if pinned {
            deadline = nil
            return true
        }
        opening = active
        deadline = active && suppressed ? nil : time + (active ? openDelay : closeDelay)
        advance(at: time)
        return true
    }
    @discardableResult public mutating func advance(at time: Double) -> Bool {
        guard time.isFinite, let deadline, time >= deadline else { return false }
        self.deadline = nil
        show(opening, at: deadline)
        return true
    }
    public mutating func dismiss(at time: Double) {
        deadline = nil
        pinned = false
        suppressed = active
        show(false, at: time)
    }
    public mutating func togglePin(at time: Double) {
        deadline = nil
        pinned.toggle()
        suppressed = active
        show(pinned, at: time)
    }
    public mutating func tap(at time: Double, autoHide: Double = 0) {
        deadline = nil
        pinned = false
        suppressed = active
        show(!isOpen, at: time)
        if isOpen, autoHide > 0 {
            opening = false
            deadline = time + autoHide
        }
    }
}

public enum UIFloatingSide: Sendable { case top, bottom, left, right }
public struct UIFloatingLayout: Sendable {
    public let rect: Rect
    public let side: UIFloatingSide
    public init(
        anchor: Rect, width: Double, height: Double, viewport: Rect, side: UIFloatingSide = .top,
        alignStart: Bool = false, gap: Double = 8
    ) {
        let area = viewport.inset(8)
        let w = min(width, area.width)
        let h = min(height, area.height)
        var edge = side
        if side == .top, anchor.y - gap - h < area.y,
            viewport.y + viewport.height - anchor.y - anchor.height > anchor.y - viewport.y
        {
            edge = .bottom
        }
        if side == .bottom, anchor.y + anchor.height + gap + h > area.y + area.height,
            anchor.y - viewport.y > viewport.y + viewport.height - anchor.y - anchor.height
        {
            edge = .top
        }
        if side == .left, anchor.x - gap - w < area.x { edge = .right }
        if side == .right, anchor.x + anchor.width + gap + w > area.x + area.width { edge = .left }
        let x: Double
        let y: Double
        switch edge {
        case .top, .bottom:
            x = alignStart ? anchor.x : anchor.x + (anchor.width - w) / 2
            y = edge == .top ? anchor.y - gap - h : anchor.y + anchor.height + gap
        case .left, .right:
            x = edge == .left ? anchor.x - gap - w : anchor.x + anchor.width + gap
            y = anchor.y + (anchor.height - h) / 2
        }
        self.side = edge
        rect = Rect(min(max(x, area.x), area.x + area.width - w), min(max(y, area.y), area.y + area.height - h), w, h)
    }
    public func presented(opacity: Double) -> Rect {
        let offset = 3 * (1 - min(1, max(0, opacity)))
        return Rect(
            rect.x + (side == .left ? offset : (side == .right ? -offset : 0)),
            rect.y + (side == .top ? offset : (side == .bottom ? -offset : 0)), rect.width, rect.height)
    }
}
public enum UITooltip {
    public static func draw<List: ControlDrawing>(
        _ text: String, layout: UIFloatingLayout, opacity: Double = 1, into list: inout List
    ) {
        guard opacity > 0.001 else { return }
        let r = layout.presented(opacity: opacity)
        list.commands.append(.rounded(r, 6, .text.opacity(opacity)))
        list.commands.append(.centerText(r, text, 12, .onPrimary.opacity(opacity), false))
    }
}
public struct UIHoverProfile: Sendable {
    public var name, initials, subtitle, bio, statistics, actionTitle: String
    public var online: Bool
    public init(
        name: String, initials: String, subtitle: String, bio: String, statistics: String,
        actionTitle: String = "Message", online: Bool = true
    ) {
        self.name = name
        self.initials = initials
        self.subtitle = subtitle
        self.bio = bio
        self.statistics = statistics
        self.actionTitle = actionTitle
        self.online = online
    }
}
public enum UIHoverCard {
    public static func draw<List: ControlDrawing>(
        _ profile: UIHoverProfile, id: String, layout: UIFloatingLayout, opacity: Double = 1, interactive: Bool = true,
        focused: String? = nil, into list: inout List
    ) {
        guard opacity > 0.001 else { return }
        let r = layout.presented(opacity: opacity)
        list.commands.append(.backdrop(r, 12, opacity))
        list.commands.append(.rounded(r, 12, .panel.opacity(opacity)))
        list.commands.append(.roundedStroke(r.inset(0.5), 12, 1, .line.opacity(opacity)))
        list.commands.append(.ellipse(Rect(r.x + 14, r.y + 14, 36, 36), .selected.opacity(opacity)))
        list.commands.append(
            .centerText(Rect(r.x + 14, r.y + 14, 36, 36), profile.initials, 12, .text.opacity(opacity), true))
        list.text(profile.name, r.x + 60, r.y + 14, r.width - 74, size: 14, ink: .text.opacity(opacity))
        if profile.online {
            list.commands.append(.ellipse(Rect(r.x + r.width - 24, r.y + 20, 7, 7), .success.opacity(opacity)))
        }
        list.text(profile.subtitle, r.x + 60, r.y + 36, r.width - 74, size: 11, ink: .muted.opacity(opacity))
        list.text(profile.bio, r.x + 14, r.y + 68, r.width - 28, size: 11, ink: .muted.opacity(opacity))
        list.text(profile.statistics, r.x + 14, r.y + 96, r.width - 28, size: 11, ink: .text.opacity(opacity))
        if interactive {
            list.hits.append(ControlRegion(r, .choose, id + ".panel", accessibility: .init(hidden: true)))
            list.hits.append(
                ControlRegion(
                    Rect(r.x + 14, r.y + 14, r.width - 28, 100), .choose, id + ".content",
                    accessibility: .init(
                        label: [
                            profile.name, profile.online ? "Online" : "Offline", profile.subtitle, profile.bio,
                            profile.statistics,
                        ].map {
                            $0.trimmingCharacters(
                                in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
                        }.joined(separator: ". "), role: .staticText)))
        }
        let before = list.hits.count
        let firstCommand = list.commands.count
        UIControls.button(
            profile.actionTitle, in: Rect(r.x + 14, r.y + 130, r.width - 28, 32),
            state: focused == id + ".message" ? .focused : .normal, action: .choose, value: id + ".message", into: &list
        )
        for index in firstCommand..<list.commands.count { list.commands[index] = list.commands[index].opacity(opacity) }
        if !interactive { list.hits.removeSubrange(before..<list.hits.count) }
    }
}
