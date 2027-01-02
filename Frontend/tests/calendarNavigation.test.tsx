import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { currentToasts } from "../src/components/common/toasts";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands, type BridgeRequest, type CalendarEvent } from "../src/bridge/types";
import { CalendarScreen, CALENDAR_HIGHLIGHT_MS } from "../src/features/home/CalendarScreen";
import type { CalendarTarget } from "../src/features/home/calendar";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const premiere: CalendarEvent = {
  type: "episode",
  title: "Severance",
  content_id: "episode:severance-s02e01",
  series_id: "series:severance",
  season_number: 2,
  episode_number: 1,
  watched: false,
  badges: ["season_premiere"],
  air_at: "2026-01-10T02:00:00.000Z",
};

const scrollIntoView = vi.fn();

async function flush() {
  for (let i = 0; i < 6; i++) await Promise.resolve();
}

async function mountCalendar(
  target: CalendarTarget | undefined,
  events: { date: string; items: CalendarEvent[] }[],
  libraries: { id: string; name: string; kind: "movies" }[] = [],
  refuses: () => boolean = () => false,
) {
  vi.useFakeTimers();
  vi.setSystemTime(new Date(2026, 0, 9, 12));
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    if (request.command !== Commands.calendarMonth) return;
    posts.push(request);
    queueMicrotask(() =>
      receive(
        refuses()
          ? { id: request.id, ok: false, error: { code: "internal_error", message: "No answer." } }
          : { id: request.id, ok: true, result: { events } },
      ),
    );
  });
  const onChange = vi.fn();
  const onTargetHandled = vi.fn();
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <CalendarScreen
          libraries={libraries}
          library={libraries[0]?.id}
          openTitle={() => {}}
          selected={target?.date.slice(0, 7)}
          target={target}
          onChange={onChange}
          onTargetHandled={onTargetHandled}
        />
      </BridgeProvider>,
    );
    await flush();
  });
  return { container, root, posts, onChange, onTargetHandled };
}

function optionsTrigger(container: HTMLElement) {
  return container.querySelector<HTMLButtonElement>('button[aria-haspopup="dialog"]')!;
}

async function openOptions(container: HTMLElement) {
  const trigger = optionsTrigger(container);
  trigger.focus();
  await act(async () => trigger.click());
  return document.querySelector<HTMLElement>('[role="dialog"][aria-label="Calendar options"]')!;
}

function namedButton(container: HTMLElement, name: string) {
  return Array.from(container.querySelectorAll("button")).find(
    (button) => button.textContent === name,
  )!;
}

describe("calendar navigation target", () => {
  const originalScroll = HTMLElement.prototype.scrollIntoView;
  beforeEach(() => {
    localStorage.clear();
    scrollIntoView.mockReset();
    HTMLElement.prototype.scrollIntoView = scrollIntoView;
  });

  afterEach(() => {
    HTMLElement.prototype.scrollIntoView = originalScroll;
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("keeps the current scope visible, with keyboard access to options even without libraries", async () => {
    const { container, root, posts } = await mountCalendar(undefined, []);
    expect(container.querySelectorAll(".astrid-filters__bar")).toHaveLength(1);
    expect(container.querySelector('[aria-label="Search releases"]')).not.toBeNull();
    const trigger = optionsTrigger(container);
    expect(trigger.textContent).toBe("Following");
    expect(trigger.getAttribute("aria-expanded")).toBe("false");
    trigger.focus();
    await act(async () => {
      trigger.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true }));
    });
    const panel = document.querySelector<HTMLElement>(
      '[role="dialog"][aria-label="Calendar options"]',
    )!;
    expect(document.activeElement).toBe(namedButton(panel, "Following"));
    expect(panel.querySelector(".astrid-filter-panel__row")).toBeNull();
    await act(async () => {
      namedButton(panel, "Trending").click();
      await flush();
    });
    expect(trigger.textContent).toBe("Trending");
    expect(posts[posts.length - 1]?.payload).toMatchObject({ filter: "trending" });
    await act(async () => {
      panel.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    expect(trigger.getAttribute("aria-expanded")).toBe("false");
    expect(document.activeElement).toBe(trigger);
    await act(async () => root.unmount());
  });

  it("removes an active library directly from the toolbar", async () => {
    const { container, root, onChange } = await mountCalendar(
      undefined,
      [],
      [
        { id: "1", name: "Films", kind: "movies" },
        { id: "2", name: "Kids", kind: "movies" },
      ],
    );
    const remove = container.querySelector<HTMLButtonElement>(
      '[aria-label="Remove Library: Films"]',
    )!;
    await act(async () => remove.click());
    expect(onChange).toHaveBeenCalledWith(undefined, undefined);
    expect(document.activeElement).toBe(optionsTrigger(container));
    await act(async () => root.unmount());
  });

  it("keeps the release label and watched state when switching from artwork to episode details", async () => {
    const { container, root, posts } = await mountCalendar(undefined, [
      {
        date: "2026-01-10",
        items: [{ ...premiere, watched: true, poster_url: "astrid-artwork://poster" }],
      },
    ]);
    const heading = container.querySelector("h2");
    expect(heading?.textContent).toContain("2026");
    expect(heading?.querySelector("span")?.textContent).toBe("2026");
    expect(container.querySelector('[aria-current="date"] time')?.textContent).toBe("9");
    const poster = container.querySelector(".posters .watched");
    expect(poster?.querySelector("img")).not.toBeNull();
    const label = poster?.getAttribute("aria-label");
    expect(label).toContain("Severance · S2E1");
    expect(label).toContain("Watched");
    const panel = await openOptions(container);
    await act(async () => namedButton(panel, "Text").click());
    const entry = container.querySelector(".text .watched");
    expect(entry?.getAttribute("aria-label")).toBe(label);
    expect(entry?.querySelector("small")?.textContent).toBe("S2E1");
    expect(posts).toHaveLength(1);
    await act(async () => root.unmount());
  });

  it("selects the day, scrolls to the entry and highlights it temporarily", async () => {
    const { container, root, posts, onTargetHandled } = await mountCalendar(
      { date: "2026-01-10", contentIDs: [premiere.content_id] },
      [{ date: "2026-01-10", items: [premiere] }],
    );
    const payload = posts[0]?.payload as { filter?: string } | undefined;
    expect(payload?.filter).toBe("everything");
    expect(onTargetHandled).toHaveBeenCalledTimes(1);
    expect(container.querySelector('section[data-selected="true"]')?.textContent).toContain("10");
    const highlighted = container.querySelector<HTMLButtonElement>("button[data-highlighted]");
    expect(highlighted?.textContent).toContain("Severance");
    expect(scrollIntoView.mock.instances).toEqual([highlighted]);
    expect(posts).toHaveLength(1);

    await act(async () => {
      vi.advanceTimersByTime(CALENDAR_HIGHLIGHT_MS);
      await flush();
    });
    expect(container.querySelector("button[data-highlighted]")).toBeNull();
    expect(container.querySelector('section[data-selected="true"]')).not.toBeNull();
    await act(async () => root.unmount());
  });

  it("targets only the requested day and episodes in the next month", async () => {
    const other = { ...premiere, content_id: "other" };
    const { root, container, posts } = await mountCalendar(
      { date: "2026-02-07", contentIDs: [premiere.content_id] },
      [
        { date: "2026-02-01", items: [premiere] },
        { date: "2026-02-07", items: [other, premiere] },
      ],
    );
    expect(posts.map((post) => post.payload)).toEqual([{ month: "2026-02", filter: "everything" }]);
    const day = container.querySelector("section[data-selected]");
    expect(day?.querySelector("time")?.dateTime).toBe("2026-02-07");
    expect(container.querySelectorAll("[data-highlighted]")).toHaveLength(1);
    expect(scrollIntoView.mock.instances).toEqual([day?.querySelectorAll("button")[1]]);
    await act(async () => root.unmount());
  });

  it("goes to the day gracefully when the entry is no longer available", async () => {
    const { container, root, onTargetHandled } = await mountCalendar(
      { date: "2026-01-10", contentIDs: ["episode:severance-s02e09"] },
      [],
    );
    expect(onTargetHandled).toHaveBeenCalledTimes(1);
    expect(container.querySelector("button[data-highlighted]")).toBeNull();
    expect(container.querySelector('section[data-selected="true"]')).not.toBeNull();
    expect(scrollIntoView.mock.instances).toEqual([
      container.querySelector("section[data-selected]"),
    ]);
    await act(async () => root.unmount());
  });

  it("overrides a saved filter only for the target view", async () => {
    localStorage.setItem("astrid.calendar.filter", "following");
    const { root, posts } = await mountCalendar(
      { date: "2026-01-10", contentIDs: [premiere.content_id] },
      [{ date: "2026-01-10", items: [premiere] }],
    );
    const payload = posts[0]?.payload as { filter?: string } | undefined;
    expect(payload?.filter).toBe("everything");
    expect(localStorage.getItem("astrid.calendar.filter")).toBe("following");
    await act(async () => root.unmount());
  });

  it("names the library on show and leads back to all of them when it has nothing", async () => {
    const { container, root, onChange } = await mountCalendar(
      undefined,
      [],
      [
        { id: "1", name: "Films", kind: "movies" },
        { id: "2", name: "Kids", kind: "movies" },
      ],
    );
    expect(container.querySelector('button[aria-label="Library: Films"]')).toBeNull();
    const panel = await openOptions(container);
    expect(panel.querySelector('button[aria-label="Library: Films"]')).not.toBeNull();
    await act(async () => optionsTrigger(container).click());
    expect(container.querySelector(".astrid-filter-chip")?.textContent).toBe("Library: Films");
    const all = Array.from(container.querySelectorAll("button")).find(
      (button) => button.textContent === "Show all libraries",
    );
    await act(async () => all!.click());
    expect(onChange).toHaveBeenCalledWith(undefined, undefined);
    await act(async () => root.unmount());
  });

  it("says the calendar was refreshed only when it was", async () => {
    let refuses = false;
    const { container, root } = await mountCalendar(undefined, [], [], () => refuses);
    const refresh = async () => {
      const panel = await openOptions(container);
      await act(async () => {
        namedButton(panel, "Refresh").click();
        await flush();
      });
      expect(panel.isConnected).toBe(false);
      expect(document.activeElement).toBe(optionsTrigger(container));
    };
    await refresh();
    expect(currentToasts()).toMatchObject([
      { message: "The calendar has been refreshed.", tone: "success" },
    ]);
    refuses = true;
    await refresh();
    expect(currentToasts()).toMatchObject([
      {
        message: "Could not refresh the calendar.",
        tone: "error",
        action: { label: "Try again" },
      },
    ]);
    await act(async () => root.unmount());
  });

  it("says nothing is scheduled only once the month has loaded", async () => {
    vi.useFakeTimers();
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => {
      if (request.command === Commands.calendarMonth) posts.push(request);
    });
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <CalendarScreen libraries={[]} openTitle={() => {}} onChange={() => {}} />
        </BridgeProvider>,
      );
    });
    expect(container.textContent).not.toContain("Nothing scheduled");
    await act(async () => void vi.advanceTimersByTime(300));
    expect(container.textContent).toContain("Loading…");
    await act(async () => receive({ id: posts[0]!.id, ok: true, result: { events: [] } }));
    expect(container.textContent).toContain("Nothing scheduled this month");
    await act(async () => root.unmount());
  });
});
