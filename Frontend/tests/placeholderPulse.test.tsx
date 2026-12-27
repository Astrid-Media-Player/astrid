import { afterAll, beforeAll, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { ArtworkImage } from "../src/components/media/ArtworkImage";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const watched = new Set<Element>();
let report: (target: Element, isIntersecting: boolean) => void;
beforeAll(() => {
  vi.stubGlobal(
    "IntersectionObserver",
    class {
      constructor(callback: (entries: { target: Element; isIntersecting: boolean }[]) => void) {
        report = (target, isIntersecting) => callback([{ target, isIntersecting }]);
      }
      observe = (target: Element) => watched.add(target);
      unobserve = (target: Element) => watched.delete(target);
    },
  );
});
afterAll(() => vi.unstubAllGlobals());

// An animation on every unloaded image kept a large library's page busy for as
// long as it was open.
it("pulses a placeholder only while it waits on screen", () => {
  const container = document.createElement("div");
  const root = createRoot(container);
  act(() => root.render(<ArtworkImage src="http://silo.test/a" loading="lazy" />));
  const image = container.querySelector("img")!;
  expect(image.hasAttribute("data-artwork-loading")).toBe(true);
  expect(image.hasAttribute("data-in-view")).toBe(false);
  expect(watched.has(image)).toBe(true);

  report(image, true);
  expect(image.hasAttribute("data-in-view")).toBe(true);
  report(image, false);
  expect(image.hasAttribute("data-in-view")).toBe(false);

  report(image, true);
  act(() => void image.dispatchEvent(new Event("load")));
  expect(image.hasAttribute("data-artwork-loading")).toBe(false);
  expect(image.hasAttribute("data-in-view")).toBe(false);
  expect(watched.size).toBe(0);
  act(() => root.unmount());
});

it("stops watching an image that goes away unloaded", () => {
  const root = createRoot(document.createElement("div"));
  act(() => root.render(<ArtworkImage src="http://silo.test/b" loading="lazy" />));
  expect(watched.size).toBe(1);
  act(() => root.unmount());
  expect(watched.size).toBe(0);
});
