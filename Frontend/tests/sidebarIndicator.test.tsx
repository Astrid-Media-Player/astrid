import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { CollectionSheetNav } from "../src/features/collections/CollectionSheet";
import layout from "../src/styles/layout.css?inline";
import { SegmentedControl } from "../src/components/common/SegmentedControl";
import { Tabs } from "../src/components/common/Tabs";
import screens from "../src/styles/screens.css?inline";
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

  it("shares the glide with sheet tabs and measures through the opening scale", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const items = [
      { id: "manual", label: "Manual", icon: "collection" as const },
      { id: "smart", label: "Smart", icon: "sparkle" as const },
    ];
    const render = (selectedID: string) => {
      root.render(<CollectionSheetNav items={items} selectedID={selectedID} onSelect={render} />);
    };
    act(() => render("manual"));
    const list = container.querySelector<HTMLElement>('[role="tablist"]')!;
    const rows = list.querySelectorAll<HTMLButtonElement>('[role="tab"]');
    Object.defineProperty(list, "offsetWidth", { value: 200 });
    list.getBoundingClientRect = () => rect(100, 10, 196, 98);
    rows[0]!.getBoundingClientRect = () => rect(100, 10, 196, 35.28);
    rows[1]!.getBoundingClientRect = () => rect(135.28, 10, 196, 49);
    act(() => {
      for (const callback of resizeCallbacks) callback();
    });
    const indicator = pill(container);
    expect(indicator.style.width).toBe("200px");
    expect(indicator.style.transform).toBe("translate(0px, 0px)");
    act(() => {
      rows[0]!.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true }));
    });
    expect(pill(container)).toBe(indicator);
    expect(indicator.style.transform).toBe("translate(0px, 36px)");
    expect(indicator.style.height).toBe("50px");
    expect(document.activeElement).toBe(rows[1]);
    expect(indicator.getAttribute("aria-hidden")).toBe("true");
    await act(async () => root.unmount());
  });

  it("hides the unplaced indicator and removes the glide under Reduce Motion", () => {
    expect(layout).toMatch(
      /\.astrid-sidebar__pill \{[^}]*display: none;[^}]*transform var\(--motion-glide\)/,
    );
    expect(layout).toMatch(
      /prefers-reduced-motion: reduce\) \{\s*\.astrid-sidebar__pill \{\s*transition: none;/,
    );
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

describe("segmented selection indicator", () => {
  it.each(["buttons", "tabs"])("tracks different widths and wrapped rows for %s", async (kind) => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const items = ["Auto", "HTTPS", "HTTP"].map((label) => ({ id: label, value: label, label }));
    const render = (value: string) => {
      const props = { value, onChange: render, ariaLabel: "Protocol" };
      root.render(
        kind === "tabs" ? (
          <Tabs {...props} items={items} />
        ) : (
          <SegmentedControl {...props} options={items} />
        ),
      );
    };
    act(() => render("Auto"));
    const group = container.querySelector<HTMLElement>(".astrid-segmented")!;
    const indicator = group.querySelector<HTMLElement>(".astrid-segmented__indicator")!;
    const buttons = group.querySelectorAll("button");
    group.getBoundingClientRect = () => rect(20, 40, 150, 64);
    buttons[1]!.getBoundingClientRect = () => rect(23, 99, 70, 28);
    buttons[2]!.getBoundingClientRect = () => rect(53, 43, 56, 28);
    act(() => buttons[1]!.click());
    expect(indicator.style.transform).toBe("translate(59px, 3px)");
    expect(indicator.style.width).toBe("70px");
    act(() => buttons[2]!.click());
    expect(indicator.style.transform).toBe("translate(3px, 33px)");
    expect(indicator.style.width).toBe("56px");
    expect(indicator.getAttribute("aria-hidden")).toBe("true");
    act(() => render("missing"));
    expect(indicator.hasAttribute("data-ready")).toBe(false);
    await act(async () => root.unmount());
    container.remove();
  });

  it("only animates the highlight when motion is allowed", () => {
    expect(screens).toMatch(
      /prefers-reduced-motion: no-preference\) \{\s*\.astrid-segmented__indicator \{[^}]*transform 180ms var\(--ease-settle\)/,
    );
  });
});
