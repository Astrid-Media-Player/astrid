import { useEffect, useRef, type RefObject } from "react";
import { isBehindDialog } from "../utils/focus";

/** Lets Escape cancel the attempt a screen is waiting for. It listens on the
 * window, because clicking a button leaves nothing in the screen focused. */
export function useEscapeToCancel(
  scope: RefObject<HTMLElement>,
  active: boolean,
  cancel: () => void,
): void {
  const latest = useRef(cancel);
  latest.current = cancel;
  useEffect(() => {
    if (!active) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape" || !scope.current || isBehindDialog(scope.current)) return;
      event.preventDefault();
      event.stopPropagation();
      latest.current();
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [scope, active]);
}
