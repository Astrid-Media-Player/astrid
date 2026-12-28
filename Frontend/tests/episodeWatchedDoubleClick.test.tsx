import { ToastHost } from "../src/components/common/Toast";
import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type {
  BridgeRequest,
  EpisodeSummaryPayload,
  SeasonSummaryPayload,
  TitleDetailPayload,
  TitleDetailState,
} from "../src/bridge/types";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function detail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return {
    id: "series:severance",
    kind: "series",
    title: "Severance",
    overview: "A strange office.",
    tagline: "",
    genres: ["Drama"],
    backdropURL: undefined,
    posterURL: undefined,
    runtimeMinutes: undefined,
    year: 2022,
    contentRating: "TV-14",
    seasonCount: 1,
    episodeCount: 1,
    airDate: "",
    showStatus: "",
    seasonNumber: undefined,
    episodeNumber: undefined,
    seriesID: undefined,
    seriesTitle: "",
    cast: [],
    viewerState: { played: false, isFavorite: false, inWatchlist: false },
    rollup: undefined,
    isSeries: true,
    isEpisode: false,
    hasParentSeries: false,
    isFullyWatched: false,
    isSeriesWatched: false,
    playLabel: "Play S1 E1",
    playUnavailableReason: undefined,
    ...overrides,
  };
}

function season(overrides: Partial<SeasonSummaryPayload> = {}): SeasonSummaryPayload {
  return {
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
    ...overrides,
  };
}

function episode(overrides: Partial<EpisodeSummaryPayload> = {}): EpisodeSummaryPayload {
  return {
    id: "episode:severance-s01e01",
    seasonNumber: 1,
    episodeNumber: 1,
    title: "Good News About Hell",
    overview: "A woman wakes up.",
    runtimeMinutes: 45,
    airDate: "2022-02-18",
    stillURL: undefined,
    seriesTitle: "Severance",
    numbering: "S1 E1",
    runtimeLabel: "45 min",
    isPlayed: false,
    isFavorite: false,
    inWatchlist: false,
    ...overrides,
  };
}

function state(overrides: Partial<TitleDetailState> = {}): TitleDetailState {
  return {
    schema: "title.state.v1",
    loading: "loaded",
    itemID: "series:severance",
    detail: detail(),
    seasons: [season()],
    episodesBySeason: { "1": [episode()] },
    isLoadingSeasons: false,
    isLoadingEpisodes: false,
    isLoadingCast: false,
    similar: [],
    isApplyingAction: false,
    watchedRevision: 0,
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

async function mountSeries() {
  const harness = mount();
  await act(async () => {
    harness.root.render(
      <BridgeProvider bridge={new BridgeClient(harness.bridge)}>
        <TitleDetailScreen itemID="series:severance" openPerson={() => {}} openTitle={() => {}} />
        <ToastHost />
      </BridgeProvider>,
    );
  });
  const initial = harness.posts.find((post) => post.command === Commands.titleDetail)!;
  await act(async () => {
    harness.receive({ id: initial.id, ok: true, result: state() });
  });
  await act(async () => {
    harness.container.querySelector<HTMLButtonElement>(".astrid-season-card__open")!.click();
  });
  return harness;
}

function actionPosts(posts: BridgeRequest[]) {
  return posts.filter((post) => post.command === Commands.titleActions);
}

function doubleClick(element: HTMLElement) {
  element.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Episode double-click watched status", () => {
  it("marks an unwatched episode watched and then back to unwatched", async () => {
    const { container, root, posts, receive } = await mountSeries();
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    expect(check.getAttribute("data-watched")).toBe("false");

    await act(async () => {
      doubleClick(check);
    });
    const mark = actionPosts(posts);
    expect(mark).toHaveLength(1);
    expect(mark[0]!.payload).toEqual({
      itemID: "series:severance",
      type: "episodeWatched",
      episodeID: "episode:severance-s01e01",
      value: true,
    });
    await act(async () => {
      receive({
        id: mark[0]!.id,
        ok: true,
        result: state({
          episodesBySeason: { "1": [episode({ isPlayed: true })] },
          watchedRevision: 1,
          toast: {
            kind: "watched",
            message: "“S1 E1 · Good News About Hell” has been marked as watched.",
          },
        }),
      });
    });
    expect(
      container.querySelector<HTMLElement>(".astrid-episode__check")!.getAttribute("data-watched"),
    ).toBe("true");
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe(
      "“S1 E1 · Good News About Hell” has been marked as watched.",
    );

    await act(async () => {
      doubleClick(container.querySelector<HTMLElement>(".astrid-episode__check")!);
    });
    const unmark = actionPosts(posts);
    expect(unmark).toHaveLength(2);
    expect(unmark[1]!.payload).toEqual({
      itemID: "series:severance",
      type: "episodeWatched",
      episodeID: "episode:severance-s01e01",
      value: false,
    });
    await act(async () => {
      receive({
        id: unmark[1]!.id,
        ok: true,
        result: state({
          episodesBySeason: { "1": [episode({ isPlayed: false })] },
          watchedRevision: 2,
          toast: {
            kind: "unwatched",
            message: "“S1 E1 · Good News About Hell” has been marked as unwatched.",
          },
        }),
      });
    });
    expect(
      container.querySelector<HTMLElement>(".astrid-episode__check")!.getAttribute("data-watched"),
    ).toBe("false");
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe(
      "“S1 E1 · Good News About Hell” has been marked as unwatched.",
    );
    expect(posts.some((post) => post.command === Commands.titlePlay)).toBe(false);
    act(() => root.unmount());
  });

  it("does not toggle on a single click", async () => {
    const { container, root, posts } = await mountSeries();
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    await act(async () => {
      check.click();
    });
    expect(actionPosts(posts)).toHaveLength(0);
    expect(check.getAttribute("data-watched")).toBe("false");
    expect(posts.some((post) => post.command === Commands.titlePlay)).toBe(false);
    act(() => root.unmount());
  });

  it("keeps the double-click from bubbling to the card", async () => {
    const { container, root, posts, receive, bridge } = mount();
    let cardClicks = 0;
    let cardDoubleClicks = 0;
    await act(async () => {
      root.render(
        <div
          onClick={() => {
            cardClicks += 1;
          }}
          onDoubleClick={() => {
            cardDoubleClicks += 1;
          }}
        >
          <BridgeProvider bridge={new BridgeClient(bridge)}>
            <TitleDetailScreen
              itemID="series:severance"
              openPerson={() => {}}
              openTitle={() => {}}
            />
            <ToastHost />
          </BridgeProvider>
        </div>,
      );
    });
    const initial = posts.find((post) => post.command === Commands.titleDetail)!;
    await act(async () => {
      receive({ id: initial.id, ok: true, result: state() });
    });
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-season-card__open")!.click();
    });
    cardClicks = 0;
    cardDoubleClicks = 0;
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    let cardNativeClicks = 0;
    let cardNativeDoubleClicks = 0;
    const card = container.querySelector<HTMLElement>(".astrid-episode")!;
    card.addEventListener("click", () => {
      cardNativeClicks += 1;
    });
    card.addEventListener("dblclick", () => {
      cardNativeDoubleClicks += 1;
    });
    await act(async () => {
      check.click();
      doubleClick(check);
    });
    expect(cardClicks).toBe(0);
    expect(cardDoubleClicks).toBe(0);
    expect(cardNativeClicks).toBe(0);
    expect(cardNativeDoubleClicks).toBe(0);
    expect(actionPosts(posts)).toHaveLength(1);
    act(() => root.unmount());
  });

  it("sends one mutation for rapid double-clicks while the request is in flight", async () => {
    const { container, root, posts, receive } = await mountSeries();
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    await act(async () => {
      doubleClick(check);
      doubleClick(check);
      check.click();
    });
    expect(actionPosts(posts)).toHaveLength(1);
    expect(check.getAttribute("data-pending")).toBe("true");
    expect(check.getAttribute("aria-busy")).toBe("true");

    const [action] = actionPosts(posts);
    await act(async () => {
      receive({
        id: action!.id,
        ok: true,
        result: state({
          episodesBySeason: { "1": [episode({ isPlayed: true })] },
          watchedRevision: 1,
          toast: {
            kind: "watched",
            message: "“S1 E1 · Good News About Hell” has been marked as watched.",
          },
        }),
      });
    });
    const settled = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    expect(settled.getAttribute("data-watched")).toBe("true");
    expect(settled.getAttribute("data-pending")).toBeNull();
    expect(settled.getAttribute("aria-busy")).toBeNull();

    await act(async () => {
      doubleClick(settled);
    });
    expect(actionPosts(posts)).toHaveLength(2);
    act(() => root.unmount());
  });

  it("keeps the authoritative state and reports a refused watched write", async () => {
    const { container, root, posts, receive } = await mountSeries();
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    await act(async () => {
      doubleClick(check);
    });
    const [action] = actionPosts(posts);
    await act(async () => {
      receive({
        id: action!.id,
        ok: true,
        result: state({
          episodesBySeason: { "1": [episode({ isPlayed: false })] },
          toast: { kind: "failed", message: "Permission denied" },
        }),
      });
    });
    const after = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    expect(after.getAttribute("data-watched")).toBe("false");
    expect(after.getAttribute("data-pending")).toBeNull();
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe("Permission denied");

    await act(async () => {
      doubleClick(after);
    });
    expect(actionPosts(posts)).toHaveLength(2);
    act(() => root.unmount());
  });

  it("clears pending after a bridge failure without changing the row", async () => {
    const { container, root, posts, receive } = await mountSeries();
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    await act(async () => {
      doubleClick(check);
    });
    const [action] = actionPosts(posts);
    await act(async () => {
      receive({
        id: action!.id,
        ok: false,
        error: { code: "internal_error", message: "boom" },
      });
    });
    const after = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    expect(after.getAttribute("data-watched")).toBe("false");
    expect(after.getAttribute("data-pending")).toBeNull();
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe(
      "Could not mark “S1 E1 · Good News About Hell” as watched. Boom.",
    );
    expect(document.querySelector(".astrid-toast")?.getAttribute("data-tone")).toBe("error");
    await act(async () => {
      doubleClick(after);
    });
    expect(actionPosts(posts)).toHaveLength(2);
    act(() => root.unmount());
  });

  it("ignores an older full-state reply that would revert a newer episode", async () => {
    const first = episode();
    const second = episode({
      id: "episode:severance-s01e02",
      episodeNumber: 2,
      title: "Half Loop",
      numbering: "S1 E2",
    });
    const harness = mount();
    await act(async () => {
      harness.root.render(
        <BridgeProvider bridge={new BridgeClient(harness.bridge)}>
          <TitleDetailScreen itemID="series:severance" openPerson={() => {}} openTitle={() => {}} />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    const initial = harness.posts.find((post) => post.command === Commands.titleDetail)!;
    await act(async () => {
      harness.receive({
        id: initial.id,
        ok: true,
        result: state({
          seasons: [season({ episodeCount: 2 })],
          episodesBySeason: { "1": [first, second] },
        }),
      });
    });
    await act(async () => {
      harness.container.querySelector<HTMLButtonElement>(".astrid-season-card__open")!.click();
    });
    const checks = harness.container.querySelectorAll<HTMLElement>(".astrid-episode__check");
    expect(checks).toHaveLength(2);
    await act(async () => {
      doubleClick(checks[0]!);
      doubleClick(checks[1]!);
    });
    const actions = actionPosts(harness.posts);
    expect(actions).toHaveLength(2);
    const [actionA, actionB] = actions;
    await act(async () => {
      harness.receive({
        id: actionB!.id,
        ok: true,
        result: state({
          seasons: [season({ episodeCount: 2, isPlayed: true })],
          episodesBySeason: {
            "1": [episode({ isPlayed: true }), { ...second, isPlayed: true }],
          },
          watchedRevision: 2,
          toast: {
            kind: "watched",
            message: "“S1 E1 · Good News About Hell” has been marked as watched.",
          },
        }),
      });
    });
    await act(async () => {
      harness.receive({
        id: actionA!.id,
        ok: true,
        result: state({
          seasons: [season({ episodeCount: 2, isPlayed: true })],
          episodesBySeason: { "1": [episode({ isPlayed: true }), second] },
          watchedRevision: 1,
          toast: {
            kind: "watched",
            message: "“S1 E1 · Good News About Hell” has been marked as watched.",
          },
        }),
      });
    });
    const settled = harness.container.querySelectorAll<HTMLElement>(".astrid-episode__check");
    expect(settled[0]!.getAttribute("data-watched")).toBe("true");
    expect(settled[1]!.getAttribute("data-watched")).toBe("true");
    act(() => harness.root.unmount());
  });
});
