import { Spinner } from "./Spinner";
import { Button } from "./Button";
import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from "react";
import { createPortal } from "react-dom";
import { Icon } from "./Icon";
import { noticeIcons } from "./Notice";
import { prefersReducedMotion } from "../../utils/reducedMotion";
import { t } from "../../i18n";
import { currentToasts, dismissToast, subscribeToToasts, type ToastEntry } from "./toasts";

const LEAVE_MS = 120;
/** `--motion`. */
const GLIDE = { duration: 200, easing: "cubic-bezier(0.22, 1, 0.36, 1)" };

/** One toast. It waits while the pointer or keyboard focus is on it. */
function Toast({ id, message, detail, tone, action, durationMS }: ToastEntry) {
  const [leaving, setLeaving] = useState(false);
  const [hovered, setHovered] = useState(false);
  const [focused, setFocused] = useState(false);
  const held = hovered || focused;

  useEffect(() => {
    if (!leaving && (held || durationMS === undefined)) return;
    const timer = window.setTimeout(
      () => (leaving ? dismissToast(id) : setLeaving(true)),
      leaving ? LEAVE_MS : durationMS,
    );
    return () => window.clearTimeout(timer);
  }, [id, durationMS, held, leaving]);

  return (
    <div
      className="astrid-toast"
      data-toast={id}
      data-tone={tone}
      data-leaving={leaving || undefined}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      onFocus={() => setFocused(true)}
      onBlur={() => setFocused(false)}
    >
      <span className="astrid-toast__icon" aria-hidden="true">
        {tone === "progress" ? <Spinner /> : <Icon name={noticeIcons[tone]} size={18} />}
      </span>
      <span className="astrid-toast__message">
        {message}
        {detail ? <small> {detail}</small> : null}
      </span>
      {action ? (
        <Button
          className="astrid-toast__action"
          disabled={leaving}
          size="sm"
          onClick={() => {
            // Retire the previous operation before a fast retry can fail again.
            dismissToast(id);
            action.onSelect();
          }}
        >
          {action.label}
        </Button>
      ) : null}
      <button
        type="button"
        className="astrid-toast__close"
        aria-label={t("Dismiss notification. {message}", { message })}
        onClick={() => setLeaving(true)}
      >
        <Icon name="close" size={15} />
      </button>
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
  // A notice that makes room for another, or closes a gap, glides there.
  const stack = useRef<HTMLDivElement>(null);
  const places = useRef(new Map<string, number>());
  useLayoutEffect(() => {
    const before = places.current;
    const now = new Map<string, number>();
    const region = stack.current?.parentElement?.getBoundingClientRect().top ?? 0;
    for (const toast of stack.current?.querySelectorAll<HTMLElement>("[data-toast]") ?? []) {
      const id = toast.dataset.toast!;
      const top = region + toast.offsetTop;
      const moved = (before.get(id) ?? top) - top;
      now.set(id, top);
      if (Math.abs(moved) < 1 || prefersReducedMotion()) continue;
      toast.animate?.([{ transform: `translateY(${moved}px)` }, { transform: "translateY(0)" }], {
        ...GLIDE,
        // On top of an entrance or a glide that is still running.
        composite: "add",
      });
    }
    places.current = now;
  }, [toasts]);
  const spoken = (urgent: boolean) =>
    toasts
      .filter((toast) => (toast.tone === "error") === urgent)
      .map((toast) => (
        <p key={toast.id}>
          {toast.message}
          {toast.detail ? ` ${toast.detail}` : ""}
        </p>
      ));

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
          <div className="astrid-toast-stack" ref={stack}>
            {toasts.map((toast) => (
              <Toast key={toast.id} {...toast} />
            ))}
          </div>
        </div>
      ) : null}
    </>,
    document.body,
  );
}
