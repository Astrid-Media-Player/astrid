import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ContextMenu } from "../src/components/menus/ContextMenu";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => vi.useRealTimers());

describe("ContextMenu submenu", () => {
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
