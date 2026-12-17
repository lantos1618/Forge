import Foundation

extension UIMasonryGallery {
    mutating func cacheTileCommands() {
        for item in visibleItems {
            guard let tile = retainedTiles[item.id], let metric = metrics[item.id] else { continue }
            let isSaved = saved.contains(item.id)
            let busy = saving[item.id] != nil
            thumbnailKeys[item.id] = item.thumbnailKey
            // A model-local generation is not content identity: a reset model
            // reuses the same tile IDs and starts its counter over. Keep the
            // public request generations separate from retained pixel identity.
            var payload = UIContentFingerprint("OneShotUI.Masonry.payload.v1")
            for text in [item.title, item.author ?? "", metric.likes, item.thumbnailKey] { payload.append(text) }
            payload.append(tile.image.width.bitPattern)
            payload.append(tile.image.height.bitPattern)
            for flag in [coarse, isSaved, busy, savingEnabled] { payload.append(flag ? 1 : 0) }
            let signature = String(payload.value, radix: 16)
            guard commandSignatures[item.id] != signature else { continue }
            commandSignatures[item.id] = signature
            commandGeneration &+= 1
            var author: [DrawCommand] = []
            if !metric.author.isEmpty {
                let size = coarse ? 22.0 : 18.0
                let rect = Rect(2, 8, size, size)
                let ink = metric.avatarInk
                author += [
                    .ellipse(rect, .panel), .ellipse(rect, ink.opacity(0.14)),
                    .centerText(rect, metric.initials, coarse ? 11 : 6, ink, false),
                    .text(Rect(size + 8, 8, max(0, tile.image.width - size - 8), 20), metric.author, 12, .muted, false),
                ]
            }
            tileCommands[item.id] = author
            var overlay: [DrawCommand] = []
            let image = Rect(0, 0, tile.image.width, tile.image.height)
            let padding = width < 640 ? 8.0 : 10.0
            let likesWidth = metric.likes.isEmpty ? 0 : UIFeedbackText.width("♥ " + metric.likes, size: 12)
            overlay.append(
                .linearGradient(
                    image, .init(0, 0), .init(0, 1),
                    [.init(0, Ink(0, 0, 0, 0)), .init(0.55, Ink(0, 0, 0, 0)), .init(1, Ink(0, 0, 0, 0.55))]))
            overlay.append(
                .text(
                    Rect(
                        padding, max(0, image.height - padding - 20),
                        max(0, image.width - padding * 2 - (likesWidth > 0 ? likesWidth + 8 : 0)), 20), metric.title,
                    12, Ink(1, 1, 1), false))
            if likesWidth > 0 {
                overlay.append(
                    .rightText(
                        Rect(image.width - padding - likesWidth, max(0, image.height - padding - 20), likesWidth, 20),
                        "♥ " + metric.likes, 12, Ink(1, 1, 1), false))
            }
            overlayCommands[item.id] = overlay
            var button = DrawingList<ControlAction>(width: tile.save.width, height: tile.save.height)
            let label = busy ? UIStrings.Status.saving : isSaved ? UIStrings.Status.saved : "Save"
            let rect = Rect(0, 0, tile.save.width, tile.save.height)
            let background: Ink = isSaved || busy ? .text : .danger
            let foreground: Ink = isSaved || busy ? .onPrimary : .panel
            button.commands.append(.rounded(rect, rect.height / 2, background))
            button.commands.append(.centerText(rect, label, 12, foreground, false))
            saveCommands[item.id] = button.commands
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode([author, overlay, button.commands]) {
                var content = UIContentFingerprint("OneShotUI.Masonry.commands.v1")
                content.append(data)
                commandRevisions[item.id] = content.value
            } else {
                // Invalid content must not fall back to a previously cached
                // tile under the same ID/revision. Model guards make this path
                // exceptional; decline the retained atoms rather than alias.
                tileCommands[item.id] = []
                overlayCommands[item.id] = []
                saveCommands[item.id] = []
                commandRevisions.removeValue(forKey: item.id)
                commandSignatures.removeValue(forKey: item.id)
            }
        }
    }
    public func draw<L: ControlDrawing>(focused: String? = nil, hovered: String? = nil, into list: inout L) {
        guard available, let layout else { return }
        let first = list.hits.count
        let clip = layout.bounds.clipped(to: viewport)
        list.commands.append(.clip(clip))
        let filters = ControlRegion<L.Action>(
            layout.filters.clipped(to: clip), .choose, prefix + ".filters",
            accessibility: .init(label: "Filter by category", role: .group, only: true))
        list.hits.append(filters)
        for category in categories {
            guard let rect = layout.categories[category] else { continue }
            let selected = category == filter
            let value = id(for: .filter(category), id: prefix)
            list.commands.append(.rounded(rect, rect.height / 2, selected ? .text : .panel))
            list.commands.append(.roundedStroke(rect, rect.height / 2, 1, selected ? .text : .line))
            list.commands.append(.centerText(rect, category, 12, selected ? .onPrimary : .muted, false))
            if focused == value {
                list.commands.append(.roundedStroke(rect.inset(-2), rect.height / 2 + 2, 2, .accent))
            }
            let hit = ControlRegion<L.Action>(
                rect.clipped(to: clip), .choose, value,
                accessibility: .init(
                    label: category, parentID: prefix + ".filters", role: .toggleButton, pressed: selected))
            list.hits.append(hit)
        }
        let group = ControlRegion<L.Action>(
            layout.gallery.clipped(to: clip), .choose, prefix + ".gallery",
            accessibility: .init(label: "Gallery", role: .group, only: true))
        list.hits.append(group)
        if hasEntered {
            let visibleOrder = Dictionary(uniqueKeysWithValues: tiles.enumerated().map { ($0.element.id, $0.offset) })
            for id in paintOrder {
                guard let tile = retainedTiles[id], let pose = poses[id], let metric = metrics[id] else { continue }
                let s = max(0, pose.scale.value)
                let alpha = min(1, max(0, pose.opacity.value))
                let image = presentedImage(tile, pose: pose)
                let author = Rect(image.x, image.y + image.height, image.width, 30 * s)
                let interaction = image.clipped(to: clip)
                let key = thumbnailKeys[id] ?? ""
                let hoverAlpha = coarse ? 1 : min(1, max(0, pose.hover.value))
                let generation = commandRevisions[id] ?? 0
                if alpha > 0, image.width > 0, image.height > 0 {
                    list.commands.append(.clipRounded(image, 12 * s))
                    list.commands.append(.rounded(image, 12 * s, .raised.opacity(alpha)))
                    if !key.isEmpty {
                        let scale = 1 + 0.04 * hoverAlpha
                        let rect = Rect(
                            image.x - image.width * (scale - 1) / 2, image.y - image.height * (scale - 1) / 2,
                            image.width * scale, image.height * scale)
                        list.commands.append(.preparedImage(rect, key, alpha))
                    }
                    if hoverAlpha > 0, let commands = overlayCommands[id] {
                        list.commands.append(
                            .layer(
                                .init(
                                    id: prefix + ".caption." + id.token, revision: generation, width: tile.image.width,
                                    height: max(1, tile.image.height), in: image, opacity: alpha * hoverAlpha,
                                    commands: commands)))
                    }
                    list.commands.append(.unclip)
                    if let commands = tileCommands[id], !commands.isEmpty {
                        list.commands.append(
                            .layer(
                                .init(
                                    id: prefix + ".author." + id.token, revision: generation, width: tile.image.width,
                                    height: 30, in: author, opacity: alpha, commands: commands)))
                    }
                }
                guard !pose.exiting, let position = visibleOrder[id] else { continue }
                let open = self.id(for: .open(id), id: prefix)
                let save = self.id(for: .save(id), id: prefix)
                let rowValue = prefix + ".item." + id.token
                let row = ControlRegion<L.Action>(
                    Rect(image.x, image.y, image.width, image.height + 30 * s).clipped(to: clip), .choose, rowValue,
                    accessibility: .init(
                        label: metric.title, parentID: prefix + ".gallery", role: .group, only: true,
                        positionInSet: position + 1, setSize: tiles.count))
                list.hits.append(row)
                let openHit = ControlRegion<L.Action>(
                    interaction, .choose, open,
                    accessibility: .init(label: metric.openLabel, parentID: rowValue, role: .button))
                list.hits.append(openHit)
                if focused == open || focused == save {
                    list.commands.append(.roundedStroke(image.inset(-2), 12 * s + 2, 2, .accent.opacity(alpha)))
                }
                if savingEnabled {
                    let isSaved = saved.contains(id)
                    let busy = saving[id] != nil
                    let shown = coarse || isSaved || busy || hoverAlpha > 0
                    let local = tile.save
                    let scale = max(0, pose.press.value)
                    let w = local.width * s * scale
                    let h = local.height * s * scale
                    let rect = Rect(
                        image.x + (local.x - tile.image.x) * s + (local.width * s - w) / 2,
                        image.y + (local.y - tile.image.y) * s + (local.height * s - h) / 2
                            - (coarse || isSaved || busy ? 0 : 4 * (1 - hoverAlpha)), w, h)
                    if shown, let commands = saveCommands[id] {
                        list.commands.append(
                            .layer(
                                .init(
                                    id: prefix + ".save-art." + id.token, revision: generation,
                                    width: max(1, local.width), height: max(1, local.height), in: rect,
                                    opacity: alpha * (coarse || isSaved || busy ? 1 : hoverAlpha), commands: commands)))
                    }
                    let hit = ControlRegion<L.Action>(
                        Rect(
                            image.x + (local.x - tile.image.x) * s, image.y + (local.y - tile.image.y) * s,
                            local.width * s, local.height * s
                        ).clipped(to: interaction), .choose, save,
                        accessibility: .init(
                            label: (isSaved ? "Unsave " : "Save ") + metric.title, parentID: rowValue,
                            role: .toggleButton, pressed: isSaved, enabled: !busy, busy: busy ? true : nil))
                    list.hits.append(hit)
                }
            }
        }
        if loadMoreEnabled {
            let value = id(for: .loadMore, id: prefix)
            UIControls.button(
                hasMore ? "Load more" : "That’s everything", in: layout.loadMore,
                state: hasMore ? focused == value ? .focused : hovered == value ? .hovered : .normal : .disabled,
                action: L.Action.choose, value: value, into: &list)
            if !hasMore {
                let hit = ControlRegion<L.Action>(
                    layout.loadMore, .choose, value,
                    accessibility: .init(label: "That’s everything", role: .button, enabled: false))
                list.hits.append(hit)
            }
        }
        list.commands.append(.unclip)
        for i in first..<list.hits.count {
            list.hits[i].rect = list.hits[i].rect.clipped(to: clip)
            if lightbox.isPresented { list.hits[i].accessibility.enabled = false }
            if list.hits[i].rect.width <= 0 || list.hits[i].rect.height <= 0 {
                list.hits[i].accessibility.hidden = true
            }
        }
    }
    public func drawLightbox<L: ControlDrawing>(focused: String? = nil, hovered: String? = nil, into list: inout L) {
        lightbox.draw(focused: focused, hovered: hovered, into: &list)
    }
}
