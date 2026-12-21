import { describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest } from "../src/bridge/types";
import { useCommandState } from "../src/hooks/useCommandState";

// React 18's `act` environment flag: the tests drive hooks through a real root.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function Probe({ profileID }: { profileID: string }) {
  const state = useCommandState<{ profile: string }>("home.layout", {}, profileID);
  return (
    <div data-testid="value" data-loading={state.loading ? "yes" : "no"}>
      {state.data?.profile ?? "none"}
    </div>
  );
}

function mount(bridge: BridgeClient) {
  const container = document.createElement("div");
  const root = createRoot(container);
  const render = (profileID: string) =>
    act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <Probe profileID={profileID} />
        </BridgeProvider>,
      );
    });
  return { container, root, render };
}

describe("useCommandState", () => {
  it("ignores a continuation that arrives after the results were replaced", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const client = new BridgeClient(bridge);
    const root = createRoot(document.createElement("div"));
    type Results = { items: string[] };
    let current!: ReturnType<typeof useCommandState<Results>>;
    function ResultsProbe() {
      current = useCommandState<Results>("search.query", { query: "film" });
      return null;
    }
    await act(async () =>
      root.render(
        <BridgeProvider bridge={client}>
          <ResultsProbe />
        </BridgeProvider>,
      ),
    );
    await act(async () => {
      receive({ id: posts[0]!.id, ok: true, result: { items: ["first"] } });
    });
    const pending = current.continuePage("search.more", {});
    await act(async () => current.replace({ items: ["new"] }));
    await act(async () => {
      receive({ id: posts[1]!.id, ok: true, result: { items: ["first", "second"] } });
      expect(await pending).toBeUndefined();
    });
    expect(current.data?.items).toEqual(["new"]);
    await act(async () => root.unmount());
  });

  it("clears stale data on a key change without flashing loading for a fast answer", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const client = new BridgeClient(bridge);
    const { container, root, render } = mount(client);

    await render("p1");
    await act(async () => {
      receive({ id: posts[0]!.id, ok: true, result: { profile: "p1" } });
    });
    expect(container.textContent).toBe("p1");

    await render("p2");
    // The previous profile's data is gone immediately...
    expect(container.textContent).toBe("none");
    // ...but the server answers before the hint delay: no skeleton shown.
    await act(async () => {
      receive({ id: posts[1]!.id, ok: true, result: { profile: "p2" } });
    });
    expect(container.querySelector("[data-loading]")?.getAttribute("data-loading")).toBe("no");
    expect(container.textContent).toBe("p2");

    await act(async () => {
      root.unmount();
    });
  });

  it("keeps the stored payload when a retry handler receives the click event", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const client = new BridgeClient(bridge);
    let current!: ReturnType<typeof useCommandState<{ profile: string }>>;
    function RetryProbe() {
      current = useCommandState<{ profile: string }>("home.layout", { libraryID: "lib-1" });
      return null;
    }
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <RetryProbe />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({
        id: posts[0]!.id,
        ok: false,
        error: { code: "internal_error", message: "failed" },
      });
    });
    // React passes the click event to a retry prop used directly as onClick;
    // it must not become the command's payload override.
    await act(async () => {
      current.reload(new MouseEvent("click") as unknown as undefined);
    });
    expect(posts[1]?.payload).toEqual({ libraryID: "lib-1" });
    await act(async () => {
      receive({ id: posts[1]!.id, ok: true, result: { profile: "p1" } });
    });
    expect(current.data?.profile).toBe("p1");
    await act(async () => root.unmount());
  });

  it("shows loading when the answer is slow", async () => {
    vi.useFakeTimers();
    try {
      const posts: BridgeRequest[] = [];
      const { receive, bridge } = createShim((request) => posts.push(request));
      const client = new BridgeClient(bridge);
      const { container, root, render } = mount(client);

      await render("p1");
      expect(container.querySelector("[data-loading]")?.getAttribute("data-loading")).toBe("no");

      await act(async () => {
        vi.advanceTimersByTime(250);
      });
      expect(container.querySelector("[data-loading]")?.getAttribute("data-loading")).toBe("yes");

      await act(async () => {
        receive({ id: posts[0]!.id, ok: true, result: { profile: "p1" } });
      });
      expect(container.querySelector("[data-loading]")?.getAttribute("data-loading")).toBe("no");
      expect(container.textContent).toBe("p1");

      await act(async () => {
        root.unmount();
      });
    } finally {
      vi.useRealTimers();
    }
  });

  it("never flashes loading when the page is left before the hint fires", async () => {
    vi.useFakeTimers();
    try {
      const posts: BridgeRequest[] = [];
      const { receive, bridge } = createShim((request) => posts.push(request));
      const client = new BridgeClient(bridge);
      const { container, root, render } = mount(client);

      await render("p1");
      await act(async () => {
        vi.advanceTimersByTime(100);
      });
      // Leave for another page before the hint delay elapses.
      await render("p2");
      await act(async () => {
        vi.advanceTimersByTime(100);
      });
      expect(container.querySelector("[data-loading]")?.getAttribute("data-loading")).toBe("no");

      await act(async () => {
        receive({ id: posts[1]!.id, ok: true, result: { profile: "p2" } });
      });
      expect(container.textContent).toBe("p2");

      await act(async () => {
        root.unmount();
      });
    } finally {
      vi.useRealTimers();
    }
  });
});
