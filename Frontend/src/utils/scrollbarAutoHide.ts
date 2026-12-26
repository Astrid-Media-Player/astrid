// Native macOS scrollbars appear while content is moving and fade away on
// their own. A web view's scrollbar is instead pinned visible, leaving a
// permanent bar down the side of every scrolling page. This gives every
// vertically scrolling element the same behaviour: the element carries
// `data-scrolling` while the reader is scrolling it, and the stylesheet fades
// the scrollbar out once that attribute is removed.

/** How long the scrollbar stays after the last scroll movement. */
export const SCROLLBAR_IDLE_MS = 900;

/** The width of the scrollbar drawn by the stylesheet (`base.css`). */
const SCROLLBAR_WIDTH_PX = 9;

/** Whether `el` can scroll vertically and actually has somewhere to go. */
export function canScrollVertically(el: Element): boolean {
  return el.scrollHeight - el.clientHeight > 1;
}

/** Whether the pointer is resting on `el`'s vertical scrollbar track: the
 * scrollbar gutter at the inner right edge of the element's own box. */
export function isPointerOnTrack(el: Element, pointerX: number, pointerY: number): boolean {
  const rect = el.getBoundingClientRect();
  if (rect.width <= 0 || pointerY < rect.top || pointerY > rect.bottom) return false;
  return pointerX >= rect.right - SCROLLBAR_WIDTH_PX && pointerX <= rect.right;
}

/** Every element under the pointer that can scroll vertically, innermost
 * first — a page and a dialog inside it can both keep their bar up. */
export function scrollableAncestors(target: Element, doc: Document): Element[] {
  const scrollers: Element[] = [];
  for (
    let node: Element | null = target;
    node && node !== doc.documentElement;
    node = node.parentElement
  ) {
    if (canScrollVertically(node)) scrollers.push(node);
  }
  return scrollers;
}

/** Wires document-level listeners that give every vertically scrolling
 * element auto-hiding scrollbars. Scroll events do not bubble, so the
 * capturing listener is what catches every scroller: scrolling, wheeling over
 * a scroller, or resting the pointer on its scrollbar track sets
 * `data-scrolling`, and the attribute is removed once the gesture settles.
 * Returns a teardown that removes the listeners, timers and attributes. */
export function installScrollbarAutoHide(
  doc: Document = document,
  idleMs = SCROLLBAR_IDLE_MS,
): () => void {
  const win = doc.defaultView;
  if (!win) return () => {};
  const timers = new Map<Element, number>();

  const touch = (el: Element): void => {
    if (!el.hasAttribute("data-scrolling")) el.setAttribute("data-scrolling", "");
    const existing = timers.get(el);
    if (existing !== undefined) win.clearTimeout(existing);
    timers.set(
      el,
      win.setTimeout(() => {
        timers.delete(el);
        el.removeAttribute("data-scrolling");
      }, idleMs),
    );
  };

  const release = (el: Element): void => {
    const existing = timers.get(el);
    if (existing !== undefined) {
      win.clearTimeout(existing);
      timers.delete(el);
    }
    el.removeAttribute("data-scrolling");
  };

  // Only vertical scrolling: horizontal strips hide their scrollbars
  // themselves and should not flash anything.
  const onScroll = (event: Event): void => {
    const target = event.target;
    if (!(target instanceof Element) || !canScrollVertically(target)) return;
    touch(target);
  };

  // Wheel scrolling on an element already at its end produces no scroll
  // event; poking on wheel keeps the bar from vanishing mid-gesture.
  const onWheel = (event: WheelEvent): void => {
    if (event.deltaY === 0 || Math.abs(event.deltaY) < Math.abs(event.deltaX)) return;
    const target = event.target instanceof Element ? event.target : doc.body;
    if (!target) return;
    for (const scroller of scrollableAncestors(target, doc)) touch(scroller);
  };

  // The pointer resting on a scrollbar track is the reader reaching for the
  // thumb: keep that bar up while the pointer is there, and fade the others.
  // Hit testing and reading ancestor geometry can force layout. Only the
  // last pointer position before paint matters for the scrollbar.
  let pointerFrame: number | undefined;
  let clientX = 0;
  let clientY = 0;
  const updateTrack = (): void => {
    pointerFrame = undefined;
    const under = doc.elementFromPoint(clientX, clientY);
    const resting = under
      ? scrollableAncestors(under, doc).filter((el) => isPointerOnTrack(el, clientX, clientY))
      : [];
    for (const el of Array.from(timers.keys())) {
      if (!resting.includes(el)) release(el);
    }
    for (const el of resting) touch(el);
  };

  const onPointerMove = (event: MouseEvent): void => {
    clientX = event.clientX;
    clientY = event.clientY;
    pointerFrame ??= win.requestAnimationFrame(updateTrack);
  };

  const onPointerGone = (): void => {
    if (pointerFrame !== undefined) win.cancelAnimationFrame(pointerFrame);
    pointerFrame = undefined;
    for (const el of Array.from(timers.keys())) release(el);
  };

  doc.addEventListener("scroll", onScroll, { capture: true, passive: true });
  doc.addEventListener("wheel", onWheel, { capture: true, passive: true });
  doc.addEventListener("mousemove", onPointerMove, { passive: true });
  doc.addEventListener("mouseleave", onPointerGone, { passive: true });

  return () => {
    doc.removeEventListener("scroll", onScroll, { capture: true });
    doc.removeEventListener("wheel", onWheel, { capture: true });
    doc.removeEventListener("mousemove", onPointerMove);
    doc.removeEventListener("mouseleave", onPointerGone);
    onPointerGone();
  };
}
