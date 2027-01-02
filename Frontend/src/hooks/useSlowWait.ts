import { useEffect, useState } from "react";

/** When a wait is long enough to show. Matches `--spinner-delay`. */
export const SLOW_WAIT_MS = 200;

/** True once `pending` has lasted long enough to be worth acting on, so that a
 * quick answer never flashes a control such as Cancel. */
export function useSlowWait(pending: boolean): boolean {
  const [slow, setSlow] = useState(false);
  useEffect(() => {
    if (!pending) return;
    const timer = window.setTimeout(() => setSlow(true), SLOW_WAIT_MS);
    return () => {
      window.clearTimeout(timer);
      setSlow(false);
    };
  }, [pending]);
  return pending && slow;
}
