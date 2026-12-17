#if os(macOS)
    import Foundation
    import OneShotUI

    /// Owns only the hover deadline. The Metal host samples the short presentation fade.
    @MainActor public final class HoverIntentController {
        public private(set) var state: UIHoverIntent
        public var changed: (() -> Void)?
        private var timer: Task<Void, Never>?
        private let openDelay, closeDelay: Double
        public init(openDelay: Double = 0.4, closeDelay: Double = 0) {
            self.openDelay = openDelay
            self.closeDelay = closeDelay
            state = UIHoverIntent(openDelay: openDelay, closeDelay: closeDelay)
        }
        public func update(active: Bool) {
            if state.update(active: active, at: ProcessInfo.processInfo.systemUptime) { schedule() }
        }
        public func dismiss() {
            state.dismiss(at: ProcessInfo.processInfo.systemUptime)
            schedule()
            changed?()
        }
        public func togglePin() {
            state.togglePin(at: ProcessInfo.processInfo.systemUptime)
            schedule()
            changed?()
        }
        public func cancel() {
            timer?.cancel()
            timer = nil
            state = UIHoverIntent(openDelay: openDelay, closeDelay: closeDelay)
        }
        private func schedule() {
            timer?.cancel()
            timer = nil
            guard let deadline = state.deadline else { return }
            let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.timer = nil
                self.state.advance(at: ProcessInfo.processInfo.systemUptime)
                self.changed?()
                self.schedule()
            }
        }
    }
#endif
