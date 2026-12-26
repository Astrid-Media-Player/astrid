import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { useCollections } from "../src/features/collections/useCollections";
import {
  PLAYBACK_SURFACE_CHANGED_EVENT,
  usePlaybackChangeRefresh,
  usePlaybackSurfaceRefresh,
} from "../src/hooks/usePlaybackSurfaceRefresh";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

function mount(ui: React.ReactNode, bridge: BridgeClient) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  return {
    render: async () => {
      await act(async () => {
        root.render(<BridgeProvider bridge={bridge}>{ui}</BridgeProvider>);
      });
    },
    unmount: async () => {
      await act(async () => root.unmount());
    },
  };
}

describe("playback surface refresh", () => {
  it("re-reads Home and notifies screens when this session's stop settles", async () => {
    const { receive, bridge } = createShim(() => {});
    const client = new BridgeClient(bridge);
    const refresh = vi.fn();
    const onEvent = vi.fn();
    window.addEventListener(PLAYBACK_SURFACE_CHANGED_EVENT, onEvent);

    function Harness() {
      usePlaybackSurfaceRefresh(refresh);
      return null;
    }
    const mounted = mount(<Harness />, client);
    await mounted.render();

    await act(async () => {
      receive({
        event: "playback.stopped",
        payload: { schema: "playback.stopped.v1", itemID: "movie:heat", seriesID: undefined },
      });
    });

    expect(refresh).toHaveBeenCalledTimes(1);
    expect(onEvent).toHaveBeenCalledTimes(1);
    window.removeEventListener(PLAYBACK_SURFACE_CHANGED_EVENT, onEvent);
    await mounted.unmount();
  });

  it("re-reads on another client's stop from Silo's realtime user_state channel", async () => {
    const { receive, bridge } = createShim(() => {});
    const client = new BridgeClient(bridge);
    const refresh = vi.fn();

    function Harness() {
      usePlaybackSurfaceRefresh(refresh);
      return null;
    }
    const mounted = mount(<Harness />, client);
    await mounted.render();

    await act(async () => {
      receive({
        event: "playback.progressChanged",
        payload: {
          schema: "playback.progressChanged.v1",
          itemID: "episode:1",
          seriesID: "series:1",
          playbackStopped: true,
        },
      });
    });

    expect(refresh).toHaveBeenCalledTimes(1);
    await mounted.unmount();
  });

  it("re-reads server collection counts after watched changes and playback stops", async () => {
    const reads: string[] = [];
    const { receive, bridge } = createShim((request) => {
      reads.push(request.command);
      queueMicrotask(() => receive({ id: request.id, ok: true, result: {} }));
    });

    function Screen() {
      useCollections();
      return null;
    }
    const mounted = mount(<Screen />, new BridgeClient(bridge));
    await mounted.render();
    await act(async () => {
      receive({ event: "catalog.titleChanged", payload: { itemID: "movie:heat-1995" } });
    });
    await act(async () => {
      window.dispatchEvent(new CustomEvent(PLAYBACK_SURFACE_CHANGED_EVENT));
    });
    expect(reads).toEqual(["collections.list", "collections.list", "collections.list"]);
    await mounted.unmount();
  });

  it("a screen re-reads quietly on the shell's playback-surface signal", async () => {
    const { bridge } = createShim(() => {});
    const client = new BridgeClient(bridge);
    const refresh = vi.fn();

    function Screen() {
      usePlaybackChangeRefresh(refresh);
      return null;
    }
    const mounted = mount(<Screen />, client);
    await mounted.render();

    await act(async () => {
      window.dispatchEvent(new CustomEvent(PLAYBACK_SURFACE_CHANGED_EVENT));
    });

    expect(refresh).toHaveBeenCalledTimes(1);
    await mounted.unmount();
  });
});
