import { createContext, useCallback, useContext, useEffect, useRef, useState } from "react";
import { prefersReducedMotion } from "../utils/reducedMotion";

/** How long a dialog or sheet takes to leave. Matches the `[data-closing]`
 * transitions of `.astrid-dialog` and `.astrid-settings` in screens.css. */
export const DIALOG_CLOSE_MS = 150;
export const dialogCloseDuration = () => (prefersReducedMotion() ? 120 : DIALOG_CLOSE_MS);

/** False while `DialogPresence` keeps a dismissed dialog mounted to fade out. */
export const DialogPresentContext = createContext(true);

/**
 * The shared way in and out of a dialog or sheet. It mounts hidden and opens on
 * the next frame. It closes when `requestClose` runs, or when the
 * `DialogPresence` around it loses its child.
 *
 * Spread `transition` on the backdrop. Ignore input while `closing`.
 */
export function useDialogTransition() {
  const present = useContext(DialogPresentContext);
  const [open, setOpen] = useState(false);
  const [leaving, setLeaving] = useState(false);
  const timer = useRef<number | undefined>(undefined);

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => {
      window.cancelAnimationFrame(frame);
      window.clearTimeout(timer.current);
      timer.current = undefined;
    };
  }, []);

  /** Plays the way out, then runs `action`, which unmounts the dialog. */
  const requestClose = useCallback((action: () => void) => {
    if (timer.current !== undefined) return;
    setLeaving(true);
    timer.current = window.setTimeout(action, dialogCloseDuration());
  }, []);

  const closing = leaving || !present;
  return {
    closing,
    requestClose,
    transition: {
      "data-open": open && !closing ? true : undefined,
      "data-closing": closing || undefined,
      // React 18 has no `inert` prop type, so it goes through as an attribute.
      ...(closing ? { inert: "" } : {}),
    },
  };
}
