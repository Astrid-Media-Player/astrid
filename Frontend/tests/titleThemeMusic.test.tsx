import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type { BridgeRequest, TitleDetailPayload, TitleDetailState } from "../src/bridge/types";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function detail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return {
    id: "movie:heat-1995",
    kind: "movie",
    title: "Heat",
    overview: "",
    tagline: "",
    genres: [],
    contentRating: "R",
    airDate: "",
    showStatus: "",
    seriesTitle: "",
    cast: [],
    viewerState: { played: false, isFavorite: false, inWatchlist: false },
    isSeries: false,
    isEpisode: false,
    hasParentSeries: false,
    isFullyWatched: false,
    isSeriesWatched: false,
    ...overrides,
  };
}

function state(overrides: Partial<TitleDetailState>): TitleDetailState {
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

const themes = {
  ownerID: "movie:heat-1995",
  items: [{ id: "7", title: "Opening", durationSeconds: 60, container: "mp3" }],
};

afterEach(() => {
  document.body.innerHTML = "";
});

async function mount(answer: (request: BridgeRequest) => TitleDetailState | null) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const result = answer(request);
    if (result === null) return;
    queueMicrotask(() => receive({ id: request.id, ok: true, result }));
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <TitleDetailScreen itemID="movie:heat-1995" openPerson={() => {}} openTitle={() => {}} />
      </BridgeProvider>,
    );
  });
  return { posts, receive, root };
}

function themePosts(posts: BridgeRequest[]) {
  return posts.filter((post) => post.command === Commands.titleThemeMusic).map((post) => post.payload);
}

describe("Title screen theme music report", () => {
  it("reports the settled title's theme set for native playback", async () => {
    const { posts, root } = await mount(() => state({ detail: detail({ themes }) }));
    const reports = themePosts(posts);
    expect(reports[reports.length - 1]).toEqual({ itemID: "movie:heat-1995", loading: false, themes });
    act(() => root.unmount());
    // Leaving the title screen stops its music.
    const after = themePosts(posts);
    expect(after[after.length - 1]).toEqual({});
  });

  it("reports an item without themes as a null theme set", async () => {
    const { posts, root } = await mount(() => state({}));
    const reports = themePosts(posts);
    expect(reports[reports.length - 1]).toEqual({ itemID: "movie:heat-1995", loading: false, themes: null });
    act(() => root.unmount());
  });

  it("reports a loading page so the same page's music suspends", async () => {
    const { posts, root } = await mount(() => null);
    const reports = themePosts(posts);
    expect(reports[reports.length - 1]).toEqual({ itemID: "movie:heat-1995", loading: true });
    act(() => root.unmount());
  });
});
