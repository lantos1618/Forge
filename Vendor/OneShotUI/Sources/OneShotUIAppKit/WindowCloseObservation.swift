#if os(macOS)
    import AppKit

    /// Owns one main-queue window-close observation until the owner releases it.
    public final class WindowCloseObservation: @unchecked Sendable {
        private let token: NSObjectProtocol

        public init(_ window: NSWindow, close: @escaping @MainActor @Sendable () -> Void) {
            token = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated { close() }
            }
        }

        deinit { NotificationCenter.default.removeObserver(token) }
    }
#endif
