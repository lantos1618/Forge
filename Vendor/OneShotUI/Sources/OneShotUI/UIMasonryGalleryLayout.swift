import Foundation

extension UIMasonryGallery {
    private static let loadWidth =
        max(UIFeedbackText.width("Load more", size: 13), UIFeedbackText.width("That’s everything", size: 13)) + 24
    @discardableResult public mutating func measure(width: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, width >= 0, width <= 1_000_000 else { return height }
        guard self.width != width || measuredCoarse != coarse || measuredRevision != revision else { return height }
        self.width = width
        measuredCoarse = coarse
        self.coarse = coarse
        measuredRevision = revision
        metricRevision += 1
        let gap = width < 480 ? 8.0 : 12.0
        let columns = Int(max(2, min(5, floor((width + gap) / minColumn))))
        let cw = max(0, (width - gap * Double(columns - 1)) / Double(columns))
        let chipHeight = coarse ? 36.0 : 30.0
        var x = 0.0
        var y = 0.0
        var categories: [String: Rect] = [:]
        for category in self.categories {
            let w = min(width, UIFeedbackText.width(category, size: 12) + 24)
            if x > 0, x + w > width {
                x = 0
                y += chipHeight + 6
            }
            categories[category] = Rect(x, y, w, chipHeight)
            x += w + 6
        }
        filtersHeight = self.categories.isEmpty ? 0 : y + chipHeight
        localCategories = categories
        var heights = [Double](repeating: 0, count: columns)
        var fresh = 0
        var result: [Tile] = []
        for item in visibleItems {
            var column = 0
            for k in 1..<columns where heights[k] < heights[column] { column = k }
            let ix = Double(column) * (cw + gap)
            let iy = heights[column]
            let imgH = cw * item.ratio
            let delay = previousIDs.contains(item.id) ? 0 : Double(min(12, fresh)) * 0.04
            if !previousIDs.contains(item.id) { fresh += 1 }
            heights[column] += imgH + 30 + gap
            let saveWidth = max(
                0,
                min(
                    cw - 12,
                    UIFeedbackText.width(
                        saving[item.id] != nil
                            ? UIStrings.Status.saving : saved.contains(item.id) ? UIStrings.Status.saved : "Save",
                        size: 12) + 24))
            let offset = width < 640 ? 6.0 : 8.0
            result.append(
                .init(
                    id: item.id, image: Rect(ix, iy, cw, imgH), author: Rect(ix, iy + imgH, cw, 30),
                    save: Rect(ix + max(0, cw - offset - saveWidth), iy + offset, saveWidth, coarse ? 34 : 30),
                    delay: delay, column: column))
            let likes = item.likes.map(Self.number) ?? ""
            let by = item.author.map { ", by " + $0 } ?? ""
            let likeLabel = item.likes.map { ", " + Self.number($0) + ($0 == 1 ? " like" : " likes") } ?? ""
            let name = item.author ?? ""
            let initials = name.components(separatedBy: " ").prefix(2).compactMap(\.first).map(String.init).joined()
                .uppercased()
            let inks: [Ink] = [.accent, .success, .warning, .danger, .syntaxNumber, .muted]
            let hash = name.unicodeScalars.reduce(0) { ($0 + Int(String($1).utf16.first ?? 0)) % 6 }
            metrics[item.id] = Metrics(
                title: item.title, author: name, likes: likes, openLabel: "Open " + item.title + likeLabel + by,
                initials: initials, avatarInk: inks[hash], saveWidth: UIFeedbackText.width("Save", size: 12) + 24,
                savingWidth: UIFeedbackText.width(UIStrings.Status.saving, size: 12) + 24,
                savedWidth: UIFeedbackText.width(UIStrings.Status.saved, size: 12) + 24)
        }
        for tile in result {
            retainedTiles[tile.id] = tile
            if !paintOrder.contains(tile.id) { paintOrder.append(tile.id) }
        }
        tiles = result
        targetHeight = result.isEmpty ? 240 : max(0, (heights.max() ?? 0) - gap)
        if userResize {
            heightMotion.set(
                targetHeight, at: lastTime, duration: 0.35, curve: .easeOut, snap: !visible || reducedMotion)
        } else {
            heightMotion.reset(targetHeight)
        }
        if hasEntered { installPoses(at: lastTime) }
        cacheTileCommands()
        rebuildLayout()
        return height
    }
    mutating func installPoses(at time: Double) {
        let keep = Set(tiles.map(\.id))
        let snap = !visible || reducedMotion
        for id in Array(poses.keys) where !keep.contains(id) {
            guard var pose = poses[id], !pose.exiting else { continue }
            pose.exiting = true
            pose.exitAt = time + 0.18
            pose.opacity.set(0, at: time, duration: 0.18, curve: .easeOut, snap: snap)
            pose.scale.set(0.9, at: time, duration: 0.18, curve: .easeOut, snap: snap)
            poses[id] = pose
        }
        for tile in tiles {
            if var pose = poses[tile.id], !pose.exiting {
                pose.x.set(tile.image.x, at: time, duration: 0.55, curve: .spring(0.15), snap: snap)
                pose.y.set(tile.image.y, at: time, duration: 0.55, curve: .spring(0.15), snap: snap)
                poses[tile.id] = pose
            } else {
                var pose = Pose(
                    x: .init(tile.image.x), y: .init(tile.image.y + 20), opacity: .init(0), scale: .init(0.96),
                    hover: .init(coarse ? 1 : 0))
                pose.y.set(tile.image.y, at: time + tile.delay, duration: 0.45, curve: .easeOut, snap: snap)
                pose.opacity.set(1, at: time + tile.delay, duration: 0.45, curve: .easeOut, snap: snap)
                pose.scale.set(1, at: time + tile.delay, duration: 0.45, curve: .easeOut, snap: snap)
                poses[tile.id] = pose
            }
        }
    }
    mutating func rebuildLayout() {
        guard width >= 0 else { return }
        let gallery = Rect(body.x, body.y + filtersHeight + 12, width, max(0, heightMotion.value))
        let gap = width < 480 ? 8.0 : 12.0
        let columns = Int(max(2, min(5, floor((width + gap) / minColumn))))
        let cw = max(0, (width - gap * Double(columns - 1)) / Double(columns))
        let categories = localCategories.mapValues { Rect(body.x + $0.x, body.y + $0.y, $0.width, $0.height) }
        let loadWidth = min(width, Self.loadWidth)
        layout = Layout(
            bounds: Rect(body.x, body.y, width, height), filters: Rect(body.x, body.y, width, filtersHeight),
            gallery: gallery,
            loadMore: Rect(body.x + (width - loadWidth) / 2, gallery.y + gallery.height + 12, loadWidth, 36),
            categories: categories, tiles: tiles, columns: columns, columnWidth: cw, gap: gap, height: height,
            targetHeight: targetHeight)
    }
    func presentedImage(_ tile: Tile, pose: Pose) -> Rect {
        let s = pose.scale.value
        let w = tile.image.width * s
        let h = tile.image.height * s
        let total = tile.image.height + 30
        return Rect(
            body.x + pose.x.value + (tile.image.width - w) / 2,
            body.y + filtersHeight + 12 + pose.y.value + (total - total * s) / 2, w, h)
    }
    public func imageRect(for id: ID) -> Rect? {
        guard let tile = tiles.first(where: { $0.id == id }), let pose = poses[id], !pose.exiting else { return nil }
        return presentedImage(tile, pose: pose)
    }
    @discardableResult public mutating func lightboxPointerDown(
        id: Int, x: Double, y: Double, target: UIImageLightbox.PointerTarget,
        kind: UIImageLightbox.PointerKind = .mouse, button: Int = 0, at time: Double
    ) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite else { return false }
        let handled = lightbox.pointerDown(id: id, x: x, y: y, target: target, kind: kind, button: button, at: time)
        if handled { lastTime = time }
        collectLightbox()
        return handled
    }
    @discardableResult public mutating func lightboxPointerMove(id: Int, x: Double, y: Double, at time: Double) -> Bool
    {
        guard accepts(time), x.isFinite, y.isFinite else { return false }
        let handled = lightbox.pointerMove(id: id, x: x, y: y, at: time)
        if handled { lastTime = time }
        collectLightbox()
        return handled
    }
    public mutating func lightboxPointerUp(
        id: Int, x: Double, y: Double, clickCount: Int = 1, at time: Double, cancelled: Bool = false
    ) {
        guard accepts(time), x.isFinite, y.isFinite else { return }
        lightbox.pointerUp(id: id, x: x, y: y, clickCount: clickCount, at: time, cancelled: cancelled)
        lastTime = time
        collectLightbox()
    }
    public mutating func cancelLightboxPointers(at time: Double) {
        guard accepts(time) else { return }
        lightbox.cancelPointers(at: time)
        lastTime = time
        collectLightbox()
    }
    @discardableResult public mutating func lightboxWheel(delta: Double, x: Double, y: Double, at time: Double) -> Bool
    {
        guard accepts(time) else { return false }
        let handled = lightbox.wheel(delta: delta, x: x, y: y, at: time)
        if handled { lastTime = time }
        collectLightbox()
        return handled
    }
    public mutating func lightboxPinch(to zoom: Double, ended: Bool = false, at time: Double) {
        guard accepts(time), zoom.isFinite else { return }
        lightbox.pinchZoom(to: zoom, at: time)
        if ended { lightbox.endPinch(at: time) }
        lastTime = time
        collectLightbox()
    }
    @discardableResult public mutating func scrollLightboxThumbnails(by delta: Double, at time: Double) -> Double {
        guard accepts(time) else { return 0 }
        let consumed = lightbox.scrollThumbnails(by: delta, at: time)
        lastTime = time
        return consumed
    }
}
