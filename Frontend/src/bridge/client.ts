// The typed bridge client: the single way application code talks to native.
//
// React never touches the network and never drives playback directly; every
// read and every mutation goes through this client (ARCHITECTURE.md §3). The
// native side is the source of truth for session state and playback state.
import type { AstridBridge } from "./shim";
import type { BridgeError, BridgeEvent, CommandName, EventName } from "./types";

/** True when the value is a bridge error rejected by the native side. */
export function isBridgeError(value: unknown): value is BridgeError {
  if (typeof value !== "object" || value === null) {
    return false;
  }
  const candidate = value as { code?: unknown; message?: unknown };
  return typeof candidate.code === "string" && typeof candidate.message === "string";
}

/** Why an action failed, in the words native sent. A bridge error is a plain
 * object rather than an `Error`, so test for the message and not the class. */
export function errorMessage(error: unknown, fallback: string): string {
  if (typeof error === "object" && error !== null && "message" in error) {
    const { message } = error as { message: unknown };
    if (typeof message === "string" && message.trim()) return message;
  }
  return fallback;
}

/** The bridge the Swift host installed. Absent when the host is not present. */
export function getBridge(): AstridBridge | undefined {
  return window.astridBridge;
}

/** Whether the native host is present and reachable. */
export function isBridgeAvailable(): boolean {
  return typeof window.astridBridge !== "undefined";
}

export class BridgeClient {
  private readonly bridge: AstridBridge;

  constructor(bridge: AstridBridge) {
    this.bridge = bridge;
  }

  /**
   * Sends a command and resolves with the typed result. Rejects with a
   * `BridgeError` on `ok: false`.
   */
  async send<T = unknown>(command: CommandName, payload?: unknown): Promise<T> {
    return (await this.bridge.send(command, payload)) as T;
  }

  /**
   * Subscribes to an event. Returns an unsubscribe function.
   */
  on<T = unknown>(event: EventName, handler: (payload: T) => void): () => void {
    return this.bridge.on(event, (payload) => handler(payload as T));
  }

  /**
   * Waits for the next occurrence of an event, resolving with its payload.
   */
  once<T = unknown>(event: EventName): Promise<T> {
    return new Promise<T>((resolve) => {
      const unsubscribe = this.on<T>(event, (payload) => {
        unsubscribe();
        resolve(payload);
      });
    });
  }

  /** Answers with the next event whose payload matches `matches`, or `fallback`. */
  async waitFor<T = unknown>(event: EventName, matches: (payload: T) => boolean): Promise<T> {
    return new Promise<T>((resolve) => {
      const unsubscribe = this.on<T>(event, (payload) => {
        if (matches(payload)) {
          unsubscribe();
          resolve(payload);
        }
      });
    });
  }
}

/** A convenience guard: narrows a `BridgeEvent` from an unknown payload. */
export function isBridgeEvent(value: unknown): value is BridgeEvent {
  if (typeof value !== "object" || value === null) {
    return false;
  }
  const candidate = value as { event?: unknown };
  return typeof candidate.event === "string";
}
