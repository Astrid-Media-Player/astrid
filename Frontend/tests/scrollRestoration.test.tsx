import { act } from "react";
import { useRef } from "react";
import { createRoot } from "react-dom/client";
import { describe, expect, it } from "vitest";
import { useScrollRestoration } from "../src/hooks/useScrollRestoration";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

/**
 * jsdom has no layout: give the scroll container a scripted height so the
 * hook's "is the page tall enough for the saved offset" check behaves like a
 * real page that grows as its cards arrive.
 */
function setPageGeometry(container: HTMLElement, contentHeight: number) {
  Object.defineProperty(container, "clientHeight", { value: 400, configurable: true });
  let height = contentHeight;
  Object.defineProperty(container, "scrollHeight", { get: () => height, configurable: true });
  return {
    grow(next: number) {
      height = next;
    },
  };
}

function Page({ routeKey, targeted }: { routeKey: string; targeted?: boolean }) {
  const ref = useRef<HTMLElement>(null);
  useScrollRestoration(ref, routeKey, targeted);
  return (
    <main ref={ref} className="astrid-page" data-testid="page">
      <div key={routeKey} data-testid="content">
        {routeKey}
      </div>
    </main>
  );
}

describe("useScrollRestoration", () => {
  it("saves a page's offset and restores it when returning to that page", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const render = (routeKey: string) =>
      act(async () => {
        root.render(<Page routeKey={routeKey} />);
      });

    await render("section:home");
    const page = container.querySelector<HTMLElement>('[data-testid="page"]')!;
    setPageGeometry(page, 2000);
    // The viewer scrolls Home down to the Continue Watching row.
    page.scrollTop = 620;
    await act(async () => {
      page.dispatchEvent(new Event("scroll"));
    });

    // Drill into a title (new page, no saved offset): it opens at the top.
    await render("title:movie:heat");
    const titlePage = container.querySelector<HTMLElement>('[data-testid="page"]')!;
    setPageGeometry(titlePage, 1200);
    expect(titlePage.scrollTop).toBe(0);
    titlePage.scrollTop = 180;
    await act(async () => {
      titlePage.dispatchEvent(new Event("scroll"));
    });

    // Back to Home: its offset comes back.
    await render("section:home");
    const homeAgain = container.querySelector<HTMLElement>('[data-testid="page"]')!;
    setPageGeometry(homeAgain, 2000);
    expect(homeAgain.scrollTop).toBe(620);

    await act(async () => root.unmount());
    container.remove();
  });

  it("lets an explicit episode jump take priority over the saved calendar offset", async () => {
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () => root.render(<Page routeKey="section:calendar" />));
    const page = container.querySelector("main")!;
    setPageGeometry(page, 2000);
    page.scrollTop = 620;
    await act(async () => root.render(<Page routeKey="title:series" />));
    await act(async () => root.render(<Page routeKey="section:calendar" targeted />));
    expect(page.scrollTop).toBe(0);
    page.scrollTop = 350;
    await act(async () => root.render(<Page routeKey="section:calendar" />));
    expect(page.scrollTop).toBe(350);
    await act(async () => root.unmount());
  });

  it("keeps trying while the returning page is still loading its content", async () => {
    // jsdom has no ResizeObserver: install a scripted one so the test can
    // report the page growing after the restore was first attempted.
    const observers: { callback: () => void }[] = [];
    const original = globalThis.ResizeObserver;
    class FakeResizeObserver {
      constructor(callback: () => void) {
        observers.push({ callback });
      }
      observe() {}
      unobserve() {}
      disconnect() {}
    }
    (globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver = FakeResizeObserver;

    try {
      const container = document.createElement("div");
      document.body.appendChild(container);
      const root = createRoot(container);
      const render = (routeKey: string) =>
        act(async () => {
          root.render(<Page routeKey={routeKey} />);
        });

      await render("section:home");
      const page = container.querySelector<HTMLElement>('[data-testid="page"]')!;
      setPageGeometry(page, 3000);
      page.scrollTop = 900;
      await act(async () => {
        page.dispatchEvent(new Event("scroll"));
      });

      await render("search:severance\u0000");
      // Return to Home: the first frame has no rows yet (a short page), so
      // the restore cannot land until the cards arrive.
      const resumed = container.querySelector<HTMLElement>('[data-testid="page"]')!;
      const geometry = setPageGeometry(resumed, 500);
      await render("section:home");
      // The page is too short for 900: the restore is still pending.
      expect(observers.length).toBeGreaterThan(0);

      geometry.grow(3000);
      await act(async () => {
        for (const observer of observers) observer.callback();
      });
      expect(resumed.scrollTop).toBe(900);

      await act(async () => root.unmount());
      container.remove();
    } finally {
      (globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver = original;
    }
  });

  it("a newly opened page starts at the top even if the previous one was scrolled", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const render = (routeKey: string) =>
      act(async () => {
        root.render(<Page routeKey={routeKey} />);
      });

    await render("section:home");
    const page = container.querySelector<HTMLElement>('[data-testid="page"]')!;
    setPageGeometry(page, 2000);
    page.scrollTop = 500;
    await act(async () => {
      page.dispatchEvent(new Event("scroll"));
    });

    await render("browse:home:-:recently_added");
    const next = container.querySelector<HTMLElement>('[data-testid="page"]')!;
    setPageGeometry(next, 2000);
    expect(next.scrollTop).toBe(0);

    await act(async () => root.unmount());
    container.remove();
  });
});
