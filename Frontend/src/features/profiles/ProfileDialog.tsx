import { useEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useFocusTrap } from "../../hooks/useFocusTrap";

/** The frame the profile picker's dialogs share: a backdrop that fades in,
 * focus kept inside, and Escape or a click outside to cancel. */
export function ProfileDialog({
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
  const [open, setOpen] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);

  // Mount hidden, then open on the next frame so the backdrop fades in and the
  // dialog settles with a small scale.
  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape" && !busy) {
        event.stopPropagation();
        onCancel();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onCancel]);

  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      data-open={open || undefined}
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
