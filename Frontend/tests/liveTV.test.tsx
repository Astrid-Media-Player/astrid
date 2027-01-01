import { currentToasts } from "../src/components/common/toasts";
import { act, createRef, type ReactNode } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { AppearanceContext, type Appearance } from "../src/appearance";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type {
  LiveTVHomeRow,
  LiveTVItem,
  LiveTVLineup,
  LiveTVPage,
  LiveTVProgram,
  LiveTVState,
} from "../src/bridge/types";
import { channelInitials } from "../src/features/liveTV/ChannelLogo";
import { guideHours, guideTarget } from "../src/features/liveTV/GuideView";
import { LiveTVSheet } from "../src/features/liveTV/LiveTVSheet";
import { useCommandState } from "../src/hooks/useCommandState";
import {
  HomeLiveTVRows,
  LiveTVScreen,
  searchesLiveTV,
  useLogoLabels,
} from "../src/features/liveTV";
import { SearchField } from "../src/features/search/SearchField";
import { SearchScreen } from "../src/features/search/SearchScreen";
import {
  dayLabel,
  nextProgramChange,
  sourceFilter,
  sourceValue,
  timeLeft,
} from "../src/features/liveTV/liveTVText";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const MINUTE = 60_000;
// A half-hour boundary, so the guide opens on it.
const START = Date.UTC(2026, 0, 2, 18, 0);
const NOW = START + 10 * MINUTE;

const program = (id: string, change: Partial<LiveTVProgram> = {}): LiveTVProgram => ({
  id,
  title: `Programme ${id}`,
  startMs: START,
  endMs: START + 30 * MINUTE,
  isNew: false,
  isLiveBroadcast: false,
  isUnlisted: false,
  ...change,
});

const item = (id: string, change: Partial<LiveTVItem> = {}): LiveTVItem => ({
  channel: {
    id,
    name: `Channel ${id}`,
    number: id,
    isLive: false,
    isFavorite: false,
    isPlayable: true,
  },
  now: program(`now-${id}`),
  next: program(`next-${id}`, { startMs: START + 30 * MINUTE, endMs: START + 60 * MINUTE }),
  ...change,
});

const page = (change: Partial<LiveTVPage> = {}): LiveTVPage => ({
  offset: 0,
  total: 2,
  hasMore: false,
  revision: "a",
  isPartial: false,
  clockOffsetMs: 0,
  timeZone: "UTC",
  ...change,
});

const lineup: LiveTVLineup = {
  collections: [
    { id: "c1", name: "House", channelCount: 3, isHidden: false },
    { id: "c2", name: "Hidden", channelCount: 1, isHidden: true },
  ],
  groups: [{ name: "Sport", channelCount: 4 }],
  clockOffsetMs: 0,
  timeZone: "UTC",
};

const homeRow: LiveTVHomeRow = {
  id: "r1",
  title: "",
  source: "favorites",
  itemLimit: 20,
  isOwn: false,
  isHidden: false,
  isAvailable: true,
  items: [item("1")],
};

type Answers = Record<string, (payload: Record<string, unknown>) => unknown>;

let root: Root;
let container: HTMLDivElement;
let sent: { command: string; payload: Record<string, unknown> }[];
let receive: (message: never) => void;

const toast = () => currentToasts().slice(-1)[0]?.message;
const text = () => document.body.textContent ?? "";
const labelled = (label: string) =>
  document.querySelector<HTMLElement>(`[aria-label="${label}"]`) as HTMLElement;
const button = (name: string) =>
  Array.from(document.querySelectorAll("button")).find(
    (element) => element.textContent?.trim() === name,
  ) as HTMLButtonElement;
const settle = (ms = 0) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));
const press = (element: HTMLElement) => act(async () => element.click());
const emit = (event: string, payload: unknown) =>
  act(async () => {
    receive({ event, payload } as never);
    await vi.advanceTimersByTimeAsync(0);
  });
const requests = (command: string) => sent.filter((request) => request.command === command);

/** The page under a viewer's own card settings, as the shell provides them. */
const withCards = (appearance: Appearance, page: () => ReactNode) => () => (
  <AppearanceContext.Provider value={appearance}>{page()}</AppearanceContext.Provider>
);

async function show(element: () => ReactNode, answers: Answers) {
  const all: Answers = {
    "tv.state": () => ({ availability: "available", playsLiveSources: true, hasHomeRows: true }),
    "tv.lineup": () => lineup,
    "tv.onNow": () => ({ items: [item("1"), item("2")], page: page() }),
    ...answers,
  };
  const shim = createShim((request) => {
    sent.push(request as never);
    const answer = all[request.command];
    queueMicrotask(() => {
      try {
        shim.receive({
          id: request.id,
          ok: true,
          result: answer?.((request.payload ?? {}) as Record<string, unknown>) ?? {},
        } as never);
      } catch (error) {
        shim.receive({
          id: request.id,
          ok: false,
          error: { code: "internal_error", message: (error as Error).message },
        } as never);
      }
    });
  });
  receive = shim.receive as never;
  const client = new BridgeClient(shim.bridge);
  await act(async () => root.render(<BridgeProvider bridge={client}>{element()}</BridgeProvider>));
  await settle(1);
}

function TestLiveTVScreen(props: Partial<Parameters<typeof LiveTVScreen>[0]>) {
  const lineupState = useCommandState<LiveTVLineup>(Commands.liveTVLineup);
  return (
    <LiveTVScreen
      lineup={lineupState.data}
      openTitle={() => {}}
      onFilterChange={() => {}}
      {...props}
    />
  );
}

const screen =
  (props: Partial<Parameters<typeof LiveTVScreen>[0]> = {}) =>
  () => <TestLiveTVScreen {...props} />;
const sheet = () => <LiveTVSheet lineup={lineup} homeSections={[]} onClose={() => {}} />;

beforeEach(() => {
  vi.useFakeTimers({ now: NOW });
  localStorage.clear();
  sent = [];
  container = document.createElement("div");
  document.body.appendChild(container);
  root = createRoot(container);
});

afterEach(() => {
  act(() => root.unmount());
  container.remove();
  vi.useRealTimers();
});

describe("Live TV words", () => {
  it("says how long is left", () => {
    expect(timeLeft(NOW + 1, NOW)).toBe("1 min left");
    expect(timeLeft(NOW + 60 * MINUTE, NOW)).toBe("1h left");
    expect(timeLeft(NOW + 95 * MINUTE, NOW)).toBe("1h 35m left");
    expect(timeLeft(NOW, NOW)).toBeUndefined();
  });

  it("names days in the viewer's zone", () => {
    expect(dayLabel(NOW, NOW, "UTC")).toBe("Today");
    // 18:10 in London is already tomorrow in Auckland.
    expect(dayLabel(NOW + 6 * 60 * MINUTE, NOW, "Pacific/Auckland")).toBe("Today");
    expect(dayLabel(NOW + 6 * 60 * MINUTE, NOW, "UTC")).toBe("Tomorrow");
  });

  it("marks a channel without a logo by its initials", () => {
    expect(channelInitials("Movies Marathon")).toBe("MM");
    expect(channelInitials("planet")).toBe("PL");
    expect(channelInitials("BBC – Two")).toBe("BT");
  });

  it("turns the picker's one value into one filter and back", () => {
    for (const value of ["all", "favorites", "collection:c1", "group:a:b"]) {
      expect(sourceValue(sourceFilter(value))).toBe(value);
    }
  });

  it("shows as many hours as the page can read", () => {
    expect(guideHours(0)).toBe(3);
    expect(guideHours(600)).toBe(1.5);
    expect(guideHours(1040)).toBe(2.5);
    expect(guideHours(9000)).toBe(6);
  });

  it("knows when the first programme on show ends", () => {
    expect(
      nextProgramChange([item("1"), item("2", { now: program("x", { endMs: NOW + 5 }) })]),
    ).toBe(NOW + 5);
    expect(nextProgramChange([])).toBeUndefined();
  });
});

describe("Live TV page", () => {
  it.each<[LiveTVState["availability"], string, boolean]>([
    ["disabled", "Live TV is turned off", true],
    ["notConfigured", "isn't set up yet", true],
    ["notAllowed", "No channels for this profile", true],
    ["unsupported", "doesn't have Live TV", false],
  ])("explains a server where it is %s", async (availability, words, canTurnOn) => {
    const onOpenAdmin = vi.fn();
    await show(screen({ onOpenAdmin }), {
      "tv.state": () => ({ availability, playsLiveSources: false, hasHomeRows: false }),
    });
    expect(text()).toContain(words);
    expect(Boolean(button("Open admin panel"))).toBe(canTurnOn);
    expect(requests("tv.onNow")).toHaveLength(0);
  });

  it("tells an admin what to do and everyone else who to ask", async () => {
    const answers: Answers = { "tv.state": () => ({ availability: "disabled" }) };
    await show(screen({ onOpenAdmin: () => {} }), answers);
    expect(text()).toContain("Turn it on in the admin panel");
    await show(screen({ onOpenAdmin: undefined }), answers);
    expect(text()).toContain("Your server admin can turn it on.");
  });

  it("holds the shape of the view that is coming", async () => {
    localStorage.setItem("astrid.liveTV.view", "guide");
    await show(screen({ filter: { programKind: "news" } }), {
      "tv.guide": () => ({
        startMs: START,
        endMs: START + 60 * MINUTE,
        rows: [],
        page: page({ total: 0, isPartial: true }),
      }),
    });
    expect(labelled("Loading guide")).toBeTruthy();
    expect(document.querySelectorAll(".astrid-guide__row").length).toBeGreaterThan(5);
  });

  it("opens by itself when the server turns it on", async () => {
    await show(screen(), {
      "tv.state": () => ({ availability: "disabled", playsLiveSources: false, hasHomeRows: false }),
    });
    await emit("tv.stateChanged", {
      availability: "available",
      playsLiveSources: true,
      hasHomeRows: true,
    });
    await settle(1);
    expect(text()).toContain("Programme now-1");
  });

  it("shows what is on, and plays the channel within its list", async () => {
    await show(screen({ filter: { group: "Sport" } }), {});
    expect(text()).toContain("20 min left");
    expect(text()).toContain("Next at 6:30 PM: Programme next-1");
    await press(labelled("Watch Channel 1"));
    expect(requests("tv.watch")[0]?.payload).toEqual({ group: "Sport", channelID: "1" });
  });

  it("shows the channel's mark when a programme's picture can't load", async () => {
    const now = program("a", { imageURL: "https://silo.test/a.webp" });
    await show(screen(), {
      "tv.onNow": () => ({ items: [item("1", { now })], page: page({ total: 1 }) }),
    });
    const picture = document.querySelector(".astrid-live-card__plate + img") as HTMLImageElement;
    await act(async () => void picture.dispatchEvent(new Event("error")));
    expect(document.querySelector(".astrid-live-card img")).toBeNull();
    expect(document.querySelector(".astrid-live-card__plate")?.textContent).toBe("C1");
  });

  it("fades one programme's picture into the next", async () => {
    let now = program("a", { imageURL: "https://silo.test/a.webp?sig=1" });
    await show(screen(), {
      "tv.onNow": () => ({ items: [item("1", { now })], page: page({ total: 1 }) }),
    });
    const pictures = () =>
      Array.from(document.querySelectorAll<HTMLImageElement>(".astrid-crossfade"));
    const shown = () => pictures().map((picture) => picture.dataset.shown === "true");
    expect(shown()).toEqual([true]);

    // A renewed signature is the same picture.
    now = program("a", { imageURL: "https://silo.test/a.webp?sig=2" });
    await emit("tv.changed", { lineupChanged: false });
    await settle(1);
    expect(pictures()).toHaveLength(1);
    expect(decodeURIComponent(pictures()[0]?.src ?? "")).toContain("sig=2");

    // The old one stays put until the new one is there to fade in over it.
    now = program("b", { imageURL: "https://silo.test/b.webp" });
    await emit("tv.changed", { lineupChanged: false });
    await settle(1);
    expect(shown()).toEqual([true, false]);
    await settle(2_000);
    expect(shown()).toEqual([true, false]);
    await act(async () => void pictures()[1]?.dispatchEvent(new Event("load")));
    expect(shown()).toEqual([true, true]);
    await settle(1_000);
    expect(pictures()).toHaveLength(1);

    // A programme without one fades out to the channel's mark.
    now = program("c");
    await emit("tv.changed", { lineupChanged: false });
    await settle(1);
    expect(shown()).toEqual([false]);
    await settle(1_000);
    expect(pictures()).toHaveLength(0);
  });

  it("names the channel on the picture and the programme below it", async () => {
    const now = program("a", {
      detail: "S1 E1 · Pilot",
      isNew: true,
      imageURL: "https://silo.test/a.webp",
    });
    const found = item("1", { now });
    found.channel = { ...found.channel, number: "7", matchTitle: now.title };
    await show(screen(), {
      "tv.onNow": () => ({ items: [found], page: page({ total: 1 }) }),
    });
    const part = (name: string) => document.querySelector(`.astrid-live-card__${name}`);
    expect(document.querySelector(".astrid-live-card .astrid-channel-chip")?.textContent).toBe(
      "Channel 1Ch 7",
    );
    expect(document.querySelectorAll(".astrid-live-card .astrid-play-disc")).toHaveLength(1);
    expect(part("heading")?.textContent).toBe(`${now.title}20 min left`);
    const lines = Array.from(
      document.querySelectorAll(".astrid-live-card .astrid-poster-card__subtitle"),
      (line) => line.textContent,
    );
    expect(lines[0]).toBe("NewS1 E1 · Pilot");
    // The title already says what the search found, so nothing repeats it.
    expect(lines.join()).not.toContain("On now");
  });

  it("never offers to play a channel this server can't", async () => {
    const channel = { ...item("1").channel, isPlayable: false };
    await show(screen(), {
      "tv.onNow": () => ({ items: [{ channel }], page: page({ total: 1 }) }),
    });
    expect((labelled("Watch Channel 1") as HTMLButtonElement).disabled).toBe(true);
    expect(text()).toContain("Your server can't play this");
    expect(document.querySelector(".astrid-play-disc")).toBeNull();
    expect(text()).toContain("Nothing on right now");
  });

  it("fills the heart at once and empties it again when the server refuses", async () => {
    let refuse = false;
    await show(withCards({ quick_actions_enabled: true }, screen()), {
      "tv.setFavorite": () => {
        if (refuse) throw new Error("no");
        return {};
      },
    });
    await press(labelled("Add Channel 1 to Favourites"));
    expect(labelled("Remove Channel 1 from Favourites")).toBeTruthy();
    expect(toast()).toBe("Added “Channel 1” to your favourites.");
    await press(labelled("Remove Channel 1 from Favourites"));
    expect(toast()).toBe("Removed “Channel 1” from your favourites.");
    refuse = true;
    await press(labelled("Add Channel 2 to Favourites"));
    await settle();
    expect(labelled("Add Channel 2 to Favourites")).toBeTruthy();
    expect(currentToasts().slice(-1)[0]).toMatchObject({
      message: "Could not add “Channel 2” to your favourites. No.",
      tone: "error",
    });
  });

  it("shows the heart only where the viewer wants buttons on cards", async () => {
    await show(screen(), {});
    expect(labelled("Add Channel 1 to Favourites")).toBeNull();
    const watchedOnly = { quick_actions_enabled: true, "ui.card_quick_actions": "watched" };
    await show(withCards(watchedOnly, screen()), {});
    expect(labelled("Add Channel 1 to Favourites")).toBeNull();
  });

  it("offers the channel watched last, but not over a filtered list", async () => {
    const answers = { "tv.lineup": () => ({ ...lineup, lastWatched: item("9") }) };
    await show(screen(), answers);
    expect(document.querySelector(".astrid-live-last")?.textContent).toContain("Channel 9");
    await press(document.querySelector(".astrid-live-last") as HTMLElement);
    expect(requests("tv.watch")[0]?.payload).toEqual({ channelID: "9" });
    await show(screen({ filter: { programKind: "news" } }), answers);
    expect(document.querySelector(".astrid-live-last")).toBeNull();
  });

  it("reads again as a programme ends and when the lineup changes", async () => {
    await show(screen(), {});
    expect(requests("tv.onNow")).toHaveLength(1);
    await settle(20 * MINUTE + 2_000);
    const afterEnd = requests("tv.onNow").length;
    expect(afterEnd).toBeGreaterThan(1);
    await emit("tv.changed", { lineupChanged: true });
    expect(requests("tv.onNow").length).toBe(afterEnd + 1);
  });

  describe("when the connection stops", () => {
    const lost = { list: false };
    const answers: Answers = {
      "tv.onNow": () => {
        if (lost.list) throw new Error("The server can't be reached");
        return { items: [item("1")], page: page({ total: 1 }) };
      },
    };
    beforeEach(() => {
      lost.list = false;
    });

    it("keeps the channels on show and brings them up to date afterwards", async () => {
      await show(screen(), answers);
      lost.list = true;
      await emit("tv.changed", { lineupChanged: false });
      expect(text()).toContain("Programme now-1");
      expect(text()).not.toContain("Unable to load channels");
      lost.list = false;
      const before = requests("tv.onNow").length;
      await emit("tv.changed", { lineupChanged: false });
      expect(requests("tv.onNow").length).toBe(before + 1);
    });

    it("reads a page that never loaded once the server is back", async () => {
      lost.list = true;
      await show(screen(), answers);
      expect(text()).toContain("Unable to load channels");
      lost.list = false;
      await emit("connection.restored", { playbackReacquired: false });
      await settle(1);
      expect(text()).toContain("Programme now-1");
    });

    it("reads again when told to during a read that is stuck", async () => {
      let release: (() => void) | undefined;
      await show(screen(), answers);
      // The shim answers at once, so the read is held back here instead.
      const send = BridgeClient.prototype.send;
      const held = vi.spyOn(BridgeClient.prototype, "send").mockImplementationOnce(
        () =>
          new Promise((_, reject) => {
            release = () => reject(new Error("timed out"));
          }) as never,
      );
      await emit("tv.changed", { lineupChanged: false });
      await emit("tv.changed", { lineupChanged: false });
      const before = requests("tv.onNow").length;
      await act(async () => {
        release?.();
        await vi.advanceTimersByTimeAsync(1);
      });
      expect(requests("tv.onNow").length).toBe(before + 1);
      held.mockRestore();
      expect(BridgeClient.prototype.send).toBe(send);
    });
  });

  it("says when nothing matches, and leads back to every channel", async () => {
    const onFilterChange = vi.fn();
    await show(screen({ filter: { programKind: "news" }, onFilterChange }), {
      "tv.onNow": () => ({ items: [], page: page({ total: 0 }) }),
    });
    expect(text()).toContain("No channels match");
    await press(button("Show all channels"));
    expect(onFilterChange).toHaveBeenCalledWith({});
  });

  it("names the filters that are on, a hidden collection's included, and removes one", async () => {
    const onFilterChange = vi.fn();
    const filter = { collectionID: "c2", programKind: "news" };
    await show(screen({ filter, onFilterChange }), {});
    expect(
      [...document.querySelectorAll(".astrid-filter-chip")].map((chip) => chip.textContent),
    ).toEqual(["Channels: Hidden", "Programme Type: News"]);
    await press(labelled("Remove Channels: Hidden"));
    expect(onFilterChange).toHaveBeenCalledWith({ programKind: "news" });
  });

  it("keeps looking while the server is still searching", async () => {
    await show(screen({ filter: { programKind: "news" } }), {
      "tv.onNow": () => ({ items: [], page: page({ total: 0, isPartial: true }) }),
    });
    expect(text()).not.toContain("No channels match");
    await settle(5_001);
    expect(requests("tv.onNow").length).toBeGreaterThan(1);
  });
});

describe("Live TV guide", () => {
  const cells = [
    { kind: "program", startMs: START, endMs: START + 30 * MINUTE, program: program("a") },
    { kind: "block", startMs: START + 30 * MINUTE, endMs: START + 60 * MINUTE, count: 12 },
    { kind: "unavailable", startMs: START + 60 * MINUTE, endMs: START + 180 * MINUTE },
  ];
  const answers: Answers = {
    "tv.guide": ({ startMs, endMs }) => ({
      startMs,
      endMs,
      rows: [
        { channel: item("1").channel, cells },
        { channel: item("2").channel, cells },
      ],
      page: page(),
    }),
    "tv.program": () => ({
      program: program("a"),
      genres: ["Drama"],
      credits: [],
      overview: "Story",
    }),
  };
  const openGuide = async (more: Answers = {}) => {
    localStorage.setItem("astrid.liveTV.view", "guide");
    await show(screen(), { ...answers, ...more });
  };
  const cellNamed = (name: string) =>
    Array.from(document.querySelectorAll<HTMLButtonElement>("[data-guide-cell]")).filter((cell) =>
      cell.textContent?.includes(name),
    );

  it("opens at this half hour and marks only what is on", async () => {
    await openGuide();
    expect(requests("tv.guide")[0]?.payload.startMs).toBe(START);
    const [on] = cellNamed("Programme a");
    expect(on?.dataset.on).toBe("true");
    // Ten of thirty minutes have been shown.
    expect(Number.parseFloat(on?.style.getPropertyValue("--elapsed") ?? "")).toBeCloseTo(33.3, 0);
    expect(cellNamed("12 short programmes")[0]?.dataset.on).toBeUndefined();
    expect(cellNamed("Nothing scheduled")[0]?.disabled).toBe(true);
  });

  it("pages through time and comes back to now", async () => {
    await openGuide();
    await press(labelled("Later"));
    await settle(1);
    const later = requests("tv.guide").slice(-1)[0]?.payload.startMs as number;
    expect(later).toBeGreaterThan(START);
    await press(button("Now"));
    await settle(1);
    expect(requests("tv.guide").slice(-1)[0]?.payload.startMs).toBe(START);
  });

  it("moves between programmes with the arrow keys", async () => {
    await openGuide();
    const [first, below] = cellNamed("Programme a");
    first?.focus();
    const key = (name: string) =>
      act(async () => {
        document.activeElement?.dispatchEvent(
          new KeyboardEvent("keydown", { key: name, bubbles: true }),
        );
      });
    await key("ArrowRight");
    expect(document.activeElement).toBe(cellNamed("12 short programmes")[0]);
    await key("ArrowDown");
    expect(document.activeElement).toBe(cellNamed("12 short programmes")[1]);
    await key("ArrowLeft");
    expect(document.activeElement).toBe(below);
  });

  it("folds a long description until the rest is asked for", async () => {
    const overview = "A long story. ".repeat(40).trim();
    await openGuide({
      "tv.program": () => ({ program: program("a"), genres: [], credits: [], overview }),
    });
    await press(cellNamed("Programme a")[0] as HTMLElement);
    await settle(20);
    const story = () => document.querySelector(".astrid-live-program__overview");
    expect(story()?.classList.contains("is-collapsed")).toBe(true);
    await press(button("Show more"));
    expect(story()?.classList.contains("is-collapsed")).toBe(false);
    expect(button("Show less")?.getAttribute("aria-expanded")).toBe("true");
  });

  it("shows a programme's rating and genres as its own page would", async () => {
    await openGuide({
      "tv.program": () => ({
        program: program("a", { rating: "TV-PG" }),
        genres: ["Drama", "Crime", "Mystery"],
        credits: [],
      }),
    });
    await press(cellNamed("Programme a")[0] as HTMLElement);
    await settle(20);
    const facts = () => document.querySelector(".astrid-live-program .astrid-detail__facts");
    expect(facts()?.querySelector(".astrid-detail__rating")?.textContent).toBe("TV-PG");
    expect(facts()?.textContent).toContain("Drama, Crime and more");
    await press(button("and more"));
    expect(facts()?.textContent).toContain("Drama, Crime, Mystery");
  });

  it("opens a programme's details, and its channel from there", async () => {
    await openGuide();
    await press(cellNamed("Programme a")[0] as HTMLElement);
    await settle(20);
    expect(document.querySelector('[role="dialog"]')?.textContent).toContain("Story");
    expect(
      document.querySelector(".astrid-live-program .astrid-channel-chip")?.textContent,
    ).toContain("Channel 1");
    expect(document.querySelector(".astrid-live-program__heading")?.textContent).toMatch(
      /^Programme a.* left$/,
    );
    await press(button("Watch now"));
    await settle(200);
    expect(requests("tv.watch")[0]?.payload).toEqual({ channelID: "1" });
    expect(document.querySelector('[role="dialog"]')).toBeNull();
  });
});

describe("Live TV on Home", () => {
  it("lists a row's channels and opens the page on them", async () => {
    const openLiveTV = vi.fn();
    await show(
      () => (
        <HomeLiveTVRows
          rows={[homeRow]}
          clockOffsetMs={0}
          openLiveTV={openLiveTV}
          openTitle={() => {}}
        />
      ),
      {},
    );
    expect(text()).toContain("Favourite channels");
    await press(button("See all"));
    expect(openLiveTV).toHaveBeenCalledWith({ favoritesOnly: true });
    await press(labelled("Watch Channel 1"));
    expect(requests("tv.watch")[0]?.payload).toEqual({ favoritesOnly: true, channelID: "1" });
  });

  it("saves the rows over the ones they were read from", async () => {
    await show(sheet, {
      "tv.homeRows": () => ({ rows: [homeRow], clockOffsetMs: 0, etag: '"7"' }),
    });
    expect(button("Save").disabled).toBe(true);
    await press(labelled("Show Favourite channels on Home"));
    await press(button("Save"));
    const { payload } = requests("tv.saveHomeRows")[0] ?? {};
    expect(payload?.etag).toBe('"7"');
    expect(payload?.rows).toEqual([expect.objectContaining({ id: "r1", isHidden: true })]);
  });

  it("puts logos in place of names, but only where there is one", async () => {
    localStorage.removeItem("astrid.liveTV.channelLabel");
    const now = program("a", { imageURL: "https://silo.test/a.webp" });
    const withLogo = item("1", { now });
    withLogo.channel = { ...withLogo.channel, logoURL: "https://silo.test/logo.webp" };
    let setLogoLabels: (logos: boolean) => void = () => {};
    const Setting = () => {
      [, setLogoLabels] = useLogoLabels();
      return null;
    };
    const livePage = screen();
    await show(() => [<Setting key="setting" />, <div key="page">{livePage()}</div>], {
      "tv.onNow": () => ({ items: [withLogo, item("2", { now })], page: page() }),
    });
    const chips = () => Array.from(document.querySelectorAll(".astrid-channel-chip"));
    const logo = () => chips()[0]?.querySelector("img") as HTMLImageElement;
    expect(chips()[0]?.textContent).toContain("Channel 1");
    // Settings opens over the page, and the cards behind it follow at once.
    await act(async () => setLogoLabels(true));
    // The name stands in until the logo is there.
    expect(chips()[0]?.getAttribute("aria-label")).toBe("Channel 1");
    expect(chips()[0]?.textContent).toContain("Channel 1");
    await act(async () => void logo().dispatchEvent(new Event("load")));
    expect(chips()[0]?.textContent).toBe("");
    expect(chips()[1]?.textContent).toContain("Channel 2");
    await act(async () => void logo().dispatchEvent(new Event("error")));
    expect(chips()[0]?.textContent).toContain("Channel 1");
    localStorage.removeItem("astrid.liveTV.channelLabel");
  });

  it("hides a collection at once", async () => {
    await show(sheet, {
      "tv.homeRows": () => ({ rows: [], clockOffsetMs: 0, etag: '"7"' }),
    });
    await press(button("Collections"));
    const toggle = Array.from(document.querySelectorAll<HTMLElement>('[role="switch"]'))[0];
    await press(toggle as HTMLElement);
    expect(requests("tv.setCollectionHidden")[0]?.payload).toEqual({
      collectionID: "c1",
      hidden: true,
    });
  });
});

describe("Live TV in Astrid's search", () => {
  const catalogue = {
    schema: "search.state.v1",
    query: "planet",
    scope: "video_with_episodes",
    loading: "loaded",
    items: [],
    people: [],
    total: 0,
    totalExact: true,
    hasMore: false,
    isLoadingMore: false,
    semanticUsed: false,
    offersFacets: false,
  };
  const answers: Answers = {
    "search.query": () => catalogue,
    "search.suggestions": () => ({
      scopes: [],
      scopesAvailable: false,
      topResults: [],
      people: [],
    }),
    "search.facets": () => ({ values: [] }),
  };
  const found = (change: Partial<LiveTVPage> = {}) => ({
    items: [
      item("1", {
        channel: {
          ...item("1").channel,
          matchTitle: "Planet Earth",
          matchStartMs: START + 60 * MINUTE,
        },
      }),
    ],
    page: page({ total: 1, ...change }),
  });
  const noop = () => {};
  const results =
    (props: Partial<Parameters<typeof SearchScreen>[0]> = {}) =>
    () => (
      <SearchScreen
        query="planet"
        hasLiveTV
        onScopeChange={noop}
        openTitle={noop}
        openPerson={noop}
        playCard={noop}
        {...props}
      />
    );
  const quick =
    (hasLiveTV = true) =>
    () => (
      <SearchField
        input={createRef<HTMLInputElement>() as never}
        value="planet"
        hasLiveTV={hasLiveTV}
        onChange={noop}
        onClear={noop}
        onSubmit={noop}
        scope="video_with_episodes"
        openTitle={noop}
        openPerson={noop}
        playCard={noop}
      />
    );
  const openQuick = async () => {
    await act(async () => document.querySelector("input")?.focus());
    await emit("search.previewStarted", "older query");
    expect(requests("tv.onNow")).toHaveLength(0);
    // The native preview model releases the channel read after its debounce.
    await emit("search.previewStarted", "planet");
  };

  it("leaves channels out of a search kept to films, series, episodes or a genre", () => {
    expect(searchesLiveTV("video_with_episodes")).toBe(true);
    expect(searchesLiveTV("all")).toBe(true);
    expect(searchesLiveTV("movie")).toBe(false);
    expect(searchesLiveTV("all", "Drama")).toBe(false);
  });

  it("shows channels when the catalogue has nothing, and plays from every channel", async () => {
    await show(results(), { ...answers, "tv.onNow": () => found() });
    await settle(1);
    expect(requests("tv.onNow")[0]?.payload.search).toBe("planet");
    expect(text()).toContain("Planet Earth at 7:00 PM");
    expect(text()).not.toContain("No results");
    expect(text()).not.toContain("0 results");
    await press(labelled("Watch Channel 1"));
    expect(requests("tv.watch")[0]?.payload).toEqual({ channelID: "1" });
  });

  it("brings in the rest of the channels where they are", async () => {
    await show(results(), {
      ...answers,
      "tv.onNow": ({ limit }) =>
        Number(limit) > 3
          ? { items: ["1", "2", "3", "4"].map((id) => item(id)), page: page({ total: 4 }) }
          : found({ total: 4, hasMore: true }),
    });
    await settle(1);
    expect(labelled("Watch Channel 4")).toBeNull();
    await press(button("Show more"));
    await settle(1);
    expect(labelled("Watch Channel 4")).toBeTruthy();
    expect(button("Show more")).toBeFalsy();
  });

  it("says there is nothing only once Live TV has finished looking", async () => {
    let isPartial = true;
    await show(results(), {
      ...answers,
      "tv.onNow": () => ({ items: [], page: page({ total: 0, isPartial }) }),
    });
    await settle(1);
    expect(text()).not.toContain("No results");
    isPartial = false;
    await settle(5_001);
    expect(text()).toContain("No results");
  });

  it("still answers when Live TV cannot, and never asks where there is none", async () => {
    const fails = () => {
      throw new Error("down");
    };
    await show(results(), { ...answers, "tv.onNow": fails });
    await settle(1);
    expect(text()).toContain("No results");
    sent = [];
    await show(results({ hasLiveTV: false }), answers);
    expect(requests("tv.onNow")).toHaveLength(0);
  });

  it("offers a few channels in the quick results", async () => {
    await show(quick(), { ...answers, "tv.onNow": () => found() });
    await openQuick();
    expect(requests("tv.onNow")[0]?.payload).toMatchObject({ search: "planet", limit: 3 });
    const row = document.querySelector<HTMLElement>(".quick-row button");
    expect(row?.textContent).toContain("Planet Earth at 7:00 PM");
    await press(row as HTMLElement);
    expect(requests("tv.watch")[0]?.payload).toEqual({ channelID: "1" });
    expect(document.querySelector("#quick-search")?.hasAttribute("data-open")).toBe(false);
  });

  it("names channels in the search box only where there are some", async () => {
    await show(quick(), answers);
    expect(document.querySelector("input")?.placeholder).toBe(
      "Search titles, people and channels…",
    );
    await show(quick(false), answers);
    expect(document.querySelector("input")?.placeholder).toBe("Search titles and people…");
  });
});

describe("guide arrow destinations", () => {
  it("skips gaps and unavailable rows, keeping Tab and edges alone", () => {
    const guide = document.createElement("div");
    function row() {
      const element = document.createElement("div");
      element.dataset.guideRow = "";
      guide.append(element);
      return (start: number, end: number, disabled = false) => {
        const button = document.createElement("button");
        Object.assign(button.dataset, { guideCell: "", start, end });
        button.disabled = disabled;
        button.checkVisibility = () => !button.hidden;
        element.append(button);
        return button;
      };
    }
    const top = row();
    const first = top(0, 10);
    top(10, 20, true);
    top(20, 25).hidden = true;
    const current = top(25, 30);
    row()(0, 60, true);
    const bottom = row();
    const earlier = bottom(0, 10);
    bottom(10, 28, true);
    const later = bottom(28, 60);
    expect(guideTarget(first, "ArrowRight")).toBe(current);
    expect(guideTarget(current, "ArrowLeft")).toBe(first);
    expect(guideTarget(current, "ArrowDown")).toBe(later);
    expect(guideTarget(later, "ArrowUp")).toBe(current);
    expect(guideTarget(first, "ArrowDown")).toBe(earlier);
    expect(guideTarget(current, "ArrowRight")).toBeUndefined();
    expect(guideTarget(current, "Tab")).toBeUndefined();
    later.disabled = true;
    expect(guideTarget(current, "ArrowDown")).toBe(earlier);
    earlier.disabled = true;
    expect(guideTarget(current, "ArrowDown")).toBeUndefined();
  });
});
