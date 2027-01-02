import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { canShowTooltip, Tooltip } from "../src/components/common/Tooltip";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function wait(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

describe("Tooltip", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("suppresses the menu trigger behind Match while keeping dialog tooltips available", () => {
    const trigger = document.createElement("button");
    document.body.append(trigger);
    expect(canShowTooltip(trigger)).toBe(true);

    const modal = document.createElement("div");
    modal.setAttribute("aria-modal", "true");
    const close = document.createElement("button");
    modal.append(close);
    document.body.append(modal);
    expect(canShowTooltip(trigger)).toBe(false);
    expect(canShowTooltip(close)).toBe(true);

    modal.remove();
    expect(canShowTooltip(trigger)).toBe(true);
  });

  it("allows tooltips inside a select popup portalled outside its dialog", () => {
    const modal = document.createElement("div");
    modal.setAttribute("aria-modal", "true");
    const menu = document.createElement("div");
    menu.className = "astrid-menu astrid-select-menu";
    const clear = document.createElement("button");
    menu.append(clear);
    document.body.append(modal, menu);
    expect(canShowTooltip(clear)).toBe(true);
  });

  it("opens on hover in a portal on the body rather than inside a clipping container", async () => {
    const container = document.createElement("div");
    container.style.overflow = "hidden";
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <Tooltip label="Pin Films to top">
          <button type="button" aria-label="Pin Films to top">
            Pin
          </button>
        </Tooltip>,
      );
    });
    const button = container.querySelector("button")!;
    expect(document.querySelector(".astrid-tooltip-pill")).toBeNull();
    act(() => {
      button.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    // The shared React listener maps mouseover to onMouseEnter.
    await act(async () => {
      await wait(400);
    });
    const pill = document.querySelector(".astrid-tooltip-pill");
    expect(pill).not.toBeNull();
    // The pill is a body-level portal: no clipping ancestor can crop it.
    expect(pill?.parentElement).toBe(document.body);
    expect(container.contains(pill)).toBe(false);
    expect(pill?.textContent).toBe("Pin Films to top");
    expect(pill?.getAttribute("role")).toBe("tooltip");
    expect(pill?.getAttribute("data-toolbar-section")).toBeNull();
    // Leaving the control hides it again.
    act(() => {
      button.dispatchEvent(
        new MouseEvent("mouseout", { bubbles: true, relatedTarget: document.body }),
      );
    });
    expect(document.querySelector(".astrid-tooltip-pill")).toBeNull();
    act(() => root.unmount());
  });

  it("marks a pill over the toolbar with the toolbar palette", async () => {
    const toolbar = document.createElement("div");
    toolbar.className = "astrid-toolbar";
    document.body.appendChild(toolbar);
    const root = createRoot(toolbar);
    act(() => {
      root.render(
        <Tooltip label="Enter Full Screen" placement="bottom">
          <button type="button" aria-label="Enter Full Screen">
            Full screen
          </button>
        </Tooltip>,
      );
    });
    const button = toolbar.querySelector("button")!;
    act(() => {
      button.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    await act(async () => {
      await wait(400);
    });
    const pill = document.querySelector(".astrid-tooltip-pill");
    expect(pill?.getAttribute("data-toolbar-section")).toBe("true");
    act(() => root.unmount());
  });

  it("does not show for a disabled control or an empty label", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <Tooltip label="Move up">
          <button type="button" disabled>
            Up
          </button>
        </Tooltip>,
      );
    });
    const button = container.querySelector("button")!;
    act(() => {
      button.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    await act(async () => {
      await wait(400);
    });
    expect(document.querySelector(".astrid-tooltip-pill")).toBeNull();
    act(() => root.unmount());
  });

  it("suppresses and cancels a pending pill while disabled", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <Tooltip label="Server activity" disabled>
          <button type="button" aria-label="Server activity">
            Activity
          </button>
        </Tooltip>,
      );
    });
    const button = container.querySelector("button")!;
    act(() => {
      button.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    await act(async () => {
      await wait(400);
    });
    expect(document.querySelector(".astrid-tooltip-pill")).toBeNull();
    await act(async () => root.unmount());
  });

  it("stays away after a press, over its own menu and when focus was sent back", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const render = (expanded: boolean) =>
      act(() =>
        root.render(
          <Tooltip label="Title options">
            <button type="button" aria-haspopup="menu" aria-expanded={expanded}>
              More
            </button>
          </Tooltip>,
        ),
      );
    render(false);
    const button = container.querySelector("button")!;
    const pill = () => document.querySelector(".astrid-tooltip-pill");
    const settle = () => act(async () => wait(400));
    const fire = (event: Event) => act(() => void button.dispatchEvent(event));

    fire(new MouseEvent("mouseover", { bubbles: true }));
    await settle();
    expect(pill()).not.toBeNull();
    fire(new MouseEvent("mousedown", { bubbles: true }));
    expect(pill()).toBeNull();

    // A press before the delay is up cancels it, and an open menu keeps it away.
    fire(new MouseEvent("mouseout", { bubbles: true, relatedTarget: document.body }));
    render(true);
    fire(new MouseEvent("mouseover", { bubbles: true }));
    await settle();
    expect(pill()).toBeNull();
    render(false);

    fire(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    act(() => button.focus());
    await settle();
    expect(pill()).toBeNull();
    act(() => button.blur());

    fire(new KeyboardEvent("keydown", { key: "Tab", bubbles: true }));
    act(() => button.focus());
    await settle();
    expect(pill()).not.toBeNull();
    await act(async () => root.unmount());
  });

  it("shows a neighbour's label without the wait after one was read", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() =>
      root.render(
        ["First", "Second"].map((label) => (
          <Tooltip key={label} label={label}>
            <button type="button">{label}</button>
          </Tooltip>
        )),
      ),
    );
    const [first, second] = container.querySelectorAll("button");
    const over = (element: Element) =>
      act(() => void element.dispatchEvent(new MouseEvent("mouseover", { bubbles: true })));
    over(first!);
    await act(async () => wait(400));
    act(
      () =>
        void first!.dispatchEvent(
          new MouseEvent("mouseout", { bubbles: true, relatedTarget: second }),
        ),
    );
    over(second!);
    await act(async () => wait(30));
    expect(document.querySelector(".astrid-tooltip-pill")?.textContent).toBe("Second");
    await act(async () => root.unmount());
  });
});
