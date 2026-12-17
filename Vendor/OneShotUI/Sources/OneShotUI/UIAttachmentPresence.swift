import Foundation

/// Host-clocked AttachmentChip presence. Supply every logical attachment, even
/// those outside a virtual viewport. Entries live only while present or exiting;
/// unchanged identities never replay, and removed identities need no tombstones.
public struct UIAttachmentPresence: Sendable {
    public static let entranceDuration = 0.3, exitDuration = 0.15, progressDuration = 0.25
    private struct Entry: Sendable {
        var file: UIAIFilePart
        var entered: Double? = nil, exited: Double? = nil
        var from: UIAttachmentChip.Pose
        var progress: Double?, progressFrom: Double?, progressAt: Double?, alpha = 1.0, alphaFrom = 1.0
    }
    private var entries: [String: Entry] = [:], order: [String] = []
    private(set) var lastTime = 0.0, visible = true, reducedMotion = false
    public init(files: [UIAIFilePart] = []) {
        for file in files where entries[file.id] == nil {
            entries[file.id] = Entry(file: file, from: .init())
            order.append(file.id)
        }
    }
    public var files: [UIAIFilePart] { order.compactMap { entries[$0]?.file } }
    public var isAnimating: Bool { nextDeadline != nil }
    public var nextDeadline: Double? {
        guard visible, !reducedMotion else { return nil }
        let ends = entries.values.flatMap { entry -> [Double] in
            [
                entry.entered.map { $0 + Self.entranceDuration }, entry.exited.map { $0 + Self.exitDuration },
                entry.progressAt.map { $0 + Self.progressDuration },
            ].compactMap { $0 }
        }.filter { $0 > lastTime }
        guard let end = ends.min() else { return nil }
        return min(lastTime + 1.0 / 60, end)
    }
    public mutating func synchronize(
        files: [UIAIFilePart], uploadProgress: [String: Double] = [:], at time: Double, visible: Bool = true,
        reducedMotion: Bool = false
    ) {
        guard time.isFinite, time >= lastTime else { return }
        advance(at: time, visible: visible, reducedMotion: reducedMotion)
        let active = Set(files.map(\.id))
        let snap = !visible || reducedMotion
        for id in order where !active.contains(id) {
            guard var entry = entries[id], entry.exited == nil else { continue }
            if snap {
                entries[id] = nil
                continue
            }
            entry.from = pose(id: id)
            entry.entered = nil
            entry.exited = time
            entries[id] = entry
        }
        var incoming = Set<String>()
        var activeOrder: [String] = []
        for file in files where incoming.insert(file.id).inserted {
            activeOrder.append(file.id)
            if var entry = entries[file.id] {
                if entry.exited != nil {
                    entry.from = pose(id: file.id)
                    entry.from.interactive = true
                    entry.exited = nil
                    entry.entered = snap ? nil : time
                }
                entry.file = file
                updateProgress(&entry, to: uploadProgress[file.id], at: time, snap: snap)
                entries[file.id] = entry
            } else {
                var entry = Entry(
                    file: file, entered: snap ? nil : time, from: .init(opacity: snap ? 1 : 0, scale: snap ? 1 : 0.85))
                let progress = uploadProgress[file.id].map { UIAttachmentChipDrawing.normalized($0) }
                entry.progress = progress
                entry.progressFrom = progress
                entry.alpha = progress == 1 ? 0 : 1
                entry.alphaFrom = entry.alpha
                entries[file.id] = entry
                order.append(file.id)
            }
        }
        order.removeAll { entries[$0] == nil }
        // Preserve outgoing slots until their exit ends, while honoring active
        // reorders in the remaining slots without a second identity cache.
        var index = 0
        for slot in order.indices where entries[order[slot]]?.exited == nil {
            if index < activeOrder.count {
                order[slot] = activeOrder[index]
                index += 1
            }
        }
    }
    public mutating func advance(at time: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard time.isFinite, time >= lastTime else { return }
        lastTime = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        for id in order {
            guard var entry = entries[id] else { continue }
            if let start = entry.exited, snap || time >= start + Self.exitDuration {
                entries[id] = nil
                continue
            }
            if let start = entry.entered, snap || time >= start + Self.entranceDuration {
                entry.entered = nil
                entry.from = .init()
            }
            if let start = entry.progressAt, snap || time >= start + Self.progressDuration {
                entry.progressAt = nil
                entry.progressFrom = entry.progress
                entry.alphaFrom = entry.alpha
            }
            entries[id] = entry
        }
        order.removeAll { entries[$0] == nil }
    }
    public func pose(id: String) -> UIAttachmentChip.Pose {
        guard let entry = entries[id] else { return .init(opacity: 0, scale: 0.85, interactive: false) }
        if let start = entry.exited {
            let q = UIFeedbackCurve.easeInOut.value((lastTime - start) / Self.exitDuration)
            return .init(
                opacity: entry.from.opacity * (1 - q), scale: entry.from.scale + (0.85 - entry.from.scale) * q,
                interactive: false)
        }
        if let start = entry.entered {
            let q = Self.spring((lastTime - start) / Self.entranceDuration)
            return .init(
                opacity: min(1, max(0, entry.from.opacity + (1 - entry.from.opacity) * q)),
                scale: entry.from.scale + (1 - entry.from.scale) * q)
        }
        return .init()
    }
    public func chip(id: String, previewKey: String? = nil) -> UIAttachmentChip? {
        guard let entry = entries[id] else { return nil }
        let progress = sampleProgress(entry)
        return .init(entry.file, previewKey: previewKey, uploading: progress.value, uploadOpacity: progress.alpha)
    }
    private func sampleProgress(_ entry: Entry) -> (value: Double?, alpha: Double) {
        guard let start = entry.progressAt, let from = entry.progressFrom, let to = entry.progress else {
            return (entry.progress, entry.alpha)
        }
        let q = UIWorkflowMachinesMotion.bezier(
            (lastTime - start) / Self.progressDuration, x1: 0, y1: 0, x2: 0.58, y2: 1)
        return (from + (to - from) * q, entry.alphaFrom + (entry.alpha - entry.alphaFrom) * q)
    }
    private func updateProgress(_ entry: inout Entry, to raw: Double?, at time: Double, snap: Bool) {
        let value = raw.map { UIAttachmentChipDrawing.normalized($0) }
        guard value != entry.progress else { return }
        let current = sampleProgress(entry)
        let alpha = value == 1 ? 0.0 : 1.0
        entry.progressFrom = current.value
        entry.alphaFrom = current.alpha
        entry.progress = value
        entry.alpha = alpha
        entry.progressAt = !snap && value != nil && current.value != nil ? time : nil
    }
    private static let springCurve = UISpringCurve(0.4)
    static func spring(_ input: Double) -> Double { springCurve.value(input) }
}
