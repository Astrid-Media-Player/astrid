import { useEffect, useRef, type RefObject } from "react";

/**
 * What every popover and menu under a button shares: a press outside or Escape
 * closes it, focus moves into it when it opens, and Escape hands focus back to
 * the button. Give the popover element `tabIndex={-1}`.
 */
export function usePopover({
  open,
  onClose,
  trigger,
  popover,
}: {
  open: boolean;
  onClose: () => void;
  /** The button, or the element around it. A press on it is left to toggle. */
  trigger: RefObject<HTMLElement | null>;
  popover: RefObject<HTMLElement | null>;
}): void {
  const close = useRef(onClose);
  close.current = onClose;
  useEffect(() => {
    if (!open) return;
    popover.current?.focus({ preventScroll: true });
    // Capture phase, so an element that handles its own press cannot keep the
    // popover open.
    const onPointerDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (popover.current?.contains(target) || trigger.current?.contains(target)) return;
      close.current();
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      close.current();
      const element = trigger.current;
      const button =
        element instanceof HTMLButtonElement ? element : element?.querySelector("button");
      button?.focus({ preventScroll: true });
    };
    document.addEventListener("mousedown", onPointerDown, true);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onPointerDown, true);
      document.removeEventListener("keydown", onKey);
    };
  }, [open, trigger, popover]);
}
