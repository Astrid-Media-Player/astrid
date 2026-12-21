import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { useLiveRefresh } from "../src/hooks/useLiveRefresh";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

interface Data {
  items: { id: string }[];
}

// A tiny harness that drives the hook: `refresh()` runs the scripted reload
// and reports what arrived; the caller reads `refreshing` and `arrivedIDs`.
function setup(initial: Data, next: () => Promise<Data | undefined>) {
  let api: ReturnType<typeof useLiveRefresh<Data>> | null = null;
  let latest: Data | undefined = initial;
  const reload = vi.fn(() => next());
  function Harness() {
    api = useLiveRefresh<Data>({
      data: latest,
      idsOf: (value) => value.items.map((item) => item.id),
      reload: async () => {
        const result = await reload();
        latest = result;
        return result;
      },
      settleMs: 1000,
    });
    return null;
  }
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  return {
    render: async () => {
      await act(async () => {
        root.render(<Harness />);
      });
    },
    rerender: async () => {
      await act(async () => {
        root.render(<Harness />);
      });
    },
    api: () => api!,
    reload,
    unmount: async () => {
      await act(async () => root.unmount());
      container.remove();
    },
  };
}

describe("useLiveRefresh", () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it("marks the ids that arrived with a refresh and clears them after the settle window", async () => {
    vi.useFakeTimers();
    const next: Data = { items: [{ id: "a" }, { id: "b" }, { id: "c" }] };
    let release: (value: Data | undefined) => void = () => {};
    const harness = setup({ items: [{ id: "a" }] }, () => new Promise<Data | undefined>((resolve) => (release = resolve)));
    await harness.render();
    expect(harness.api().refreshing).toBe(false);
    expect(harness.api().arrivedIDs.size).toBe(0);

    let fresh: readonly string[] | null = null;
    let pending: Promise<readonly string[] | null> = Promise.resolve(null);
    await act(async () => {
      pending = harness.api().refresh();
    });
    // While the request is in flight the screen can show progress.
    expect(harness.api().refreshing).toBe(true);
    await act(async () => {
      release(next);
      fresh = await pending;
    });
    expect(fresh).toEqual(["b", "c"]);
    expect(harness.api().refreshing).toBe(false);
    expect(Array.from(harness.api().arrivedIDs)).toEqual(["b", "c"]);

    await act(async () => {
      vi.advanceTimersByTime(1100);
    });
    await harness.rerender();
    expect(harness.api().arrivedIDs.size).toBe(0);
    await harness.unmount();
  });

  it("reports no arrivals when nothing new came back", async () => {
    const same: Data = { items: [{ id: "a" }] };
    const harness = setup({ items: [{ id: "a" }] }, async () => same);
    await harness.render();
    let fresh: readonly string[] | null = null;
    await act(async () => {
      fresh = await harness.api().refresh();
      await harness.rerender();
    });
    expect(fresh).toEqual([]);
    expect(harness.api().arrivedIDs.size).toBe(0);
    await harness.unmount();
  });

  it("resolves null and marks nothing when the reload fails", async () => {
    const harness = setup({ items: [{ id: "a" }] }, async () => undefined);
    await harness.render();
    let fresh: readonly string[] | null = [];
    await act(async () => {
      fresh = await harness.api().refresh();
      await harness.rerender();
    });
    expect(fresh).toBeNull();
    expect(harness.api().refreshing).toBe(false);
    expect(harness.api().arrivedIDs.size).toBe(0);
    await harness.unmount();
  });
});
