import { useRef, useState } from "react";
import { useBridge } from "../app/BridgeContext";
import { Commands, Events, type ConnectionRetryResult } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";

/** Feedback for a manual check. Only the monitor changes availability. */
export function useConnectionCheck(
  command: typeof Commands.connectionCheck | typeof Commands.connectionRetry,
) {
  const bridge = useBridge();
  const pending = useRef(false);
  const [status, setStatus] = useState<"idle" | "checking" | "retrying" | "success" | "failed">(
    "idle",
  );
  useBridgeEvent(Events.connectionInterrupted, () =>
    setStatus((previous) => (previous === "success" ? "idle" : previous)),
  );
  useBridgeEvent(Events.connectionRestored, () =>
    setStatus((previous) => (previous === "failed" ? "idle" : previous)),
  );

  const checkConnection = async () => {
    if (pending.current) return;
    pending.current = true;
    setStatus(status === "failed" ? "retrying" : "checking");
    try {
      const { connected } = await bridge.send<Pick<ConnectionRetryResult, "connected">>(
        command,
        {},
      );
      setStatus(connected ? "success" : "failed");
    } catch {
      setStatus("failed");
    } finally {
      pending.current = false;
    }
  };
  return { status, checking: status === "checking" || status === "retrying", checkConnection };
}
