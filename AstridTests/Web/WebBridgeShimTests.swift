//
//  WebBridgeShimTests.swift
//  AstridTests
//
//  Sanity checks that the injected shim exposes the documented global surface,
//  matching the TypeScript reference in Frontend/src/bridge/shim.ts.
//

import JavaScriptCore
import Testing

@testable import Astrid

struct WebBridgeShimTests {
    @Test
    func dispatchUsesTheListenersPresentAtTheStartOfEachEvent() throws {
        let context = try #require(JSContext())
        context.evaluateScript("var window = { addEventListener() {} };")
        context.evaluateScript(WebBridgeShim.source)
        try #require(context.exception == nil)
        let result = context.evaluateScript("""
        const seen = [];
        const on = window.astridBridge.on;
        const late = value => seen.push("late" + value);
        const off = on("app.snapshot", value => {
          seen.push("once" + value);
          off();
          on("app.snapshot", late);
        });
        const persistent = value => seen.push("persistent" + value);
        on("app.snapshot", persistent);
        on("app.snapshot", persistent);
        window.__astridReceive({event: "app.snapshot", payload: 1});
        window.__astridReceive({event: "app.snapshot", payload: 2});
        seen.join(",");
        """)
        try #require(context.exception == nil)
        #expect(result?.toString() == "once1,persistent1,persistent2,late2")
    }

    @Test
    func forwardsOnlyJSONObjectsToTheNativeHandler() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
        const posts = [];
        var window = {
          addEventListener() {},
          webkit: {messageHandlers: {astrid: {postMessage: request => posts.push(request)}}}
        };
        """)
        context.evaluateScript(WebBridgeShim.source)
        let result = context.evaluateScript("""
        const circular = {};
        circular.self = circular;
        for (const payload of [{id: "first"}, {nativeEvent: {}}, circular, null, []]) {
          window.astridBridge.send("app.ready", payload);
        }
        JSON.stringify(posts.map(request => request.payload));
        """)
        try #require(context.exception == nil)
        #expect(result?.toString() == #"[{"id":"first"},{},{},{},{}]"#)
    }

    @Test
    func shimUsesTheSingleMessageHandlerName() {
        #expect(WebBridgeShim.messageHandlerName == "astrid")
    }
}
