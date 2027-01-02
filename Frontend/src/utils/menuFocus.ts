import type { KeyboardEvent, PointerEvent } from "react";

const ITEMS = '[role^="menuitem"]:enabled';

export function focusFirstMenuItem(menu: HTMLElement | null) {
  menu?.querySelector<HTMLElement>(ITEMS)?.focus({ preventScroll: true });
}

/** The pointer and the arrow keys move one highlight: a row under the pointer
 * takes focus, so that the keys carry on from it. */
export function followMenuPointer(event: PointerEvent<HTMLElement>) {
  const menu = event.currentTarget;
  delete menu.dataset.keyboard;
  const item = (event.target as Element).closest<HTMLElement>(ITEMS);
  if (item && menu.contains(item) && item !== document.activeElement)
    item.focus({ preventScroll: true });
}

/** Up, Down, Home, End and the first letter of an item move through a menu. */
export function moveMenuFocus(event: KeyboardEvent<HTMLElement>) {
  if (event.metaKey || event.ctrlKey || event.altKey) return;
  const items = Array.from(event.currentTarget.querySelectorAll<HTMLElement>(ITEMS));
  const at = items.indexOf(document.activeElement as HTMLElement);
  let next: HTMLElement | undefined;
  switch (event.key) {
    case "ArrowDown":
      next = items[(at + 1) % items.length];
      break;
    case "ArrowUp":
      next = items[at <= 0 ? items.length - 1 : at - 1];
      break;
    case "Home":
      next = items[0];
      break;
    case "End":
      next = items[items.length - 1];
      break;
    default: {
      if (event.key.length !== 1 || event.key === " ") return;
      const typed = event.key.toLocaleLowerCase();
      next = [...items.slice(at + 1), ...items.slice(0, at + 1)].find((item) =>
        item.textContent?.trim().toLocaleLowerCase().startsWith(typed),
      );
      if (!next) return;
    }
  }
  event.preventDefault();
  // A row left under a resting pointer gives up its hover wash.
  event.currentTarget.dataset.keyboard = "true";
  next?.focus();
}
