// The bridge shim contract.
//
// In the running app the shim is installed by Swift as a WKUserScript at
// document start (see Astrid/Web/WebBridgeShim.swift), exposing
// `window.astridBridge` and `window.__astridReceive`. This module declares the
// exact shape TypeScript sees and provides a reference implementation that
// mirrors the Swift-injected script, used by the unit tests to exercise the
// client without a WKWebView.
import type { BridgeReceiveMessage, BridgeRequest } from "./types";

export type BridgeEventHandler = (payload: unknown) => void;
export type Unsubscribe = () => void;

/** The object Swift installs at `window.astridBridge`. */
export interface AstridBridge {
  /**
   * Sends a command and resolves with the native result, or rejects with a
   * `BridgeError` when the native side answers `ok: false` or the message
   * cannot be delivered.
   */
  send(command: string, payload?: unknown): Promise<unknown>;
  /**
   * Subscribes to an event. Returns an unsubscribe function.
   */
  on(event: string, handler: BridgeEventHandler): Unsubscribe;
}

/** The function Swift installs at `window.__astridReceive`. */
export type ReceiveFunction = (message: BridgeReceiveMessage) => void;

/** Delivers a request envelope to the native message handler. */
export type PostFunction = (request: BridgeRequest) => void;

/** True for payloads that can safely cross the JSON bridge. */
function isJSONPayload(payload: unknown): boolean {
  if (payload === undefined || payload === null) {
    return false;
  }
  if (typeof payload !== "object") {
    return false;
  }
  // A React SyntheticEvent carries the native event as `nativeEvent` and is
  // not JSON-serialisable. A DOM Event is likewise never command data.
  const candidate = payload as Record<string, unknown>;
  const isDOMEvent =
    typeof globalThis.Event !== "undefined" && payload instanceof globalThis.Event;
  if ("nativeEvent" in candidate || isDOMEvent) {
    return false;
  }
  try {
    const text = JSON.stringify(payload);
    if (typeof text !== "string") {
      return false;
    }
    const parsed: unknown = JSON.parse(text);
    return typeof parsed === "object" && parsed !== null && !Array.isArray(parsed);
  } catch {
    return false;
  }
}

/**
 * A reference implementation of the shim, byte-for-byte equivalent in behaviour
 * to the Swift-injected script. `post` stands in for
 * `window.webkit.messageHandlers.astrid.postMessage`.
 */
export function createShim(post: PostFunction): {
  receive: ReceiveFunction;
  bridge: AstridBridge;
} {
  const pending = new Map<
    string,
    { resolve: (value: unknown) => void; reject: (error: unknown) => void }
  >();
  const listeners = new Map<string, Set<BridgeEventHandler>>();
  let seq = 0;

  const receive: ReceiveFunction = (message) => {
    if ("event" in message) {
      const handlers = listeners.get(message.event);
      if (handlers) {
        for (const handler of [...handlers]) {
          handler(message.payload);
        }
      }
      return;
    }
    const entry = pending.get(message.id);
    if (!entry) {
      return;
    }
    pending.delete(message.id);
    if (message.ok) {
      entry.resolve(message.result);
    } else {
      entry.reject(message.error);
    }
  };

  const bridge: AstridBridge = {
    send(command, payload) {
      return new Promise((resolve, reject) => {
        seq += 1;
        const id = `r${seq}-${Date.now().toString(36)}`;
        pending.set(id, { resolve, reject });
        // React event objects (for example handlers passed straight to
        // `onClick={command}`) are not JSON payloads and would otherwise be
        // rejected by native validation. Forward only plain JSON values.
        const forwarded = isJSONPayload(payload) ? payload : {};
        try {
          post({ id, command, payload: forwarded });
        } catch (error) {
          pending.delete(id);
          reject(error);
        }
      });
    },
    on(event, handler) {
      let handlers = listeners.get(event);
      if (!handlers) {
        handlers = new Set();
        listeners.set(event, handlers);
      }
      handlers.add(handler);
      return () => {
        handlers.delete(handler);
      };
    },
  };

  return { receive, bridge };
}

declare global {
  interface Window {
    /** Installed by Swift at document start. */
    astridBridge?: AstridBridge;
    /** Installed by Swift at document start. */
    __astridReceive?: ReceiveFunction;
  }
}
