import { useEffect, useState } from "react";
import { Events } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";

/** Tracks whether native reports the bound server unavailable. Starts from the
 * app snapshot's interruption state and follows the shared connection events,
 * so menus disabled while offline re-enable as soon as the connection returns. */
export function useServerUnavailable(snapshotUnavailable = false): boolean {
  const [unavailable, setUnavailable] = useState(snapshotUnavailable);
  useEffect(() => {
    setUnavailable(snapshotUnavailable);
  }, [snapshotUnavailable]);
  useBridgeEvent(Events.connectionInterrupted, () => setUnavailable(true));
  useBridgeEvent(Events.connectionRestored, () => setUnavailable(false));
  return unavailable;
}
