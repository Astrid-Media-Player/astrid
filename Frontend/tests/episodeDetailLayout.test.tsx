import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest, TitleDetailPayload, TitleDetailState } from "../src/bridge/types";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";
import { setLocale } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function episodeDetail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return {
    id: "episode:spooks-s05e10",
    kind: "episode",
    title: "Aftermath",
    overview: "The team faces the fallout.",
    tagline: "",
    genres: [],
    backdropURL: undefined,
    posterURL: undefined,
    runtimeMinutes: 60,
    year: undefined,
    contentRating: "TV-MA",
    seasonCount: undefined,
    episodeCount: undefined,
    airDate: "2010-10-18",
    showStatus: "",
    seasonNumber: 5,
    episodeNumber: 10,
    episodeLabel: "Series 5 Episode 10",
    seriesID: "series:spooks",
    seriesTitle: "Spooks",
    cast: [],
    viewerState: { played: false, isFavorite: false, inWatchlist: false },
    rollup: undefined,
    isSeries: false,
    isEpisode: true,
    hasParentSeries: true,
    isFullyWatched: false,
    isSeriesWatched: false,
    playLabel: "Play Episode",
    playUnavailableReason: undefined,
    ...overrides,
  };
}

function state(
  detail: TitleDetailPayload,
  episodesBySeason: TitleDetailState["episodesBySeason"] = {},
): TitleDetailState {
  return {
    schema: "title.state.v1",
    loading: "loaded",
    itemID: detail.id,
    detail,
    seasons: [],
    episodesBySeason,
    isLoadingSeasons: false,
    isLoadingEpisodes: false,
    isLoadingCast: false,
    similar: [],
    isApplyingAction: false,
  };
}

async function mountEpisode(
  detail: TitleDetailPayload,
  options: {
    openTitle?: (itemID: string) => void;
    episodesBySeason?: TitleDetailState["episodesBySeason"];
  } = {},
) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <TitleDetailScreen
          itemID={detail.id}
          openPerson={() => {}}
          openTitle={options.openTitle ?? (() => {})}
        />
      </BridgeProvider>,
    );
  });
  await act(async () => {
    receive({ id: posts[0]!.id, ok: true, result: state(detail, options.episodesBySeason) });
  });
  return { container, root };
}

afterEach(() => {
  document.body.innerHTML = "";
  setLocale("en");
});

describe("Episode detail layout", () => {
  it("shows the series, episode title, numbering, facts and description in order", async () => {
    setLocale("en-GB");
    const { container, root } = await mountEpisode(episodeDetail());

    const title = container.querySelector(".astrid-detail__title");
    const seriesLink = title?.querySelector(".astrid-detail__series-link");
    const episodeTitle = container.querySelector(".astrid-detail__episode-title");
    const numbering = container.querySelector(".astrid-detail__episode-number");
    const facts = Array.from(
      container.querySelectorAll(".astrid-detail__facts > span"),
      (span) => span.textContent,
    );

    expect(seriesLink?.textContent).toBe("Spooks");
    expect(episodeTitle?.textContent).toBe("Aftermath");
    expect(numbering?.textContent).toBe("Series 5 Episode 10");
    expect(facts).toEqual(["TV-MA", "18 Oct 2010", "1h"]);
    expect(container.querySelector(".astrid-detail__overview")?.textContent).toBe(
      "The team faces the fallout.",
    );
    expect(
      container.querySelector('.astrid-detail__actions button[data-variant="primary"]')
        ?.textContent,
    ).toContain("Play Episode");
    expect(container.textContent).not.toContain("S5 E10 ·");

    const order = [
      title,
      episodeTitle,
      numbering,
      container.querySelector(".astrid-detail__facts"),
      container.querySelector(".astrid-detail__actions"),
      container.querySelector(".astrid-detail__overview"),
    ];
    for (let index = 1; index < order.length; index += 1) {
      const previous = order[index - 1];
      const current = order[index];
      expect(previous && current).toBeTruthy();
      expect(
        previous!.compareDocumentPosition(current!) & Node.DOCUMENT_POSITION_FOLLOWING,
      ).toBeTruthy();
    }

    await act(async () => root.unmount());
  });

  it("omits facts the server did not supply", async () => {
    const { container, root } = await mountEpisode(
      episodeDetail({ contentRating: "", airDate: "", runtimeMinutes: undefined }),
    );
    expect(container.querySelectorAll(".astrid-detail__facts > span")).toHaveLength(0);
    expect(container.querySelector(".astrid-detail__episode-number")?.textContent).toBe(
      "Series 5 Episode 10",
    );
    await act(async () => root.unmount());
  });

  it("offers season navigation at the top right of the episode page", async () => {
    const opened: string[] = [];
    const episodes = [
      { episodeNumber: 9, title: "Before" },
      { episodeNumber: 10, title: "Aftermath" },
      { episodeNumber: 11, title: "After" },
    ].map(({ episodeNumber, title }) => ({
      id: `episode:spooks-s05e${episodeNumber}`,
      seasonNumber: 5,
      episodeNumber,
      title,
      overview: "",
      runtimeMinutes: 60,
      airDate: "2010-10-18",
      stillURL: undefined,
      seriesTitle: "Spooks",
      numbering: `S5 E${episodeNumber}`,
      runtimeLabel: "1h",
      isPlayed: false,
      isFavorite: false,
      inWatchlist: false,
    }));
    const { container, root } = await mountEpisode(episodeDetail(), {
      openTitle: (itemID) => opened.push(itemID),
      episodesBySeason: { "5": episodes },
    });

    expect(container.querySelector(".astrid-episode-nav")).not.toBeNull();
    act(() =>
      container.querySelector<HTMLButtonElement>('button[aria-label="Next episode"]')?.click(),
    );
    expect(opened).toEqual(["episode:spooks-s05e11"]);

    await act(async () => root.unmount());
  });
});
