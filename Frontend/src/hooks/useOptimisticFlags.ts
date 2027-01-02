import { useCallback, useRef, useState } from "react";

/**
 * Flags that show a choice at once and save it behind the scenes, such as a
 * watchlist button. One write runs per flag at a time. A choice made meanwhile
 * is sent once that write is done, so the last one always wins.
 *
 * `write` answers with the value the server confirmed, or undefined when it
 * failed and has said so. The flag then goes back to what the page holds.
 */
export function useOptimisticFlags() {
  const wanted = useRef(new Map<string, boolean>());
  const [flags, setFlags] = useState<Record<string, boolean>>({});

  /** Resolves with the last confirmed value, or undefined when none was, or
   * when a running write took this choice over. */
  const setFlag = useCallback(
    async (
      key: string,
      value: boolean,
      write: (value: boolean) => Promise<boolean | undefined>,
    ): Promise<boolean | undefined> => {
      const isRunning = wanted.current.has(key);
      wanted.current.set(key, value);
      setFlags((current) => ({ ...current, [key]: value }));
      if (isRunning) return undefined;
      let confirmed: boolean | undefined;
      try {
        for (;;) {
          const sent = wanted.current.get(key)!;
          confirmed = (await write(sent)) ?? confirmed;
          const latest = wanted.current.get(key);
          if (latest === sent || latest === confirmed) return confirmed;
        }
      } finally {
        wanted.current.delete(key);
        setFlags(({ [key]: _, ...rest }) => rest);
      }
    },
    [],
  );

  return { flags, setFlag };
}
