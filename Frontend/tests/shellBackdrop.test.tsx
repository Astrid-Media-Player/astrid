import tokens from "../src/styles/tokens.css?inline";
import layout from "../src/styles/layout.css?inline";
import posterGlow from "../src/styles/posterGlow.css?inline";
import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { ShellBackdrop, type ShellBackdropSource } from "../src/features/detail/ShellBackdrop";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function source(url: string, overrides: Partial<ShellBackdropSource> = {}): ShellBackdropSource {
  return { url, glow: false, headerHeight: 600, ...overrides };
}

function mount(initial: ShellBackdropSource | undefined) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => root.render(<ShellBackdrop source={initial} />));
  const update = (next: ShellBackdropSource | undefined) =>
    act(() => root.render(<ShellBackdrop source={next} />));
  return { container, root, update };
}

function images(container: HTMLElement) {
  return Array.from(container.querySelectorAll<HTMLImageElement>(".astrid-shell-backdrop img"));
}

function load(image: HTMLImageElement) {
  act(() => {
    image.dispatchEvent(new Event("load"));
  });
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("ShellBackdrop", () => {
  it("keeps the sidebar on its own opaque layer during title crossfades", () => {
    const sidebar = layout.match(/\.astrid-sidebar\s*\{([^}]*)\}/)?.[1];
    expect(sidebar).toContain("transform: translateZ(0)");
    expect(sidebar).toContain("background: var(--sidebar-bg)");
    expect(tokens).toMatch(/--sidebar-bg: #[0-9a-f]{6};/);
    expect(posterGlow).toContain(".astrid-toolbar");
    expect(posterGlow).not.toContain(".astrid-sidebar");
  });

  it("keeps the previous artwork while the next one decodes, then crossfades", () => {
    const { container, root, update } = mount(source("https://example.invalid/a.jpg"));

    expect(images(container)).toHaveLength(1);
    const first = images(container)[0]!;
    expect(first.getAttribute("src")).toBe("https://example.invalid/a.jpg");
    expect(first.hasAttribute("data-loaded")).toBe(false);
    load(first);
    expect(first.hasAttribute("data-loaded")).toBe(true);

    update(source("https://example.invalid/b.jpg"));
    let layers = images(container);
    expect(layers.map((image) => image.getAttribute("src"))).toEqual([
      "https://example.invalid/a.jpg",
      "https://example.invalid/b.jpg",
    ]);
    expect(layers[0]!.hasAttribute("data-loaded")).toBe(true);
    expect(layers[0]!.hasAttribute("data-leaving")).toBe(false);
    expect(layers[1]!.hasAttribute("data-loaded")).toBe(false);

    load(layers[1]!);
    layers = images(container);
    expect(layers[0]!.hasAttribute("data-leaving")).toBe(true);
    expect(layers[1]!.hasAttribute("data-loaded")).toBe(true);

    act(() => root.unmount());
  });

  it("fades the scrim out with the artwork when the title is left", () => {
    const { container, root, update } = mount(
      source("https://example.invalid/a.jpg", { glow: true, scrim: 0.4 }),
    );
    const scrim = container.querySelector<HTMLElement>(".astrid-shell-backdrop__scrim")!;
    expect(scrim.style.opacity).toBe("0.4");

    update(undefined);
    expect(container.querySelector(".astrid-shell-backdrop__scrim")).toBe(scrim);
    expect(scrim.style.opacity).toBe("0");

    act(() => root.unmount());
  });

  it("fades out when the title has no artwork or is left", () => {
    const { container, root, update } = mount(source("https://example.invalid/a.jpg"));
    load(images(container)[0]!);

    update(undefined);
    const image = images(container)[0]!;
    expect(image.hasAttribute("data-leaving")).toBe(true);
    expect(container.querySelector(".astrid-shell-backdrop")?.getAttribute("style")).toContain(
      "height: 600px",
    );

    act(() => root.unmount());
  });

  it("fills the window for the glow and uses the measured height for artwork", () => {
    const { container, root, update } = mount(
      source("https://example.invalid/a.jpg", { glow: true, headerHeight: 740, scrim: 0.3 }),
    );
    const shell = container.querySelector<HTMLElement>(".astrid-shell-backdrop")!;
    expect(shell.dataset.glow).toBe("true");
    expect(shell.style.height).toBe("");
    expect(shell.querySelector(".astrid-shell-backdrop__wash")).toBeNull();
    expect(shell.querySelector<HTMLElement>(".astrid-shell-backdrop__scrim")?.style.opacity).toBe(
      "0.3",
    );

    update(source("https://example.invalid/b.jpg", { headerHeight: 520 }));
    expect(shell.dataset.glow).toBeUndefined();
    expect(shell.style.height).toBe("520px");
    expect(shell.querySelector(".astrid-shell-backdrop__wash")).not.toBeNull();
    expect(shell.querySelector<HTMLElement>(".astrid-shell-backdrop__scrim")?.style.opacity).toBe(
      "0",
    );

    act(() => root.unmount());
  });
});
