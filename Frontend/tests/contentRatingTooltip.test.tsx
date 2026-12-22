import { afterEach, describe, expect, it } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { AppearanceContext, type Appearance } from "../src/appearance";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  ContentRatingDetailPayload,
  ContentRatingGuidancePayload,
  BridgeRequest,
  CatalogCardPayload,
  TitleDetailPayload,
  TitleDetailState,
} from "../src/bridge/types";
import { ContentRatingBadge } from "../src/components/media/ContentRatingBadge";
import { PosterIndicators } from "../src/components/media/PosterAppearance";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";
import { setLocale } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function wait(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

const mpaPG13: ContentRatingDetailPayload = {
  system: "mpa",
  authority: "Motion Picture Association (MPA)",
  country: "United States",
  medium: "film",
  classification: "PG-13",
  summary: "Parents strongly cautioned. Some material may be inappropriate for children under 13.",
  enforcement: "advisory",
};

const recognisedPG13: ContentRatingGuidancePayload = {
  original: "PG-13",
  status: "recognised",
  rating: mpaPG13,
  possibilities: [],
};

const bbfc15: ContentRatingDetailPayload = {
  system: "bbfc",
  authority: "British Board of Film Classification (BBFC)",
  country: "United Kingdom",
  medium: "film",
  classification: "15",
  summary: "Suitable only for audiences aged 15 and over.",
  minimumAge: 15,
  restriction:
    "No one under 15 may see a 15-rated film in a cinema or rent or buy a 15-rated video.",
  enforcement: "legal",
};

const mpaR: ContentRatingDetailPayload = {
  system: "mpa",
  authority: "Motion Picture Association (MPA)",
  country: "United States",
  medium: "film",
  classification: "R",
  summary: "Restricted. Contains some adult material.",
  restriction: "Under 17 requires accompanying parent or adult guardian in cinemas.",
  enforcement: "voluntaryCinema",
};

const ambiguousPG: ContentRatingGuidancePayload = {
  original: "PG",
  status: "ambiguous",
  possibilities: [
    {
      ...mpaPG13,
      system: "mpa",
      classification: "PG",
      summary: "Parental guidance suggested. Some material may not be suitable for young children.",
      guidance: "Parental guidance recommended.",
    },
    {
      ...bbfc15,
      system: "bbfc",
      classification: "PG",
      summary:
        "Parental Guidance. General viewing, but some scenes may be unsuitable for young children.",
      guidance: "Parental guidance recommended.",
      minimumAge: undefined,
      restriction: undefined,
      enforcement: "advisory",
    },
  ],
};

async function hover(element: Element) {
  act(() => {
    element.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
  });
  await act(async () => {
    await wait(400);
  });
  return document.querySelector<HTMLElement>(".astrid-tooltip-pill");
}

function mountBadge(guidance?: ContentRatingGuidancePayload, rating = "PG-13") {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => {
    root.render(
      <ContentRatingBadge rating={rating} guidance={guidance} className="astrid-detail__rating" />,
    );
  });
  return { container, root, badge: container.querySelector(".astrid-detail__rating")! };
}

afterEach(() => {
  document.body.innerHTML = "";
  setLocale("en");
});

describe("content rating guidance tooltips", () => {
  it("shows the authority, country, film type, meaning and advisory nature while preserving PG-13", async () => {
    const { root, badge } = mountBadge(recognisedPG13);
    expect(badge.textContent).toBe("PG-13");

    const pill = await hover(badge);
    expect(pill).not.toBeNull();
    expect(pill?.getAttribute("role")).toBe("tooltip");
    expect(pill?.dataset.rich).toBe("true");
    expect(pill?.parentElement).toBe(document.body);
    expect(pill?.textContent).toContain("PG-13 · United States");
    expect(pill?.textContent).toContain("Motion Picture Association (MPA) · Film");
    expect(pill?.textContent).toContain(
      "Parents strongly cautioned. Some material may be inappropriate for children under 13.",
    );
    expect(pill?.textContent).toContain("Advisory guidance — not legally enforced");
    expect(badge.getAttribute("aria-label")).toContain("Parents strongly cautioned");
    expect(badge.getAttribute("aria-label")).toContain("not legally enforced");

    act(() => {
      badge.dispatchEvent(
        new MouseEvent("mouseout", { bubbles: true, relatedTarget: document.body }),
      );
    });
    expect(document.querySelector(".astrid-tooltip-pill")).toBeNull();
    act(() => root.unmount());
  });

  it("clearly separates a legal classification from a voluntary cinema policy", async () => {
    const legal = mountBadge(
      { original: "15", status: "recognised", rating: bbfc15, possibilities: [] },
      "15",
    );
    const legalPill = await hover(legal.badge);
    expect(legalPill?.textContent).toContain("15 · United Kingdom");
    expect(legalPill?.textContent).toContain("No one under 15 may see a 15-rated film");
    expect(legalPill?.textContent).toContain("Legal classification — enforced by law");
    expect(legalPill?.textContent).not.toContain("Advisory guidance");
    act(() => legal.root.unmount());

    const voluntary = mountBadge(
      { original: "R", status: "recognised", rating: mpaR, possibilities: [] },
      "R",
    );
    const voluntaryPill = await hover(voluntary.badge);
    expect(voluntaryPill?.textContent).toContain("R · United States");
    expect(voluntaryPill?.textContent).toContain(
      "Under 17 requires accompanying parent or adult guardian",
    );
    expect(voluntaryPill?.textContent).toContain(
      "Voluntary cinema policy — not a legal restriction",
    );
    act(() => voluntary.root.unmount());
  });

  it("keeps an ambiguous label intact and lists possible issuing systems instead of guessing", async () => {
    const { root, badge } = mountBadge(ambiguousPG, "PG");
    expect(badge.textContent).toBe("PG");

    const pill = await hover(badge);
    expect(pill?.querySelector(".astrid-rating-tip__heading")?.textContent).toBe("PG");
    expect(pill?.textContent).toContain("Rating system not specified");
    expect(pill?.textContent).toContain("used by more than one classification system");
    expect(pill?.textContent).toContain(
      "British Board of Film Classification (BBFC) · United Kingdom · Film",
    );
    expect(pill?.textContent).toContain("Motion Picture Association (MPA) · United States · Film");
    expect(pill?.textContent).not.toContain("PG ·");
    act(() => root.unmount());
  });

  it("explains unrecognised ratings and missing metadata without inventing a country", async () => {
    const unknown = mountBadge(
      { original: "Unrated", status: "unrecognised", possibilities: [] },
      "Unrated",
    );
    expect(unknown.badge.textContent).toBe("Unrated");
    const unknownPill = await hover(unknown.badge);
    expect(unknownPill?.textContent).toContain("Unrecognised rating");
    expect(unknownPill?.textContent).toContain("doesn't have guidance for this rating");
    expect(unknownPill?.textContent).not.toContain("United States");
    expect(unknownPill?.textContent).not.toContain("Motion Picture Association");
    act(() => unknown.root.unmount());

    const missing = mountBadge(undefined, "TV-99");
    expect(missing.badge.textContent).toBe("TV-99");
    const missingPill = await hover(missing.badge);
    expect(missingPill?.textContent).toContain("TV-99");
    expect(missingPill?.textContent).toContain(
      "No classification guidance is available for this rating.",
    );
    expect(missingPill?.textContent).not.toContain("United States");
    act(() => missing.root.unmount());
  });

  it("attaches the tooltip to the content rating badge on a title page", async () => {
    const detail: TitleDetailPayload = {
      id: "movie:heat-1995",
      kind: "movie",
      title: "Heat",
      overview: "A crime saga.",
      tagline: "",
      genres: ["Crime"],
      runtimeMinutes: 170,
      year: 1995,
      contentRating: "PG-13",
      contentRatingGuidance: recognisedPG13,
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
    };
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
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <TitleDetailScreen itemID={detail.id} openPerson={() => {}} openTitle={() => {}} />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ id: posts[0]!.id, ok: true, result: state });
    });
    const badge = container.querySelector(".astrid-detail__rating");
    expect(badge?.textContent).toBe("PG-13");
    const pill = await hover(badge!);
    expect(pill?.textContent).toContain("PG-13 · United States");
    expect(pill?.textContent).toContain("Parents strongly cautioned");
    act(() => root.unmount());
  });

  it("gives the content_rating poster overlay the same tooltip without a nested tab stop", async () => {
    const card: CatalogCardPayload = {
      id: "movie:heat-1995",
      kind: "movie",
      title: "Heat",
      headline: "Heat",
      overview: "",
      genres: [],
      overlaySummary: { content_rating: "PG-13" },
      contentRatingGuidance: recognisedPG13,
      isDirectlyPlayable: true,
      isSeries: false,
      isPlayable: true,
      isWatched: false,
      isInWatchlist: false,
    };
    const appearance: Appearance = {
      "ui.card_overlays_enabled": true,
      defaults: {
        order: ["content_rating"],
        items: { content_rating: { enabled: true, position: "top-left" } },
      },
    };
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <AppearanceContext.Provider value={appearance}>
          <PosterIndicators card={card} />
        </AppearanceContext.Provider>,
      );
    });
    const badge = container.querySelector(".astrid-badges > span");
    expect(badge?.textContent).toBe("PG-13");
    expect(badge?.hasAttribute("tabindex")).toBe(false);
    const pill = await hover(badge!);
    expect(pill?.textContent).toContain("PG-13 · United States");
    expect(pill?.textContent).toContain("Advisory guidance — not legally enforced");
    act(() => root.unmount());
  });
});
