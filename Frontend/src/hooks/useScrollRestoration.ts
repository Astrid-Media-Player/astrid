import { useEffect, useLayoutEffect, useRef } from "react";

/** How long a page may take to grow tall enough for its saved position. */
export const SCROLL_RESTORE_TIMEOUT_MS = 10_000;

/**
 * Remembers each page's scroll offset while browsing and restores it when the
 * viewer returns to that page (Back, or coming back from a title, search or
 * the viewer). Mirrors Silo Web's `useScrollRestoration`:
 *
 *  - Opening a page with no saved offset starts at the top.
 *  - Returning to a page restores its offset. Pages whose cards arrive
 *    asynchronously grow after the first frame, so the restore is re-applied
 *    as the page's height changes until it holds still; it gives up when the
 *    viewer scrolls or types first, or after `SCROLL_RESTORE_TIMEOUT_MS`.
 *  - The current offset is recorded continuously, so the page underneath an
 *    overlay (the native player, Settings, the metadata editor) keeps its
 *    place without anything being saved explicitly on the way out.
 *
 * `key` identifies the visible page (`routeKey(route)`); `containerRef` points
 * at the scrolling element (`.astrid-page`).
 */
export function useScrollRestoration(
  containerRef: React.RefObject<HTMLElement | null>,
  key: string,
  skipSavedOffset = false,
) {
  // Offsets by page key. Per shell instance: a different profile starts fresh.
  const offsets = useRef(new Map<string, number>());
  const currentKey = useRef(key);
  const restoring = useRef(false);
  const restoreCleanup = useRef<(() => void) | undefined>(undefined);

  // Record the viewer's own scrolling as the page's saved offset. Nothing is
  // recorded while a restore is being applied, or the settle loop would save
  // the intermediate offsets it is stepping through.
  useEffect(() => {
    const container = containerRef.current;
    if (!container) return;
    const onScroll = () => {
      if (restoring.current) return;
      offsets.current.set(currentKey.current, container.scrollTop);
    };
    container.addEventListener("scroll", onScroll, { passive: true });
    return () => container.removeEventListener("scroll", onScroll);
  }, [containerRef]);

  // A layout effect, not an effect: after paint the browser has already shown
  // one frame of the new page at the old page's scroll offset.
  useLayoutEffect(() => {
    const container = containerRef.current;
    const previous = currentKey.current;
    if (previous === key) return;
    // The page being left keeps the offset it had when it was left.
    if (!restoring.current) {
      offsets.current.set(previous, container?.scrollTop ?? 0);
    }
    currentKey.current = key;

    restoreCleanup.current?.();
    restoreCleanup.current = undefined;
    restoring.current = false;
    if (!container) return;

    const saved = skipSavedOffset ? undefined : offsets.current.get(key);
    if (saved === undefined || saved <= 0) {
      // A page opened for the first time starts at the top.
      container.scrollTop = 0;
      offsets.current.set(key, 0);
      return;
    }

    let cancelled = false;
    let landed = false;
    let timeout: number | undefined;
    let observer: ResizeObserver | undefined;

    const finish = () => {
      if (landed || cancelled) return;
      landed = true;
      restoring.current = false;
      if (timeout !== undefined) window.clearTimeout(timeout);
      observer?.disconnect();
      observer = undefined;
      window.removeEventListener("wheel", onUserInput, true);
      window.removeEventListener("touchstart", onUserInput, true);
      window.removeEventListener("keydown", onUserInput, true);
      window.removeEventListener("pointerdown", onUserInput, true);
      // The page's settled position is what gets remembered from here on.
      offsets.current.set(key, container.scrollTop);
    };

    const apply = (): boolean => {
      container.scrollTop = saved;
      const maxScroll = container.scrollHeight - container.clientHeight;
      if (maxScroll >= saved - 1) {
        finish();
        return true;
      }
      return false;
    };

    const onUserInput = () => {
      // The viewer scrolled, tapped or typed first: their position wins.
      finish();
    };

    restoring.current = true;
    apply();
    if (restoring.current) {
      window.addEventListener("wheel", onUserInput, { capture: true, passive: true });
      window.addEventListener("touchstart", onUserInput, { capture: true, passive: true });
      window.addEventListener("keydown", onUserInput, { capture: true });
      window.addEventListener("pointerdown", onUserInput, { capture: true });
      timeout = window.setTimeout(finish, SCROLL_RESTORE_TIMEOUT_MS);
      if (typeof ResizeObserver !== "undefined") {
        observer = new ResizeObserver(() => {
          if (cancelled || landed) return;
          apply();
        });
        observer.observe(container);
        if (container.firstElementChild) observer.observe(container.firstElementChild);
      }
    }

    restoreCleanup.current = () => {
      cancelled = true;
      if (timeout !== undefined) window.clearTimeout(timeout);
      observer?.disconnect();
      window.removeEventListener("wheel", onUserInput, true);
      window.removeEventListener("touchstart", onUserInput, true);
      window.removeEventListener("keydown", onUserInput, true);
      window.removeEventListener("pointerdown", onUserInput, true);
      restoring.current = false;
    };

    return () => {
      restoreCleanup.current?.();
      restoreCleanup.current = undefined;
    };
  }, [key, containerRef, skipSavedOffset]);
}
