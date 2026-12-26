import { Component } from "react";
import type { ReactNode, RefObject } from "react";

const MOVE_MS = 420;
/** The pace of `--ease-settle`, which arriving cards use too. */
const MOVE_EASING = "cubic-bezier(0.22, 1, 0.36, 1)";

interface LiveItemsProps {
  /** The element whose direct children are the items. */
  container: RefObject<HTMLElement | null>;
  /** The items' ids, one per child of the container and in the same order. */
  ids: readonly string[];
  /** `CommandState.liveRevision`: only a list replaced by a live change is
   * animated and held in place, never a filter, a jump or another page. */
  revision?: number;
  /** The direction the items scroll in. */
  axis: "x" | "y";
  /** Marks arriving items with `data-arrived`, which pops them in. */
  arrivals?: boolean;
  children: ReactNode;
}

interface Snapshot {
  /** The scroll offset before the change. */
  offset: number;
  rects: Map<string, DOMRect>;
  /** Items on show, best to hold in place first; empty while the list still
   * sits at its start, where new items should push in. */
  anchors: string[];
}

function sameIDs(left: readonly string[], right: readonly string[]): boolean {
  return left.length === right.length && left.every((id, index) => id === right[index]);
}

function overlaps(rect: DOMRect, view: DOMRect): boolean {
  return (
    rect.bottom > view.top &&
    rect.top < view.bottom &&
    rect.right > view.left &&
    rect.left < view.right
  );
}

function reducesMotion(): boolean {
  return window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ?? false;
}

/**
 * Settles a list when a live change adds, removes or reorders its items.
 *
 * What the viewer is looking at stays where it is: if the list is scrolled,
 * the scroll offset absorbs whatever the change put in front of it. Items on
 * show then glide from their old places to their new ones, and arriving ones
 * pop in. Everything moves by `transform`, so the list is laid out once, for
 * the change itself, and not again while it animates.
 *
 * A class, because only `getSnapshotBeforeUpdate` can measure the old layout
 * in the same commit that replaces it.
 */
export class LiveItems extends Component<LiveItemsProps> {
  getSnapshotBeforeUpdate(previous: LiveItemsProps): Snapshot | null {
    const { container, ids, revision, axis } = this.props;
    const list = container.current;
    if (!list || revision === previous.revision || sameIDs(previous.ids, ids)) return null;
    const scroller = scrollerOf(list, axis);
    const view = scroller.getBoundingClientRect();
    const snapshot: Snapshot = {
      offset: offsetOf(scroller, axis),
      rects: new Map(),
      anchors: [],
    };
    const isScrolledIn =
      axis === "x" ? snapshot.offset > 0 : list.getBoundingClientRect().top < view.top;
    const cutOff: string[] = [];
    previous.ids.forEach((id, index) => {
      const rect = list.children[index]?.getBoundingClientRect();
      if (!rect) return;
      snapshot.rects.set(id, rect);
      if (!isScrolledIn || !overlaps(rect, view)) return;
      // Hold an item cut off by the leading edge only when nothing else is left.
      const isWhole = leading(rect, axis) >= leading(view, axis) - 1;
      (isWhole ? snapshot.anchors : cutOff).push(id);
    });
    snapshot.anchors.push(...cutOff);
    return snapshot;
  }

  componentDidUpdate(previous: LiveItemsProps, _state: unknown, snapshot: Snapshot | null) {
    const { container, ids, axis, arrivals = true } = this.props;
    const list = container.current;
    if (!snapshot || !list) return;
    const scroller = scrollerOf(list, axis);
    const children = new Map(ids.map((id, index) => [id, list.children[index] as HTMLElement]));

    // Measure everything before writing anything, so the browser lays the new
    // list out once.
    const rects = new Map<string, DOMRect>();
    for (const [id, child] of children) if (child) rects.set(id, child.getBoundingClientRect());
    const view = scroller.getBoundingClientRect();
    const before = offsetOf(scroller, axis);
    const anchor = snapshot.anchors.find((id) => rects.has(id));
    // Without an anchor the list keeps its offset. That needs saying: WebKit
    // snaps a row back to the card it was resting on, which would leave a card
    // that arrived at the start out of sight.
    const target = anchor
      ? before + leading(rects.get(anchor)!, axis) - leading(snapshot.rects.get(anchor)!, axis)
      : snapshot.offset;
    if (Math.abs(target - before) > 0.5) {
      if (axis === "x") scroller.scrollLeft = target;
      else scroller.scrollTop = target;
    }
    // The scroller may have had less room to give than asked for.
    const absorbed = offsetOf(scroller, axis) - before;

    const known = new Set(previous.ids);
    const still = reducesMotion();
    for (const [id, child] of children) {
      const rect = rects.get(id);
      if (!rect) continue;
      const now = new DOMRect(
        rect.x - (axis === "x" ? absorbed : 0),
        rect.y - (axis === "y" ? absorbed : 0),
        rect.width,
        rect.height,
      );
      if (!known.has(id)) {
        if (arrivals && overlaps(now, view)) markArrived(child);
        continue;
      }
      const old = snapshot.rects.get(id);
      if (still || !old || !(overlaps(now, view) || overlaps(old, view))) continue;
      const dx = old.left - now.left;
      // A row's own vertical movement belongs to the list of rows.
      const dy = axis === "x" ? 0 : old.top - now.top;
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1) continue;
      child.animate?.([{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "none" }], {
        duration: MOVE_MS,
        easing: MOVE_EASING,
      });
    }
  }

  render() {
    return this.props.children;
  }
}

function scrollerOf(list: HTMLElement, axis: "x" | "y"): HTMLElement {
  return axis === "x" ? list : (list.closest<HTMLElement>(".astrid-page") ?? list);
}

function offsetOf(scroller: HTMLElement, axis: "x" | "y"): number {
  return axis === "x" ? scroller.scrollLeft : scroller.scrollTop;
}

function leading(rect: DOMRect, axis: "x" | "y"): number {
  return axis === "x" ? rect.left : rect.top;
}

/** Runs the arrival animation of the card in `item` once. */
function markArrived(item: HTMLElement): void {
  const card = item.matches(".astrid-poster-card")
    ? item
    : item.querySelector<HTMLElement>(".astrid-poster-card");
  if (!card) return;
  card.dataset.arrived = "true";
  const done = (event: AnimationEvent) => {
    if (event.target !== card) return;
    card.removeEventListener("animationend", done);
    delete card.dataset.arrived;
  };
  card.addEventListener("animationend", done);
}
