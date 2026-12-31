import { Fragment, useEffect, useRef, useState, type ReactNode } from "react";
import { dialogCloseDuration, DialogPresentContext } from "../../hooks/useDialogTransition";

/**
 * Keeps a dialog mounted while it fades out. Wrap the conditional dialog, whose
 * parent may remove it at any time, such as after a save:
 *
 *   <DialogPresence>{editing ? <EditDialog … /> : null}</DialogPresence>
 *
 * The dialog reads its state through `useDialogTransition`.
 */
export function DialogPresence({ children }: { children: ReactNode }) {
  const present = Boolean(children);
  const last = useRef<ReactNode>(null);
  const wasPresent = useRef(present);
  // A dialog that opens again while the last one leaves starts afresh.
  const opening = useRef(0);
  const [, setGone] = useState(0);

  if (present) {
    if (!wasPresent.current) opening.current += 1;
    last.current = children;
  }
  wasPresent.current = present;

  useEffect(() => {
    if (present || !last.current) return;
    const timer = window.setTimeout(() => {
      last.current = null;
      setGone((count) => count + 1);
    }, dialogCloseDuration());
    return () => window.clearTimeout(timer);
  }, [present]);

  return (
    <DialogPresentContext.Provider value={present}>
      <Fragment key={opening.current}>{last.current}</Fragment>
    </DialogPresentContext.Provider>
  );
}
