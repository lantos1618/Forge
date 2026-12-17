import Foundation

#if canImport(CoreText)
    import CoreText
#endif

/// InstallCommand from OneShot UI 0.13.0, src/lib/code.tsx at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. This component displays and
/// copies text. The host owns clipboard access, focus, horizontal wheel input
/// and invalidation at feedbackDeadline.
public struct UIInstallCommand: Sendable {
    public enum PackageManager: String, CaseIterable, Sendable {
        case npm, pnpm, yarn, bun

        public var prefix: String {
            switch self {
            case .npm: "npm install"
            case .pnpm: "pnpm add"
            case .yarn: "yarn add"
            case .bun: "bun add"
            }
        }

        public var index: Int { Self.allCases.firstIndex(of: self)! }
    }

    public enum Key: Sendable { case previous, next, home, end }
    public enum Feedback: Equatable, Sendable { case idle, copied, failed }

    public struct Layout: Sendable {
        public let bounds, header, tabsViewport, copy, code: Rect
        public let tabs: [Rect]
        public let tabScroll, maximumCodeScroll: Double
        public let compact: Bool
    }

    public private(set) var package: String
    public private(set) var manager: PackageManager
    private(set) var commandScroll = 0.0
    private(set) var changedAt: Double?
    private(set) var feedbackDeadline: Double?
    private var copyFeedback: Feedback = .idle
    private var feedbackCommand: String?
    private var feedbackStartedAt: Double?
    private var commandWidth: Double

    public var command: String { manager.prefix + " " + package }

    private static let tabGap = 2.0
    private static let tabWidths = PackageManager.allCases.map {
        measuredWidth($0.rawValue, size: 12, mono: false) + 20
    }
    private static let copyButtonWidth = max(
        112, measuredWidth(UIStrings.Status.copyFailed, size: 12, mono: false) + 44)

    public init(package: String, manager: PackageManager = .npm) {
        self.package = package
        self.manager = manager
        commandWidth = Self.measuredWidth(manager.prefix + " " + package, size: 12, mono: true)
    }

    private static func measuredWidth(_ text: String, size: Double, mono: Bool) -> Double {
        #if canImport(CoreText)
            let attributed = TextTypography.attributed([StyledTextRun(text, .text)], size: size, mono: mono)
            return ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil))
        #else
            return Double(text.count) * size * 0.65
        #endif
    }

    private mutating func resetFeedback() {
        copyFeedback = .idle
        feedbackCommand = nil
        feedbackStartedAt = nil
        feedbackDeadline = nil
    }

    @discardableResult public mutating func select(_ manager: PackageManager, at time: Double) -> Bool {
        guard self.manager != manager else { return false }
        self.manager = manager
        commandWidth = Self.measuredWidth(command, size: 12, mono: true)
        commandScroll = 0
        changedAt = time.isFinite ? time : nil
        resetFeedback()
        return true
    }

    @discardableResult public mutating func updatePackage(_ package: String, at time: Double) -> Bool {
        guard self.package != package else { return false }
        self.package = package
        commandWidth = Self.measuredWidth(command, size: 12, mono: true)
        commandScroll = 0
        changedAt = time.isFinite ? time : nil
        resetFeedback()
        return true
    }

    /// Horizontal tabs follow the reference's roving, wrapping arrow navigation.
    @discardableResult public mutating func move(_ key: Key, at time: Double) -> Bool {
        let values = PackageManager.allCases
        let index: Int
        switch key {
        case .previous: index = (manager.index + values.count - 1) % values.count
        case .next: index = (manager.index + 1) % values.count
        case .home: index = 0
        case .end: index = values.count - 1
        }
        return select(values[index], at: time)
    }

    /// A failed clipboard write produces retry feedback and never says Copied.
    /// The callback receives the exact selected command, including all spacing.
    @discardableResult public mutating func copy(at time: Double, using write: (String) -> Bool) -> Bool {
        let payload = command
        let succeeded = write(payload)
        resetFeedback()
        guard time.isFinite else { return succeeded }
        copyFeedback = succeeded ? .copied : .failed
        feedbackCommand = payload
        feedbackStartedAt = time
        feedbackDeadline = time + 1.5
        return succeeded
    }

    public func feedback(at time: Double) -> Feedback {
        guard time.isFinite, feedbackCommand == command, let started = feedbackStartedAt,
            let deadline = feedbackDeadline, time >= started, time < deadline
        else { return .idle }
        return copyFeedback
    }

    public func transition(at time: Double, reducedMotion: Bool = false) -> Double {
        guard !reducedMotion, let changedAt, time.isFinite, time >= changedAt else { return 1 }
        let elapsed = min(1, max(0, (time - changedAt) / 0.2))
        return 1 - pow(1 - elapsed, 3)
    }

    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard !reducedMotion, let changedAt, time.isFinite else { return false }
        return time >= changedAt && time < changedAt + 0.2
    }

    public func layout(in rect: Rect, compact: Bool? = nil) -> Layout {
        let compact = compact ?? (rect.width < 360)
        guard rect.isFiniteAndNonEmpty else {
            let empty = Rect(0, 0, 0, 0)
            return Layout(
                bounds: empty, header: empty, tabsViewport: empty, copy: empty, code: empty,
                tabs: [], tabScroll: 0, maximumCodeScroll: 0, compact: compact)
        }
        let headerHeight = min(40, rect.height)
        let header = Rect(rect.x, rect.y, rect.width, headerHeight)
        let copyWidth = min(compact ? 32 : Self.copyButtonWidth, max(0, rect.width - 8))
        let copy = Rect(
            rect.x + rect.width - copyWidth - 4, rect.y + max(0, (headerHeight - 28) / 2), copyWidth,
            min(28, headerHeight))
        let tabsViewport = Rect(rect.x + 4, rect.y, max(0, copy.x - rect.x - 8), headerHeight)
        let total = Self.tabWidths.reduce(0, +) + Double(Self.tabWidths.count - 1) * Self.tabGap
        var x = 0.0
        let localTabs = Self.tabWidths.map { width in
            defer { x += width + Self.tabGap }
            return Rect(x, 0, width, headerHeight)
        }
        let selected = localTabs[manager.index]
        let tabScroll = min(
            max(0, total - tabsViewport.width), max(0, selected.x + selected.width - tabsViewport.width + 4))
        let tabs = localTabs.map { Rect(tabsViewport.x + $0.x - tabScroll, tabsViewport.y, $0.width, $0.height) }
        let code = Rect(
            rect.x + min(12, rect.width / 2), rect.y + headerHeight + 8, max(0, rect.width - 24),
            max(0, rect.height - headerHeight - 18))
        return Layout(
            bounds: rect, header: header, tabsViewport: tabsViewport, copy: copy, code: code,
            tabs: tabs, tabScroll: tabScroll, maximumCodeScroll: max(0, commandWidth - code.width), compact: compact)
    }

    @discardableResult public mutating func scrollCommand(by delta: Double, in rect: Rect, compact: Bool? = nil) -> Bool
    {
        let maximum = layout(in: rect, compact: compact).maximumCodeScroll
        let transfer = UIScrollTransfer(delta: delta, offset: commandScroll, maximum: maximum)
        let changed = transfer.offset != commandScroll
        commandScroll = transfer.offset
        return changed
    }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, at time: Double = 0,
        focused: String? = nil, compact: Bool? = nil,
        managerPosition: Double? = nil, reducedMotion: Bool = false,
        into list: inout L
    ) {
        let geometry = layout(in: rect, compact: compact)
        guard geometry.bounds.width > 0, geometry.bounds.height > 0 else { return }
        let progress = transition(at: time, reducedMotion: reducedMotion)
        list.commands.append(.clipRounded(rect, 8))
        list.commands.append(.rounded(rect, 8, .raised.opacity(0.45)))
        list.fill(geometry.header, .panel)
        list.commands.append(
            .line(
                rect.x, geometry.header.y + geometry.header.height,
                rect.x + rect.width, geometry.header.y + geometry.header.height, 0.5, .line))
        list.commands.append(.clip(geometry.tabsViewport))
        for (index, manager) in PackageManager.allCases.enumerated() {
            let tab = geometry.tabs[index]
            let visible = tab.clipped(to: geometry.tabsViewport)
            guard visible.width > 0, visible.height > 0 else { continue }
            let value = id + ".tab." + manager.rawValue
            list.commands.append(
                .centerText(tab, manager.rawValue, 12, self.manager == manager ? .text : .muted, false))
            if focused == value { UIControls.focus(tab.inset(4), state: .focused, into: &list) }
            list.hits.append(
                ControlRegion(
                    visible, .choose, value,
                    accessibility: .init(label: manager.rawValue, role: .tab, checked: self.manager == manager)))
        }
        let proposed = managerPosition.flatMap { $0.isFinite ? $0 : nil } ?? Double(manager.index)
        let position = min(3, max(0, proposed))
        let lower = Int(floor(position))
        let upper = min(3, lower + 1)
        let indicator = Rect.mix(geometry.tabs[lower], geometry.tabs[upper], position - Double(lower))
        list.fill(Rect(indicator.x + 8, indicator.y + indicator.height - 2, max(0, indicator.width - 16), 2), .text)
        list.commands.append(.unclip)
        let feedback = feedback(at: time)
        let label =
            feedback == .copied
            ? UIStrings.Status.copied : (feedback == .failed ? UIStrings.Status.copyFailed : UIStrings.Action.copy)
        let icon: IconName = feedback == .copied ? .check : (feedback == .failed ? .warning : .copy)
        UIControls.button(
            geometry.compact ? "" : label, in: geometry.copy, variant: .ghost,
            state: focused == id + ".copy" ? .focused : .normal, icon: icon,
            action: .choose, value: id + ".copy", accessibilityLabel: label + " install command", into: &list)
        if let index = list.hits.indices.last, list.hits[index].value == id + ".copy", feedback == .failed {
            list.hits[index].accessibility.help = "The clipboard write failed. Activate Copy to try again."
        }
        let viewport = geometry.code
        let offset = min(geometry.maximumCodeScroll, max(0, commandScroll))
        list.commands.append(.clip(viewport))
        list.text(
            command, viewport.x - offset - 4 * (1 - progress), viewport.y + max(0, (viewport.height - 20) / 2),
            max(viewport.width, commandWidth) + 4, size: 12, ink: .text.opacity(progress), mono: true)
        list.commands.append(.unclip)
        if viewport.width > 0, viewport.height > 0 {
            let overflow = geometry.maximumCodeScroll > 0
            var code = ControlRegion<L.Action>(
                viewport, .choose, id + ".code",
                accessibility: .init(label: "Install command, " + command, role: overflow ? .group : .staticText))
            if overflow {
                code.accessibility.help =
                    "Scroll horizontally to read the full command. Left and Right pan; Home and End jump."
                let width = max(16, viewport.width * viewport.width / (viewport.width + geometry.maximumCodeScroll))
                let left = viewport.x + (viewport.width - width) * offset / geometry.maximumCodeScroll
                list.commands.append(
                    .rounded(Rect(left, viewport.y + viewport.height - 2, width, 2), 1, .muted.opacity(0.45)))
                if focused == id + ".code" { UIControls.focus(viewport.inset(2), state: .focused, into: &list) }
            }
            list.hits.append(code)
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(rect.inset(0.5), 8, 1, .line))
    }
}
