import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { AccordionPanel } from "../src/components/common/Accordion";
import { SettingsDisclosure } from "../src/features/settings/SettingsDisclosure";
import styles from "../src/styles/base.css?inline";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let container: HTMLDivElement;
let root: Root;
beforeEach(() => {
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
});
afterEach(() => {
  act(() => root.unmount());
  container.remove();
  localStorage.removeItem("astrid.settings.expanded.accordion-test");
});

function pendingTransition() {
  let finish!: () => void;
  let cancel!: () => void;
  const finished = new Promise<void>((resolve, reject) => {
    finish = resolve;
    cancel = () => reject(new Error("Transition cancelled"));
  });
  return { animation: { transitionProperty: "grid-template-rows", finished }, finish, cancel };
}

it("hides closed controls from interaction and returns focus to their disclosure", () => {
  act(() => {
    root.render(
      <SettingsDisclosure name="accordion-test">
        <input aria-label="Option" defaultValue="Original" />
      </SettingsDisclosure>,
    );
  });
  const trigger = container.querySelector("button")!;
  const panel = document.getElementById(trigger.getAttribute("aria-controls")!)!;
  const field = panel.querySelector("input")!;
  const indicator = trigger.querySelector(".astrid-accordion-indicator");
  expect(indicator).not.toBeNull();
  expect(panel.hasAttribute("inert")).toBe(true);

  act(() => trigger.click());
  expect(trigger.getAttribute("aria-expanded")).toBe("true");
  expect(panel.hasAttribute("data-expanded")).toBe(true);
  expect(panel.hasAttribute("inert")).toBe(false);
  field.focus();
  field.value = "Changed";

  act(() => trigger.click());
  expect(document.activeElement).toBe(trigger);
  expect(trigger.getAttribute("aria-expanded")).toBe("false");
  expect(panel.getAttribute("aria-hidden")).toBe("true");
  expect(panel.hasAttribute("inert")).toBe(true);

  act(() => trigger.click());
  expect(panel.querySelector("input")).toBe(field);
  expect(field.value).toBe("Changed");
  expect(trigger.querySelector(".astrid-accordion-indicator")).toBe(indicator);
});

it.each(["finish", "cancel"] as const)(
  "keeps outgoing content through reversal and handles transition %s",
  async (settle) => {
    const render = (expanded: boolean, rows: string[]) => {
      act(() => {
        root.render(
          <AccordionPanel id="episodes" expanded={expanded} unmountOnCollapse>
            {rows.map((row) => (
              <p key={row}>{row}</p>
            ))}
          </AccordionPanel>,
        );
      });
    };

    render(false, ["First"]);
    const panel = container.firstElementChild!;
    expect(panel.textContent).toBe("");

    render(true, ["First"]);
    const firstRow = panel.querySelector("p");
    expect(firstRow?.textContent).toBe("First");

    const reversed = pendingTransition();
    const finished = pendingTransition();
    Object.defineProperty(panel, "getAnimations", {
      value: vi
        .fn()
        .mockReturnValueOnce([reversed.animation])
        .mockReturnValueOnce([finished.animation]),
    });

    render(false, ["First"]);
    expect(panel.querySelector("p")).toBe(firstRow);
    expect(panel.hasAttribute("inert")).toBe(true);
    render(true, ["First", "Second"]);
    await act(async () => reversed.cancel());
    expect(panel.querySelector("p")).toBe(firstRow);
    expect(panel.querySelectorAll("p")).toHaveLength(2);

    render(false, ["First", "Second"]);
    expect(panel.querySelectorAll("p")).toHaveLength(2);
    await act(async () => finished[settle]());
    expect(panel.querySelectorAll("p")).toHaveLength(0);
  },
);

it("releases lazy content immediately when there is no layout transition", () => {
  const render = (expanded: boolean) => {
    act(() => {
      root.render(
        <AccordionPanel id="panel" expanded={expanded} unmountOnCollapse>
          <input />
        </AccordionPanel>,
      );
    });
  };
  render(true);
  expect(container.querySelector("input")).not.toBeNull();
  render(false);
  expect(container.querySelector("input")).toBeNull();
});

it("uses intrinsic layout and applies the same motion to the panel and its indicator", () => {
  expect(styles).toMatch(/\.astrid-accordion-panel,[^{}]+\{[^}]*grid-template-rows: 0fr/);
  expect(styles).toMatch(
    /\.astrid-accordion-panel\[data-expanded\],[^{}]+\{[^}]*grid-template-rows: 1fr/,
  );
  const [resting, motion] = styles.split(
    /@media \(prefers-reduced-motion: no-preference\) \{\s*\.astrid-accordion-panel \{/,
  );
  expect(resting).not.toMatch(/transition: grid-template-rows var\(--motion\)/);
  expect(motion).toMatch(/^\s*transition: grid-template-rows var\(--motion\)/);
  expect(motion).toMatch(
    /\.astrid-accordion-indicator,[^{}]+\{\s*transition: transform var\(--motion\)/,
  );
});
