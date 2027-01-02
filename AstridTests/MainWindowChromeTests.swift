import AppKit
import SwiftData
import SwiftUI
import Testing
import WebKit

@testable import Astrid

@MainActor
struct MainWindowChromeTests {
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func blankWebCanvasShowsNativeBackground(appearance: NSAppearance.Name) throws {
        let webView = WebHostView.makeWebView()
        webView.appearance = NSAppearance(named: appearance)
        webView.frame = NSRect(x: 0, y: 0, width: 32, height: 32)
        let bitmap = try #require(webView.bitmapImageRepForCachingDisplay(in: webView.bounds))
        webView.cacheDisplay(in: webView.bounds, to: bitmap)
        let pixel = try #require(bitmap.colorAt(x: 16, y: 16))
        #expect(pixel.alphaComponent == 0)
    }

    @Test func switchingSessionsReusesTheHostedWebView() throws {
        let container = try ModelContainer(for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let first = WebSessionController(modelContext: container.mainContext, openExternal: { _ in })
        let host = WebHostView(controller: first, openExternal: { _ in }, source: nil)
        let webView = try #require(host.subviews.first as? WKWebView)
        first.stop()
        let second = WebSessionController(modelContext: container.mainContext, openExternal: { _ in })
        defer { second.stop() }

        host.replaceSession(with: second)

        #expect(host.subviews.first === webView)
        #expect(first.emit == nil)
        #expect(second.emit != nil)
        #expect(second.webRuntimeStatus.nativeBridge == .installed)
    }

    @Test func tabReachesButtonsAndLinks() {
        #expect(WebHostView.makeWebView().configuration.preferences.tabFocusesLinks)
    }

    @Test func recoveryPageUsesTheAppPalette() {
        let html = WebHostView.problemPageHTML(title: "Error", body: "")
        #expect(html.contains("background:\(AstridTokens.backgroundCSS)"))
        #expect(html.contains("background:\(AstridTokens.surfaceDialogCSS)"))
        #expect(html.contains("color:\(AstridTokens.textPrimaryCSS)"))
    }

    /// Closing the window or quitting from the menu would end the test run.
    @Test func testHostPresentsNothingToCloseOrQuit() {
        #expect(NSApp.activationPolicy() == .accessory)
        #expect(!NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) })
    }

    @Test func mainWindowChromeRemovesTitlebarSeparator() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenNone)
        defer { window.close() }

        MainWindowDelegate.applyChrome(to: window)

        #expect(window.titlebarSeparatorStyle == .none)
        #expect(!window.collectionBehavior.contains(.fullScreenNone))
        #expect(window.collectionBehavior.contains(.fullScreenPrimary))
    }

    @Test func windowReturnsToWhereItWasLeft() {
        let name = "AstridTests.\(UUID().uuidString)"
        defer { NSWindow.removeFrame(usingName: name) }
        func makeWindow() -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            return window
        }
        let first = makeWindow()
        #expect(!MainWindowDelegate.restoreFrame(of: first, named: name))
        first.setFrame(NSRect(x: 120, y: 140, width: 640, height: 480), display: false)
        MainWindowDelegate.saveFrame(of: first, named: name)

        let second = makeWindow()
        #expect(MainWindowDelegate.restoreFrame(of: second, named: name))
        #expect(second.frame.size == first.frame.size)
    }

    /// AppKit builds no high contrast appearance to resolve these with, so only
    /// the standard one is checked here.
    @Test func tertiaryTextMatchesTheOpaqueBrowsingColourAtStandardContrast() throws {
        var color: NSColor?
        try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance {
            color = NSColor(AstridTokens.textTertiary).usingColorSpace(.sRGB)
        }
        let resolved = try #require(color)
        #expect(resolved.alphaComponent == 1)
        #expect(abs(resolved.redComponent - 170.0 / 255) < 0.01)
        #expect(abs(resolved.greenComponent - 170.0 / 255) < 0.01)
        #expect(abs(resolved.blueComponent - 176.0 / 255) < 0.01)
    }
}
