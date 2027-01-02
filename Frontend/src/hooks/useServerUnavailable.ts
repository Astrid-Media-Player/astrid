import { createContext, useEffect, useState } from "react";
import { Events } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";

/** Whether the page is inert because the server is unreachable. Menus render
 * into document.body, outside the inert subtree, and cards mark themselves. */
export const ServerActionsDisabled = createContext(false);

/** Tracks whether native reports the bound server unavailable. Starts from the
 * app snapshot's interruption state and follows the shared connection events,
 * so menus disabled while offline re-enable as soon as the connection returns. */
export function useServerUnavailable(snapshotUnavailable = false, session = 0): boolean {
  const [unavailable, setUnavailable] = useState(snapshotUnavailable);
  useEffect(() => {
    setUnavailable(snapshotUnavailable);
  }, [snapshotUnavailable, session]);
  useBridgeEvent(Events.connectionInterrupted, () => setUnavailable(true));
  useBridgeEvent(Events.connectionRestored, () => setUnavailable(false));
  return unavailable;
}
