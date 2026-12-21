//
//  WebDevelopmentServerTests.swift
//  AstridTests
//
//  Tests for the Debug-only live-development selection: the explicit
//  environment-variable switch, the loopback-only validation, and the
//  navigation allow-list that keeps the dev-mode web view on the local Vite
//  server.
//

import Foundation
import Testing

@testable import Astrid

#if DEBUG

struct WebDevelopmentServerTests {
    @Test
    func unsetOrDisabledMeansPackagedAssets() {
        #expect(WebDevelopmentServer.resolvedURL(environment: [:]) == nil)
        #expect(WebDevelopmentServer.resolvedURL(environment: ["ASTRID_WEB_DEV_SERVER": ""]) == nil)
        #expect(WebDevelopmentServer.resolvedURL(environment: ["ASTRID_WEB_DEV_SERVER": "0"]) == nil)
        #expect(WebDevelopmentServer.resolvedURL(environment: ["ASTRID_WEB_DEV_SERVER": "false"]) == nil)
        #expect(WebDevelopmentServer.resolvedURL(environment: ["ASTRID_WEB_DEV_SERVER": "no"]) == nil)
    }

    @Test
    func enabledFlagSelectsTheDefaultLoopbackPort() {
        let url = WebDevelopmentServer.resolvedURL(environment: ["ASTRID_WEB_DEV_SERVER": "1"])
        #expect(url?.absoluteString == "http://127.0.0.1:5173/")
    }

    @Test
    func portOverrideKeepsTheLoopbackHost() {
        let environment = [
            "ASTRID_WEB_DEV_SERVER": "1",
            "ASTRID_WEB_DEV_SERVER_PORT": "6000"
        ]
        #expect(WebDevelopmentServer.resolvedURL(environment: environment)?.absoluteString == "http://127.0.0.1:6000/")
    }

    @Test
    func explicitLoopbackOriginsAreAccepted() {
        for raw in [
            "http://127.0.0.1:5173/",
            "http://localhost:5173/",
            "http://127.0.0.1:6000",
            "HTTP://127.0.0.1:5173/"
        ] {
            #expect(WebDevelopmentServer.resolvedURL(environment: ["ASTRID_WEB_DEV_SERVER": raw]) != nil, "\(raw)")
        }
    }

    @Test
    func nonLoopbackOriginsAreRefused() {
        for raw in [
            "https://127.0.0.1:5173/",
            "http://192.168.1.10:5173/",
            "http://example.com:5173/",
            "http://127.0.0.1/",
            "http://127.0.0.1:0/",
            "http://127.0.0.1:70000/",
            "http://user:pass@127.0.0.1:5173/",
            "http://user@127.0.0.1:5173/",
            "http://127.0.0.1:5173/?x=1",
            "http://127.0.0.1:5173/#frag",
            "http://127.0.0.1:5173/sub/",
            "http://127.0.0.1:5173/../",
            "http://[::1]:5173/",
            "ws://127.0.0.1:5173/",
            "file:///tmp/index.html",
            "not a url"
        ] {
            #expect(WebDevelopmentServer.resolvedURL(environment: ["ASTRID_WEB_DEV_SERVER": raw]) == nil, "\(raw)")
        }
    }

    @Test
    func invalidPortFallsBackToTheDefault() {
        let environment = [
            "ASTRID_WEB_DEV_SERVER": "1",
            "ASTRID_WEB_DEV_SERVER_PORT": "not-a-port"
        ]
        #expect(WebDevelopmentServer.resolvedURL(environment: environment)?.absoluteString == "http://127.0.0.1:5173/")
    }

    @Test
    func originIsHostAndPortOnly() throws {
        let url = try #require(URL(string: "http://127.0.0.1:5173/"))
        let origin = try #require(WebDevelopmentServer.origin(of: url))
        #expect(origin.scheme == "http")
        #expect(origin.host == "127.0.0.1")
        #expect(origin.port == 5173)
        #expect(WebDevelopmentServer.origin(of: try #require(URL(string: "http://example.com/"))) == nil)
    }

    @Test
    @MainActor
    func navigationDelegateStaysOnTheDevServerOrigin() throws {
        let delegate = WebNavigationDelegate(openExternal: { _ in })
        delegate.devServerOrigin = WebDevelopmentServer.origin(
            of: try #require(URL(string: "http://127.0.0.1:5173/")))
        // Main-frame page loads and Vite's HMR socket on the same origin.
        #expect(delegate.isDevelopmentServerRequest(URL(string: "http://127.0.0.1:5173/")!))
        #expect(delegate.isDevelopmentServerRequest(URL(string: "http://127.0.0.1:5173/src/main.tsx")!))
        #expect(delegate.isDevelopmentServerRequest(URL(string: "ws://127.0.0.1:5173/")!))
        // Anything off that origin is not.
        #expect(!delegate.isDevelopmentServerRequest(URL(string: "http://127.0.0.1:6000/")!))
        #expect(!delegate.isDevelopmentServerRequest(URL(string: "http://localhost:5173/")!))
        #expect(!delegate.isDevelopmentServerRequest(URL(string: "ws://example.com:5173/")!))
        #expect(!delegate.isDevelopmentServerRequest(URL(string: "https://127.0.0.1:5173/")!))
        #expect(!delegate.isDevelopmentServerRequest(URL(string: "file:///tmp/index.html")!))
    }

    @Test
    @MainActor
    func withoutDevServerNoNetworkRequestIsAllowed() {
        let delegate = WebNavigationDelegate(openExternal: { _ in })
        #expect(!delegate.isDevelopmentServerRequest(URL(string: "http://127.0.0.1:5173/")!))
    }

    @Test
    func bundledFileAccessStaysInsideTheWebAssetsDirectory() throws {
        let root = URL(fileURLWithPath: "/Applications/Astrid.app/Contents/Resources/WebAssets", isDirectory: true)
        #expect(WebNavigationDelegate.isFileURL(
            URL(fileURLWithPath: "/Applications/Astrid.app/Contents/Resources/WebAssets/index.html"),
            inside: root))
        #expect(WebNavigationDelegate.isFileURL(
            URL(fileURLWithPath: "/Applications/Astrid.app/Contents/Resources/WebAssets/assets/index-abc.js"),
            inside: root))
        #expect(!WebNavigationDelegate.isFileURL(
            URL(fileURLWithPath: "/Applications/Astrid.app/Contents/Resources/WebAssetsOther/index.html"),
            inside: root))
        #expect(!WebNavigationDelegate.isFileURL(
            URL(fileURLWithPath: "/Applications/Astrid.app/Contents/Resources/WebAssets/../Info.plist"),
            inside: root))
        #expect(!WebNavigationDelegate.isFileURL(
            URL(string: "http://127.0.0.1:5173/")!,
            inside: root))
    }

    @Test
    func unavailableDevServerPageNamesTheServerAndTheCommand() {
        let html = WebHostView.developmentServerUnavailableHTML(
            serverURL: URL(string: "http://127.0.0.1:5173/")!)
        #expect(html.contains("http://127.0.0.1:5173/"))
        #expect(html.contains("npm run dev:webview"))
        #expect(html.contains("astridReload"))
        #expect(AstridTokens.accentCSS.hasPrefix("rgb("))
        #expect(html.contains("background:\(AstridTokens.accentCSS)"))
    }
}

#endif
