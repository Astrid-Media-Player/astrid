//
//  WebBridgeShimTests.swift
//  AstridTests
//
//  Sanity checks that the injected shim exposes the documented global surface,
//  matching the TypeScript reference in Frontend/src/bridge/shim.ts.
//

import Foundation
import Testing

@testable import Astrid

struct WebBridgeShimTests {
    @Test
    func shimExposesTheReceiveAndBridgeGlobals() {
        #expect(WebBridgeShim.source.contains("window.__astridReceive"))
        #expect(WebBridgeShim.source.contains("window.astridBridge"))
        #expect(WebBridgeShim.source.contains("send:"))
        #expect(WebBridgeShim.source.contains("on:"))
        #expect(WebBridgeShim.source.contains("window.webkit.messageHandlers.astrid.postMessage"))
        #expect(WebBridgeShim.source.contains("__astridPayload"))
        #expect(WebBridgeShim.source.contains("nativeEvent"))
    }

    @Test
    func shimUsesTheSingleMessageHandlerName() {
        #expect(WebBridgeShim.messageHandlerName == "astrid")
    }
}
