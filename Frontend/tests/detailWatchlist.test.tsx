import { ToastHost } from "../src/components/common/Toast";
import { afterEach, describe, expect, it, vi } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { AudiobookDetailView, chapterMenuItems } from "../src/features/detail/AudiobookDetailView";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type {
  BridgeRequest,
  CalendarMonth,
  TitleDetailPayload,
  TitleDetailState,
} from "../src/bridge/types";
import { createTitleActionQueue } from "../src/features/detail/titleActionQueue";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function detail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return {
    id: "movie:heat-1995",
    kind: "movie",
    title: "Heat",
    overview: "A crew of thieves.",
    tagline: "",
    genres: ["Crime"],
    backdropURL: undefined,
    posterURL: undefined,
    runtimeMinutes: 170,
    year: 1995,
    contentRating: "R",
    seasonCount: undefined,
    episodeCount: undefined,
    airDate: "",
    showStatus: "",
    seasonNumber: undefined,
    episodeNumber: undefined,
    seriesID: undefined,
    seriesTitle: "",
    cast: [],
    viewerState: { played: false, isFavorite: false, inWatchlist: false },
    rollup: undefined,
    isSeries: false,
    isEpisode: false,
    hasParentSeries: false,
    isFullyWatched: false,
    isSeriesWatched: false,
    playLabel: "Play",
    playUnavailableReason: undefined,
    ...overrides,
  };
}

function state(overrides: Partial<TitleDetailState> = {}): TitleDetailState {
  return {
    schema: "title.state.v1",
    loading: "loaded",
    itemID: "movie:heat-1995",
    detail: detail(),
    seasons: [],
    episodesBySeason: {},
    isLoadingSeasons: false,
    isLoadingEpisodes: false,
    isLoadingCast: false,
    similar: [],
    isApplyingAction: false,
    ...overrides,
  };
}

function mount() {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  return { posts, receive, bridge, container, root };
}

async function mountWith(
  payload: TitleDetailState,
  onWatchlistChanged?: (itemID: string, inWatchlist: boolean) => void,
) {
  const harness = mount();
  await act(async () => {
    harness.root.render(
      <BridgeProvider bridge={new BridgeClient(harness.bridge)}>
        <TitleDetailScreen
          itemID={payload.itemID}
          openPerson={() => {}}
          openTitle={() => {}}
          onWatchlistChanged={onWatchlistChanged}
        />
        <ToastHost />
      </BridgeProvider>,
    );
  });
  await act(async () => {
    harness.receive({ id: harness.posts[0]!.id, ok: true, result: payload });
  });
  return harness;
}

async function openWatchlistItem(container: HTMLElement) {
  const actions = container.querySelector(".astrid-detail__actions");
  expect(actions?.textContent).not.toContain("Watchlist");
  const trigger = actions?.querySelector<HTMLButtonElement>('button[aria-label*="Watchlist"]');
  if (!trigger) throw new Error("watchlist button not rendered");
  return trigger;
}

async function toggleWatchlist(container: HTMLElement) {
  const button = await openWatchlistItem(container);
  await act(async () => button.click());
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Audiobook detail", () => {
  function renderBook(
    title: string,
    fields: Partial<NonNullable<TitleDetailPayload["audiobook"]>>,
  ) {
    return renderToStaticMarkup(
      <AudiobookDetailView
        detail={detail({ kind: "audiobook", title, overview: "", genres: [], year: undefined })}
        book={{
          authors: [],
          narrators: [],
          narrations: [],
          chapters: [],
          hasResume: false,
          playable: true,
          ...fields,
        }}
        offline={false}
        openTitle={vi.fn()}
        setWatched={vi.fn()}
        setFavorite={vi.fn()}
      />,
    );
  }

  it("keeps copying available and offers resume only for the saved chapter", () => {
    expect(chapterMenuItems(true, false).map((item) => item.label)).toEqual([
      "Resume Chapter",
      "Play from Beginning",
      "Copy Chapter Title",
      "Copy Timestamp",
    ]);
    expect(chapterMenuItems(true, false).map((item) => item.icon)).toEqual([
      "play",
      "restart",
      "copy",
      "timestamp",
    ]);
    expect(chapterMenuItems(false, true)).toEqual([
      { id: "play", icon: "play", label: "Play Chapter", disabled: true },
      { id: "title", icon: "copy", label: "Copy Chapter Title", separatorBefore: true },
      { id: "timestamp", icon: "timestamp", label: "Copy Timestamp" },
    ]);
  });

  it("keeps full titles, native listening labels and precise chapter times", () => {
    const title = "LongMixedCaseTitle".repeat(100);
    const markup = renderBook(title, {
      durationLabel: "25 hr 1 min",
      remainingLabel: "8 hr 20 min",
      hasResume: true,
      currentChapter: 1,
      chapterElapsed: 65,
      chapterProgress: 0.25,
      chapters: [
        { title: "Introduction", start: 0, duration: 120 },
        { title, start: 120, duration: 260 },
        { title: "", start: 380 },
      ],
    });
    expect(markup).toContain(title);
    expect(markup).toContain('title="' + title + '"');
    expect(markup).toContain("25 hr 1 min");
    expect(markup).toContain("8 hr 20 min left");
    expect(markup).toContain("1:05 elapsed");
    expect(markup).toContain("4:20");
    expect(markup).toContain("width:25%");
    expect(markup).toContain("Chapter 3");
    expect(markup.match(/aria-haspopup="menu"/g)).toHaveLength(3);
    expect(markup).toContain('aria-current="true"');
    expect(markup).toContain('aria-label="Finished"');
  });

  it("omits unknown times and explains a missing chapter list", () => {
    const markup = renderBook("i, Robot", { playable: false });
    expect(markup).toContain("i, Robot");
    expect(markup).toContain("No chapters available.");
    expect(markup).toContain("This audiobook is unavailable.");
    expect(markup).not.toContain("0:00");
    expect(markup).not.toContain("Narrated by");
  });
});

describe("Title detail runtime", () => {
  it.each([
    [59, "59 min"],
    [60, "1h"],
    [61, "1h 1m"],
    [120, "2h"],
  ] as const)("formats %i minutes as %s", async (runtimeMinutes, expected) => {
    const { container, root } = await mountWith(state({ detail: detail({ runtimeMinutes }) }));
    const labels = Array.from(
      container.querySelectorAll(".astrid-detail__facts span"),
      (span) => span.textContent,
    );
    expect(labels).toContain(expected);
    await act(async () => root.unmount());
  });
});

describe("Title detail series playback", () => {
  it("keeps Play visible and disabled when no episode is available", async () => {
    const reason = "This title has no episodes to play";
    const { container, root } = await mountWith(
      state({
        itemID: "series:empty",
        detail: detail({
          id: "series:empty",
          kind: "series",
          isSeries: true,
          episodeCount: 0,
          playLabel: undefined,
          playUnavailableReason: reason,
        }),
      }),
    );
    const button = container.querySelector<HTMLButtonElement>(
      '.astrid-detail__actions button[data-variant="primary"]',
    );
    expect(button?.textContent).toBe("Play");
    expect(button?.disabled).toBe(true);
    expect(container.textContent).toContain(reason);
    await act(async () => root.unmount());
  });
});

it("keeps the upcoming episode and overview independently mounted for the same series", async () => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date(2026, 0, 9, 12));
  const errors = vi.spyOn(console, "error");
  const itemID = "series:severance";
  const overview = "Employees divide their work and personal memories.";
  try {
    const { container, root, posts, receive } = await mountWith(
      state({
        itemID,
        detail: detail({
          id: itemID,
          title: "Severance",
          kind: "series",
          isSeries: true,
          overview,
        }),
      }),
    );
    try {
      const request = posts.find((post) => post.command === Commands.calendarMonth);
      expect(request?.payload).toMatchObject({ month: "2026-01" });
      const result: CalendarMonth = {
        events: [
          {
            date: "2026-01-10",
            items: [
              {
                type: "episode",
                title: "Severance",
                content_id: "episode:severance-s02e01",
                series_id: itemID,
                season_number: 2,
                episode_number: 1,
                watched: false,
                badges: [],
                air_at: "2026-01-10T02:00:00.000Z",
              },
            ],
          },
        ],
      };
      await act(async () => {
        receive({ id: request!.id, ok: true, result });
      });
      expect(container.querySelector(".astrid-detail__upcoming")?.textContent).toContain("S2 E1");
      expect(container.querySelector(".astrid-detail__overview")?.textContent).toBe(overview);
      expect(errors.mock.calls.some(([message]) => String(message).includes("same key"))).toBe(
        false,
      );
    } finally {
      await act(async () => root.unmount());
    }
  } finally {
    errors.mockRestore();
    vi.useRealTimers();
  }
});

describe("Title detail watchlist action", () => {
  it("does not replay an old action toast when loading a title", async () => {
    const { root } = await mountWith(
      state({
        toast: { kind: "watchlistAdded", message: "Added “Heat” to your watchlist." },
      }),
    );
    expect(document.querySelector(".astrid-toast")).toBeNull();
    await act(async () => root.unmount());
  });

  it("shows Add to Watchlist when the title is not on the watchlist", async () => {
    const { container, root } = await mountWith(state());
    expect((await openWatchlistItem(container)).getAttribute("aria-label")).toBe(
      "Add to Watchlist",
    );
    act(() => root.unmount());
  });

  it("shows Remove from Watchlist when the title is already on the watchlist", async () => {
    const { container, root } = await mountWith(
      state({
        detail: detail({ viewerState: { played: false, isFavorite: false, inWatchlist: true } }),
      }),
    );
    expect((await openWatchlistItem(container)).getAttribute("aria-label")).toBe(
      "Remove from Watchlist",
    );
    act(() => root.unmount());
  });

  it("adds a movie to the watchlist, updates the label and reports it", async () => {
    const changes: Array<[string, boolean]> = [];
    const { container, root, posts, receive } = await mountWith(state(), (id, value) =>
      changes.push([id, value]),
    );
    await toggleWatchlist(container);
    const action = posts.find((post) => post.command === Commands.titleActions);
    expect(action?.payload).toEqual({ itemID: "movie:heat-1995", type: "watchlist", value: true });
    await act(async () => {
      receive({
        id: action!.id,
        ok: true,
        result: state({
          detail: detail({ viewerState: { played: false, isFavorite: false, inWatchlist: true } }),
          toast: { kind: "watchlistAdded", message: "Added “Heat” to your watchlist." },
        }),
      });
    });
    expect((await openWatchlistItem(container)).getAttribute("aria-label")).toBe(
      "Remove from Watchlist",
    );
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe(
      "Added “Heat” to your watchlist.",
    );
    expect(changes).toEqual([["movie:heat-1995", true]]);
    act(() => root.unmount());
  });

  it("removes a movie already on the watchlist", async () => {
    const { container, root, posts, receive } = await mountWith(
      state({
        detail: detail({ viewerState: { played: false, isFavorite: false, inWatchlist: true } }),
      }),
    );
    await toggleWatchlist(container);
    const action = posts.find((post) => post.command === Commands.titleActions);
    expect(action?.payload).toEqual({ itemID: "movie:heat-1995", type: "watchlist", value: false });
    await act(async () => {
      receive({
        id: action!.id,
        ok: true,
        result: state({
          detail: detail({ viewerState: { played: false, isFavorite: false, inWatchlist: false } }),
          toast: {
            kind: "watchlistRemoved",
            message: "Removed “Heat” from your watchlist.",
          },
        }),
      });
    });
    expect((await openWatchlistItem(container)).getAttribute("aria-label")).toBe(
      "Add to Watchlist",
    );
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe(
      "Removed “Heat” from your watchlist.",
    );
    act(() => root.unmount());
  });

  it("targets the series itself on a TV show detail page", async () => {
    const { container, root, posts } = await mountWith(
      state({
        itemID: "series:severance",
        detail: detail({
          id: "series:severance",
          kind: "series",
          title: "Severance",
          isSeries: true,
        }),
      }),
    );
    await toggleWatchlist(container);
    const action = posts.find((post) => post.command === Commands.titleActions);
    expect(action?.payload).toEqual({ itemID: "series:severance", type: "watchlist", value: true });
    act(() => root.unmount());
  });

  it("targets the episode itself (not its show) on an episode detail page", async () => {
    const { container, root, posts } = await mountWith(
      state({
        itemID: "episode:severance-s01e01",
        detail: detail({
          id: "episode:severance-s01e01",
          kind: "episode",
          title: "Good News About Hell",
          isEpisode: true,
          hasParentSeries: true,
          seriesID: "series:severance",
          seriesTitle: "Severance",
          seasonNumber: 1,
          episodeNumber: 1,
        }),
      }),
    );
    await toggleWatchlist(container);
    const action = posts.find((post) => post.command === Commands.titleActions);
    expect(action?.payload).toEqual({
      itemID: "episode:severance-s01e01",
      type: "watchlist",
      value: true,
    });
    expect(action?.payload).not.toHaveProperty("seriesID");
    act(() => root.unmount());
  });

  it("leaves the label as it was when the server refuses the write", async () => {
    const { container, root, posts, receive } = await mountWith(state());
    await toggleWatchlist(container);
    const action = posts.find((post) => post.command === Commands.titleActions);
    await act(async () => {
      receive({
        id: action!.id,
        ok: true,
        result: state({
          detail: detail(),
          toast: { kind: "failed", message: "Permission denied" },
        }),
      });
    });
    expect((await openWatchlistItem(container)).getAttribute("aria-label")).toBe(
      "Add to Watchlist",
    );
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe("Permission denied");
    act(() => root.unmount());
  });
});

describe("Watchlist sync from detail pages to poster cards", () => {
  /**
   * A detail page inside a shared card-flags provider: when the server
   * confirms an add for a movie, the card's right-click menu — which reads
   * the flag override — offers "Remove from Watchlist" right away.
   */
  it("updates a poster card's context menu after the detail page adds the movie", async () => {
    const { useState } = await import("react");
    const { CardFlagsContext } = await import("../src/components/media/CardFlags");
    type CardFlagOverrides = import("../src/components/media/CardFlags").CardFlagOverrides;
    const { PosterCard } = await import("../src/components/media/PosterCard");
    const movieCard = {
      id: "movie:heat-1995",
      kind: "movie",
      title: "Heat",
      overview: "",
      genres: [],
      headline: "Heat",
      subtitle: "1995",
      isDirectlyPlayable: true,
      isSeries: false,
      isPlayable: true,
      isWatched: false,
      isInWatchlist: false,
      userState: { played: false, isFavorite: false, inWatchlist: false },
    };
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);

    function Harness() {
      const [flags, setFlags] = useState<CardFlagOverrides>({});
      return (
        <CardFlagsContext.Provider value={flags}>
          <TitleDetailScreen
            itemID="movie:heat-1995"
            openPerson={() => {}}
            openTitle={() => {}}
            onWatchlistChanged={(itemID, inWatchlist) =>
              setFlags((current) => ({ ...current, [itemID]: { ...current[itemID], inWatchlist } }))
            }
          />
          <PosterCard card={movieCard} onOpen={() => {}} onToggleWatchlist={() => {}} />
        </CardFlagsContext.Provider>
      );
    }

    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <Harness />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ id: posts[0]!.id, ok: true, result: state() });
    });

    // Before the add, the card's menu reads "Add to Watchlist".
    const openMenuLabels = async () => {
      const card = container.querySelector(".astrid-poster-card__open") as HTMLElement;
      await act(async () => {
        card.dispatchEvent(
          new MouseEvent("contextmenu", {
            bubbles: true,
            cancelable: true,
            clientX: 40,
            clientY: 40,
          }),
        );
      });
      const labels = Array.from(
        document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
      ).map((node) => node.textContent ?? "");
      await act(async () => {
        document.body.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
      });
      return labels;
    };
    expect((await openMenuLabels()).some((label) => label.includes("Add to Watchlist"))).toBe(true);

    await toggleWatchlist(container);
    const action = posts.find((post) => post.command === Commands.titleActions);
    await act(async () => {
      receive({
        id: action!.id,
        ok: true,
        result: state({
          detail: detail({ viewerState: { played: false, isFavorite: false, inWatchlist: true } }),
          toast: { kind: "watchlistAdded", message: "Added “Heat” to your watchlist." },
        }),
      });
    });
    expect((await openMenuLabels()).some((label) => label.includes("Remove from Watchlist"))).toBe(
      true,
    );
    act(() => root.unmount());
  });

  it("reports the episode id (not the show) when a season row toggles watchlist", async () => {
    const season = {
      id: "series:severance-S01",
      seasonNumber: 1,
      title: "Season 1",
      episodeCount: 1,
      airDate: "2022-02-18",
      overview: "",
      isSpecials: false,
      isPlayed: false,
      label: "Season 1",
      playLabel: "Play Season 1",
    };
    const episode = {
      id: "episode:severance-s01e01",
      seasonNumber: 1,
      episodeNumber: 1,
      title: "Good News About Hell",
      overview: "",
      runtimeMinutes: 45,
      airDate: "2022-02-18",
      stillURL: undefined,
      seriesTitle: "Severance",
      numbering: "S1 E1",
      runtimeLabel: "45 min",
      isPlayed: false,
      isFavorite: false,
      inWatchlist: false,
    };
    const changes: Array<[string, boolean]> = [];
    const { container, root, posts, receive } = await mountWith(
      state({
        itemID: "series:severance",
        detail: detail({
          id: "series:severance",
          kind: "series",
          title: "Severance",
          isSeries: true,
        }),
        seasons: [season],
        episodesBySeason: { "1": [episode] },
      }),
      (id, value) => changes.push([id, value]),
    );
    // Open the season, then the episode row's ellipsis menu → Add to Watchlist.
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-season-card__open")!.click();
    });
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__more")!.click();
    });
    const item = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((node) => node.textContent?.includes("Add to Watchlist")) as HTMLElement | undefined;
    expect(item).toBeDefined();
    await act(async () => {
      item!.click();
    });
    const action = posts.find((post) => post.command === Commands.titleActions);
    expect(action?.payload).toEqual({
      itemID: "series:severance",
      type: "episodeWatchlist",
      episodeID: "episode:severance-s01e01",
      value: true,
    });
    await act(async () => {
      receive({
        id: action!.id,
        ok: true,
        result: state({
          itemID: "series:severance",
          detail: detail({
            id: "series:severance",
            kind: "series",
            title: "Severance",
            isSeries: true,
          }),
          seasons: [season],
          episodesBySeason: { "1": [{ ...episode, inWatchlist: true }] },
          toast: { kind: "watchlistAdded", message: "Added “Heat” to your watchlist." },
        }),
      });
    });
    expect(changes).toEqual([["episode:severance-s01e01", true]]);
    act(() => root.unmount());
  });
});

describe("overlapping title actions", () => {
  const actions = (posts: BridgeRequest[]) =>
    posts.filter((post) => post.command === Commands.titleActions);

  it("saves a second choice once the first one has been answered", async () => {
    const { posts, receive, container, root } = await mountWith(state());
    const button = (label: string) =>
      container.querySelector<HTMLButtonElement>(
        `.astrid-detail__actions button[aria-label="${label}"]`,
      );
    await act(async () => button("Mark as watched")!.click());
    await act(async () => button("Add to Watchlist")!.click());

    // Both show at once, but native would drop a second write while one runs.
    expect(button("Mark as unwatched")).not.toBeNull();
    expect(button("Remove from Watchlist")).not.toBeNull();
    expect(actions(posts).map((post) => post.payload)).toEqual([
      { itemID: "movie:heat-1995", type: "watched", value: true },
    ]);

    const watched = detail({ isFullyWatched: true });
    await act(async () =>
      receive({ id: actions(posts)[0]!.id, ok: true, result: state({ detail: watched }) }),
    );
    expect(actions(posts)[1]?.payload).toEqual({
      itemID: "movie:heat-1995",
      type: "watchlist",
      value: true,
    });
    expect(button("Remove from Watchlist")).not.toBeNull();
    const both = { ...watched, viewerState: { ...watched.viewerState, inWatchlist: true } };
    await act(async () =>
      receive({ id: actions(posts)[1]!.id, ok: true, result: state({ detail: both }) }),
    );
    expect(button("Mark as unwatched")).not.toBeNull();
    expect(button("Remove from Watchlist")).not.toBeNull();
    await act(async () => root.unmount());
  });

  it("runs episodes' watched writes together and everything else alone", async () => {
    const enqueue = createTitleActionQueue();
    const started: string[] = [];
    const finish = new Map<string, (fails?: boolean) => void>();
    const add = (name: string, kind: "title" | "episodeWatched", itemID = "a") =>
      void enqueue(itemID, kind, () => {
        started.push(name);
        return new Promise<void>((resolve, reject) =>
          finish.set(name, (fails) => (fails ? reject(new Error(name)) : resolve())),
        );
      }).catch(() => {});
    const settle = () => new Promise((resolve) => setTimeout(resolve));
    add("one", "episodeWatched");
    add("two", "episodeWatched");
    add("rating", "title");
    add("three", "episodeWatched");
    add("elsewhere", "title", "b");
    await settle();
    expect(started.sort()).toEqual(["elsewhere", "one", "two"]);
    finish.get("one")!();
    await settle();
    expect(started).not.toContain("rating");
    finish.get("two")!();
    await settle();
    expect(started).toContain("rating");
    expect(started).not.toContain("three");
    // A failure lets the next one through.
    finish.get("rating")!(true);
    await settle();
    expect(started).toContain("three");
  });
});
