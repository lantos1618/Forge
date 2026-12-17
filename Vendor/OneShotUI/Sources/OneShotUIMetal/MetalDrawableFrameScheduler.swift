#if os(macOS)
    import AppKit
    import MetalKit
    import QuartzCore

    /// Coalesces invalidations and delivers frames with an already acquired drawable.
    @MainActor
    public final class MetalDrawableFrameScheduler: NSObject {
        private weak var view: MTKView?
        private weak var displayLayer: CAMetalLayer?
        private var displayLink: CAMetalDisplayLink?
        private var frameRequested = false
        private var drawing = false
        private let requiresUnoccludedWindow: Bool
        private let draw: (MTKView, any CAMetalDrawable) -> Void
        public var isAnimating = false

        public init(
            view: MTKView, requiresUnoccludedWindow: Bool = false,
            draw: @escaping (MTKView, any CAMetalDrawable) -> Void
        ) {
            self.view = view
            self.requiresUnoccludedWindow = requiresUnoccludedWindow
            self.draw = draw
        }

        public func requestFrame() {
            guard let view, canDraw(in: view), let layer = view.layer as? CAMetalLayer else {
                return
            }
            MetalRenderer.updateDrawableSize(for: view)
            // MTKView normally applies this size inside its own synchronous draw.
            if layer.drawableSize != view.drawableSize { layer.drawableSize = view.drawableSize }
            if displayLayer !== layer {
                displayLink?.invalidate()
                let link = CAMetalDisplayLink(metalLayer: layer)
                if layer.maximumDrawableCount == 2 { link.preferredFrameLatency = 1 }
                link.delegate = self
                link.isPaused = true
                link.add(to: .main, forMode: .common)
                displayLink = link
                displayLayer = layer
            }
            frameRequested = true
            if let displayLink, displayLink.isPaused { displayLink.isPaused = false }
        }

        private func canDraw(in view: MTKView) -> Bool {
            guard let window = view.window, window.isVisible, !window.isMiniaturized else {
                return false
            }
            return !requiresUnoccludedWindow || window.occlusionState.contains(.visible)
        }

        public func reset() {
            displayLink?.invalidate()
            displayLink = nil
            displayLayer = nil
            frameRequested = false
            isAnimating = false
        }

        isolated deinit { displayLink?.invalidate() }
    }

    extension MetalDrawableFrameScheduler: @preconcurrency CAMetalDisplayLinkDelegate {
        public func metalDisplayLink(
            _ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update
        ) {
            guard link === displayLink, !drawing else { return }
            guard let view, canDraw(in: view),
                view.bounds.width > 0, view.bounds.height > 0
            else {
                link.isPaused = true
                return
            }
            frameRequested = false
            drawing = true
            defer {
                drawing = false
                if link === displayLink, !frameRequested, !isAnimating { link.isPaused = true }
            }
            autoreleasepool { draw(view, update.drawable) }
        }
    }
#endif
