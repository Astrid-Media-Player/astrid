import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  canScrollVertically,
  installScrollbarAutoHide,
  isPointerOnTrack,
  SCROLLBAR_IDLE_MS,
  scrollableAncestors,
} from "../src/utils/scrollbarAutoHide";

// A scroller whose geometry the test controls: 420px wide, 320px tall, with a
// 3000px column of content.
function makeScroller(): HTMLDivElement {
  const el = document.createElement("div");
  el.style.overflowY = "auto";
  document.body.appendChild(el);
  Object.defineProperty(el, "clientHeight", { configurable: true, value: 320 });
  Object.defineProperty(el, "scrollHeight", { configurable: true, value: 3000 });
  el.getBoundingClientRect = () =>
    ({
      left: 0,
      top: 0,
      right: 420,
      bottom: 320,
      width: 420,
      height: 320,
      x: 0,
      y: 0,
      toJSON: () => ({}),
    }) as DOMRect;
  return el;
}

describe("scrollbar auto-hide", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("shows the scrollbar on scroll and removes it after the idle delay", () => {
    const scroller = makeScroller();
    const teardown = installScrollbarAutoHide(document, SCROLLBAR_IDLE_MS);

    scroller.dispatchEvent(new Event("scroll"));
    expect(scroller.hasAttribute("data-scrolling")).toBe(true);

    // Still up just before the idle delay; each further scroll extends it.
    vi.advanceTimersByTime(SCROLLBAR_IDLE_MS - 100);
    scroller.dispatchEvent(new Event("scroll"));
    vi.advanceTimersByTime(SCROLLBAR_IDLE_MS - 100);
    expect(scroller.hasAttribute("data-scrolling")).toBe(true);

    vi.advanceTimersByTime(100);
    expect(scroller.hasAttribute("data-scrolling")).toBe(false);
    teardown();
  });

  it("ignores scrolling elements with nothing to scroll", () => {
    const el = document.createElement("div");
    document.body.appendChild(el);
    const teardown = installScrollbarAutoHide(document, 500);
    el.dispatchEvent(new Event("scroll"));
    expect(el.hasAttribute("data-scrolling")).toBe(false);
    teardown();
  });

  it("keeps the bar up while the pointer rests on the scrollbar track", () => {
    const scroller = makeScroller();
    const teardown = installScrollbarAutoHide(document, 500);
    // Track band is the rightmost 9px of the scroller's box: x in [411, 420].
    const hitTest = vi.fn(() => scroller);
    document.elementFromPoint = hitTest;
    document.dispatchEvent(new MouseEvent("mousemove", { clientX: 200, clientY: 100 }));

    document.dispatchEvent(new MouseEvent("mousemove", { clientX: 415, clientY: 100 }));
    vi.advanceTimersToNextFrame();
    expect(hitTest).toHaveBeenCalledTimes(1);
    expect(hitTest).toHaveBeenCalledWith(415, 100);
    expect(scroller.hasAttribute("data-scrolling")).toBe(true);

    // Leaving the track (pointer moves over the content) fades the bar.
    document.dispatchEvent(new MouseEvent("mousemove", { clientX: 200, clientY: 100 }));
    vi.advanceTimersToNextFrame();
    expect(scroller.hasAttribute("data-scrolling")).toBe(false);
    teardown();
  });

  it("cancels pending track measurements on pointer exit and teardown", () => {
    const teardown = installScrollbarAutoHide(document);
    const hitTest = vi.fn(() => null);
    document.elementFromPoint = hitTest;
    document.dispatchEvent(new MouseEvent("mousemove"));
    document.dispatchEvent(new MouseEvent("mouseleave"));
    vi.advanceTimersToNextFrame();
    document.dispatchEvent(new MouseEvent("mousemove"));
    teardown();
    vi.advanceTimersToNextFrame();
    expect(hitTest).not.toHaveBeenCalled();
  });

  it("only treats the scrollbar gutter as the track", () => {
    const scroller = makeScroller();
    expect(isPointerOnTrack(scroller, 415, 100)).toBe(true);
    expect(isPointerOnTrack(scroller, 200, 100)).toBe(false);
    expect(isPointerOnTrack(scroller, 415, 400)).toBe(false);
  });

  it("finds only vertically scrollable ancestors", () => {
    const outer = makeScroller();
    const inner = document.createElement("div");
    outer.appendChild(inner);
    const teardown = installScrollbarAutoHide(document, 500);
    expect(scrollableAncestors(inner, document)).toEqual([outer]);
    expect(canScrollVertically(outer)).toBe(true);
    teardown();
  });

  it("cleans up listeners, timers and attributes on teardown", () => {
    const scroller = makeScroller();
    const teardown = installScrollbarAutoHide(document, 500);
    scroller.dispatchEvent(new Event("scroll"));
    expect(scroller.hasAttribute("data-scrolling")).toBe(true);
    teardown();
    expect(scroller.hasAttribute("data-scrolling")).toBe(false);
    // Nothing is left listening.
    scroller.dispatchEvent(new Event("scroll"));
    expect(scroller.hasAttribute("data-scrolling")).toBe(false);
  });
});
