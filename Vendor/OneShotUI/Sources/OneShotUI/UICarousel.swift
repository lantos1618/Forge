import Foundation

/// Carousel from OneShot UI0.13.0 src/lib/media.tsx, commit83a885a0c3893547752ca8f33aea8c3add2ede92.
/// It has no autoplay. The host loads content and supplies horizontal wheel/touch,
/// visibility and finite animation ticks; vertical scrolling belongs to the page.
public struct UICarousel: Sendable {
    public struct Slide: Sendable {
        public let imagePath: String?
        public let imageDescription: String
        public let imageAspectRatio: Double
        public let title, caption: String?
        public init(
            imagePath: String?, imageDescription: String, title: String? = nil, caption: String? = nil,
            imageAspectRatio: Double = 2
        ) {
            self.imagePath = imagePath
            self.imageDescription = imageDescription
            self.title = title
            self.caption = caption
            self.imageAspectRatio = imageAspectRatio.isFinite && imageAspectRatio > 0 ? imageAspectRatio : 2
        }
    }
    public enum Key: Sendable { case left, right }
    public enum PointerKind: Sendable { case mouse, touch }
    public struct Layout: Sendable {
        public let bounds, track, previous, next, dotsViewport: Rect
        public let dots: [Rect]
        public let pitch: Double
    }
    private struct Caption: Sendable { var from = 0.0, to = 0.0, started = 0.0 }
    private struct Text: Sendable { let title, caption: [String] }
    public let slides: [Slide]
    public let aspectRatio: Double
    private let slideLabels: [String]
    public var announcement: String {
        slideLabels.indices.contains(selectedIndex) ? slideLabels[selectedIndex] : "No slides"
    }
    private(set) var position = 0.0
    public private(set) var targetIndex = 0
    public private(set) var selectedIndex = 0
    private(set) var isDragging = false
    private(set) var hasEntered = false
    public private(set) var nextDeadline: Double?
    private var spring = ControlSpring(0, style: .gentle)
    private var dots: [ControlSpring]
    private var captions: [Caption]
    private var texts: [Text] = []
    private var preparedWidth: Double?
    private var preparedCompact = false
    private var lastTime: Double?
    private var pointerOrigin: UIChartVertex?
    private var pointerPosition = 0.0

    public init(slides: [Slide], aspectRatio: Double = 2) {
        self.slides = slides
        self.aspectRatio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 2
        slideLabels = slides.enumerated().map { index, slide in
            "Slide \(index+1) of \(slides.count). "
                + [slide.title, slide.caption, slide.imageDescription].compactMap { $0 }.filter { !$0.isEmpty }.joined(
                    separator: ". ")
        }
        dots = slides.indices.map { ControlSpring($0 == 0 ? 22 : 7, style: .init(response: 0.25, damping: 0.7)) }
        captions = slides.indices.map { Caption(from: 0, to: $0 == 0 ? 1 : 0, started: 0) }
    }
    /// Cache caption shaping only when component width or viewport breakpoint changes.
    public mutating func prepare(width: Double, compact: Bool = false) {
        guard width.isFinite, width > 0, preparedWidth != width || preparedCompact != compact else { return }
        preparedWidth = width
        preparedCompact = compact
        let available = max(1, width - (compact ? 24 : 32))
        texts = slides.map { slide in
            #if canImport(CoreText)
                Text(
                    title: TextTypography.chunks(
                        runs: [StyledTextRun(slide.title ?? "", .text, style: TextStyle(bold: true))], width: available,
                        size: compact ? 14 : 16, mono: false
                    ).map(\.text),
                    caption: TextTypography.chunks(slide.caption ?? "", width: available, size: 12, mono: false).map(
                        \.text))
            #else
                Text(title: slide.title.map { [$0] } ?? [], caption: slide.caption.map { [$0] } ?? [])
            #endif
        }
    }
    public func height(width: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, width > 0 else { return 0 }
        let height = width / aspectRatio + 4 + (coarse ? 32 : 24)
        return height.isFinite ? height : 0
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && (lastTime.map { time >= $0 } ?? true) }
    private func caption(_ index: Int, at time: Double, reducedMotion: Bool = false) -> Double {
        guard captions.indices.contains(index) else { return 0 }
        guard time.isFinite else { return index == selectedIndex ? 1 : 0 }
        if reducedMotion { return index == selectedIndex ? 1 : 0 }
        guard hasEntered else { return 0 }
        let value = captions[index]
        let fraction = min(1, max(0, (time - value.started) / 0.4))
        let ease = 1 - pow(1 - fraction, 3)
        return value.from + (value.to - value.from) * ease
    }
    private mutating func synchronizeSelection(at time: Double, reducedMotion: Bool = false) {
        guard !slides.isEmpty else { return }
        let picked = min(slides.count - 1, max(0, Int(floor(position + 0.5))))
        guard picked != selectedIndex else { return }
        let values = slides.indices.map { caption($0, at: time, reducedMotion: reducedMotion) }
        selectedIndex = picked
        for i in slides.indices {
            captions[i] = Caption(from: values[i], to: i == picked ? 1 : 0, started: time)
            dots[i].retarget(i == picked ? 22 : 7, at: time, reducedMotion: reducedMotion)
        }
    }
    /// A hidden carousel settles finite work and cancels pending input. It never
    /// consumes background frames or starts a hidden autoplay timer.
    public mutating func advance(at time: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        if !visible {
            nextDeadline = nil
            pointerOrigin = nil
            isDragging = false
            spring.retarget(Double(targetIndex), at: time, reducedMotion: true)
            position = Double(targetIndex)
            synchronizeSelection(at: time, reducedMotion: true)
            for i in slides.indices {
                captions[i] = Caption(from: i == selectedIndex ? 1 : 0, to: i == selectedIndex ? 1 : 0, started: time)
                dots[i].retarget(i == selectedIndex ? 22 : 7, at: time, reducedMotion: true)
            }
            lastTime = time
            return
        }
        if !hasEntered {
            hasEntered = true
            for i in captions.indices { captions[i] = Caption(from: 0, to: i == selectedIndex ? 1 : 0, started: time) }
        }
        if let deadline = nextDeadline, time >= deadline {
            nextDeadline = nil
            targetIndex = selectedIndex
            spring.retarget(Double(targetIndex), at: time, reducedMotion: reducedMotion)
        }
        spring.advance(to: time)
        if reducedMotion { spring.retarget(spring.target, at: time, reducedMotion: true) }
        position = min(Double(max(0, slides.count - 1)), max(0, spring.value))
        synchronizeSelection(at: time, reducedMotion: reducedMotion)
        for i in dots.indices {
            dots[i].advance(to: time)
            if reducedMotion { dots[i].retarget(i == selectedIndex ? 22 : 7, at: time, reducedMotion: true) }
        }
        lastTime = time
    }
    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard hasEntered, !reducedMotion, time.isFinite, !slides.isEmpty else { return false }
        return spring.isAnimating || dots.contains(where: \.isAnimating)
            || captions.contains { time >= $0.started && time < $0.started + 0.4 && $0.from != $0.to }
    }
    @discardableResult public mutating func select(_ index: Int, at time: Double, reducedMotion: Bool = false) -> Bool {
        guard accepts(time), !slides.isEmpty else { return false }
        advance(at: time, reducedMotion: reducedMotion)
        let picked = ((index % slides.count) + slides.count) % slides.count
        let changed = targetIndex != picked || abs(position - Double(picked)) > 0.0001
        targetIndex = picked
        nextDeadline = nil
        pointerOrigin = nil
        isDragging = false
        spring.retarget(Double(picked), at: time, reducedMotion: reducedMotion)
        if reducedMotion {
            position = Double(picked)
            synchronizeSelection(at: time, reducedMotion: true)
        }
        return changed
    }
    @discardableResult public mutating func key(_ key: Key, at time: Double, reducedMotion: Bool = false) -> Bool {
        select(selectedIndex + (key == .right ? 1 : -1), at: time, reducedMotion: reducedMotion)
    }
    /// Horizontal wheel/trackpad delta only. Return value indicates consumption;
    /// native scroll-snap is represented by a120ms idle deadline, then a spring.
    @discardableResult public mutating func scroll(
        by delta: Double, in rect: Rect, at time: Double, reducedMotion: Bool = false
    ) -> Bool {
        let geometry = layout(in: rect)
        let pitch = geometry.pitch
        guard accepts(time), delta.isFinite, geometry.track.width > 0, pitch > 0, !slides.isEmpty else { return false }
        advance(at: time, reducedMotion: reducedMotion)
        let old = position
        position = min(Double(slides.count - 1), max(0, position + delta / pitch))
        guard old != position else { return false }
        spring = ControlSpring(position, time: time, style: .gentle)
        synchronizeSelection(at: time, reducedMotion: reducedMotion)
        targetIndex = selectedIndex
        nextDeadline = time + 0.12
        return old != position
    }
    /// The web carousel's mouse is not a grab-to-scroll control. Touch begins
    /// uncaptured; only sideways intent captures, so vertical swipes reach page.
    @discardableResult public mutating func beginPointer(
        x: Double, y: Double, in rect: Rect, at time: Double, kind: PointerKind = .touch
    ) -> Bool {
        guard accepts(time), kind == .touch, x.isFinite, y.isFinite, layout(in: rect).track.width > 0,
            layout(in: rect).track.contains(x, y), !slides.isEmpty
        else { return false }
        advance(at: time)
        spring = ControlSpring(position, time: time, style: .gentle)
        targetIndex = selectedIndex
        pointerOrigin = UIChartVertex(x, y)
        pointerPosition = position
        nextDeadline = nil
        return false
    }
    @discardableResult public mutating func movePointer(
        x: Double, y: Double, in rect: Rect, at time: Double, reducedMotion: Bool = false
    ) -> Bool {
        guard accepts(time), let origin = pointerOrigin, x.isFinite, y.isFinite else { return false }
        let dx = x - origin.x
        let dy = y - origin.y
        let pitch = layout(in: rect).pitch
        if !isDragging {
            if abs(dy) > 6, abs(dy) >= abs(dx) {
                pointerOrigin = nil
                targetIndex = selectedIndex
                spring.retarget(Double(selectedIndex), at: time, reducedMotion: reducedMotion)
                lastTime = time
                return false
            }
            guard abs(dx) > 6, abs(dx) > abs(dy), pitch > 0 else { return false }
            isDragging = true
        }
        position = min(Double(max(0, slides.count - 1)), max(0, pointerPosition - dx / pitch))
        spring = ControlSpring(position, time: time, style: .gentle)
        nextDeadline = nil
        synchronizeSelection(at: time, reducedMotion: reducedMotion)
        targetIndex = selectedIndex
        lastTime = time
        return true
    }
    @discardableResult public mutating func endPointer(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard accepts(time) else { return false }
        let captured = isDragging
        let active = pointerOrigin != nil || isDragging
        pointerOrigin = nil
        isDragging = false
        if active {
            targetIndex = selectedIndex
            spring.retarget(Double(selectedIndex), at: time, reducedMotion: reducedMotion)
            if reducedMotion { position = Double(selectedIndex) }
        }
        lastTime = time
        return captured
    }
    public mutating func cancelPointer(at time: Double, reducedMotion: Bool = true) {
        guard accepts(time) else { return }
        _ = endPointer(at: time, reducedMotion: reducedMotion)
    }
    public func layout(in rect: Rect, coarse: Bool = false, compact: Bool? = nil) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            let empty = Rect(0, 0, 0, 0)
            return Layout(
                bounds: empty, track: empty, previous: empty, next: empty, dotsViewport: empty, dots: [], pitch: 0)
        }
        let dotHeight = coarse ? 32.0 : 24.0
        let area = Rect(rect.x, rect.y, rect.width, max(0, rect.height - dotHeight - 4))
        let track = area.fitting(aspectRatio: aspectRatio)
        let edge = min(10, max(0, track.width / 4))
        let diameter = max(
            0,
            min(
                track.height, max(0, (track.width - 2 * edge) / 2),
                coarse ? 36 : ((compact ?? (rect.width < 640)) ? 32 : 36)))
        let previous = Rect(track.x + edge, track.y + (track.height - diameter) / 2, diameter, diameter)
        let next = Rect(track.x + track.width - diameter - edge, previous.y, diameter, diameter)
        let strip = Rect(
            rect.x, track.y + track.height + 4, rect.width,
            min(dotHeight, max(0, rect.y + rect.height - track.y - track.height - 4)))
        let widths = dots.map { max(dotHeight, min(22, max(7, $0.value)) + 8) }
        let total = widths.reduce(0, +)
        var x = strip.x + (strip.width - total) / 2
        let frames = widths.map { width -> Rect in
            defer { x += width }
            return Rect(x, strip.y, width, strip.height)
        }
        return Layout(
            bounds: rect, track: track, previous: previous, next: next, dotsViewport: strip, dots: frames,
            pitch: track.width + 12)
    }
    private static func cover(_ frame: Rect, aspect: Double) -> Rect {
        let width = max(frame.width, frame.height * aspect)
        let height = width / aspect
        guard width.isFinite, height.isFinite, height > 0 else { return frame }
        return Rect(frame.x + (frame.width - width) / 2, frame.y + (frame.height - height) / 2, width, height)
    }
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, at time: Double, focused: String? = nil, hovered: String? = nil,
        compact: Bool? = nil,
        coarse: Bool = false, reducedMotion: Bool = false,
        content: ((_ index: Int, _ frame: Rect, _ list: inout L) -> Void)? = nil, into list: inout L
    ) {
        let compact = compact ?? (rect.width < 640)
        let layout = layout(in: rect, coarse: coarse, compact: compact)
        let track = layout.track
        guard track.width > 0, track.height > 0 else { return }
        list.commands.append(.clip(rect))
        let position = reducedMotion ? Double(targetIndex) : position
        list.commands.append(.clipRounded(track, 10))
        list.fill(track, .raised)
        let first = max(0, Int(floor(position)))
        let last = min(slides.count - 1, Int(ceil(position)))
        if first <= last {
            for index in first...last {
                let slide = slides[index]
                let frame = Rect(
                    track.x + (Double(index) - position) * layout.pitch, track.y, track.width, track.height)
                list.commands.append(.clipRounded(frame, 10))
                if let content {
                    content(index, frame, &list)
                } else if let path = slide.imagePath, !path.isEmpty {
                    list.commands.append(.image(Self.cover(frame, aspect: slide.imageAspectRatio), path))
                }
                let fraction = caption(index, at: time, reducedMotion: reducedMotion)
                if slide.title?.isEmpty == false || slide.caption?.isEmpty == false, fraction > 0.001 {
                    let text =
                        texts.indices.contains(index)
                        ? texts[index]
                        : Text(title: slide.title.map { [$0] } ?? [], caption: slide.caption.map { [$0] } ?? [])
                    let inset = compact ? 12.0 : 16
                    let top = compact ? 32.0 : 40
                    let bottom = compact ? 10.0 : 16
                    let titleHeight = Double(text.title.count) * (compact ? 20 : 24)
                    let captionHeight = Double(text.caption.count) * 16
                    let height = top + titleHeight + captionHeight + bottom
                    let y = frame.y + frame.height - height + 10 * (1 - fraction)
                    for strip in 0..<24 {
                        let t = Double(strip) / 23
                        list.fill(
                            Rect(frame.x, y + height * Double(strip) / 24, frame.width, height / 24 + 0.5),
                            Ink(0, 0, 0, 0.6 * t * fraction))
                    }
                    for (line, title) in text.title.enumerated() {
                        list.commands.append(
                            .styledText(
                                Rect(
                                    frame.x + inset, y + top + Double(line) * (compact ? 20 : 24),
                                    max(0, frame.width - 2 * inset), compact ? 20 : 24),
                                [StyledTextRun(title, Ink(1, 1, 1, fraction), style: TextStyle(bold: true))],
                                compact ? 14 : 16, false))
                    }
                    for (line, caption) in text.caption.enumerated() {
                        list.text(
                            caption, frame.x + inset, y + top + titleHeight + Double(line) * 16,
                            max(0, frame.width - 2 * inset), size: 12, ink: Ink(1, 1, 1, 0.8 * fraction))
                    }
                }
                list.commands.append(.unclip)
            }
        }
        list.commands.append(.unclip)
        if focused == id + ".track" { list.commands.append(.roundedStroke(track.inset(1), 10, 2, .accent)) }
        if !slides.isEmpty {
            let region = ControlRegion<L.Action>(
                track, .choose, id + ".track",
                accessibility: .init(
                    label: "Carousel. " + announcement,
                    help:
                        "Left and Right change slides. Horizontal swipes move the carousel; vertical scrolling moves the page.",
                    role: .group))
            list.hits.append(region)
            for (previous, button) in [(true, layout.previous), (false, layout.next)] {
                // A caller may constrain height below the authored aspect.
                // Omit unusably small arrow chrome rather than spilling glyphs.
                guard button.width >= 16, button.height >= 16 else { continue }
                let value = id + (previous ? ".previous" : ".next")
                list.commands.append(.ellipse(button.inset(-1), Ink(0, 0, 0, 0.15)))
                list.commands.append(.ellipse(button, Ink(1, 1, 1, hovered == value ? 1 : 0.9)))
                let glyph = min(16, max(0, button.width - 8), max(0, button.height - 8))
                list.commands.append(
                    .rotatedIcon(
                        Rect(
                            button.x + (button.width - glyph) / 2, button.y + (button.height - glyph) / 2, glyph, glyph),
                        .chevronRight, Ink(0.067, 0.067, 0.067), previous ? Double.pi : 0))
                if focused == value {
                    list.commands.append(.roundedStroke(button.inset(-2), button.width / 2 + 2, 2, .accent))
                }
                list.hits.append(
                    ControlRegion(
                        button, .choose, value,
                        accessibility: .init(label: previous ? "Previous slide" : "Next slide", role: .button)))
            }
        }
        list.commands.append(.clip(layout.dotsViewport))
        for (index, frame) in layout.dots.enumerated() {
            let hit = frame.clipped(to: layout.dotsViewport)
            guard hit.width > 0, hit.height > 0 else { continue }
            let value = id + ".dot.\(index)"
            let width = reducedMotion ? (index == selectedIndex ? 22.0 : 7) : min(22, max(7, dots[index].value))
            list.commands.append(
                .rounded(
                    Rect(frame.x + (frame.width - width) / 2, frame.y + (frame.height - 7) / 2, width, 7), 3,
                    index == selectedIndex ? .text : (hovered == value ? .muted : .line)))
            if focused == value { UIControls.focus(frame.inset(1), state: .focused, into: &list) }
            var region = ControlRegion<L.Action>(
                hit, .choose, value,
                accessibility: .init(label: "Go to slide \(index+1)", role: .button, checked: index == selectedIndex))
            if index == selectedIndex { region.accessibility.help = "Current slide" }
            list.hits.append(region)
        }
        list.commands.append(.unclip)
        list.commands.append(.unclip)
    }
}
