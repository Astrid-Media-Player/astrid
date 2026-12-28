// Pointer-driven drag reordering for a grid of cards, built for a fluid,
// forgiving feel:
//
// - A press becomes a drag only after the pointer moves a few pixels, so
//   plain clicks still open a collection.
// - The lifted card follows the pointer directly (no transition lag) via a
//   transform, while the grid keeps its slots: the origin becomes a quiet
//   recessed placeholder and the other cards glide out of the way with a
//   FLIP animation.
// - Crossing a neighbour reorders live, by the pointer's position against the
//   cards' midpoints rather than by whichever card happens to be under the
//   pointer — so it works while the pointer is in a gap or slightly outside
//   the grid, and it never flickers back and forth.
// - Auto-scrolls the page when the pointer nears the top/bottom edge, so a
//   long collection can be dragged past the fold.
// - Dropping commits the order; Escape or a cancelled pointer puts it back.
//
// No third-party dependency: pointer events + the Web Animations API, both
// supported by the hosted WKWebView.
import { prefersReducedMotion } from "../../utils/reducedMotion";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { PointerEvent as ReactPointerEvent } from "react";

/** The lifted card's anchor: where it sat in the grid when the drag began. */
export interface DragGhost {
  id: string;
  /** Viewport box the lifted card started in (where it is anchored). */
  left: number;
  top: number;
  width: number;
  height: number;
}

export interface GridReorderOptions<T extends { id: string }> {
  /** The current order (the caller renders from it). */
  items: T[];
  enabled: boolean;
  /** The grid's container element: cards inside it carry `data-collection-id`. */
  containerRef: { current: HTMLElement | null };
  /** Live reorder while the pointer crosses neighbours. */
  onPreview: (orderedItems: T[]) => void;
  /** Dropped on a new order (not called when the order did not change). */
  onCommit: (orderedIDs: string[]) => void;
}

/** How far the pointer must move before a press becomes a drag. */
const DRAG_THRESHOLD = 6;
/** Distance from the page's top/bottom edge at which auto-scroll starts. */
const AUTOSCROLL_EDGE = 72;
/** Maximum auto-scroll speed per animation frame (pixels). */
const AUTOSCROLL_MAX = 16;
/** The settle curve used by the app's other motions. */
const EASE_SETTLE = "cubic-bezier(0.2, 0.8, 0.2, 1)";

interface PressState {
  pointerID: number;
  id: string;
  startX: number;
  startY: number;
  lastX: number;
  lastY: number;
  dragging: boolean;
  /** The scrollable page element (`overflow-y: auto`), if any. */
  scroller: HTMLElement | null;
  /** The grid's bounding box at drag start (re-measured on scroll). */
  rect: DOMRect | null;
  columns: number;
  /** Vertical distance between grid rows (card height + row gap). */
  rowPitch: number;
  /** The dragged card's viewport box at drag start. */
  ghostBox: { left: number; top: number; width: number; height: number };
  /** Pending auto-scroll velocity in px per frame (negative scrolls up). */
  scrollVelocity: number;
}

/** The nearest vertically scrollable ancestor of `element`. */
function findScroller(element: Element | null): HTMLElement | null {
  let node = element?.parentElement ?? null;
  while (node) {
    const overflowY = window.getComputedStyle(node).overflowY;
    if (
      (overflowY === "auto" || overflowY === "scroll") &&
      node.scrollHeight > node.clientHeight + 1
    ) {
      return node;
    }
    node = node.parentElement;
  }
  return null;
}

export function useGridReorder<T extends { id: string }>({
  items,
  enabled,
  containerRef,
  onPreview,
  onCommit,
}: GridReorderOptions<T>) {
  const [ghost, setGhost] = useState<DragGhost | null>(null);
  const [draggingID, setDraggingID] = useState<string | null>(null);
  // The ghost element is moved imperatively on every pointer move (no React
  // render per frame): the hook writes its transform through this ref.
  const ghostElement = useRef<HTMLDivElement | null>(null);
  const ghostFrame = useRef<number | undefined>(undefined);
  const ghostTarget = useRef({ dx: 0, dy: 0 });
  const press = useRef<PressState | null>(null);
  const latestItems = useRef(items);
  latestItems.current = items;
  const initialOrder = useRef<T[] | null>(null);
  const suppressClick = useRef(false);
  const autoScrollFrame = useRef<number | undefined>(undefined);
  // Set when the pointer reorders the list: the DOM update is then known to
  // need a FLIP pass even though the pointer itself did not move.
  const pendingFlip = useRef(false);
  const previousRects = useRef(new Map<string, DOMRect>());

  const cardsIn = useCallback(
    (container: HTMLElement) =>
      Array.from(container.querySelectorAll<HTMLElement>("[data-collection-id]")).filter(
        (element) => element.dataset.collectionId !== undefined,
      ),
    [],
  );

  const snapshotRects = useCallback(() => {
    const container = containerRef.current;
    if (!container) return;
    const next = new Map<string, DOMRect>();
    for (const element of cardsIn(container)) {
      // A card still gliding from an earlier reorder is measured at its
      // settled layout spot, not mid-flight, so the next FLIP starts clean.
      if (typeof element.getAnimations === "function") {
        for (const animation of element.getAnimations()) animation.cancel();
      }
      const id = element.dataset.collectionId;
      if (id) next.set(id, element.getBoundingClientRect());
    }
    previousRects.current = next;
  }, [cardsIn, containerRef]);

  // FLIP: after the order changes, animate every card that moved (except the
  // lifted one) from its old spot to its new one. Runs only when a reorder
  // actually changed the DOM order, so plain renders never animate.
  useLayoutEffect(() => {
    if (!pendingFlip.current) return;
    pendingFlip.current = false;
    const container = containerRef.current;
    const before = previousRects.current;
    if (!container || before.size === 0) return;
    for (const element of cardsIn(container)) {
      const id = element.dataset.collectionId;
      if (!id || id === draggingID) continue;
      const old = before.get(id);
      if (!old) continue;
      const now = element.getBoundingClientRect();
      const dx = old.left - now.left;
      const dy = old.top - now.top;
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1) continue;
      if (typeof element.animate !== "function" || prefersReducedMotion()) continue;
      element.animate(
        [{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "translate(0, 0)" }],
        { duration: 240, easing: EASE_SETTLE },
      );
    }
    previousRects.current = new Map();
  }, [items, draggingID, cardsIn, containerRef]);

  const stopAutoScroll = useCallback(() => {
    if (autoScrollFrame.current !== undefined) {
      window.cancelAnimationFrame(autoScrollFrame.current);
      autoScrollFrame.current = undefined;
    }
  }, []);

  const writeGhostTransform = useCallback(() => {
    ghostFrame.current = undefined;
    const element = ghostElement.current;
    if (!element) return;
    const { dx, dy } = ghostTarget.current;
    element.style.transform = `translate3d(${dx}px, ${dy}px, 0) rotate(-1.5deg) scale(1.05)`;
  }, []);

  const moveGhost = useCallback(
    (dx: number, dy: number) => {
      ghostTarget.current = { dx, dy };
      if (ghostFrame.current === undefined) {
        ghostFrame.current = window.requestAnimationFrame(writeGhostTransform);
      }
    },
    [writeGhostTransform],
  );

  const endsDrag = useCallback(() => {
    stopAutoScroll();
    if (ghostFrame.current !== undefined) {
      window.cancelAnimationFrame(ghostFrame.current);
      ghostFrame.current = undefined;
    }
    press.current = null;
    setGhost(null);
    setDraggingID(null);
    document.body.classList.remove("astrid-collection-dragging");
  }, [stopAutoScroll]);

  const finish = useCallback(
    (commit: boolean) => {
      const state = press.current;
      const initial = initialOrder.current;
      const finalItems = latestItems.current;
      const wasDragging = state?.dragging ?? false;
      endsDrag();
      initialOrder.current = null;
      if (!wasDragging) return;
      // The click that follows pointerup must not open the card.
      suppressClick.current = true;
      window.setTimeout(() => {
        suppressClick.current = false;
      }, 0);
      if (!commit && initial) {
        onPreview(initial);
        return;
      }
      const changed =
        initial !== null &&
        (initial.length !== finalItems.length ||
          initial.some((item, index) => item.id !== finalItems[index]?.id));
      if (changed) onCommit(finalItems.map((item) => item.id));
    },
    [endsDrag, onCommit, onPreview],
  );

  /** The index the lifted card should occupy for the pointer's position. */
  const targetIndexFor = useCallback(
    (state: PressState, clientX: number, clientY: number): number | null => {
      const container = containerRef.current;
      const current = latestItems.current;
      if (!container || !current.some((item) => item.id === state.id)) return null;
      if (!state.rect || state.rowPitch <= 0 || state.columns === 0) {
        // No layout geometry (e.g. a non-rendered test): fall back to the
        // card under the pointer.
        const under = document.elementFromPoint(clientX, clientY);
        const target =
          under instanceof Element ? under.closest<HTMLElement>("[data-collection-id]") : null;
        const targetID = target?.dataset.collectionId;
        if (!targetID || targetID === state.id) return null;
        const to = current.findIndex((item) => item.id === targetID);
        if (to < 0) return null;
        return to;
      }
      const rect = state.rect;
      const cardWidth = rect.width / state.columns;
      let column = Math.floor((clientX - rect.left) / Math.max(1, cardWidth));
      column = Math.min(Math.max(column, 0), state.columns - 1);
      const rows = Math.max(1, Math.ceil(current.length / state.columns));
      let row = Math.floor((clientY - rect.top) / Math.max(1, state.rowPitch));
      row = Math.min(Math.max(row, 0), rows - 1);
      // The card's new index in the full order is the hovered slot itself:
      // removing the dragged card and inserting it there lands it in that
      // cell.
      return Math.min(Math.max(row * state.columns + column, 0), current.length - 1);
    },
    [containerRef],
  );

  const reorderTo = useCallback(
    (state: PressState, targetIndex: number) => {
      const current = latestItems.current;
      const from = current.findIndex((item) => item.id === state.id);
      if (from < 0 || targetIndex === from) return;
      const next = current.slice();
      const [moved] = next.splice(from, 1);
      if (!moved) return;
      next.splice(Math.min(Math.max(targetIndex, 0), next.length), 0, moved);
      // A no-op drop back into its own cell: do not flash a FLIP or re-render.
      if (next.every((item, index) => item.id === current[index]?.id)) return;
      pendingFlip.current = true;
      snapshotRects();
      onPreview(next);
    },
    [onPreview, snapshotRects],
  );

  const measureGrid = useCallback(
    (state: PressState) => {
      const container = containerRef.current;
      if (!container) return;
      const rect = container.getBoundingClientRect();
      state.rect = rect;
      const cards = cardsIn(container).filter(
        (element) => element.dataset.collectionId !== state.id,
      );
      const firstRect = cards[0]?.getBoundingClientRect();
      const style = window.getComputedStyle(container);
      const columnGap = parseFloat(style.columnGap || "0") || 0;
      const rowGap = parseFloat(style.rowGap || "0") || 0;
      const columns =
        firstRect && firstRect.width > 0
          ? Math.max(1, Math.round((rect.width + columnGap) / (firstRect.width + columnGap)))
          : 1;
      // Row pitch from two rows of cell rects when available, else the card's
      // own height plus the grid's row gap.
      let pitch = firstRect ? firstRect.height + rowGap : 0;
      if (cards.length > columns) {
        const top = cards[0]!.getBoundingClientRect().top;
        const below = cards[columns]!.getBoundingClientRect().top;
        if (below > top) pitch = below - top;
      }
      state.columns = columns;
      state.rowPitch = pitch;
    },
    [cardsIn, containerRef],
  );

  const autoScrollTick = useCallback(() => {
    const state = press.current;
    if (!state || !state.dragging || !state.scroller) {
      autoScrollFrame.current = undefined;
      return;
    }
    if (Math.abs(state.scrollVelocity) > 0.1) {
      const before = state.scroller.scrollTop;
      state.scroller.scrollTop = before + state.scrollVelocity;
      if (state.scroller.scrollTop !== before) {
        // The grid moved under the pointer: re-measure and re-evaluate.
        measureGrid(state);
        const target = targetIndexFor(state, state.lastX, state.lastY);
        if (target !== null) reorderTo(state, target);
      }
    }
    autoScrollFrame.current = window.requestAnimationFrame(autoScrollTick);
  }, [measureGrid, reorderTo, targetIndexFor]);

  const updateAutoScroll = useCallback(
    (state: PressState, clientY: number) => {
      const scroller = state.scroller;
      if (!scroller) return;
      const bounds = scroller.getBoundingClientRect();
      const topEdge = bounds.top + AUTOSCROLL_EDGE;
      const bottomEdge = bounds.bottom - AUTOSCROLL_EDGE;
      let velocity = 0;
      if (clientY < topEdge) {
        velocity = -AUTOSCROLL_MAX * Math.min(1, (topEdge - clientY) / AUTOSCROLL_EDGE);
      } else if (clientY > bottomEdge) {
        velocity = AUTOSCROLL_MAX * Math.min(1, (clientY - bottomEdge) / AUTOSCROLL_EDGE);
      }
      state.scrollVelocity = velocity;
      if (Math.abs(velocity) > 0.5) {
        if (autoScrollFrame.current === undefined) {
          autoScrollFrame.current = window.requestAnimationFrame(autoScrollTick);
        }
      } else {
        stopAutoScroll();
      }
    },
    [autoScrollTick, stopAutoScroll],
  );

  // The window listeners live for the duration of one press.
  const onPointerMove = useCallback(
    (event: PointerEvent) => {
      const state = press.current;
      if (!state || event.pointerId !== state.pointerID) return;
      state.lastX = event.clientX;
      state.lastY = event.clientY;
      if (!state.dragging) {
        const distance = Math.hypot(event.clientX - state.startX, event.clientY - state.startY);
        if (distance < DRAG_THRESHOLD) return;
        state.dragging = true;
        initialOrder.current = latestItems.current;
        state.scroller = findScroller(containerRef.current);
        const escape =
          typeof CSS !== "undefined" && typeof CSS.escape === "function"
            ? CSS.escape(state.id)
            : state.id.replace(/["\\]/g, "\\$&");
        const dragged = containerRef.current
          ?.querySelector<HTMLElement>(`[data-collection-id="${escape}"]`)
          ?.getBoundingClientRect();
        state.ghostBox = dragged
          ? { left: dragged.left, top: dragged.top, width: dragged.width, height: dragged.height }
          : {
              left: event.clientX - state.startX,
              top: event.clientY - state.startY,
              width: 0,
              height: 0,
            };
        measureGrid(state);
        snapshotRects();
        ghostTarget.current = {
          dx: event.clientX - state.startX,
          dy: event.clientY - state.startY,
        };
        setGhost({ id: state.id, ...state.ghostBox });
        setDraggingID(state.id);
        document.body.classList.add("astrid-collection-dragging");
        event.preventDefault();
      }
      moveGhost(event.clientX - state.startX, event.clientY - state.startY);
      const target = targetIndexFor(state, event.clientX, event.clientY);
      if (target !== null) reorderTo(state, target);
      updateAutoScroll(state, event.clientY);
    },
    [
      containerRef,
      measureGrid,
      moveGhost,
      reorderTo,
      snapshotRects,
      targetIndexFor,
      updateAutoScroll,
    ],
  );

  const onPointerUp = useCallback(
    (event: PointerEvent) => {
      if (!press.current || event.pointerId !== press.current.pointerID) return;
      finish(true);
    },
    [finish],
  );

  const onPointerCancel = useCallback(
    (event: PointerEvent) => {
      if (!press.current || event.pointerId !== press.current.pointerID) return;
      finish(false);
    },
    [finish],
  );

  const onKeyDown = useCallback(
    (event: KeyboardEvent) => {
      if (event.key === "Escape" && press.current?.dragging) {
        event.preventDefault();
        finish(false);
      }
    },
    [finish],
  );

  // A pointerup can be missed when the press leaves the web view (the
  // window loses focus mid-drag): settle the drop where it is.
  const onBlur = useCallback(() => {
    if (press.current?.dragging) finish(true);
  }, [finish]);

  useEffect(() => {
    window.addEventListener("pointermove", onPointerMove, { passive: false });
    window.addEventListener("pointerup", onPointerUp);
    window.addEventListener("pointercancel", onPointerCancel);
    window.addEventListener("keydown", onKeyDown);
    window.addEventListener("blur", onBlur);
    return () => {
      window.removeEventListener("pointermove", onPointerMove);
      window.removeEventListener("pointerup", onPointerUp);
      window.removeEventListener("pointercancel", onPointerCancel);
      window.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("blur", onBlur);
      stopAutoScroll();
      if (ghostFrame.current !== undefined) {
        window.cancelAnimationFrame(ghostFrame.current);
        ghostFrame.current = undefined;
      }
      document.body.classList.remove("astrid-collection-dragging");
    };
  }, [onPointerMove, onPointerUp, onPointerCancel, onKeyDown, onBlur, stopAutoScroll]);

  /** Begin watching a press on card `id`; a drag starts once the pointer moves. */
  const onCardPointerDown = useCallback(
    (event: ReactPointerEvent, id: string) => {
      if (!enabled || event.button !== 0) return;
      const target = event.target as Element | null;
      // The card actions (the drag handle's own controls) keep their own
      // behaviour; pressing the handle itself still starts a drag.
      if (
        target?.closest(".astrid-collections__card-actions button:not(.astrid-collections__drag)")
      )
        return;
      press.current = {
        pointerID: event.pointerId,
        id,
        startX: event.clientX,
        startY: event.clientY,
        lastX: event.clientX,
        lastY: event.clientY,
        dragging: false,
        scroller: null,
        rect: null,
        columns: 1,
        rowPitch: 0,
        ghostBox: { left: 0, top: 0, width: 0, height: 0 },
        scrollVelocity: 0,
      };
    },
    [enabled],
  );

  /** True for the click that follows a drop and must be ignored. */
  const shouldSuppressClick = useCallback(() => suppressClick.current, []);

  return { ghost, ghostElement, draggingID, onCardPointerDown, shouldSuppressClick };
}
