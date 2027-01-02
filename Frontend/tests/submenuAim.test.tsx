import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ContextMenu } from "../src/components/menus/ContextMenu";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => vi.useRealTimers());

describe("ContextMenu submenu", () => {
  it("keeps one highlight for the pointer and the arrow keys", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const items = ["Play", "Shuffle", "Edit"].map((label) => ({ id: label, label }));
    act(() =>
      root.render(
        <ContextMenu items={items} onSelect={() => {}}>
          <button type="button">Card</button>
        </ContextMenu>,
      ),
    );
    act(() => {
      container
        .querySelector("button")!
        .dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, cancelable: true }));
    });
    const menu = document.querySelector<HTMLElement>(".astrid-context-menu")!;
    const row = (id: string) => menu.querySelector<HTMLElement>(`[data-item-id="${id}"]`)!;
    const point = (id: string) =>
      act(() => void row(id).dispatchEvent(new PointerEvent("pointermove", { bubbles: true })));
    point("Shuffle");
    expect(document.activeElement).toBe(row("Shuffle"));
    act(() => {
      row("Shuffle").dispatchEvent(
        new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true, cancelable: true }),
      );
    });
    expect(document.activeElement).toBe(row("Edit"));
    expect(menu.dataset.keyboard).toBe("true");
    point("Play");
    expect(menu.dataset.keyboard).toBeUndefined();
    await act(async () => root.unmount());
  });

  it("survives the pointer crossing other rows on its way in", async () => {
    vi.useFakeTimers();
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() =>
      root.render(
        <ContextMenu
          items={[
            { id: "rate", label: "Rate", submenu: { items: [{ id: "five", label: "5" }] } },
            { id: "hide", label: "Not Interested" },
          ]}
          onSelect={() => {}}
        >
          <button type="button">Card</button>
        </ContextMenu>,
      ),
    );
    act(() => {
      container
        .querySelector("button")!
        .dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, cancelable: true }));
    });
    const submenu = () => document.querySelector(".astrid-context-submenu[role]");
    const enter = (element: Element) =>
      act(() => void element.dispatchEvent(new MouseEvent("mouseover", { bubbles: true })));
    const pass = (ms: number) => act(() => void vi.advanceTimersByTime(ms));
    const row = (id: string) => document.querySelector(`[data-item-id="${id}"]`)!;

    enter(row("rate"));
    expect(submenu()).not.toBeNull();
    enter(row("hide"));
    pass(100);
    enter(row("five"));
    pass(1000);
    expect(submenu()).not.toBeNull();

    // Resting on another row still closes it.
    enter(row("hide"));
    pass(200);
    expect(submenu()).toBeNull();
    await act(async () => root.unmount());
  });
});
