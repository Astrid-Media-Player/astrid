import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest, TitleDetailState } from "../src/bridge/types";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const detail = {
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
  viewerState: { played: false, isFavorite: false, inWatchlist: false },
  rollup: undefined,
  isSeries: false,
  isEpisode: false,
  hasParentSeries: false,
  isFullyWatched: false,
  isSeriesWatched: false,
  playLabel: "Play",
  playUnavailableReason: undefined,
};

function state(overrides: Partial<TitleDetailState>): TitleDetailState {
  return {
    schema: "title.state.v1",
    loading: "loaded",
    itemID: "movie:heat-1995",
    detail: { ...detail, cast: [] },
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

async function mountWith(payload: TitleDetailState) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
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
  await act(async () => {
    receive({ id: posts[0]!.id, ok: true, result: payload });
  });
  return { container, root };
}

describe("Title detail cast slot", () => {
  it("shows the cast skeleton in the cast slot while the cast is pending", async () => {
    const { container, root } = await mountWith(state({ isLoadingCast: true }));
    expect(container.querySelector(".astrid-cast-skeleton")).not.toBeNull();
    expect(container.querySelector(".astrid-cast-skeleton__row")).not.toBeNull();
    // The skeleton is inside the header block, below the hero, where the cast lands.
    expect(container.querySelector(".astrid-detail__header .astrid-cast-skeleton")).not.toBeNull();
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("swaps the skeleton for the real cast tiles once the cast is known", async () => {
    const { container, root } = await mountWith(
      state({
        detail: {
          ...detail,
          cast: [
            { name: "Al Pacino", character: "Lieutenant Vincent Hanna", order: 0, personID: "7" },
          ],
        },
      }),
    );
    expect(container.querySelector(".astrid-cast-skeleton")).toBeNull();
    expect(container.querySelectorAll(".astrid-cast__member").length).toBe(1);
    expect(container.querySelector(".astrid-cast__character")?.textContent).toBe(
      "Lieutenant Vincent Hanna",
    );
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});

it("keeps season placeholders when the title arrives before its seasons", async () => {
  const { container, root } = await mountWith(state({ isLoadingSeasons: true }));
  expect(container.querySelectorAll(".astrid-detail-skeleton__season")).toHaveLength(20);
  expect(container.querySelector(".astrid-detail-skeleton")).toBeNull();
  await act(async () => root.unmount());
  container.remove();
});
