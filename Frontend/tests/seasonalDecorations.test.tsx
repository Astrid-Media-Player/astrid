import { afterEach, describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { SeasonalDecorations } from "../src/app/SeasonalDecorations";
import type { SeasonalDecoration } from "../src/bridge/types";
import base from "../src/styles/base.css?inline";
import screens from "../src/styles/screens.css?inline";
import seasonal from "../src/styles/seasonal.css?inline";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function mount() {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  return {
    show: (decoration?: SeasonalDecoration, enabled?: boolean) =>
      act(async () =>
        root.render(<SeasonalDecorations decoration={decoration} enabled={enabled} />),
      ),
    unmount: () => act(async () => root.unmount()),
  };
}

const layer = () => document.querySelector<HTMLElement>(".astrid-seasonal");

afterEach(() => {
  vi.restoreAllMocks();
  document.body.innerHTML = "";
});

describe("seasonal decorations", () => {
  it("mounts nothing and watches nothing without a decoration", async () => {
    const listen = vi.spyOn(document, "addEventListener");
    const view = mount();
    await view.show(undefined);
    expect(layer()).toBeNull();
    expect(listen.mock.calls.some(([type]) => type === "visibilitychange")).toBe(false);
    await view.unmount();
  });

  it("draws each decoration out of the accessibility tree and removes it at once", async () => {
    const view = mount();
    for (const decoration of ["christmas", "newYear", "halloween"] as const) {
      await view.show(decoration);
      expect(layer()?.dataset.decoration).toBe(decoration);
      expect(layer()?.getAttribute("aria-hidden")).toBe("true");
      expect(layer()?.childElementCount).toBeGreaterThan(0);
      expect(layer()?.querySelector("a, button, input, [tabindex]")).toBeNull();
    }
    await view.show(undefined);
    expect(layer()).toBeNull();
    await view.unmount();
  });

  it("pauses while the window is hidden and resumes when it returns", async () => {
    const hidden = vi.spyOn(document, "hidden", "get").mockReturnValue(false);
    const change = () =>
      act(async () => void document.dispatchEvent(new Event("visibilitychange")));
    const view = mount();
    await view.show("christmas");
    expect(layer()?.dataset.paused).toBeUndefined();
    hidden.mockReturnValue(true);
    await change();
    expect(layer()?.dataset.paused).toBe("true");
    hidden.mockReturnValue(false);
    await change();
    expect(layer()?.dataset.paused).toBeUndefined();
    await view.unmount();
  });

  it("keeps the same particles through preference changes and removes them when suppressed", async () => {
    const view = mount();
    await view.show("newYear", false);
    const original = layer();
    const particle = original?.firstElementChild;
    expect(original?.dataset.disabled).toBe("true");
    await view.show("newYear", true);
    expect(layer()).toBe(original);
    expect(layer()?.firstElementChild).toBe(particle);
    expect(layer()?.dataset.disabled).toBeUndefined();
    await view.show("newYear", false);
    expect(layer()?.firstElementChild).toBe(particle);
    expect(layer()?.dataset.disabled).toBe("true");
    await view.show(undefined, false);
    expect(layer()).toBeNull();
    await view.unmount();
  });

  it("stays behind the interface, ignores the pointer and respects Reduce Motion", () => {
    const rule = seasonal.match(/\.astrid-seasonal \{([^}]*)\}/)?.[1] ?? "";
    expect(rule).toMatch(/z-index:\s*-1/);
    expect(rule).toMatch(/pointer-events:\s*none/);
    expect(seasonal).toMatch(/prefers-reduced-motion: reduce\)\s*\{[^}]*animation:\s*none/);
    const transitions = [...seasonal.matchAll(/transition:/g)];
    const animatedRules = seasonal
      .split("@media (prefers-reduced-motion: no-preference)")
      .slice(1)
      .flatMap((section) => section.split(/\n\}/, 1));
    expect(transitions).toHaveLength(3);
    expect(animatedRules.join("").match(/transition:/g)).toHaveLength(transitions.length);
    expect(seasonal).not.toMatch(/url\(/);
    // Anything opaque above `html` would hide the layer.
    expect(base.split("\nbody {")[1]?.split("}")[0]).toMatch(/font-family/);
    for (const [body] of base.matchAll(/\nbody \{[^}]*\}/g)) {
      expect(body).not.toContain("background");
    }
    for (const surface of [".astrid-main", ".astrid-screen"]) {
      const declarations = screens.split(`\n${surface} {`)[1]?.split("}")[0];
      expect(declarations).toBeDefined();
      expect(declarations).not.toContain("background");
    }
  });
});
