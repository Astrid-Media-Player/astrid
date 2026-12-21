import { useEffect, useRef } from "react";
import type { EventName } from "../bridge/types";
import { useBridge } from "../app/BridgeContext";

/**
 * Subscribes to a bridge event for the component's lifetime. The latest
 * `handler` is always called (no stale closure), because it is stored in a ref.
 */
export function useBridgeEvent<T = unknown>(
  event: EventName,
  handler: (payload: T) => void,
): void {
  const bridge = useBridge();
  const handlerRef = useRef(handler);
  handlerRef.current = handler;

  useEffect(() => {
    return bridge.on<T>(event, (payload) => handlerRef.current(payload));
  }, [bridge, event]);
}
