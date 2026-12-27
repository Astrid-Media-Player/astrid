import { useEffect, useRef } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../forms/selectNavigation";
import { useDialogTransition } from "../../hooks/useDialogTransition";
import { useFocusTrap } from "../../hooks/useFocusTrap";

/** The frame form dialogs share: a backdrop that fades in,
 * focus kept inside, and Escape or a click outside to cancel. */
export function DialogFrame({
  className,
  titleID,
  busy,
  onCancel,
  children,
}: {
  className: string;
  titleID: string;
  busy: boolean;
  onCancel: () => void;
  children: ReactNode;
}) {
  const { closing, transition } = useDialogTransition();
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape" && !busy && !closing) {
        event.stopPropagation();
        onCancel();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, closing, onCancel]);

  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      {...transition}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !busy) onCancel();
      }}
    >
      <div
        ref={dialogRef}
        className={`astrid-dialog ${className}`}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleID}
      >
        {children}
      </div>
    </div>,
    document.body,
  );
}
