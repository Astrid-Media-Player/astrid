import { useLayoutEffect, useRef, useState } from "react";
import { useBridge } from "../app/BridgeContext";
import { Commands, Events, type ConnectionRetryResult } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";

/** Feedback for a manual check. Only the monitor changes availability. */
export function useConnectionCheck(
  command: typeof Commands.connectionCheck | typeof Commands.connectionRetry,
  active = true,
) {
  const bridge = useBridge();
  const pending = useRef<{ superseded: boolean } | null>(null);
  const [checking, setChecking] = useState(false);
  const [status, setStatus] = useState<"idle" | "success" | "failed">("idle");

  function resetAttempt() {
    pending.current = null;
    setChecking(false);
    setStatus("idle");
  }

  useLayoutEffect(() => {
    if (!active) resetAttempt();
  }, [active]);

  function availabilityChanged(connected: boolean) {
    if (command === Commands.connectionRetry) {
      // A native restoration ends this attempt, even when a new interruption
      // follows it before React has rendered the connected state.
      if (connected) resetAttempt();
      return;
    }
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
    if (!active || pending.current) return;
    const request = { superseded: false };
    pending.current = request;
    setChecking(true);
    const connected = await bridge
      .send<Pick<ConnectionRetryResult, "connected">>(command, {})
      .then(({ connected }) => connected)
      .catch(() => false);
    if (pending.current !== request) return;
    if (!request.superseded) setStatus(connected ? "success" : "failed");
    pending.current = null;
    setChecking(false);
  };
  return { status, checking, checkConnection };
}
