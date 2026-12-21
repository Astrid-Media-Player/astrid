import { useCallback, useState } from "react";
import type { CommandName } from "../bridge/types";
import { isBridgeError } from "../bridge/client";
import { useBridge } from "../app/BridgeContext";

export interface CommandState<T> {
  /** The last result, if any. */
  data: T | undefined;
  /** The last error, if any. */
  error: { code: string; message: string } | undefined;
  loading: boolean;
}

/**
 * Sends a bridge command, tracking loading/error/result. Used by screens that
 * issue one-shot reads and mutations through the bridge.
 */
export function useBridgeCommand<T = unknown>(command: CommandName) {
  const bridge = useBridge();
  const [state, setState] = useState<CommandState<T>>({ data: undefined, error: undefined, loading: false });

  const run = useCallback(
    async (payload?: unknown): Promise<T | undefined> => {
      setState((previous) => ({ ...previous, loading: true, error: undefined }));
      try {
        const result = await bridge.send<T>(command, payload);
        setState({ data: result, error: undefined, loading: false });
        return result;
      } catch (error) {
        const normalized = isBridgeError(error)
          ? error
          : { code: "internal_error", message: String(error) };
        setState({ data: undefined, error: normalized, loading: false });
        return undefined;
      }
    },
    [bridge, command],
  );

  return { ...state, run };
}
