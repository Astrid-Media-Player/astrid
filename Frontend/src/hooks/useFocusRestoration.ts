import { useLayoutEffect, useRef, type RefObject } from "react";
import { isFocusLost } from "./useFocusTrap";
import { SCROLL_RESTORE_TIMEOUT_MS } from "./useScrollRestoration";

/** The card that had focus, by its item. One item can stand in several rows. */
interface FocusedCard {
  id: string;
  occurrence: number;
}

const cardsOf = (container: HTMLElement, id: string) =>
  Array.from(container.querySelectorAll<HTMLElement>("[data-card-id]")).filter(
    (card) => card.dataset.cardId === id,
  );

/**
 * Keeps keyboard and VoiceOver focus in the page when the page changes.
 *
 * The control that opened a page goes away with the page it was on, which would
 * leave focus nowhere. A new page takes it as a whole. Coming back to a page
 * returns it to the card it was left from, once that card has loaded. Focus
 * that is still somewhere, such as the sidebar or the search field, stays.
 */
export function useFocusRestoration(containerRef: RefObject<HTMLElement | null>, key: string) {
  const cards = useRef(new Map<string, FocusedCard>());
  const currentKey = useRef(key);

  useLayoutEffect(() => {
    const container = containerRef.current;
    if (!container) return;
    const remember = (event: FocusEvent) => {
      const card = (event.target as HTMLElement).closest<HTMLElement>("[data-card-id]");
      const id = card?.dataset.cardId;
      if (card && id)
        cards.current.set(currentKey.current, {
          id,
          occurrence: cardsOf(container, id).indexOf(card),
        });
      else cards.current.delete(currentKey.current);
    };
    container.addEventListener("focusin", remember);
    return () => container.removeEventListener("focusin", remember);
  }, [containerRef]);

  useLayoutEffect(() => {
    if (currentKey.current === key) return;
    currentKey.current = key;
    const container = containerRef.current;
    if (!container) return;
    // The page itself keeps focus while what is on it changes.
    if (document.activeElement !== container && !isFocusLost()) return;
    if (document.querySelector('[aria-modal="true"]')) return;
    const saved = cards.current.get(key);
    container.focus({ preventScroll: true });
    if (!saved) return;
    // Focusing the page counted as leaving the card.
    cards.current.set(key, saved);

    const stop = () => {
      observer.disconnect();
      window.clearTimeout(timer);
      container.removeEventListener("focusout", stop);
      window.removeEventListener("pointerdown", stop, true);
      window.removeEventListener("keydown", stop, true);
    };
    const find = () => {
      const card = cardsOf(container, saved.id)[saved.occurrence];
      const control = card?.querySelector<HTMLElement>("button:enabled");
      if (!control) return;
      stop();
      control.focus({ preventScroll: true });
    };
    const observer = new MutationObserver(find);
    const timer = window.setTimeout(stop, SCROLL_RESTORE_TIMEOUT_MS);
    observer.observe(container, { childList: true, subtree: true });
    // Whatever the viewer does first wins.
    container.addEventListener("focusout", stop);
    window.addEventListener("pointerdown", stop, true);
    window.addEventListener("keydown", stop, true);
    find();
    return stop;
  }, [key, containerRef]);
}
