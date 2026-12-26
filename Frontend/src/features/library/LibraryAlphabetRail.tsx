import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { KeyboardEvent, PointerEvent, RefObject } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type {
  CatalogGridState,
  LibraryFilterPayload,
  LibraryLettersState,
  LibrarySortPayload,
} from "../../bridge/types";
import { formatCount, t } from "../../i18n";
import { useCatalogChangeRefresh } from "../../hooks/useCatalogItemEvents";
import { useCommandState } from "../../hooks/useCommandState";
import { ALPHABET_LETTERS, availableLetters, letterAtPosition, letterEntry } from "./alphabet";
import { libraryFilterKey, librarySortKey, normalizeLibraryFilters } from "./filters";

type JumpTarget = { position: number; letter: string };

/**
 * The vertical A–Z index beside a title-ordered library grid.
 *
 * The server's letter index supplies each letter's position in the full
 * filtered, sorted result; clicking or dragging to a letter seeks the grid's
 * paging window there without loading the titles in between. Once the window
 * is loaded it scrolls to the letter's first title, keeping the whole library
 * reachable through the earlier/later page continuations.
 */
export function LibraryAlphabetRail({
  libraryID,
  filters,
  sort,
  state,
  containerRef,
  onReplaceState,
}: {
  libraryID: string;
  filters?: LibraryFilterPayload[];
  sort: LibrarySortPayload;
  state?: CatalogGridState;
  containerRef: RefObject<HTMLDivElement | null>;
  onReplaceState: (state: CatalogGridState) => void;
}) {
  const bridge = useBridge();
  const normalizedFilters = normalizeLibraryFilters(filters);
  const filterKey = libraryFilterKey(normalizedFilters);
  const sortKey = librarySortKey(sort);
  const viewKey = `${libraryID}\u0000${filterKey}\u0000${sortKey}`;
  const letters = useCommandState<LibraryLettersState>(
    Commands.libraryLetters,
    {
      libraryID,
      ...(normalizedFilters ? { filters: normalizedFilters } : {}),
      sort: { field: sort.field, order: sort.order },
    },
    viewKey,
  );

  // Added and removed titles move the positions the index jumps to.
  useCatalogChangeRefresh(() => letters.sync(), libraryID);

  const data = letters.data;
  const letterMap = useMemo(
    () => new Map((data?.letters ?? []).map((entry) => [entry.letter, entry])),
    [data],
  );
  const enabled = useMemo(() => availableLetters(data?.letters), [data]);
  const loading = !data && !letters.error;
  const [focused, setFocused] = useState<string>();
  const [topLetter, setTopLetter] = useState<string>();
  const [pinnedLetter, setPinnedLetter] = useState<string>();
  const [scrubbingLetter, setScrubbingLetter] = useState<string>();
  const [announcement, setAnnouncement] = useState("");
  const [jumping, setJumping] = useState(false);
  const jumpSequence = useRef(0);
  const pendingScroll = useRef<JumpTarget | null>(null);
  const buttonRefs = useRef(new Map<string, HTMLButtonElement>());
  const scrubRef = useRef<{ pointerId: number; letter?: string } | null>(null);

  const activeLetter = scrubbingLetter ?? pinnedLetter ?? topLetter;
  const spokenLetter = useCallback(
    (letter: string) => (letter === "#" ? t("Numbers and symbols") : letter),
    [],
  );

  const pageElement = useCallback(
    () =>
      containerRef.current?.closest<HTMLElement>(".astrid-page") ??
      document.querySelector<HTMLElement>(".astrid-page"),
    [containerRef],
  );

  const scrollToCard = useCallback(
    (itemID: string) => {
      const page = pageElement();
      const grid = containerRef.current?.querySelector<HTMLElement>(".astrid-library__panel");
      if (!page || !grid) return false;
      const card = Array.from(grid.querySelectorAll<HTMLElement>("[data-card-id]")).find(
        (candidate) => candidate.dataset.cardId === itemID,
      );
      if (!card) return false;
      const pageRect = page.getBoundingClientRect();
      const cardRect = card.getBoundingClientRect();
      const top = page.scrollTop + cardRect.top - pageRect.top - 8;
      page.scrollTop = Math.max(0, top);
      return true;
    },
    [containerRef, pageElement],
  );

  // Reset the index's local state when the list it describes changes.
  useEffect(() => {
    jumpSequence.current += 1;
    pendingScroll.current = null;
    setTopLetter(undefined);
    setPinnedLetter(undefined);
    setScrubbingLetter(undefined);
    setFocused(undefined);
    setJumping(false);
    setAnnouncement("");
  }, [viewKey]);

  // Track the letter of the last title in the top visible row. Looking at the
  // row's end means a jump to a letter that starts mid-row highlights the
  // jumped-to letter, matching how the grid lays rows out.
  const updateTopLetter = useCallback(() => {
    const page = pageElement();
    const grid = containerRef.current?.querySelector<HTMLElement>(".astrid-library__panel");
    const runs = data?.runs;
    if (!page || !grid || !runs?.length) {
      setTopLetter((previous) => (previous === undefined ? previous : undefined));
      return;
    }
    const cards = Array.from(grid.querySelectorAll<HTMLElement>("[data-card-id]"));
    if (cards.length === 0) {
      setTopLetter((previous) => (previous === undefined ? previous : undefined));
      return;
    }
    const pageTop = page.getBoundingClientRect().top;
    const threshold = pageTop + 1;
    let low = 0;
    let high = cards.length - 1;
    let first = cards.length - 1;
    while (low <= high) {
      const middle = (low + high) >> 1;
      const rect = cards[middle]!.getBoundingClientRect();
      if (rect.bottom > threshold) {
        first = middle;
        high = middle - 1;
      } else {
        low = middle + 1;
      }
    }
    const rowTop = cards[first]!.getBoundingClientRect().top;
    let last = first;
    while (last + 1 < cards.length) {
      const nextTop = cards[last + 1]!.getBoundingClientRect().top;
      if (Math.abs(nextTop - rowTop) > 4) break;
      last += 1;
    }
    const position = (state?.windowStart ?? 0) + last;
    const next = letterAtPosition(runs, position);
    setTopLetter((previous) => (previous === next ? previous : next));
  }, [containerRef, data?.runs, pageElement, state?.windowStart]);

  useEffect(() => {
    const page = pageElement();
    if (!page) return;
    let frame: number | undefined;
    const schedule = () => {
      if (frame !== undefined) return;
      frame = window.requestAnimationFrame(() => {
        frame = undefined;
        updateTopLetter();
      });
    };
    const clearPinned = () => {
      setPinnedLetter((previous) => (previous === undefined ? previous : undefined));
    };
    page.addEventListener("scroll", schedule, { passive: true });
    window.addEventListener("wheel", clearPinned, { passive: true, capture: true });
    window.addEventListener("touchstart", clearPinned, { passive: true, capture: true });
    window.addEventListener("pointerdown", clearPinned, { capture: true });
    window.addEventListener("keydown", clearPinned, { capture: true });
    window.addEventListener("resize", schedule);
    schedule();
    return () => {
      if (frame !== undefined) window.cancelAnimationFrame(frame);
      page.removeEventListener("scroll", schedule);
      window.removeEventListener("wheel", clearPinned, true);
      window.removeEventListener("touchstart", clearPinned, true);
      window.removeEventListener("pointerdown", clearPinned, true);
      window.removeEventListener("keydown", clearPinned, true);
      window.removeEventListener("resize", schedule);
    };
  }, [pageElement, updateTopLetter, viewKey]);

  // Once a jump's window lands, scroll its first title into view.
  useLayoutEffect(() => {
    const pending = pendingScroll.current;
    if (!pending || !state) return;
    const index = pending.position - (state.windowStart ?? 0);
    const item = state.items[index];
    if (!item) {
      if (state.loading === "loaded") {
        pendingScroll.current = null;
        setJumping(false);
        setPinnedLetter(undefined);
      }
      return;
    }
    pendingScroll.current = null;
    setJumping(false);
    setPinnedLetter(pending.letter);
    scrollToCard(item.id);
  }, [state, scrollToCard]);

  const jumpTo = (letter: string) => {
    const entry = letterEntry(data?.letters, letter);
    if (!entry) return;
    setAnnouncement(t("Showing titles starting with {letter}", { letter: spokenLetter(letter) }));
    const start = state?.windowStart ?? 0;
    const index = entry.position - start;
    const loadedItem =
      state && index >= 0 && index < state.items.length ? state.items[index] : undefined;
    if (loadedItem && scrollToCard(loadedItem.id)) {
      setPinnedLetter(letter);
      return;
    }
    const sequence = ++jumpSequence.current;
    pendingScroll.current = { position: entry.position, letter };
    setPinnedLetter(letter);
    setJumping(true);
    void bridge
      .send<CatalogGridState>(Commands.libraryJump, {
        libraryID,
        ...(normalizedFilters ? { filters: normalizedFilters } : {}),
        sort: { field: sort.field, order: sort.order },
        position: entry.position,
      })
      .then((next) => {
        if (sequence !== jumpSequence.current) return;
        onReplaceState(next);
      })
      .catch(() => {
        if (sequence !== jumpSequence.current) return;
        pendingScroll.current = null;
        setJumping(false);
        setPinnedLetter(undefined);
      });
  };

  const letterAtPoint = (clientX: number, clientY: number): string | undefined => {
    const hit = document
      .elementFromPoint?.(clientX, clientY)
      ?.closest<HTMLElement>("[data-letter]");
    const hitLetter = hit?.dataset.letter;
    if (hitLetter && letterMap.has(hitLetter)) return hitLetter;
    for (const [letter, button] of buttonRefs.current) {
      if (!letterMap.has(letter)) continue;
      const rect = button.getBoundingClientRect();
      if (
        rect.width > 0 &&
        clientX >= rect.left &&
        clientX <= rect.right &&
        clientY >= rect.top &&
        clientY <= rect.bottom
      ) {
        return letter;
      }
    }
    return undefined;
  };

  const beginPointer = (event: PointerEvent<HTMLDivElement>) => {
    if (event.pointerType === "mouse" && event.button !== 0) return;
    if (enabled.length === 0) return;
    const letter = letterAtPoint(event.clientX, event.clientY);
    if (!letter) return;
    event.preventDefault();
    try {
      event.currentTarget.setPointerCapture(event.pointerId);
    } catch {
      // Pointer capture is an enhancement; dragging still works inside the rail.
    }
    scrubRef.current = { pointerId: event.pointerId, letter };
    setScrubbingLetter(letter);
    setFocused(letter);
    buttonRefs.current.get(letter)?.focus({ preventScroll: true });
  };

  const movePointer = (event: PointerEvent<HTMLDivElement>) => {
    const scrub = scrubRef.current;
    if (!scrub || scrub.pointerId !== event.pointerId) return;
    const letter = letterAtPoint(event.clientX, event.clientY);
    if (!letter || letter === scrub.letter) return;
    scrub.letter = letter;
    setScrubbingLetter(letter);
  };

  const endPointer = (event: PointerEvent<HTMLDivElement>, cancelled: boolean) => {
    const scrub = scrubRef.current;
    if (!scrub || scrub.pointerId !== event.pointerId) return;
    scrubRef.current = null;
    setScrubbingLetter(undefined);
    if (!cancelled && scrub.letter) jumpTo(scrub.letter);
  };

  const tabStop = [focused, activeLetter, enabled[0]].find(
    (letter) => letter !== undefined && letterMap.has(letter),
  );

  const focusLetter = (letter: string | undefined) => {
    if (!letter) return;
    setFocused(letter);
    buttonRefs.current.get(letter)?.focus({ preventScroll: true });
  };

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (enabled.length === 0 || event.metaKey || event.ctrlKey || event.altKey) return;
    const at = tabStop ? enabled.indexOf(tabStop) : -1;
    let next: string | undefined;
    switch (event.key) {
      case "ArrowDown":
      case "ArrowRight":
        next = enabled[Math.min(at + 1, enabled.length - 1)];
        break;
      case "ArrowUp":
      case "ArrowLeft":
        next = enabled[Math.max(at - 1, 0)];
        break;
      case "Home":
        next = enabled[0];
        break;
      case "End":
        next = enabled[enabled.length - 1];
        break;
      default: {
        if (event.key.length !== 1 || event.key === " ") return;
        const typed = /[a-z]/i.test(event.key) ? event.key.toUpperCase() : "#";
        if (!letterMap.has(typed)) return;
        next = typed;
      }
    }
    if (!next) return;
    event.preventDefault();
    focusLetter(next);
  };

  if (letters.error) return null;
  if (data && (!data.available || data.total <= 0)) return null;

  return (
    <aside className="astrid-library__alphabet">
      <div
        className="astrid-alphabet"
        role="toolbar"
        aria-label={t("Alphabetical index")}
        aria-orientation="vertical"
        aria-busy={loading || jumping || undefined}
        onKeyDown={onKeyDown}
        onPointerDown={beginPointer}
        onPointerMove={movePointer}
        onPointerUp={(event) => endPointer(event, false)}
        onPointerCancel={(event) => endPointer(event, true)}
      >
        {ALPHABET_LETTERS.map((letter) => {
          const entry = letterMap.get(letter);
          const label = loading
            ? spokenLetter(letter)
            : entry
              ? entry.count === 1
                ? t("{letter}, 1 title", { letter: spokenLetter(letter) })
                : t("{letter}, {count} titles", {
                    letter: spokenLetter(letter),
                    count: formatCount(entry.count),
                  })
              : t("{letter}, no titles", { letter: spokenLetter(letter) });
          const isActive = letter === activeLetter;
          return (
            <button
              key={letter}
              ref={(element) => {
                if (element) buttonRefs.current.set(letter, element);
                else buttonRefs.current.delete(letter);
              }}
              type="button"
              className="astrid-alphabet__letter"
              data-letter={letter}
              data-active={isActive || undefined}
              data-unavailable={!entry || undefined}
              tabIndex={letter === tabStop ? 0 : -1}
              aria-disabled={entry ? undefined : true}
              aria-current={isActive ? "true" : undefined}
              aria-label={label}
              onFocus={() => setFocused(letter)}
              onClick={(event) => {
                if (event.detail === 0) jumpTo(letter);
              }}
            >
              {letter}
            </button>
          );
        })}
        {scrubbingLetter ? (
          <span className="astrid-alphabet__preview" aria-hidden="true">
            {scrubbingLetter}
          </span>
        ) : null}
        <span role="status" aria-live="polite" className="astrid-visually-hidden">
          {announcement}
        </span>
      </div>
    </aside>
  );
}
