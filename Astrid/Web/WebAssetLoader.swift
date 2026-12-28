//
//  WebAssetLoader.swift
//  Astrid
//
//  Locates the bundled frontend and builds the WKWebView configuration the
//  host uses. The frontend is committed under Frontend/dist/ and packaged into
//  the app bundle's Resources/WebAssets by the Copy Bundle Resources phase, so
//  no dev server and no Node is needed at build or runtime.
//
//  In Debug builds the host may load the local Vite dev server instead; see
//  WebDevelopmentServer.swift. Release builds never do.
//

import Foundation
import WebKit

enum WebAssetLoader {
    /// The subdirectory of the app bundle's Resources that holds the frontend.
    static let directory = "WebAssets"

    /// The bundled `index.html`, the single entry point.
    static func indexURL(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: "index", withExtension: "html", subdirectory: directory)
    }

    /// The directory the web view is granted read access to, so its bundled
    /// scripts and styles resolve while everything outside stays unreachable.
    static func readAccessDirectory(in bundle: Bundle = .main) -> URL? {
        bundle.resourceURL?.appendingPathComponent(directory, isDirectory: true)
    }

    /// The loopback Vite dev server to load, or nil to load the packaged bundle.
    /// Release builds compile out the development-server code entirely, so the
    /// production path is identical in every configuration and can never
    /// depend on a dev server.
    static var developmentServerURL: URL? {
        #if DEBUG
        return WebDevelopmentServer.resolvedURL()
        #else
        return nil
        #endif
    }

    /// A configuration with no remote-content affordances: the bridge shim is
    /// installed at document start, and nothing else is enabled. The CSP meta
    /// tag in index.html and the navigation delegate do the rest.
    static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: WebBridgeShim.source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        // Tab reaches buttons and links, not only text fields. WebKit skips
        // them unless the person turned on keyboard navigation in macOS.
        configuration.preferences.tabFocusesLinks = true
        return configuration
    }
}
