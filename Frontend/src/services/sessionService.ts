import type { BridgeClient } from "../bridge/client";
import { Commands, Events } from "../bridge/types";
import type { AppStateSnapshot } from "../bridge/types";

/**
 * Typed access to the app's lifecycle and session state over the bridge.
 * Screens never call the raw client for these; they use this service, which
 * mirrors the native session model (SavedServer → SignInModel → ProfilePicker →
 * HomeModel).
 */
export class SessionService {
  private readonly bridge: BridgeClient;

  constructor(bridge: BridgeClient) {
    this.bridge = bridge;
  }

  /** Signals the app is mounted; native replies and emits `app.snapshot`. */
  async ready(): Promise<void> {
    await this.bridge.send<void>(Commands.ready, {});
  }

  /** Pulls the current snapshot on demand. */
  async getState(): Promise<AppStateSnapshot> {
    return this.bridge.send<AppStateSnapshot>(Commands.getState, {});
  }

  /** A fresh snapshot after `ready` or replacement of the native server session. */
  onSnapshot(handler: (snapshot: AppStateSnapshot) => void): () => void {
    return this.bridge.on<AppStateSnapshot>(Events.snapshot, handler);
  }

  /** Session state changes (connect, sign-in, profile, sign-out). */
  onStateChanged(handler: (snapshot: AppStateSnapshot) => void): () => void {
    return this.bridge.on<AppStateSnapshot>(Events.stateChanged, handler);
  }

  /** Opens a URL in the default browser, via the native side. */
  async openExternal(url: string): Promise<void> {
    await this.bridge.send<void>(Commands.openExternal, { url });
  }
}
