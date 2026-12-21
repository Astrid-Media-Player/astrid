// Pointer drag reordering for the sidebar editors, in the same spirit
// as the collections grid reorder:
//
// - A press on a row becomes a drag only after the pointer moves a few
//   pixels, so a plain click still does nothing unexpected.
// - The dragged row lifts as a floating copy that follows the pointer; its
//   slot stays put as a recessed placeholder while the other rows glide out
//   of the way with a FLIP animation.
// - Crossing a neighbour's midpoint reorders live, measured against the
//   rows' vertical midpoints rather than whichever row is under the pointer,
//   so it works in the gaps and never flickers.
// - Auto-scrolls the list when the pointer nears its top/bottom edge.
// - Escape or a cancelled pointer puts the order back; dropping commits.
//
// Rows are identified by `data-sidebar-row="<id>"`; Home carries `data-fixed`
// and never takes part.
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { PointerEvent as ReactPointerEvent } from "react";
import type { IconName } from "../components/common/Icon";

export interface SidebarDragGhost {
  id: string;
  title: string;
  /** Semantic icon name of the lifted row. */
  icon: IconName;
  /** Viewport box the lifted row started in. */
  left: number;
  top: number;
  width: number;
  height: number;
}

export interface SidebarReorderOptions {
  /** The movable item ids in the order shown (pinned group, then the rest). */
  order: string[];
  /** The list's container element: rows inside carry `data-sidebar-row`. */
  containerRef: { current: HTMLElement | null };
  /** Live preview while the pointer crosses neighbours. */
  onPreview: (nextOrder: string[] | null) => void;
  /** Dropped on a changed order (not called when the order did not change). */
  onCommit: (nextOrder: string[]) => void;
}

/** How far the pointer must move before a press becomes a drag. */
const DRAG_THRESHOLD = 5;
/** Distance from the list's top/bottom edge at which auto-scroll starts. */
const AUTOSCROLL_EDGE = 44;
/** Maximum auto-scroll speed per animation frame (pixels). */
const AUTOSCROLL_MAX = 12;
/** The settle curve the app's other reorder motions use. */
const EASE_SETTLE = "cubic-bezier(0.2, 0.8, 0.2, 1)";

interface PressState {
  pointerID: number;
  id: string;
  startX: number;
  startY: number;
  /** True once the press has become a drag. */
  dragging: boolean;
  /** The order before the drag began (restored on cancel). */
  originalOrder: string[];
  /** The scrollable list, if any. */
  scroller: HTMLElement | null;
  /** Pending auto-scroll speed in px per frame (negative scrolls up). */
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

export function useSidebarReorder({
  order,
  containerRef,
  onPreview,
  onCommit,
}: SidebarReorderOptions) {
  const [draggingID, setDraggingID] = useState<string | null>(null);
  const [ghost, setGhost] = useState<SidebarDragGhost | null>(null);
  const detach = useRef<() => void>();
  const press = useRef<PressState | null>(null);
  const ghostRef = useRef<HTMLDivElement | null>(null);
  /** The ghost's layout box (the row's box at press time). */
  const ghostBox = useRef<{ left: number; top: number; width: number; height: number } | null>(
    null,
  );
  /** Pointer offset inside the row at press time (centres the ghost). */
  const ghostAnchor = useRef({ x: 0, y: 0 });
  /** The pointer's latest viewport position, for the auto-scroll ticker. */
  const pointer = useRef({ x: 0, y: 0 });
  /** Row boxes from before the last reorder, to animate the neighbours. */
  const previousRects = useRef(new Map<string, DOMRect>());
  /** The live preview order during a drag (React state lags a pointermove). */
  const previewRef = useRef<string[]>(order);
  // While NOT dragging, the parent's `order` is authoritative: a fresh order
  // previews a commit, and pins/hides/resets replace any stale preview. During
  // a drag the preview order (set by the pointer moves) is authoritative.
  if (press.current?.dragging !== true) previewRef.current = order;
  const frame = useRef<number | undefined>(undefined);

  const rows = useCallback((): Map<string, HTMLElement> => {
    const result = new Map<string, HTMLElement>();
    containerRef.current?.querySelectorAll<HTMLElement>("[data-sidebar-row]").forEach((row) => {
      const id = row.dataset.sidebarRow;
      if (id && row.dataset.fixed === undefined) result.set(id, row);
    });
    return result;
  }, [containerRef]);

  /** Records the current row boxes, gliding every non-dragged row that
   * moved from its previous box (FLIP). */
  const glideNeighbours = useCallback(
    (skipID: string) => {
      const next = new Map<string, DOMRect>();
      rows().forEach((element, id) => {
        const rect = element.getBoundingClientRect();
        next.set(id, rect);
        if (id === skipID) return;
        const previous = previousRects.current.get(id);
        if (!previous) return;
        const delta = previous.top - rect.top;
        if (Math.abs(delta) < 0.5) return;
        if (
          typeof element.animate === "function" &&
          !window.matchMedia?.("(prefers-reduced-motion: reduce)").matches
        ) {
          element.animate(
            [{ transform: `translateY(${delta}px)` }, { transform: "translateY(0)" }],
            {
              duration: 190,
              easing: EASE_SETTLE,
            },
          );
        }
      });
      previousRects.current = next;
    },
    [rows],
  );

  // FLIP whenever a live reorder changes the order during a drag.
  useLayoutEffect(() => {
    if (!draggingID) return;
    glideNeighbours(draggingID);
  }, [order, draggingID, glideNeighbours]);

  /** Moves the dragged item past the neighbour whose midpoint the pointer
   * crossed, if any. */
  const reorderAt = useCallback(
    (clientY: number) => {
      const state = press.current;
      if (!state?.dragging) return;
      const map = rows();
      const current = previewRef.current.filter((id) => map.has(id));
      const from = current.indexOf(state.id);
      if (from < 0) return;
      let target = from;
      // A fast pointer can cross several rows in a single event.
      for (let index = from - 1; index >= 0; index--) {
        const rect = map.get(current[index]!)!.getBoundingClientRect();
        if (clientY >= rect.top + rect.height / 2) break;
        target = index;
      }
      if (target === from) {
        for (let index = from + 1; index < current.length; index++) {
          const rect = map.get(current[index]!)!.getBoundingClientRect();
          if (clientY <= rect.top + rect.height / 2) break;
          target = index;
        }
      }
      if (target === from) return;
      // Move the dragged id to the neighbour's slot in the full order.
      const next = [...previewRef.current];
      const index = next.indexOf(state.id);
      const neighbourIndex = next.indexOf(current[target]!);
      if (index < 0 || neighbourIndex < 0) return;
      next.splice(index, 1);
      next.splice(neighbourIndex, 0, state.id);
      if (next.every((id, i) => id === previewRef.current[i])) return;
      previewRef.current = next;
      onPreview(next);
    },
    [onPreview, rows],
  );

  const cancelAutoScroll = useCallback(() => {
    if (frame.current !== undefined) {
      window.cancelAnimationFrame(frame.current);
      frame.current = undefined;
    }
  }, []);

  // The ghost follows the pointer with no transition lag: its base box is the
  // row's original box and the pointer offset is applied as a transform.
  const positionGhost = useCallback(() => {
    const node = ghostRef.current;
    const box = ghostBox.current;
    if (!node || !box) return;
    const x = pointer.current.x - ghostAnchor.current.x - box.left;
    const y = pointer.current.y - ghostAnchor.current.y - box.top;
    node.style.transform = `translate3d(${x}px, ${y}px, 0)`;
  }, []);
  useLayoutEffect(() => {
    if (draggingID) positionGhost();
  }, [draggingID, ghost, order, positionGhost]);

  const finish = useCallback(
    (cancelled: boolean) => {
      const state = press.current;
      if (!state) return;
      press.current = null;
      cancelAutoScroll();
      detach.current?.();
      setGhost(null);
      if (!state.dragging) return;
      containerRef.current?.removeAttribute("data-reordering");
      // Swallow the click the browser synthesises after a drag so releasing
      // over another control does not activate it.
      const swallow = (event: MouseEvent) => {
        event.stopPropagation();
        event.preventDefault();
      };
      window.addEventListener("click", swallow, { capture: true, once: true });
      window.setTimeout(() => window.removeEventListener("click", swallow, true), 0);
      setDraggingID(null);
      onPreview(null);
      if (cancelled) {
        previewRef.current = state.originalOrder;
      } else if (!previewRef.current.every((id, i) => id === state.originalOrder[i])) {
        onCommit(previewRef.current);
      }
    },
    [cancelAutoScroll, containerRef, onCommit, onPreview],
  );

  const onPointerUp = useCallback(() => finish(false), [finish]);
  const onPointerCancel = useCallback(() => finish(true), [finish]);
  const onKeyDown = useCallback(
    (event: KeyboardEvent) => {
      if (event.key === "Escape" && press.current?.dragging) {
        event.preventDefault();
        event.stopPropagation();
        finish(true);
      }
    },
    [finish],
  );

  const onPointerMove = useCallback(
    (event: PointerEvent) => {
      const state = press.current;
      if (!state || event.pointerId !== state.pointerID) return;
      if (!state.dragging) {
        if (Math.hypot(event.clientX - state.startX, event.clientY - state.startY) < DRAG_THRESHOLD)
          return;
        previewRef.current = state.originalOrder;
        state.dragging = true;
        const map = rows();
        previousRects.current = new Map();
        map.forEach((element, id) =>
          previousRects.current.set(id, element.getBoundingClientRect()),
        );
        window.getSelection?.()?.removeAllRanges();
        containerRef.current?.setAttribute("data-reordering", "true");
        setDraggingID(state.id);
      }
      pointer.current = { x: event.clientX, y: event.clientY };
      // Keep the drag from selecting text in the sheet.
      event.preventDefault();
      positionGhost();
      reorderAt(event.clientY);
      // Once the row has been lifted out of the flow's slot, the list's own
      // height is unchanged; only the ghost moves.
      const scroller = state.scroller;
      if (scroller) {
        const rect = scroller.getBoundingClientRect();
        state.scrollVelocity =
          event.clientY < rect.top + AUTOSCROLL_EDGE
            ? -AUTOSCROLL_MAX
            : event.clientY > rect.bottom - AUTOSCROLL_EDGE
              ? AUTOSCROLL_MAX
              : 0;
        if (state.scrollVelocity !== 0 && frame.current === undefined) {
          const autoScroll = () => {
            const live = press.current;
            const list = live?.scroller;
            if (!live?.dragging || !list || live.scrollVelocity === 0) {
              frame.current = undefined;
              return;
            }
            list.scrollTop += live.scrollVelocity;
            reorderAt(pointer.current.y);
            frame.current = window.requestAnimationFrame(autoScroll);
          };
          frame.current = window.requestAnimationFrame(autoScroll);
        }
      }
    },
    [containerRef, positionGhost, reorderAt, rows],
  );

  /** Starts a drag on a row. Call from a row's onPointerDown (a press on its
   * grip or body); the row is found by `data-sidebar-row`. */
  const startDrag = useCallback(
    (id: string, event: ReactPointerEvent<HTMLElement>) => {
      if (event.button !== 0 || !event.isPrimary || press.current) return;
      const row = (event.currentTarget as HTMLElement).closest<HTMLElement>("[data-sidebar-row]");
      if (!row || row.dataset.fixed !== undefined) return;
      const rect = row.getBoundingClientRect();
      press.current = {
        pointerID: event.pointerId,
        id,
        startX: event.clientX,
        startY: event.clientY,
        dragging: false,
        originalOrder: previewRef.current,
        scroller: findScroller(row),
        scrollVelocity: 0,
      };
      pointer.current = { x: event.clientX, y: event.clientY };
      ghostAnchor.current = { x: event.clientX - rect.left, y: event.clientY - rect.top };
      ghostBox.current = { left: rect.left, top: rect.top, width: rect.width, height: rect.height };
      setGhost({
        id,
        title: row.dataset.sidebarTitle ?? "",
        icon: (row.dataset.sidebarIcon ?? "library") as IconName,
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
      });
      detach.current = () => {
        window.removeEventListener("pointermove", onPointerMove);
        window.removeEventListener("pointerup", onPointerUp);
        window.removeEventListener("pointercancel", onPointerCancel);
        window.removeEventListener("keydown", onKeyDown, true);
        window.removeEventListener("blur", onPointerCancel);
      };
      window.addEventListener("blur", onPointerCancel);
      window.addEventListener("pointermove", onPointerMove);
      window.addEventListener("pointerup", onPointerUp);
      window.addEventListener("pointercancel", onPointerCancel);
      window.addEventListener("keydown", onKeyDown, true);
    },
    [onKeyDown, onPointerCancel, onPointerMove, onPointerUp],
  );

  // Tidy up if the list unmounts mid-drag.
  useEffect(
    () => () => {
      detach.current?.();
      cancelAutoScroll();
      press.current = null;
    },
    [cancelAutoScroll],
  );

  useLayoutEffect(() => {
    if (!draggingID) containerRef.current?.removeAttribute("data-reordering");
  }, [draggingID, containerRef]);

  return { draggingID, ghost: draggingID ? ghost : null, ghostRef, startDrag };
}
