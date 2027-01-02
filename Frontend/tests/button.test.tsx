import { createRoot } from "react-dom/client";
import { flushSync } from "react-dom";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it, vi } from "vitest";
import { Button } from "../src/components/common/Button";

const menu = {
  label: "More options",
  items: [{ id: "alternate", label: "Alternate action" }],
  onSelect: () => {},
};

describe("Button", () => {
  it("places a decorative action icon before the visible label", () => {
    const host = document.createElement("div");
    host.innerHTML = renderToStaticMarkup(<Button icon="download">Download</Button>);
    const button = host.querySelector("button")!;
    expect(button.firstChild).toBe(button.querySelector("svg"));
    expect(button.querySelector("svg")?.getAttribute("aria-hidden")).toBe("true");
    expect(button.lastChild?.textContent).toBe("Download");
    expect(button.hasAttribute("title")).toBe(false);
  });

  it("uses the icon-only action name for help unless a tooltip is supplied", () => {
    const host = document.createElement("div");
    const root = createRoot(host);
    vi.useFakeTimers();
    try {
      flushSync(() =>
        root.render(
          <>
            <Button icon="close" aria-label="Close" />
            <Button icon="close" aria-label="Close" title="Close (Esc)" />
            <Button menu={menu}>Save</Button>
          </>,
        ),
      );
      expect(host.querySelector("[title]")).toBeNull();
      const triggers = host.querySelectorAll("button[aria-label]");
      expect(triggers).toHaveLength(3);
      triggers.forEach((trigger, index) => {
        window.dispatchEvent(new KeyboardEvent("keydown", { key: "Tab" }));
        trigger.dispatchEvent(new FocusEvent("focusin", { bubbles: true }));
        flushSync(() => vi.advanceTimersByTime(400));
        expect(document.querySelector('[role="tooltip"]')?.textContent).toBe(
          ["Close", "Close (Esc)", menu.label][index],
        );
        flushSync(() => trigger.dispatchEvent(new FocusEvent("focusout", { bubbles: true })));
      });
    } finally {
      root.unmount();
      vi.useRealTimers();
    }
  });

  it("keeps the ordinary button markup when there are no options", () => {
    expect(renderToStaticMarkup(<Button menu={{ ...menu, items: [] }}>Save</Button>)).toBe(
      renderToStaticMarkup(<Button>Save</Button>),
    );
  });

  it("separates the submit action from a matching, accessible menu trigger", () => {
    const container = document.createElement("div");
    const root = createRoot(container);
    flushSync(() =>
      root.render(
        <Button type="submit" variant="primary" size="lg" disabled menu={menu}>
          Save
        </Button>,
      ),
    );
    const buttons = container.querySelectorAll("button");
    root.unmount();
    expect(buttons).toHaveLength(2);
    const action = buttons.item(0);
    const trigger = buttons.item(1);
    expect(action.type).toBe("submit");
    expect(action.textContent).toBe("Save");
    expect(trigger.type).toBe("button");
    expect(trigger.getAttribute("aria-haspopup")).toBe("menu");
    expect(trigger.getAttribute("aria-expanded")).toBe("false");
    expect(trigger.getAttribute("aria-label")).toBe(menu.label);
    expect(trigger.hasAttribute("title")).toBe(false);
    expect(trigger.querySelector("svg")).toBeTruthy();
    buttons.forEach((button) => {
      expect(button.disabled).toBe(true);
      expect(button.dataset.variant).toBe("primary");
      expect(button.dataset.size).toBe("lg");
    });
  });
});
