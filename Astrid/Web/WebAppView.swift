//
//  WebAppView.swift
//  Astrid
//
//  Hosts the React frontend in a WKWebView.
//  It owns the WKWebView and the bridge; the session controller owns the native
//  models, auth and playback. Native models stay intact — this view only
//  presents them.
//
//  Development only (Debug builds, `ASTRID_WEB_DEV_SERVER`): the web view loads
//  the local Vite dev server so React/TypeScript/CSS edits hot-reload in place.
//  HMR reloads the page inside the same WKWebView; the view, the bridge, the
//  session controller and AetherEngine playback are never recreated.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The SwiftUI view that hosts the web frontend.
struct WebAppView: NSViewRepresentable {
    /// The session controller that answers the frontend's commands.
    let controller: WebSessionController
    /// `InterfaceZoom`, from the View menu.
    var zoom: Double = 1
    /// Opens a URL in the default browser (external/admin links). Injected so
    /// the host stays free of NSWorkspace for tests.
    var openExternal: (URL) -> Void = { url in _ = NSWorkspace.shared.open(url) }

    func makeNSView(context: Context) -> WebHostView {
        WebHostView(controller: controller, openExternal: openExternal)
    }

    func updateNSView(_ nsView: WebHostView, context: Context) {
        nsView.replaceSession(with: controller)
        nsView.openExternal = openExternal
        nsView.zoom = zoom
    }
}

/// What the web view loads: the packaged `WebAssets` bundle, or — in Debug
/// builds only, when explicitly selected — the local Vite dev server.
enum WebFrontendSource: Equatable {
    case bundled(indexURL: URL, readAccessDirectory: URL)
    case developmentServer(URL)

    var diagnosticKind: AstridDiagnosticsFrontend {
        switch self {
        case .bundled: .bundled
        case .developmentServer: .developmentServer
        }
    }

    /// The source for this build and environment. Release builds always
    /// resolve to the packaged bundle: the development-server branch does not
    /// exist there.
    static func resolved(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> WebFrontendSource? {
        #if DEBUG
        if let devURL = WebDevelopmentServer.resolvedURL(environment: environment) {
            return .developmentServer(devURL)
        }
        #else
        _ = environment
        #endif
        guard let indexURL = WebAssetLoader.indexURL(in: bundle),
              let readAccessDirectory = WebAssetLoader.readAccessDirectory(in: bundle) else {
            return nil
        }
        return .bundled(indexURL: indexURL, readAccessDirectory: readAccessDirectory)
    }
}

/// The NSView that owns the WKWebView and the bridge. Handlers are removed when
/// the view leaves the window (teardown), and navigation is restricted to the
/// loaded frontend (the bundled assets, or the dev server origin in Debug).
@MainActor
final class WebHostView: NSView {
    private let webView: WKWebView
    private let bridge: WebBridge
    private let navigationDelegate: WebNavigationDelegate
    private let uiDelegate: WebUIDelegate
    private let reloadHandler: WebReloadHandler
    private let source: WebFrontendSource?
    private let artworkSchemeHandler: WebArtworkSchemeHandler?
    private weak var controller: WebSessionController?

    var openExternal: (URL) -> Void {
        didSet { navigationDelegate.openExternal = openExternal }
    }

    var zoom: Double {
        get { webView.pageZoom }
        set { if webView.pageZoom != newValue { webView.pageZoom = newValue } }
    }

    static func makeWebView() -> WKWebView {
        makeWebView(schemeHandler: nil)
    }

    private static func makeWebView(schemeHandler: WebArtworkSchemeHandler?) -> WKWebView {
        let configuration = WebAssetLoader.makeConfiguration()
        if let schemeHandler {
            configuration.setURLSchemeHandler(schemeHandler, forURLScheme: ArtworkImageScheme.scheme)
        }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.underPageBackgroundColor = NSColor(AstridTokens.background)
        // The under-page colour covers overscroll. WebKit separately paints an
        // opaque system canvas before the first document frame. Let the native
        // background show through it. macOS exposes this switch only via KVC,
        // so check for the setter before using the undocumented key.
        if webView.responds(to: NSSelectorFromString("_setDrawsBackground:")) {
            webView.setValue(false, forKey: "drawsBackground")
        }
        return webView
    }

    init(
        controller: WebSessionController,
        openExternal: @escaping (URL) -> Void,
        source: WebFrontendSource? = WebFrontendSource.resolved()
    ) {
        let artworkSchemeHandler = WebArtworkSchemeHandler(controller: controller)
        let webView = Self.makeWebView(schemeHandler: artworkSchemeHandler)
        let bridge = WebBridge(openExternal: openExternal)
        let navigationDelegate = WebNavigationDelegate(openExternal: openExternal)
        let uiDelegate = WebUIDelegate()
        let reloadHandler = WebReloadHandler()
        self.webView = webView
        self.bridge = bridge
        self.navigationDelegate = navigationDelegate
        self.uiDelegate = uiDelegate
        self.reloadHandler = reloadHandler
        self.artworkSchemeHandler = artworkSchemeHandler
        self.openExternal = openExternal
        self.controller = controller
        self.source = source

        super.init(frame: .zero)

        controller.webRuntimeStatus.frontend = source?.diagnosticKind
        controller.webRuntimeStatus.webView = source == nil ? .failed : .loading
        navigationDelegate.host = self
        reloadHandler.host = self
        webView.configuration.userContentController.add(reloadHandler, name: "astridReload")
        bindSession(controller)
        webView.navigationDelegate = navigationDelegate
        webView.uiDelegate = uiDelegate
        bridge.install(on: webView)
        addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        applySource()
        loadFrontend()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("WebHostView is created in code") }

    /// Swap the native session in place so server changes never reload the document.
    func replaceSession(with controller: WebSessionController) {
        guard self.controller !== controller else { return }
        self.controller?.emit = nil
        artworkSchemeHandler?.replaceSession(with: controller)
        bindSession(controller)
        bridge.publishSessionSnapshot()
    }

    private func bindSession(_ controller: WebSessionController) {
        self.controller = controller
        navigationDelegate.controller = controller
        bridge.session = controller
        controller.emit = { [weak bridge] event, payload in
            bridge?.emit(event: event, payload: payload)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The page focuses its own fields, but typing only reaches them while
        // the web view is first responder.
        window?.makeFirstResponder(webView)
        if window == nil {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "astridReload")
            bridge.teardown(on: webView)
            controller?.stop()
        }
    }

    /// Reloads the frontend (used by the error page's Try Again). Only the page
    /// is reloaded: the hosting view, the bridge and playback stay alive.
    func reloadFrontend() {
        webView.stopLoading()
        loadFrontend()
    }

    /// Points the navigation delegate at the loaded frontend so pages report
    /// load failures through the native error page and only that origin (or
    /// the bundled directory) is reachable.
    private func applySource() {
        navigationDelegate.readAccessDirectory = nil
        navigationDelegate.devServerOrigin = nil
        switch source {
        case .bundled(let indexURL, let readAccessDirectory):
            _ = indexURL
            navigationDelegate.readAccessDirectory = readAccessDirectory
        case .developmentServer(let baseURL):
            #if DEBUG
            navigationDelegate.devServerOrigin = WebDevelopmentServer.origin(of: baseURL)
            #else
            _ = baseURL
            // Release builds never reach this case: `WebFrontendSource.resolved`
            // only produces it inside `#if DEBUG`.
            #endif
        case nil:
            break
        }
    }

    private func loadFrontend() {
        switch source {
        case .bundled(let indexURL, let readAccessDirectory):
            controller?.webRuntimeStatus.webView = .loading
            webView.loadFileURL(indexURL, allowingReadAccessTo: readAccessDirectory)
        case .developmentServer(let baseURL):
            #if DEBUG
            controller?.webRuntimeStatus.webView = .loading
            webView.load(URLRequest(url: baseURL))
            #else
            // Release builds never load the dev server (see `resolved`).
            _ = baseURL
            webView.loadHTMLString(Self.missingFrontendHTML, baseURL: nil)
            #endif
        case nil:
            // The frontend is missing from the bundle. Report it rather than
            // leave a blank window: the bridge cannot answer without the shim.
            controller?.webRuntimeStatus.webView = .failed
            AstridDiagnosticIssueLog.shared.record(.webViewLoadFailure)
            webView.loadHTMLString(Self.missingFrontendHTML, baseURL: nil)
        }
    }
    // `developmentServer` is unreachable in Release (resolved never returns it).

    /// The shared shell for the native error pages: a calm dark card with a
    /// warning badge, a headline and optional body (HTML escaped by callers).
    nonisolated static func problemPageHTML(title: String, body: String, retryLabel: String? = nil) -> String {
        let button = retryLabel.map {
            "<button onclick=\"window.webkit.messageHandlers.astridReload.postMessage('reload')\" "
                + "style=\"font:inherit;font-size:13px;font-weight:500;height:32px;padding:0 16px;"
                + "margin-top:6px;border:none;border-radius:8px;background:\(AstridTokens.accentCSS);color:#fff;"
                + "cursor:pointer;\">\($0)</button>"
        } ?? ""
        return "<!doctype html><html><head><meta charset=\"utf-8\"><style>"
            + "html,body{height:100%;margin:0;color-scheme:dark;background:\(AstridTokens.backgroundCSS)}"
            + "body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;color:\(AstridTokens.textPrimaryCSS);"
            + "display:flex;align-items:center;justify-content:center;padding:24px}"
            + ".card{display:flex;flex-direction:column;align-items:center;gap:12px;max-width:420px;"
            + "padding:32px 24px;background:\(AstridTokens.surfaceDialogCSS);border:1px solid rgba(255,255,255,.1);"
            + "border-radius:16px;box-shadow:0 18px 48px rgba(0,0,0,.35);text-align:center}"
            + ".badge{display:flex;align-items:center;justify-content:center;width:52px;height:52px;"
            + "border-radius:50%;background:rgba(255,159,10,.18);color:#ff9f0a;font-size:26px;font-weight:600}"
            + "h1{margin:0;font-size:20px;font-weight:600}"
            + "p{margin:0;font-size:14px;line-height:1.45;opacity:.65;max-width:36ch}"
            + "code{padding:1px 5px;border-radius:4px;background:rgba(255,255,255,.08);font-size:12px}"
            + "</style></head><body><div class=\"card\">"
            + "<div class=\"badge\">!</div>"
            + "<h1>\(title)</h1>"
            + "<p>\(body)</p>"
            + button
            + "</div></body></html>"
    }

    /// A minimal error page shown when `WebAssets/index.html` is not packaged.
    private static var missingFrontendHTML: String {
        problemPageHTML(
            title: L10n.string("Astrid encountered a problem"),
            body: L10n.string("The app's interface could not be found in the app bundle. Reinstalling Astrid should fix this.")
        )
    }

    /// Shown when the page fails to load, so a failure is readable rather than
    /// an empty window.
    static var loadFailureHTML: String {
        problemPageHTML(
            title: L10n.string("Astrid encountered a problem"),
            body: L10n.string("Something went wrong while loading the interface. Your library is safe — "
                                + "try again, and if it keeps happening, restart Astrid."),
            retryLabel: L10n.string("Try again")
        )
    }

    /// Shown in Debug builds when `ASTRID_WEB_DEV_SERVER` is set but the Vite
    /// dev server cannot be reached, so the developer sees how to start it
    /// instead of a blank window or a generic failure page.
    #if DEBUG
    nonisolated static func developmentServerUnavailableHTML(serverURL: URL) -> String {
        let address = serverURL.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return problemPageHTML(
            title: L10n.string("Astrid encountered a problem"),
            body: L10n.string(
                "The frontend development server at <code>{address}</code> could not be reached. "
                    + "Start it in <code>Frontend/</code> with <code>npm run dev:webview</code>, then try again.",
                arguments: ["address": address]
            ),
            retryLabel: L10n.string("Try again")
        )
    }
    #endif
}

/// Restricts navigation to the loaded frontend: the bundled assets in
/// production, or the dev server origin in Debug. Anything else is cancelled;
/// an http(s) navigation to another origin is handed to the default browser
/// instead. A failed load shows a readable page with Try Again rather than an
/// empty window.
@MainActor
final class WebNavigationDelegate: NSObject, WKNavigationDelegate {
    var openExternal: (URL) -> Void
    var readAccessDirectory: URL?
    /// The loopback dev server origin (`scheme://host:port`) when the web view
    /// hosts the Vite dev server; nil when it loads the bundled assets.
    var devServerOrigin: URLComponents?
    weak var host: WebHostView?
    weak var controller: WebSessionController?

    init(openExternal: @escaping (URL) -> Void) {
        self.openExternal = openExternal
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation?,
        withError error: Error
    ) {
        // A cancelled navigation (e.g. teardown) is not a failure to show.
        let code = (error as NSError).code
        if (error as NSError).domain == NSURLErrorDomain, code == NSURLErrorCancelled { return }
        controller?.webRuntimeStatus.webView = .failed
        AstridDiagnosticIssueLog.shared.record(.webViewLoadFailure)
        #if DEBUG
        if let origin = devServerOrigin, let serverURL = origin.url {
            webView.loadHTMLString(
                WebHostView.developmentServerUnavailableHTML(serverURL: serverURL), baseURL: nil)
            return
        }
        #endif
        webView.loadHTMLString(WebHostView.loadFailureHTML, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        controller?.webRuntimeStatus.webView = .operational
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        controller?.webRuntimeStatus.webView = .failed
        AstridDiagnosticIssueLog.shared.record(.webViewLoadFailure)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        controller?.webRuntimeStatus.webView = .failed
        AstridDiagnosticIssueLog.shared.record(.webViewLoadFailure)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        // Bundled assets (the file:// index and its scripts/styles) load; they
        // sit under the read-access directory the load was scoped to.
        if let root = readAccessDirectory, Self.isFileURL(url, inside: root) {
            decisionHandler(.allow)
            return
        }

        // Debug only: the loopback Vite dev server and Vite's HMR WebSocket.
        if isDevelopmentServerRequest(url) {
            decisionHandler(.allow)
            return
        }

        // A user-initiated link to the outside world opens in the browser; the
        // web view itself never navigates away from the frontend. Programmatic
        // subresource requests (e.g. artwork) are not navigation actions and
        // are not handed to the browser.
        if navigationAction.navigationType == .linkActivated,
           let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            openExternal(url)
        }
        decisionHandler(.cancel)
    }

    /// True for requests to the dev server origin: main-frame document loads
    /// there and Vite's HMR WebSocket on the same host and port (`ws://`).
    /// Nothing else on the network is reachable from the dev-mode web view.
    /// (The CSP in dev mode limits `connect-src` to this origin as well.)
    /// Always false in Release builds: `devServerOrigin` is never set there.
    func isDevelopmentServerRequest(_ url: URL) -> Bool {
        #if DEBUG
        guard let origin = devServerOrigin,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "ws",
              let host = url.host?.lowercased(),
              host == origin.host?.lowercased(),
              url.port == origin.port else {
            return false
        }
        return true
        #else
        return false
        #endif
    }

    /// Whether a file URL sits inside `root` (or is `root` itself). Compared
    /// after standardising both paths so `..` traversal is refused and the
    /// trailing slash stops a sibling directory such as `WebAssetsOther`.
    nonisolated static func isFileURL(_ url: URL, inside root: URL) -> Bool {
        guard url.isFileURL else { return false }
        let rootPath = root.standardizedFileURL.path
        let candidate = url.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidate == rootPath || candidate.hasPrefix(prefix)
    }
}

/// Lets the load-failure page's button ask the host to reload the frontend.
@MainActor
final class WebReloadHandler: NSObject, WKScriptMessageHandler {
    weak var host: WebHostView?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        host?.reloadFrontend()
    }
}

/// The web view's UI delegate. It exists for one thing: `<input type="file">`
/// (a collection poster, a profile photo, a metadata image). WKWebView asks
/// its UI delegate to present the file panel; without one the picker never
/// opens and the upload button does nothing.
@MainActor
final class WebUIDelegate: NSObject, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        // Every file input in the frontend picks an image (posters, profile photos,
        // metadata artwork); the page checks the type again on receipt.
        panel.allowedContentTypes = [.image]
        panel.allowsOtherFileTypes = false
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
        if let window = webView.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }
}
