import { Button } from "./Button";
import { Tooltip } from "./Tooltip";
import { useCallback, useEffect, useState } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";
import { Icon, type IconName } from "./Icon";
import { t } from "../../i18n";

export type ToastTone = "neutral" | "success" | "warning" | "error";

export interface ToastProps {
  message: string;
  tone?: ToastTone;
  icon?: IconName;
  actionLabel?: string;
  onAction?: () => void;
  /** Auto-dismiss after this many milliseconds; omit to keep until dismissed. */
  dismissAfter?: number;
  onDismiss?: () => void;
}

const TONE_ICON: Record<ToastTone, IconName> = {
  neutral: "info",
  success: "checkCircle",
  warning: "warning",
  error: "warningCircle",
};

/**
 * A transient notice. Auto-dismisses when `dismissAfter` is set; the native
 * side drives its content (playback notices, connection notices) through state.
 */
/** How long the slide-down exit animation runs before `onDismiss` fires. */
const LEAVE_MS = 200;

export function Toast({
  message,
  tone = "neutral",
  icon,
  actionLabel,
  onAction,
  dismissAfter,
  onDismiss,
}: ToastProps) {
  const [leaving, setLeaving] = useState(false);
  const leave = useCallback(() => {
    if (!onDismiss) return;
    setLeaving(true);
  }, [onDismiss]);

  // Once leaving, hand the dismissal to the parent after the exit animation.
  useEffect(() => {
    if (!leaving) return;
    const timer = window.setTimeout(() => onDismiss?.(), LEAVE_MS);
    return () => window.clearTimeout(timer);
  }, [leaving, onDismiss]);

  useEffect(() => {
    if (!dismissAfter || !onDismiss) {
      return;
    }
    const timer = window.setTimeout(leave, dismissAfter);
    return () => window.clearTimeout(timer);
  }, [dismissAfter, onDismiss, leave]);

  return (
    <div
      className="astrid-toast"
      role={tone === "error" ? "alert" : "status"}
      data-tone={tone}
      data-leaving={leaving || undefined}
    >
      <span className="astrid-toast__icon" aria-hidden="true">
        <Icon name={icon ?? TONE_ICON[tone]} size={17} />
      </span>
      <span className="astrid-toast__message">{message}</span>
      {actionLabel && onAction ? (
        <Button
          className="astrid-toast__action"
          size="sm"
          onClick={() => {
            onAction();
            leave();
          }}
        >
          {actionLabel}
        </Button>
      ) : null}
      {onDismiss ? (
        <Tooltip label={t("Dismiss")}>
          <button
            type="button"
            className="astrid-toast__close"
            aria-label={t("Dismiss")}
            onClick={leave}
          >
            <Icon name="close" size={12} />
          </button>
        </Tooltip>
      ) : null}
    </div>
  );
}

export interface ToastRegionProps {
  children?: ReactNode;
}

/** Anchors toasts to the bottom edge of the window, stacked.
 *
 * Rendered in a portal on `document.body`: the page transition wrapper keeps
 * a `transform` after its enter animation (fill-mode `both`), which would make
 * it the containing block for a `position: fixed` child — anchoring the toast
 * to the content instead of the window, so on a page with little content the
 * toast floated high above the bottom edge. */
export function ToastRegion({ children }: ToastRegionProps) {
  const region = (
    <div className="astrid-toast-region" role="region" aria-label={t("Notices")}>
      {children}
    </div>
  );
  if (typeof document === "undefined" || !document.body) return region;
  return createPortal(region, document.body);
}
