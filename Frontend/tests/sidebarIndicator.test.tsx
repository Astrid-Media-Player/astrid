import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { Sidebar } from "../src/components/layout/Sidebar";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const ROW_LABELS = ["Home", "Watchlist", "Collections", "History"];
const SCROLLER_TOP = 100;
const ROW_LEFT = 8;
const ROW_TOP = 112;
const ROW_GAP = 2;
const ROW_HEIGHT = 36;
const ROW_WIDTH = 200;

function rect(top: number, left: number, width: number, height: number): DOMRect {
  return {
    x: left,
    y: top,
    top,
    left,
    width,
    height,
    right: left + width,
    bottom: top + height,
    toJSON: () => ({}),
  } as DOMRect;
}

let resizeCallbacks: (() => void)[] = [];
let observed: Element[] = [];
let rowWidth = ROW_WIDTH;

class FakeResizeObserver {
  constructor(callback: ResizeObserverCallback) {
    resizeCallbacks.push(() => callback([], this as unknown as ResizeObserver));
  }
  observe(element: Element) {
    observed.push(element);
  }
  unobserve() {}
  disconnect() {}
}

const groups = [
  {
    kind: "pinned" as const,
    destinations: [{ id: "watchlist", title: "Watchlist", icon: "watchlist" as const }],
  },
  {
    kind: "visible" as const,
    destinations: [
      { id: "collections", title: "Collections", icon: "collection" as const },
      { id: "history", title: "History", icon: "history" as const },
    ],
  },
];

const home = { id: "home", title: "Home", icon: "home" as const };

function renderSidebar(selectedID: string | null) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const rerender = (nextSelectedID: string | null) => {
    act(() => {
      root.render(
        <Sidebar home={home} groups={groups} selectedID={nextSelectedID} onSelect={() => {}} />,
      );
    });
  };
  rerender(selectedID);
  return {
    container,
    rerender,
    unmount: async () => {
      await act(async () => root.unmount());
      container.remove();
    },
  };
}

function pill(container: HTMLElement): HTMLElement {
  const element = container.querySelector<HTMLElement>(".astrid-sidebar__pill");
  expect(element).toBeTruthy();
  return element!;
}

describe("sidebar selection indicator", () => {
  beforeEach(() => {
    resizeCallbacks = [];
    observed = [];
    rowWidth = ROW_WIDTH;
    vi.stubGlobal("ResizeObserver", FakeResizeObserver);
    vi.spyOn(HTMLElement.prototype, "getBoundingClientRect").mockImplementation(function (
      this: HTMLElement,
    ) {
      if (this.classList.contains("astrid-sidebar__scroll")) {
        return rect(SCROLLER_TOP, 0, 232, 500);
      }
      if (this.classList.contains("astrid-sidebar__row")) {
        const label = this.querySelector(".astrid-sidebar__label")?.textContent ?? "";
        const index = ROW_LABELS.indexOf(label);
        return rect(ROW_TOP + index * (ROW_HEIGHT + ROW_GAP), ROW_LEFT, rowWidth, ROW_HEIGHT);
      }
      return rect(0, 0, 0, 0);
    });
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  it("positions the indicator on the selected row and moves it with selection", async () => {
    const { container, rerender, unmount } = renderSidebar("home");
    const indicator = pill(container);
    const expectedTop = (index: number) => ROW_TOP - SCROLLER_TOP + index * (ROW_HEIGHT + ROW_GAP);
    const expectedLeft = ROW_LEFT;

    expect(indicator.getAttribute("data-ready")).toBe("true");
    expect(indicator.style.transform).toBe(`translate(${expectedLeft}px, ${expectedTop(0)}px)`);
    expect(indicator.style.width).toBe(`${ROW_WIDTH}px`);
    expect(indicator.style.height).toBe(`${ROW_HEIGHT}px`);

    // Downward to a non-adjacent row, then upward to an adjacent one.
    rerender("history");
    expect(indicator.style.transform).toBe(`translate(${expectedLeft}px, ${expectedTop(3)}px)`);
    expect(indicator.getAttribute("data-ready")).toBe("true");

    rerender("watchlist");
    expect(indicator.style.transform).toBe(`translate(${expectedLeft}px, ${expectedTop(1)}px)`);
    expect(indicator.getAttribute("data-ready")).toBe("true");

    // Rapid navigation always settles on the latest selection.
    rerender("collections");
    rerender("home");
    rerender("history");
    expect(indicator.style.transform).toBe(`translate(${expectedLeft}px, ${expectedTop(3)}px)`);

    await unmount();
  });

  it("re-measures when the sidebar resizes or the scroller scrolls", async () => {
    const { container, unmount } = renderSidebar("collections");
    const indicator = pill(container);
    const scroller = container.querySelector<HTMLElement>(".astrid-sidebar__scroll")!;

    expect(observed).toContain(scroller);
    expect(observed.length).toBeGreaterThanOrEqual(4);

    rowWidth = 120;
    scroller.scrollTop = 24;
    act(() => {
      for (const callback of resizeCallbacks) callback();
    });

    const top = ROW_TOP - SCROLLER_TOP + 2 * (ROW_HEIGHT + ROW_GAP) + scroller.scrollTop;
    expect(indicator.style.transform).toBe(`translate(${ROW_LEFT}px, ${top}px)`);
    expect(indicator.style.width).toBe("120px");

    await unmount();
  });

  it("hides the indicator when the selected row is absent", async () => {
    const { container, rerender, unmount } = renderSidebar("home");
    const indicator = pill(container);

    rerender("missing");
    expect(indicator.hasAttribute("data-ready")).toBe(false);
    expect(indicator.style.transform).toBe("");
    expect(indicator.style.width).toBe("");

    rerender("collections");
    expect(indicator.getAttribute("data-ready")).toBe("true");
    expect(indicator.style.transform).toBe(
      `translate(${ROW_LEFT}px, ${ROW_TOP - SCROLLER_TOP + 2 * (ROW_HEIGHT + ROW_GAP)}px)`,
    );

    await unmount();
  });
});
