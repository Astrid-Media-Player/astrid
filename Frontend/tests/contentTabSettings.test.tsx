import { afterEach, describe, expect, it } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { AppearanceContext, type Appearance } from "../src/appearance";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import {
  Commands,
  type BridgeRequest,
  type TitleDetailPayload,
  type TitleDetailState,
} from "../src/bridge/types";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function movieDetail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return {
    id: "movie:heat-1995",
    kind: "movie",
    title: "Heat",
    overview: "A crew of thieves.",
    tagline: "",
    genres: [],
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

function episodeDetail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return movieDetail({
    id: "episode:spooks-s05e10",
    kind: "episode",
    title: "Aftermath",
    overview: "The team faces the fallout.",
    runtimeMinutes: 60,
    year: undefined,
    contentRating: "TV-MA",
    airDate: "2010-10-18",
    seasonNumber: 5,
    episodeNumber: 10,
    seriesID: "series:spooks",
    seriesTitle: "Spooks",
    isEpisode: true,
    hasParentSeries: true,
    playLabel: "Play Episode",
    ...overrides,
  });
}

async function mountTitle(detail: TitleDetailPayload, appearance: Appearance = {}) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <AppearanceContext.Provider value={appearance}>
          <TitleDetailScreen itemID={detail.id} openPerson={() => {}} openTitle={() => {}} />
        </AppearanceContext.Provider>
      </BridgeProvider>,
    );
  });
  const request = posts.find((post) => post.command === Commands.titleDetail);
  const state: TitleDetailState = {
    schema: "title.state.v1",
    loading: "loaded",
    itemID: detail.id,
    detail,
    seasons: [],
    episodesBySeason: {},
    isLoadingSeasons: false,
    isLoadingEpisodes: false,
    isLoadingCast: false,
    similar: [],
    isApplyingAction: false,
  };
  await act(async () => {
    receive({ id: request!.id, ok: true, result: state });
  });
  return { container, root };
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Content tab settings on title pages", () => {
  it("shows the advisory age badge only while the profile opts in", async () => {
    const detail = movieDetail({ advisoryAge: 13, advisorySource: "commonsense" });
    const shown = await mountTitle(detail, { "catalog.show_advisory_age": true });
    const badge = shown.container.querySelector(".astrid-detail__advisory");
    expect(badge?.textContent).toBe("Common Sense 13+");
    expect(badge?.getAttribute("aria-label")).toBe("Common Sense suggests age 13 and up.");
    await act(async () => shown.root.unmount());

    const hidden = await mountTitle(detail, { "catalog.show_advisory_age": false });
    expect(hidden.container.querySelector(".astrid-detail__advisory")).toBeNull();
    await act(async () => hidden.root.unmount());
  });

  it("hides an unwatched episode's description behind a reveal control and blurs its still", async () => {
    const detail = episodeDetail({
      overview: "The team faces the fallout.",
      posterURL: "https://example.invalid/still.jpg",
      posterIsEpisodeStill: true,
    });
    const { container, root } = await mountTitle(detail, {
      "catalog.hide_unwatched_episode_images": true,
      "catalog.hide_unwatched_episode_overviews": true,
    });
    expect(container.querySelector(".astrid-detail__overview")).toBeNull();
    expect(container.querySelector(".astrid-spoiler-image")).not.toBeNull();
    const reveal = container.querySelector<HTMLButtonElement>(".astrid-detail__overview-reveal");
    expect(reveal?.textContent).toContain("Description hidden until you watch. Show it");
    await act(async () => reveal?.click());
    expect(container.querySelector(".astrid-detail__overview")?.textContent).toBe(
      "The team faces the fallout.",
    );
    // Revealing the description never reveals the episode still.
    expect(container.querySelector(".astrid-spoiler-image")).not.toBeNull();
    await act(async () => root.unmount());
  });

  it("shows a started episode's description and still", async () => {
    const detail = episodeDetail({
      posterURL: "https://example.invalid/still.jpg",
      posterIsEpisodeStill: true,
      viewerState: { played: true, isFavorite: false, inWatchlist: false },
      rollup: {
        played: true,
        watchedCount: 1,
        unplayedCount: 0,
        inProgressCount: 0,
        isInProgress: false,
      },
    });
    const { container, root } = await mountTitle(detail, {
      "catalog.hide_unwatched_episode_images": true,
      "catalog.hide_unwatched_episode_overviews": true,
    });
    expect(container.querySelector(".astrid-detail__overview")?.textContent).toBe(
      "The team faces the fallout.",
    );
    expect(container.querySelector(".astrid-detail__overview-reveal")).toBeNull();
    expect(container.querySelector(".astrid-spoiler-image")).toBeNull();
    await act(async () => root.unmount());
  });
});
