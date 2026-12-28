import { useEffect, useRef, type RefObject } from "react";

/** Elements that participate in sequential keyboard navigation. */
const FOCUSABLE_SELECTOR = [
  "a[href]",
  "area[href]",
  "button:not([disabled])",
  "input:not([disabled]):not([type='hidden'])",
  "select:not([disabled])",
  "textarea:not([disabled])",
  "iframe",
  "audio[controls]",
  "video[controls]",
  "summary",
  "[contenteditable]:not([contenteditable='false'])",
  "[tabindex]:not([tabindex='-1'])",
].join(",");

/** The dialogs with a trap, in stacking order: the last one is frontmost. */
const trapStack: HTMLElement[] = [];

function isVisible(element: HTMLElement, boundary: HTMLElement): boolean {
  let node: HTMLElement | null = element;
  while (node) {
    if (node.hidden || node.hasAttribute("inert") || node.getAttribute("aria-hidden") === "true") {
      return false;
    }
    const style = window.getComputedStyle(node);
    if (
      style.display === "none" ||
      style.visibility === "hidden" ||
      style.visibility === "collapse"
    ) {
      return false;
    }
    if (node === boundary) break;
    node = node.parentElement;
  }
  return true;
}

function focusableElements(container: HTMLElement): HTMLElement[] {
  return Array.from(container.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR)).filter(
    (element) => element.tabIndex >= 0 && isVisible(element, container),
  );
}

/** Whether nothing in the page holds keyboard focus. */
export function isFocusLost(): boolean {
  return !document.activeElement || document.activeElement === document.body;
}

/** Where focus goes once a dialog has gone: back to what opened it, else to the
 * dialog or page that is now in front. */
function restoreFocus(opener: Element | null) {
  const target =
    opener instanceof HTMLElement && opener !== document.body && opener.isConnected
      ? opener
      : (trapStack[trapStack.length - 1] ?? document.querySelector<HTMLElement>("main"));
  target?.focus({ preventScroll: true });
}

/**
 * Keeps keyboard focus inside a dialog or popover for as long as it is open.
 *
 * Focus moves in when it opens, unless one of its fields took it already, and
 * returns to the control that opened it when it closes. Tab and Shift+Tab cycle
 * through its controls instead of moving into the interface behind it. When a
 * second dialog opens on top, only the frontmost trap handles Tab.
 */
export function useFocusTrap<T extends HTMLElement>(ref: RefObject<T>, active = true): void {
  // Read while rendering: an `autoFocus` field takes focus before effects run.
  const opener = useRef<Element | null>(null);
  const wasActive = useRef(false);
  if (wasActive.current !== active) {
    wasActive.current = active;
    if (active) opener.current = document.activeElement;
  }

  useEffect(() => {
    if (!active) return;
    const container = ref.current;
    if (!container) return;
    trapStack.push(container);
    if (!container.contains(document.activeElement)) {
      if (!container.hasAttribute("tabindex")) container.tabIndex = -1;
      container.focus({ preventScroll: true });
    }

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Tab" || event.altKey || event.ctrlKey || event.metaKey) return;
      if (event.defaultPrevented) return;
      if (trapStack[trapStack.length - 1] !== container) return;
      const currentContainer = ref.current;
      if (!currentContainer) return;

      const focusables = focusableElements(currentContainer);
      // The notices portal sits above the frontmost dialog. Include its
      // controls without opening navigation to the page behind the dialog.
      const notices = document.querySelector<HTMLElement>(".astrid-toast-region");
      if (notices) {
        const controls = focusableElements(notices);
        const edge = event.shiftKey ? controls[0] : focusables[focusables.length - 1];
        const target = event.shiftKey ? focusables[focusables.length - 1] : controls[0];
        if (target && edge === document.activeElement) {
          event.preventDefault();
          target.focus({ preventScroll: true });
          return;
        }
        focusables.push(...controls);
      }
      if (focusables.length === 0) {
        event.preventDefault();
        currentContainer.focus({ preventScroll: true });
        return;
      }

      const activeElement = document.activeElement;
      const index = activeElement instanceof HTMLElement ? focusables.indexOf(activeElement) : -1;
      const first = focusables[0]!;
      const last = focusables[focusables.length - 1]!;

      if (index === -1) {
        event.preventDefault();
        (event.shiftKey ? last : first).focus({ preventScroll: true });
        return;
      }
      if (event.shiftKey && index === 0) {
        event.preventDefault();
        last.focus({ preventScroll: true });
        return;
      }
      if (!event.shiftKey && index === focusables.length - 1) {
        event.preventDefault();
        first.focus({ preventScroll: true });
      }
    };

    window.addEventListener("keydown", onKeyDown);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
      const index = trapStack.lastIndexOf(container);
      if (index >= 0) trapStack.splice(index, 1);
      // Still on screen when StrictMode runs the effect twice.
      if (container.isConnected) return;
      if (isFocusLost()) restoreFocus(opener.current);
    };
  }, [ref, active]);
}
