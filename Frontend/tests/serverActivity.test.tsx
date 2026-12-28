import { afterEach, describe, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";
import { ChartBar, Pulse } from "@phosphor-icons/react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { AppShell } from "../src/app/AppShell";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { AppStateSnapshot, BridgeRequest } from "../src/bridge/types";
import { Icon } from "../src/components/common/Icon";
import { ServerActivityButton } from "../src/features/admin/ServerActivityButton";
import { t } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

// The toolbar's administrator activity control: a pulse icon, a tooltip
// naming the activity, and a compact popover that only lists what is live.
describe("server activity button", () => {
  it("uses the pulse glyph for the activity icon", () => {
    const html = renderToStaticMarkup(<Icon name="activity" size={16} />);
    const old = renderToStaticMarkup(<ChartBar size={16} />);
    const pulse = renderToStaticMarkup(<Pulse size={16} />);
    expect(html).toContain("<svg");
    expect(html).not.toBe(old);
    // Same glyph as Phosphor's Pulse, ignoring the Icon wrapper's attributes.
    const paths = (markup: string) => markup.match(/<path[^>]*>/g) ?? [];
    expect(paths(html)).toEqual(paths(pulse));
    expect(paths(html).length).toBeGreaterThan(0);
  });

  it("words the activity tooltip and compact popover", () => {
    expect(t("Server activity")).toBe("Server activity");
    expect(t("1 stream playing")).toBe("1 stream playing");
    expect(t("{count} streams playing", { count: 3 })).toBe("3 streams playing");
    expect(t("Paused")).toBe("Paused");
  });

  it("names running tasks when nobody is watching", async () => {
    const { receive, bridge } = createShim((request) =>
      receive({
        id: request.id,
        ok: true,
        result: {
          schema: "admin.activity.v1",
          available: true,
          streams: [],
          jobs: [{ id: "job-1", title: "Scanning Films" }],
          watchingCount: 0,
        },
      }),
    );
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <ServerActivityButton openTitle={() => {}} />
        </BridgeProvider>,
      );
    });
    // Each `act` flushes what the poll has answered so far.
    await vi.waitFor(async () => {
      await act(async () => new Promise((resolve) => setTimeout(resolve, 0)));
      expect(container.querySelector("button")?.getAttribute("aria-label")).toBe(
        "Server activity · 1 task running",
      );
    });
    act(() => root.unmount());
    container.remove();
  });

  it("shows a small poster for playing streams and keeps the glyph fallback", async () => {
    const snapshot: AppStateSnapshot = {
      schema: "app.state.v1",
      stage: "home",
      server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
      account: { id: "a1", username: "laura", isAdministrator: true, canCurateMetadata: false },
      profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
    };
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => {
      posts.push(request);
      const respond = (result: unknown) => receive({ id: request.id, ok: true, result });
      if (request.command === "admin.activity") {
        const open = (request.payload as { includeSessions?: boolean }).includeSessions === true;
        respond({
          schema: "admin.activity.v1",
          available: true,
          streams: open
            ? [
                {
                  itemID: "42",
                  posterURL: "http://10.10.0.2:8090/api/v2/item-posters/series-7?exp=1&sig=example",
                  mediaTitle: "Half Loop",
                  mediaType: "episode",
                  seriesTitle: "Severance",
                  seasonNumber: 1,
                  episodeNumber: 2,
                  isPaused: false,
                  detail: "Severance · S1 E2",
                },
                {
                  mediaTitle: "Good News",
                  mediaType: "movie",
                  isPaused: true,
                  detail: "Movie",
                },
              ]
            : [],
          jobs: [],
          watchingCount: 2,
        });
      } else if (request.command === "home.layout") {
        respond({
          schema: "home.state.v1",
          loading: "loaded",
          libraries: [],
          rows: [],
          featured: [],
        });
      } else if (request.command === "metadata.capabilities") {
        respond({ canCurate: false });
      } else {
        respond({});
      }
    });
    const client = new BridgeClient(bridge);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <AppShell snapshot={snapshot} />
        </BridgeProvider>,
      );
    });
    const trigger = container.querySelector(".astrid-activity-button") as HTMLButtonElement | null;
    expect(trigger).not.toBeNull();
    await act(async () => trigger?.click());
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 10));
    });

    expect(
      posts.some(
        (request) => (request.payload as { includeSessions?: boolean }).includeSessions === true,
      ),
    ).toBe(true);
    const popover = document.body.querySelector(".astrid-activity-popover");
    expect(popover).not.toBeNull();
    const poster = popover?.querySelector(".astrid-activity-row__poster img");
    expect(poster?.getAttribute("src")).toBe(
      "http://10.10.0.2:8090/api/v2/item-posters/series-7?exp=1&sig=example",
    );
    expect(poster?.getAttribute("alt")).toBe("");
    const skeleton = popover?.querySelector(".astrid-activity-row__poster .astrid-skeleton");
    expect(skeleton).not.toBeNull();
    await act(async () => {
      poster?.dispatchEvent(new Event("load"));
    });
    expect(popover?.querySelector(".astrid-activity-row__poster .astrid-skeleton")).toBeNull();
    const fallback = popover?.querySelector(".astrid-activity-row__icon");
    expect(fallback).not.toBeNull();
    expect(fallback?.closest(".astrid-activity-row")?.textContent).toContain("Good News");

    act(() => root.unmount());
  });
});

describe("server activity cadence", () => {
  afterEach(() => vi.useRealTimers());

  /** Answers each read only when told to, so a test can act during one. */
  async function mount(isLive: boolean) {
    vi.useFakeTimers();
    const pending: string[] = [];
    let reads = 0;
    const { receive, bridge } = createShim((request) => {
      reads += 1;
      pending.push(request.id);
    });
    const root = createRoot(document.body.appendChild(document.createElement("div")));
    await act(async () =>
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <ServerActivityButton openTitle={() => {}} />
        </BridgeProvider>,
      ),
    );
    const advance = (ms: number) => act(async () => vi.advanceTimersByTimeAsync(ms));
    const answer = (available = true) =>
      act(async () => {
        const id = pending.shift();
        if (!id) throw new Error("nothing is being read");
        receive({
          id,
          ok: true,
          result: {
            schema: "admin.activity.v1",
            available,
            streams: [],
            jobs: [],
            watchingCount: 0,
            isLive,
          },
        });
      });
    const announce = () =>
      act(async () => receive({ event: "admin.activityChanged", payload: {} }));
    await advance(0);
    return { reads: () => reads, advance, answer, announce, root };
  }

  it("reads on an event and rarely otherwise while events arrive", async () => {
    const { reads, advance, answer, announce, root } = await mount(true);
    await answer();
    await advance(119_000);
    expect(reads()).toBe(1);
    await announce();
    expect(reads()).toBe(2);
    await answer();
    await advance(119_000);
    expect(reads()).toBe(2);
    await advance(1_000);
    expect(reads()).toBe(3);
    act(() => root.unmount());
  });

  it("keeps polling without events", async () => {
    const { reads, advance, answer, root } = await mount(false);
    await answer();
    await advance(30_000);
    expect(reads()).toBe(2);
    act(() => root.unmount());
  });

  it("reads once more for changes announced during a read", async () => {
    const { reads, answer, announce, root } = await mount(true);
    await announce();
    await announce();
    expect(reads()).toBe(1);
    await answer();
    expect(reads()).toBe(2);
    await answer();
    expect(reads()).toBe(2);
    act(() => root.unmount());
  });

  it("stops for good once the server refuses the profile", async () => {
    const { reads, advance, answer, announce, root } = await mount(true);
    await answer(false);
    await announce();
    await advance(300_000);
    expect(reads()).toBe(1);
    act(() => root.unmount());
  });
});
