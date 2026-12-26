import { afterEach, describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { PosterCard, PosterGrid } from "../src/components/media/PosterCard";
import { mergeSeriesCounts, resetSeriesCounts } from "../src/components/media/SeriesCounts";
import type { CatalogCardPayload } from "../src/bridge/types";

function card(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "series:seveneves",
    kind: "series",
    title: "Seveneves",
    overview: "",
    genres: [],
    headline: "Seveneves",
    subtitle: undefined,
    isDirectlyPlayable: false,
    isSeries: true,
    isTelevision: true,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...overrides,
  };
}

const noop = () => {};

// History mixes films and shows: every card names its kind under the poster
// title ("TV show" / "Film"), and a show card still keeps its season count or
// episode line underneath.
describe("History card kind", () => {
  afterEach(resetSeriesCounts);
  it("names a show as a TV show and a film as a film", () => {
    const show = renderToStaticMarkup(<PosterCard card={card()} onOpen={noop} kindLabel />);
    expect(show).toContain('class="astrid-poster-card__kind">TV show<');
    const film = renderToStaticMarkup(
      <PosterCard
        card={card({
          id: "movie:heat",
          kind: "movie",
          title: "Heat",
          headline: "Heat",
          isSeries: false,
          isTelevision: false,
          subtitle: "1995",
        })}
        onOpen={noop}
        kindLabel
      />,
    );
    expect(film).toContain('class="astrid-poster-card__kind">Film<');
    expect(film).toContain('<span class="astrid-poster-card__subtitle">1995</span>');
  });

  it("keeps the season count under the kind for a show with counts", () => {
    mergeSeriesCounts({ "series:seveneves": { seasonCount: 2, episodeCount: 19 } });
    const html = renderToStaticMarkup(<PosterCard card={card()} onOpen={noop} kindLabel />);
    expect(html).toContain("TV show");
    expect(html).toContain('<span class="astrid-poster-card__subtitle">2 seasons</span>');
  });

  it("keeps the episode line under the kind for an episode card", () => {
    const html = renderToStaticMarkup(
      <PosterCard
        card={card({
          id: "episode:1",
          kind: "episode",
          title: "Pilot",
          seriesTitle: "Severance",
          seriesID: "series:sev",
          headline: "Severance",
          subtitle: "S1 E1 · Pilot",
          isSeries: false,
          isDirectlyPlayable: true,
        })}
        onOpen={noop}
        kindLabel
      />,
    );
    expect(html).toContain("TV show");
    expect(html).toContain("S1 E1 · Pilot");
  });

  it("names the kind from isTelevision when present, even without isSeries", () => {
    const html = renderToStaticMarkup(
      <PosterCard
        card={card({ id: "series:x", kind: "series", isSeries: false, isTelevision: true })}
        onOpen={noop}
        kindLabel
      />,
    );
    expect(html).toContain("TV show");
  });

  it("shows no kind label on grids that do not ask for it (watchlist, rows)", () => {
    const html = renderToStaticMarkup(<PosterCard card={card()} onOpen={noop} />);
    expect(html).not.toContain("astrid-poster-card__kind");
  });

  it("PosterGrid passes kindLabel through to its cards", () => {
    const html = renderToStaticMarkup(<PosterGrid items={[card()]} onOpen={noop} kindLabel />);
    expect(html).toContain("TV show");
  });
});
