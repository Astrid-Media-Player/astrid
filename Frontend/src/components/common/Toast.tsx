import { Button } from "./Button";
import { Tooltip } from "./Tooltip";
import { useEffect, useState, useSyncExternalStore } from "react";
import { createPortal } from "react-dom";
import { Icon, type IconName } from "./Icon";
import { t } from "../../i18n";
import {
  currentToasts,
  dismissToast,
  subscribeToToasts,
  type ToastEntry,
  type ToastTone,
} from "./toasts";

const TONE_ICON: Record<ToastTone, IconName> = {
  neutral: "info",
  success: "checkCircle",
  warning: "warning",
  error: "warningCircle",
};

/** Problems stay up longer: they carry a reason and something to do. */
const VISIBLE_MS: Record<ToastTone, number> = {
  neutral: 4000,
  success: 4000,
  warning: 7000,
  error: 7000,
};

/** How long the slide-down exit animation runs. */
const LEAVE_MS = 200;

/** One toast. It waits while the pointer or keyboard focus is on it. */
function Toast({ id, message, tone, icon, action }: ToastEntry) {
  const [leaving, setLeaving] = useState(false);
  const [hovered, setHovered] = useState(false);
  const [focused, setFocused] = useState(false);
  const held = hovered || focused;

  useEffect(() => {
    if (!leaving && held) return;
    const timer = window.setTimeout(
      () => (leaving ? dismissToast(id) : setLeaving(true)),
      leaving ? LEAVE_MS : VISIBLE_MS[tone],
    );
    return () => window.clearTimeout(timer);
  }, [id, tone, held, leaving]);

  return (
    <div
      className="astrid-toast"
      data-tone={tone}
      data-leaving={leaving || undefined}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      onFocus={() => setFocused(true)}
      onBlur={() => setFocused(false)}
    >
      <span className="astrid-toast__icon" aria-hidden="true">
        <Icon name={icon ?? TONE_ICON[tone]} size={17} />
      </span>
      <span className="astrid-toast__message">{message}</span>
      {action ? (
        <Button
          className="astrid-toast__action"
          size="sm"
          onClick={() => {
            setLeaving(true);
            action.onSelect();
          }}
        >
          {action.label}
        </Button>
      ) : null}
      <Tooltip label={t("Dismiss")}>
        <button
          type="button"
          className="astrid-toast__close"
          aria-label={t("Dismiss")}
          onClick={() => setLeaving(true)}
        >
          <Icon name="close" size={12} />
        </button>
      </Tooltip>
    </div>
  );
}

/** Draws every toast `showToast` raises, newest nearest the window's bottom
 * edge. Mounted once, at the root of the app.
 *
 * Rendered in a portal on `document.body`: the page transition wrapper keeps a
 * `transform` after its enter animation, which would make it the containing
 * block for a `position: fixed` child.
 *
 * The live regions stay mounted because VoiceOver only announces text added to
 * a region it already knows. They hold the message without the buttons. */
export function ToastHost() {
  const toasts = useSyncExternalStore(subscribeToToasts, currentToasts);
  const spoken = (urgent: boolean) =>
    toasts
      .filter((toast) => (toast.tone === "error") === urgent)
      .map((toast) => <p key={toast.id}>{toast.message}</p>);

  return createPortal(
    <>
      <div className="astrid-visually-hidden" role="status">
        {spoken(false)}
      </div>
      <div className="astrid-visually-hidden" role="alert">
        {spoken(true)}
      </div>
      {toasts.length > 0 ? (
        <div className="astrid-toast-region" role="region" aria-label={t("Notices")}>
          {toasts.map((toast) => (
            <Toast key={toast.id} {...toast} />
          ))}
        </div>
      ) : null}
    </>,
    document.body,
  );
}
