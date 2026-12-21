//
//  WebBridge.swift
//  Astrid
//
//  The native side of the bridge: decodes and validates every incoming command,
//  dispatches to the session controller, and answers through
//  `window.__astridReceive`. No dynamic method lookup, no arbitrary JS
//  evaluation of native objects — commands are validated by shape and field
//  before anything is dispatched.
//

import AppKit
import Foundation
import WebKit

@MainActor
final class WebBridge: NSObject, WKScriptMessageHandler {
    private weak var webView: WKWebView?
    private let openExternal: (URL) -> Void
    /// The session coordinator that answers feature and playback commands. Weak:
    /// the controller is owned by the host view, which outlives the bridge.
    weak var session: WebSessionController?
    /// Whether `app.ready` has arrived. State changes are only pushed after the
    /// frontend has subscribed, so nothing is lost or emitted too early.
    private var hasHandshaken = false

    init(openExternal: @escaping (URL) -> Void = { url in _ = NSWorkspace.shared.open(url) }) {
        self.openExternal = openExternal
    }

    /// Registers this bridge as the "astrid" message handler.
    func install(on webView: WKWebView) {
        self.webView = webView
        session?.webRuntimeStatus.nativeBridge = .installed
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(fullScreenChanged(_:)), name: name, object: nil)
        }
        webView.configuration.userContentController.add(self, name: WebBridgeShim.messageHandlerName)
    }

    @objc private func fullScreenChanged(_ notification: Notification) {
        guard let window = webView?.window, notification.object as? NSWindow === window else { return }
        emit(event: WebBridgeEvents.fullScreenChanged, payload: .bool(window.styleMask.contains(.fullScreen)))
    }

    /// Removes the handler so a deallocated bridge is never called again.
    func teardown(on webView: WKWebView) {
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: WebBridgeShim.messageHandlerName)
        NotificationCenter.default.removeObserver(self)
        self.webView = nil
        session?.webRuntimeStatus.nativeBridge = .unavailable
    }

    /// Emits an event to the frontend. Called by the session controller when
    /// native state changes.
    func emit(event: String, payload: WebJSON?) {
        guard hasHandshaken else { return }
        evaluate(encoded: WebBridgeEvent(event: event, payload: payload))
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        let echoID = WebBridge.extractID(from: message.body)
        do {
            let request = try WebBridgeDecoder.decode(message.body)
            route(request)
        } catch let error as WebBridgeError {
            respond(.failure(id: echoID, error: error))
        } catch {
            respond(.failure(id: echoID, error: WebBridgeError(.internalError, "unexpected decode failure")))
        }
    }

    /// Best-effort id extraction for echoing errors when the envelope is
    /// malformed enough that the full decode fails.
    private static func extractID(from body: Any) -> String {
        guard let json = try? WebBridgeDecoder.parseJSON(body) else { return "" }
        return json.objectValue?["id"]?.stringValue ?? ""
    }

    // MARK: - Routing

    private func currentSnapshot() -> WebAppStateSnapshot {
        session?.currentSnapshot() ?? .connection
    }

    private func route(_ request: WebBridgeRequest) {
        switch request.command {
        case WebBridgeCommands.ready:
            do {
                _ = try WebBridgeRequest.validatedPayload(request, allowedFields: [])
                hasHandshaken = true
                session?.webRuntimeStatus.nativeBridge = .operational
                respond(.success(id: request.id))
                emit(event: WebBridgeEvents.snapshot, payload: try? WebJSON.encode(currentSnapshot()))
            } catch let error as WebBridgeError {
                respond(.failure(id: request.id, error: error))
            } catch {
                respond(.failure(id: request.id, error: WebBridgeError(.internalError, "unexpected error")))
            }

        case WebBridgeCommands.getState:
            do {
                _ = try WebBridgeRequest.validatedPayload(request, allowedFields: [])
                respond(.success(id: request.id, result: try? WebJSON.encode(currentSnapshot())))
            } catch let error as WebBridgeError {
                respond(.failure(id: request.id, error: error))
            } catch {
                respond(.failure(id: request.id, error: WebBridgeError(.internalError, "unexpected error")))
            }

        case WebBridgeCommands.getFullScreen, WebBridgeCommands.toggleFullScreen:
            do {
                _ = try WebBridgeRequest.validatedPayload(request, allowedFields: [])
                guard let window = webView?.window else {
                    throw WebBridgeError(.internalError, "window unavailable")
                }
                if request.command == WebBridgeCommands.toggleFullScreen {
                    window.toggleFullScreen(nil)
                    respond(.success(id: request.id))
                } else {
                    respond(.success(id: request.id, result: .bool(window.styleMask.contains(.fullScreen))))
                }
            } catch let error as WebBridgeError {
                respond(.failure(id: request.id, error: error))
            } catch {
                respond(.failure(id: request.id, error: WebBridgeError(.internalError, "unexpected error")))
            }

        case WebBridgeCommands.openExternal:
            routeOpenExternal(request)

        default:
            Task { await routeSession(request) }
        }
    }

    private func routeSession(_ request: WebBridgeRequest) async {
        do {
            let result = try await session?.handle(
                command: request.command, payload: request.payload?.objectValue)
            respond(.success(id: request.id, result: result))
        } catch let error as WebBridgeError {
            respond(.failure(id: request.id, error: error))
        } catch {
            respond(.failure(id: request.id, error: WebBridgeError(.internalError, "unexpected error")))
        }
    }

    private func routeOpenExternal(_ request: WebBridgeRequest) {
        do {
            let payload = try WebBridgeRequest.validatedPayload(request, allowedFields: ["url"])
            guard let urlString = payload["url"]?.stringValue,
                  let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                throw WebBridgeError(.invalidURL, "\"url\" must be an http(s) URL")
            }
            openExternal(url)
            respond(.success(id: request.id))
        } catch let error as WebBridgeError {
            respond(.failure(id: request.id, error: error))
        } catch {
            respond(.failure(id: request.id, error: WebBridgeError(.internalError, "unexpected error")))
        }
    }

    // MARK: - Emitting

    private func respond(_ response: WebBridgeResponse) {
        evaluate(encoded: response)
    }

    private func evaluate<T: Encodable>(encoded value: T) {
        guard let webView else { return }
        guard let data = try? JSONEncoder().encode(value),
              let json = String(data: data, encoding: .utf8) else { return }
        // U+2028/U+2029 are valid JSON but historically line terminators in JS;
        // escape them so the payload can never break the receive call.
        let safe = json
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        webView.evaluateJavaScript("window.__astridReceive && window.__astridReceive(\(safe));", completionHandler: nil)
    }
}

extension WebBridgeRequest {
    /// Validates that a payload is present, is an object, and contains only the
    /// allowed fields, returning the object. Unknown fields are refused.
    static func validatedPayload(
        _ request: WebBridgeRequest,
        allowedFields: Set<String>
    ) throws -> [String: WebJSON] {
        try WebSessionController.validateObject(request.payload?.objectValue, allowed: allowedFields)
    }
}
