// One shared macOS-style confirmation dialog: a circular icon centred at the
// top, a title, an optional short message, and two full-width buttons side by
// side — Cancel on the left, the confirmed action (destructive styling when it
// is) on the right. Used for Sign out and any other destructive confirmation.
import { useCallback, useEffect, useId, useRef } from "react";
import { createPortal } from "react-dom";
import { Button } from "./Button";
import { Icon, type IconName } from "./Icon";
import { isSearchableSelectTarget } from "../forms/selectNavigation";
import { useDialogTransition } from "../../hooks/useDialogTransition";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { t } from "../../i18n";

export interface ConfirmDialogProps {
  title: string;
  /** Optional body line under the title. */
  message?: string;
  /** The glyph in the centred icon badge. */
  icon?: IconName;
  /** Destructive actions style the confirm button red. */
  destructive?: boolean;
  /** Label on the leading (Cancel) button; defaults to "Cancel". */
  cancelLabel?: string;
  /** Label on the trailing (confirm) button. */
  confirmLabel: string;
  onCancel: () => void;
  onConfirm: () => void;
  /** While the confirmed action is running, both buttons disable. */
  busy?: boolean;
}

export function ConfirmDialog({
  title,
  message,
  icon = "warning",
  destructive = false,
  cancelLabel,
  confirmLabel,
  onCancel,
  onConfirm,
  busy = false,
}: ConfirmDialogProps) {
  const { closing, requestClose: leave, transition } = useDialogTransition();
  const dialogRef = useRef<HTMLDivElement>(null);
  const messageID = useId();
  useFocusTrap(dialogRef);

  /** Plays the exit transition, then runs `action` (the caller closes the dialog). */
  const requestClose = useCallback(
    (action: () => void) => {
      if (!busy && !closing) leave(action);
    },
    [busy, closing, leave],
  );

  useEffect(() => {
    if (busy) return;
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape") {
        event.stopPropagation();
        requestClose(onCancel);
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onCancel, requestClose]);

  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      {...transition}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) requestClose(onCancel);
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog astrid-confirm"
        role="alertdialog"
        aria-modal="true"
        aria-label={title}
        aria-describedby={message ? messageID : undefined}
      >
        <span
          className="astrid-confirm__icon"
          data-destructive={destructive || undefined}
          aria-hidden="true"
        >
          <Icon name={icon} size={24} />
        </span>
        <h2 className="astrid-confirm__title">{title}</h2>
        {message ? (
          <p id={messageID} className="astrid-confirm__message">
            {message}
          </p>
        ) : null}
        <div className="astrid-confirm__actions">
          <Button
            type="button"
            className="astrid-confirm__button"
            onClick={() => requestClose(onCancel)}
            disabled={busy}
            autoFocus
          >
            {cancelLabel ?? t("Cancel")}
          </Button>
          <Button
            type="button"
            className="astrid-confirm__button"
            variant={destructive ? "destructive" : "primary"}
            onClick={() => requestClose(onConfirm)}
            disabled={busy}
          >
            {confirmLabel}
          </Button>
        </div>
      </div>
    </div>,
    document.body,
  );
}
