import Foundation

/// Ratio-reserved shortest-column gallery. Images and asynchronous saving are
/// host effects; controlled saved IDs change only when the owner synchronizes.
public struct UIMasonryGallery: Sendable {
    public typealias ID = UIImageLightbox.ID
    public struct Item: Sendable, Equatable {
        public let id: ID, thumbnailKey: String, fullKey: String?, title: String, category: String, author: String?,
            likes: Int?, ratio: Double
        public init(
            id: ID, thumbnailKey: String = "", fullKey: String? = nil, title: String, category: String,
            author: String? = nil, likes: Int? = nil, ratio: Double
        ) {
            self.id = id
            self.thumbnailKey = thumbnailKey
            self.fullKey = fullKey
            self.title = title
            self.category = category
            self.author = author
            self.likes = likes
            self.ratio = ratio
        }
        public var lightboxItem: UIImageLightbox.Item {
            .init(
                id: id, thumbnailKey: thumbnailKey, fullKey: fullKey, title: title,
                meta: [author, category, likes.map { "♥ " + UIMasonryGallery.number($0) }].compactMap { $0 }.filter {
                    !$0.isEmpty
                }.joined(separator: " · "), ratio: ratio)
        }
    }
    public enum Control: Sendable, Hashable {
        case filter(String)
        case open(ID)
        case save(ID)
        case loadMore
    }
    public enum ToastTone: String, Sendable { case success, bad }
    public struct SaveRequest: Sendable, Equatable {
        public let generation: UInt64, itemID: ID, nextSaved: Bool, title: String
    }
    public enum Effect: Sendable, Equatable {
        case saveRequested(SaveRequest)
        case saveCancelled(UInt64)
        case loadMore
        case toast(title: String, description: String, tone: ToastTone)
        case lightbox(UIImageLightbox.Effect)
    }
    public struct Tile: Sendable {
        public let id: ID, image, author, save: Rect
        public let delay: Double, column: Int
    }
    public struct Layout: Sendable {
        public let bounds, filters, gallery, loadMore: Rect, categories: [String: Rect], tiles: [Tile], columns: Int,
            columnWidth, gap, height, targetHeight: Double
    }
    public internal(set) var items: [Item], categories: [String], filter = "All", saved: [ID]
    var controlledSaved: Bool
    public internal(set) var saving: [ID: SaveRequest] = [:], hasMore: Bool
    var hasEntered = false, lastTime = 0.0, visible = false, available = false, reducedMotion = false, coarse = false,
        revision: UInt64 = 0, metricRevision = 0
    public internal(set) var lightbox = UIImageLightbox()
    var layout: Layout?
    public let minColumn: Double, savingEnabled, loadMoreEnabled: Bool
    var defaultSaved: [ID], categoryOverride: [String]?, saveGeneration: UInt64 = 0, effects: [Effect] = [],
        poses: [ID: Pose] = [:], previousIDs = Set<ID>(), tiles: [Tile] = [], localCategories: [String: Rect] = [:],
        body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), width = -1.0, measuredCoarse = false,
        measuredRevision: UInt64 = UInt64.max, filtersHeight = 0.0, targetHeight = 240.0, prefix = "masonry",
        hovered: String?, focused: String?, userResize = false
    var heightMotion = UIMediaScalar(240), metrics: [ID: Metrics] = [:], tileCommands: [ID: [DrawCommand]] = [:],
        overlayCommands: [ID: [DrawCommand]] = [:], saveCommands: [ID: [DrawCommand]] = [:],
        commandRevisions: [ID: UInt64] = [:], commandSignatures: [ID: String] = [:], thumbnailKeys: [ID: String] = [:],
        retainedTiles: [ID: Tile] = [:], paintOrder: [ID] = [], commandGeneration: UInt64 = 0
    struct Metrics: Sendable {
        let title, author, likes, openLabel, initials: String
        let avatarInk: Ink, saveWidth, savingWidth, savedWidth: Double
    }
    struct Pose: Sendable {
        var x, y, opacity, scale, hover: UIMediaScalar
        var press = UIMediaScalar(1), exiting = false, exitAt: Double?
    }
    public init(
        items: [Item], categories: [String]? = nil, minColumn: Double = 210, saved: [ID]? = nil,
        defaultSaved: [ID] = [], savingEnabled: Bool = false, loadMoreEnabled: Bool = false, hasMore: Bool = true
    ) {
        self.items = Self.clean(items)
        categoryOverride = categories
        self.categories = Self.cats(self.items, override: categories)
        self.minColumn = minColumn.isFinite && minColumn > 0 ? minColumn : 210
        self.saved = Self.unique(saved ?? defaultSaved)
        self.defaultSaved = Self.unique(defaultSaved)
        controlledSaved = saved != nil
        self.savingEnabled = savingEnabled
        self.loadMoreEnabled = loadMoreEnabled
        self.hasMore = hasMore
    }
    static func unique(_ ids: [ID]) -> [ID] {
        var seen = Set<ID>()
        return ids.prefix(10_000).filter { $0.isValid && seen.insert($0).inserted }
    }
    static func clean(_ items: [Item]) -> [Item] {
        var ids = Set<ID>()
        return items.prefix(5000).filter {
            $0.id.isValid && $0.ratio.isFinite && $0.ratio > 0 && $0.ratio <= 1000 && $0.title.utf8.count <= 16_384
                && $0.category.utf8.count <= 4096 && $0.thumbnailKey.utf8.count <= 4096 && ids.insert($0.id).inserted
        }
    }
    static func cats(_ items: [Item], override: [String]?) -> [String] {
        var seen = Set<String>()
        return (override ?? ["All"] + items.map(\.category)).prefix(5001).filter {
            $0.utf8.count <= 4096 && seen.insert($0).inserted
        }
    }
    public static func number(_ n: Int) -> String {
        let negative = n < 0
        let s = String(n.magnitude)
        let chars = Array(s)
        return (negative ? "-" : "")
            + chars.enumerated().map {
                ($0.offset > 0 && (chars.count - $0.offset) % 3 == 0 ? "," : "") + String($0.element)
            }.joined()
    }
    func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public var visibleItems: [Item] { items.filter { filter == "All" || $0.category == filter } }
    public var isAnimating: Bool {
        lightbox.isAnimating
            || (visible
                && (heightMotion.isAnimating
                    || poses.values.contains {
                        $0.x.isAnimating || $0.y.isAnimating || $0.opacity.isAnimating || $0.scale.isAnimating
                            || $0.hover.isAnimating || $0.press.isAnimating
                    }))
    }
    public var nextDeadline: Double? {
        [lightbox.nextDeadline, visible ? poses.values.compactMap(\.exitAt).min() : nil].compactMap { $0 }.min()
    }
    public var height: Double { filtersHeight + 12 + heightMotion.value + (loadMoreEnabled ? 48 : 0) }
    public mutating func takeEffects() -> [Effect] {
        collectLightbox()
        return effects.drain()
    }
    public func id(for control: Control, id: String = "masonry") -> String {
        switch control {
        case .filter(let c): return id + ".filter." + Data(c.utf8).base64EncodedString()
        case .open(let n): return id + ".open." + n.token
        case .save(let n): return id + ".save." + n.token
        case .loadMore: return id + ".load-more"
        }
    }
    public func control(for value: String, id: String = "masonry") -> Control? {
        if value == self.id(for: .loadMore, id: id) { return .loadMore }
        for c in categories where value == self.id(for: .filter(c), id: id) { return .filter(c) }
        for item in items {
            if value == self.id(for: .open(item.id), id: id) { return .open(item.id) }
            if value == self.id(for: .save(item.id), id: id) { return .save(item.id) }
        }
        return nil
    }
    public mutating func synchronizeItems(
        _ input: [Item], categories: [String]? = nil, hasMore: Bool? = nil, at time: Double
    ) {
        guard accepts(time) else { return }
        lastTime = time
        let next = Self.clean(input)
        if let categories { categoryOverride = categories }
        let changed = next != items
        items = next
        self.categories = Self.cats(next, override: categoryOverride)
        if let hasMore { self.hasMore = hasMore }
        if changed { revision &+= 1 }
        measuredRevision = UInt64.max
        updateLightbox(at: time)
    }
    public mutating func synchronizeSaved(_ ids: [ID]?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        controlledSaved = ids != nil
        saved = Self.unique(ids ?? defaultSaved)
        revision &+= 1
        measuredRevision = UInt64.max
    }
    @discardableResult public mutating func activate(_ control: Control, at time: Double) -> Bool {
        guard accepts(time), available, !lightbox.isPresented else { return false }
        lastTime = time
        switch control {
        case .filter(let category):
            guard categories.contains(category) else { return false }
            filter = category
            userResize = true
            revision &+= 1
            measuredRevision = UInt64.max
        case .loadMore:
            guard loadMoreEnabled, hasMore else { return false }
            userResize = true
            effects.append(.loadMore)
        case .open(let id):
            guard hasEntered, let i = visibleItems.firstIndex(where: { $0.id == id }) else { return false }
            let origins = originRects()
            _ = lightbox.present(
                items: visibleItems.map(\.lightboxItem), index: i, origins: origins,
                restoreFocus: self.id(for: .open(id), id: prefix), at: time)
        case .save(let id):
            guard hasEntered, savingEnabled, saving[id] == nil, let item = items.first(where: { $0.id == id }) else {
                return false
            }
            saveGeneration &+= 1
            let request = SaveRequest(
                generation: saveGeneration, itemID: id, nextSaved: !saved.contains(id), title: item.title)
            saving[id] = request
            effects.append(.saveRequested(request))
            revision &+= 1
            measuredRevision = UInt64.max
        }
        collectLightbox()
        return true
    }
    @discardableResult public mutating func completeSave(generation: UInt64, success: Bool, at time: Double) -> Bool {
        guard accepts(time), let request = saving.values.first(where: { $0.generation == generation }) else {
            return false
        }
        lastTime = time
        saving.removeValue(forKey: request.itemID)
        if success {
            if !controlledSaved {
                if request.nextSaved {
                    if !saved.contains(request.itemID) { saved.append(request.itemID) }
                } else {
                    saved.removeAll { $0 == request.itemID }
                }
                defaultSaved = saved
            }
            if request.nextSaved {
                effects.append(.toast(title: UIStrings.Status.saved, description: request.title, tone: .success))
            }
        } else {
            effects.append(
                .toast(
                    title: request.nextSaved ? UIStrings.Status.saveFailed : "Couldn’t unsave",
                    description: request.title, tone: .bad))
        }
        revision &+= 1
        measuredRevision = UInt64.max
        return true
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        for request in saving.values { effects.append(.saveCancelled(request.generation)) }
        saving.removeAll()
        saveGeneration &+= 1
        lightbox.dismissImmediately(at: time)
        collectLightbox()
        available = false
        visible = false
        settlePoses(at: time)
    }
    mutating func collectLightbox() {
        for effect in lightbox.takeEffects() {
            if case .indexChanged(let i) = effect {
                lightbox.synchronize(
                    items: visibleItems.map(\.lightboxItem), index: i, origins: originRects(), at: lastTime)
            }
            effects.append(.lightbox(effect))
        }
    }
    mutating func updateLightbox(at time: Double) {
        guard lightbox.isPresented else { return }
        lightbox.synchronize(
            items: visibleItems.map(\.lightboxItem), index: lightbox.index, origins: originRects(), at: time)
        collectLightbox()
    }
    func originRects() -> [ID: Rect] {
        guard let layout else { return [:] }
        return Dictionary(
            uniqueKeysWithValues: layout.tiles.compactMap { tile -> (ID, Rect)? in
                guard let pose = poses[tile.id], !pose.exiting else { return nil }
                let rect = presentedImage(tile, pose: pose)
                return (tile.id, rect)
            })
    }
    public mutating func hover(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        hovered = value
        updateHover(at: time)
    }
    public mutating func focus(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        focused = value
        updateHover(at: time)
    }
    public mutating func press(_ control: Control?, pressed: Bool, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        for id in Array(poses.keys) {
            let on = pressed && control == .save(id)
            poses[id]?.press.set(
                on ? 0.85 : 1, at: time, duration: 0.15, curve: .easeOut, snap: reducedMotion || !visible)
        }
    }
    mutating func updateHover(at time: Double) {
        for id in poses.keys {
            let on =
                coarse || hovered == self.id(for: .open(id), id: prefix)
                || hovered == self.id(for: .save(id), id: prefix) || focused == self.id(for: .open(id), id: prefix)
                || focused == self.id(for: .save(id), id: prefix)
            poses[id]?.hover.set(on ? 1 : 0, at: time, duration: 0.2, curve: .easeOut, snap: reducedMotion || !visible)
        }
    }
    public mutating func prepare(
        id: String = "masonry", in bounds: Rect, viewport: Rect, lightboxViewport: Rect? = nil, at time: Double,
        available: Bool = true, reducedMotion: Bool = false, coarse: Bool = false,
        safeInsets: UIImageLightbox.Insets = .init()
    ) {
        guard accepts(time), UIImageLightbox.valid(bounds), UIImageLightbox.valid(viewport),
            lightboxViewport.map(UIImageLightbox.valid) ?? true,
            [safeInsets.top, safeInsets.bottom].allSatisfy({ $0.isFinite && $0 >= 0 })
        else { return }
        lastTime = time
        prefix = id
        body = bounds
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        _ = measure(width: bounds.width, coarse: coarse)
        let gallery = Rect(bounds.x, bounds.y + filtersHeight + 12, bounds.width, max(0, heightMotion.value))
        let intersection = gallery.clipped(to: viewport)
        let area = gallery.width * gallery.height
        visible = available && intersection.width > 0 && intersection.height > 0
        if !hasEntered, available, area > 0, intersection.width * intersection.height >= area * 0.05 {
            hasEntered = true
            installPoses(at: time)
        }
        advance(at: time, visible: visible, reducedMotion: reducedMotion)
        rebuildLayout()
        updateHover(at: time)
        lightbox.prepare(
            id: id + ".lightbox", viewport: lightboxViewport ?? viewport, insets: safeInsets, at: time,
            available: available, reducedMotion: reducedMotion)
        lightbox.updateOrigins(originRects(), at: time)
        collectLightbox()
    }
    public mutating func advance(at time: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        heightMotion.sample(time, snap: snap)
        for id in Array(poses.keys) {
            guard var pose = poses[id] else { continue }
            pose.x.sample(time, snap: snap)
            pose.y.sample(time, snap: snap)
            pose.opacity.sample(time, snap: snap)
            pose.scale.sample(time, snap: snap)
            pose.hover.sample(time, snap: snap)
            pose.press.sample(time, snap: snap)
            if pose.exiting, snap || time >= (pose.exitAt ?? time) {
                poses.removeValue(forKey: id)
                retainedTiles.removeValue(forKey: id)
                tileCommands.removeValue(forKey: id)
                overlayCommands.removeValue(forKey: id)
                saveCommands.removeValue(forKey: id)
                commandSignatures.removeValue(forKey: id)
                commandRevisions.removeValue(forKey: id)
                metrics.removeValue(forKey: id)
            } else {
                poses[id] = pose
            }
        }
        paintOrder.removeAll { poses[$0] == nil }
        if hasEntered { previousIDs = Set(visibleItems.map(\.id)) }
        userResize = false
        rebuildLayout()
        lightbox.advance(at: time, available: available, reducedMotion: reducedMotion)
        collectLightbox()
    }
    mutating func settlePoses(at time: Double) { advance(at: time, visible: false, reducedMotion: true) }
    @discardableResult public mutating func activateLightbox(_ control: UIImageLightbox.Control, at time: Double)
        -> Bool
    {
        guard accepts(time) else { return false }
        lastTime = time
        let handled = lightbox.activate(control, at: time)
        collectLightbox()
        return handled
    }
    @discardableResult public mutating func lightboxKey(
        _ key: UIImageLightbox.Key, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(time) else { return false }
        let handled = lightbox.key(key, at: time, modifiers: modifiers, isEditing: isEditing, isComposing: isComposing)
        if handled { lastTime = time }
        collectLightbox()
        return handled
    }
    @discardableResult public mutating func completeImage(generation: UInt64, ready: Bool, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let handled = lightbox.completeImage(generation: generation, ready: ready, at: time)
        if handled { lastTime = time }
        return handled
    }
}
