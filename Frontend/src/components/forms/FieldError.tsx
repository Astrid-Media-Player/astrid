import { useEffect, useState } from "react";
import { Icon } from "../common/Icon";

/** How long a cleared message takes to fold away. Matches the transition on
 * `.astrid-field-error` in base.css. */
const CLEAR_MS = 160;

/** The attributes that mark a control as refused and tie it to the
 * `FieldError` with the same id. */
export function invalidProps(errorID: string, error: string | undefined) {
  return error ? { "aria-invalid": true as const, "aria-describedby": errorID } : {};
}

/** The message directly beneath a field that needs correcting. It is announced
 * when it appears, and folds away once the field is being corrected. */
export function FieldError({ id, message }: { id: string; message?: string }) {
  // The last message, kept while it folds away.
  const [shown, setShown] = useState(message);
  if (message && message !== shown) setShown(message);
  useEffect(() => {
    if (message || !shown) return;
    const timer = window.setTimeout(() => setShown(undefined), CLEAR_MS);
    return () => window.clearTimeout(timer);
  }, [message, shown]);

  const text = message ?? shown;
  if (!text) return null;
  return (
    <div
      id={id}
      className="astrid-field-error"
      data-clearing={!message || undefined}
      role={message ? "alert" : undefined}
      aria-hidden={message ? undefined : true}
    >
      <div className="astrid-field-error__body">
        <Icon name="warningCircle" size={14} />
        <span>{text}</span>
      </div>
    </div>
  );
}
