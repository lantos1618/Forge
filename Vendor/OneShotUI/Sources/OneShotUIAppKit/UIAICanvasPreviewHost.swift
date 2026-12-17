import AppKit
import OneShotUI
import WebKit

/// An isolated HTML/CSS *content* provider, not a web UI shell. Instantiate only
/// on genuine host demand. Headless tests exercise Document without WebKit.
/// No script evaluation, message bridge, window, app activation or OS input.
@MainActor public final class UIAICanvasPreviewHost: NSObject, WKNavigationDelegate {
    public let view: WKWebView
    public var onCompletion: ((UInt64, String?) -> Void)?
    public private(set) var document: UIAICanvasPreview.Document?
    private var navigation: WKNavigation?, disposed = false, acceptingInitialLoad = false
    public override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController = WKUserContentController()
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        view.setValue(false, forKey: "drawsBackground")
    }
    public func install(_ document: UIAICanvasPreview.Document) {
        guard !disposed else { return }
        let old = self.document
        self.document = document
        view.frame = NSRect(
            x: document.frame.x, y: document.frame.y, width: document.frame.width, height: document.frame.height)
        if old?.generation == document.generation, old?.html == document.html { return }
        view.stopLoading()
        acceptingInitialLoad = true
        navigation = view.loadHTMLString(document.html, baseURL: nil)
    }
    public func setFrame(_ frame: NSRect) {
        guard !disposed else { return }
        view.frame = frame
    }
    public func remove() {
        guard !disposed else { return }
        disposed = true
        document = nil
        navigation = nil
        view.stopLoading()
        view.navigationDelegate = nil
        view.removeFromSuperview()
        onCompletion = nil
    }
    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        // Only the provider's initial loadHTMLString main-frame navigation is
        // accepted. CSS radio controls never navigate and stay interactive.
        let initial =
            acceptingInitialLoad && navigationAction.navigationType == .other
            && navigationAction.targetFrame?.isMainFrame == true && navigationAction.sourceFrame.isMainFrame
            && (navigationAction.request.url?.absoluteString == "about:blank"
                || navigationAction.request.url?.scheme == "applewebdata")
        if initial { acceptingInitialLoad = false }
        decisionHandler(!disposed && initial ? .allow : .cancel)
    }
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !disposed, navigation === self.navigation, let document else { return }
        onCompletion?(document.generation, nil)
    }
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(navigation, error)
    }
    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) { report(navigation, error) }
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !disposed, let document else { return }
        onCompletion?(document.generation, "Preview process ended")
    }
    private func report(_ navigation: WKNavigation?, _ error: Error) {
        guard !disposed, navigation === self.navigation, let document else { return }
        onCompletion?(document.generation, error.localizedDescription)
    }
}
