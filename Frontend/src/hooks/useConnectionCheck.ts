import { useRef, useState } from "react";
import { useBridge } from "../app/BridgeContext";
import { Commands, Events, type ConnectionRetryResult } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";

/** Feedback for a manual check. Only the monitor changes availability. */
export function useConnectionCheck(
  command: typeof Commands.connectionCheck | typeof Commands.connectionRetry,
) {
  const bridge = useBridge();
  const pending = useRef<{ superseded: boolean } | null>(null);
  const [checking, setChecking] = useState(false);
  const [status, setStatus] = useState<"idle" | "success" | "failed">("idle");

  function availabilityChanged(connected: boolean) {
    const confirmed = connected ? "success" : "failed";
    if (pending.current) {
      // An availability event carries newer information than the outstanding reply.
      pending.current.superseded = true;
      setStatus(confirmed);
      return;
    }
    setStatus((previous) => (previous === confirmed ? previous : "idle"));
  }
  useBridgeEvent(Events.connectionInterrupted, () => availabilityChanged(false));
  useBridgeEvent(Events.connectionRestored, () => availabilityChanged(true));

  const checkConnection = async () => {
    if (pending.current) return;
    const request = { superseded: false };
    pending.current = request;
    setChecking(true);
    const connected = await bridge
      .send<Pick<ConnectionRetryResult, "connected">>(command, {})
      .then(({ connected }) => connected)
      .catch(() => false);
    if (!request.superseded) setStatus(connected ? "success" : "failed");
    pending.current = null;
    setChecking(false);
  };
  return { status, checking, checkConnection };
}
