import { createContext, useContext } from "react";
import type { ReactNode } from "react";
import { BridgeClient, getBridge } from "../bridge/client";
import { t } from "../i18n";

/** The bridge client shared by the whole app. */
export const BridgeContext = createContext<BridgeClient | null>(null);

export interface BridgeProviderProps {
  bridge: BridgeClient;
  children?: ReactNode;
}

export function BridgeProvider({ bridge, children }: BridgeProviderProps) {
  return <BridgeContext.Provider value={bridge}>{children}</BridgeContext.Provider>;
}

/**
 * The bridge client. A component outside a `BridgeProvider` gets a client
 * that rejects every command with a typed `internal_error` rather than
 * throwing during render: one misplaced hook must not blank the whole window.
 *
 * The fallback is one module-level instance: a fresh client on every render
 * would change identity each time and re-trigger effects that depend on it.
 */
let fallbackBridge: BridgeClient | null = null;

export function useBridge(): BridgeClient {
  const bridge = useContext(BridgeContext);
  if (bridge) {
    return bridge;
  }
  if (!fallbackBridge) {
    fallbackBridge = new BridgeClient({
      send: () =>
        Promise.reject({
          code: "internal_error",
          message: t("Astrid is still starting. Try again in a moment."),
        }),
      on: () => () => {},
    });
  }
  return fallbackBridge;
}

/**
 * Builds the app's bridge from `window.astridBridge`. Returns null when the
 * native host is absent, so the root can render the "bridge missing" state.
 */
export function resolveBridge(): BridgeClient | null {
  const bridge = getBridge();
  return bridge ? new BridgeClient(bridge) : null;
}
