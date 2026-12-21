import { useEffect, type RefObject } from "react";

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

/** Mounted traps in stacking order: the last one is the frontmost dialog. */
const trapStack: symbol[] = [];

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

/**
 * Keeps sequential keyboard focus inside a modal dialog.
 *
 * Tab and Shift+Tab cycle through the dialog's focusable controls instead of
 * moving into the browsing interface behind it. When a second dialog opens on
 * top, only the frontmost trap handles Tab; closing it restores the outer one.
 */
export function useFocusTrap<T extends HTMLElement>(ref: RefObject<T>, active = true): void {
  useEffect(() => {
    if (!active) return;
    const container = ref.current;
    if (!container) return;
    const id = Symbol("focus-trap");
    trapStack.push(id);

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Tab" || event.altKey || event.ctrlKey || event.metaKey) return;
      if (event.defaultPrevented) return;
      if (trapStack[trapStack.length - 1] !== id) return;
      const currentContainer = ref.current;
      if (!currentContainer) return;

      const focusables = focusableElements(currentContainer);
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
      const index = trapStack.lastIndexOf(id);
      if (index >= 0) trapStack.splice(index, 1);
    };
  }, [ref, active]);
}
