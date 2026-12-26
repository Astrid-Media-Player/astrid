//
//  WebBridgeShim.swift
//  Astrid
//
//  The JavaScript shim installed at document start, exposing `window.astridBridge`
//  and `window.__astridReceive`. Its behaviour matches the TypeScript reference
//  in Frontend/src/bridge/shim.ts.
//

import Foundation

enum WebBridgeShim {
    /// Installed by WKUserScript at document start. Idempotent: re-running it
    /// replaces the previous bridge rather than stacking listeners.
    static let source = """
    (function () {
      var __astridSeq = 0;
      var __astridPending = Object.create(null);
      var __astridListeners = new Map();

      function __astridNextId() {
        __astridSeq += 1;
        return "r" + __astridSeq + "-" + Date.now().toString(36);
      }

      window.__astridReceive = function (message) {
        if (!message || typeof message !== "object") { return; }
        if ("event" in message) {
          var handlers = __astridListeners.get(message.event);
          if (handlers) {
            // A one-shot listener can unsubscribe while this event is being delivered.
            for (const handler of [...handlers]) { handler(message.payload); }
          }
          return;
        }
        if ("id" in message) {
          var pending = __astridPending[message.id];
          if (!pending) { return; }
          delete __astridPending[message.id];
          if (message.ok) { pending.resolve(message.result); }
          else { pending.reject(message.error); }
        }
      };

      function __astridPayload(payload) {
        if (!payload || typeof payload !== "object" || "nativeEvent" in payload) { return {}; }
        if (typeof Event !== "undefined" && payload instanceof Event) { return {}; }
        try {
          var text = JSON.stringify(payload);
          if (typeof text !== "string") { return {}; }
          var parsed = JSON.parse(text);
          return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : {};
        } catch (error) {
          return {};
        }
      }

      // Suppress the native right-click menu across the hosted frontend; the
      // app will provide its own context menu. Capture phase so WebKit's own
      // default action is cancelled before any page handler runs.
      window.addEventListener("contextmenu", function (event) {
        event.preventDefault();
      }, true);

      window.astridBridge = {
        send: function (command, payload) {
          return new Promise(function (resolve, reject) {
            var id = __astridNextId();
            __astridPending[id] = { resolve: resolve, reject: reject };
            try {
              window.webkit.messageHandlers.astrid.postMessage({
                id: id,
                command: command,
                payload: __astridPayload(payload)
              });
            } catch (error) {
              delete __astridPending[id];
              reject(error);
            }
          });
        },
        on: function (event, handler) {
          if (!__astridListeners.has(event)) { __astridListeners.set(event, new Set()); }
          const handlers = __astridListeners.get(event);
          handlers.add(handler);
          return function () {
            handlers.delete(handler);
          };
        }
      };
    })();
    """

    /// The name of the single WKScriptMessageHandler the shim posts to.
    static let messageHandlerName = "astrid"
}
