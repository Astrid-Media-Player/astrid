import { afterEach, describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { PosterCard } from "../src/components/media/PosterCard";
import { Commands } from "../src/bridge/types";
import type { CatalogCardPayload } from "../src/bridge/types";
import {
  cachedSeriesCounts,
  invalidateSeriesCounts,
  loadSeriesCounts,
  mergeSeriesCounts,
  resetSeriesCounts,
  useSeriesSubtitle,
} from "../src/components/media/SeriesCounts";
import { t } from "../src/i18n";

function card(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "series:severance",
    kind: "series",
    title: "Severance",
    overview: "",
    genres: [],
    headline: "Severance",
    subtitle: "2022",
    isDirectlyPlayable: false,
    isSeries: true,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...overrides,
  };
}

function Subtitle({ value }: { value: CatalogCardPayload }) {
  const subtitle = useSeriesSubtitle(value);
  return <span>{subtitle ?? "(none)"}</span>;
}

// A series card's subtitle is its season count ("1 season", "2 seasons") from
// the series facts when available. The supplied subtitle is the fallback.
describe("series card subtitles", () => {
  afterEach(() => resetSeriesCounts());

  it("refreshes unchanged cards once and ignores late answers from before a scan", async () => {
    const cards = [card(), card()];
    const answer = (seasonCount: number) => ({
      counts: { "series:severance": { seasonCount, episodeCount: 12 } },
    });
    let finish!: (value: ReturnType<typeof answer>) => void;
    const old = loadSeriesCounts(
      cards,
      () =>
        new Promise((resolve) => {
          finish = resolve;
        }),
    );
    invalidateSeriesCounts();
    let reads = 0;
    const fresh = async (ids: string[]) => {
      expect(ids).toEqual(["series:severance"]);
      reads++;
      return answer(8);
    };
    await loadSeriesCounts(cards, fresh);
    await loadSeriesCounts(cards, fresh);
    finish(answer(7));
    await old;
    expect(reads).toBe(1);
    expect(cachedSeriesCounts("series:severance")?.seasonCount).toBe(8);
    invalidateSeriesCounts();
    await loadSeriesCounts(cards, async () => answer(7));
    expect(cachedSeriesCounts("series:severance")?.seasonCount).toBe(7);
  });

  it("discards counts and ignores late replies after leaving a profile", async () => {
    const id = "series:severance";
    const counts = { [id]: { seasonCount: 2, episodeCount: 19 } };
    mergeSeriesCounts(counts);
    const pending = loadSeriesCounts([card()], async () => ({ counts }));
    resetSeriesCounts();
    await pending;
    expect(cachedSeriesCounts(id)).toBeUndefined();
    await loadSeriesCounts([card()], async () => ({ counts }));
    expect(cachedSeriesCounts(id)).toEqual(counts[id]);
  });

  it("names the catalog.seriesCounts command", () => {
    expect(Commands.seriesCounts).toBe("catalog.seriesCounts");
  });

  it("shows 1 season / N seasons for series cards from the cached counts", () => {
    mergeSeriesCounts({ "series:severance": { seasonCount: 2, episodeCount: 19 } });
    const html = renderToStaticMarkup(<Subtitle value={card()} />);
    expect(html).toContain("2 seasons");
    mergeSeriesCounts({ "series:one": { seasonCount: 1, episodeCount: 8 } });
    const one = renderToStaticMarkup(<Subtitle value={card({ id: "series:one" })} />);
    expect(one).toContain("1 season");
    expect(t("{count} seasons", { count: 2 })).toBe("2 seasons");
    expect(t("1 season")).toBe("1 season");
  });

  it("shows the year until the poster has a positive season count", () => {
    const poster = () => renderToStaticMarkup(<PosterCard card={card()} onOpen={() => {}} />);
    expect(poster()).toContain('class="astrid-poster-card__subtitle">2022<');
    mergeSeriesCounts({ "series:severance": { seasonCount: 0, episodeCount: 19 } });
    expect(poster()).toContain('class="astrid-poster-card__subtitle">2022<');
    mergeSeriesCounts({ "series:severance": { seasonCount: 2, episodeCount: 0 } });
    expect(poster()).toContain('class="astrid-poster-card__subtitle">2 seasons<');
  });

  it("shows the server's sort value instead, and only when it sent one", () => {
    mergeSeriesCounts({ "series:severance": { seasonCount: 2, episodeCount: 4 } });
    const subtitle = (overrides: Partial<CatalogCardPayload>) =>
      /__subtitle">([^<]*)</.exec(
        renderToStaticMarkup(<PosterCard card={card(overrides)} onOpen={() => {}} />),
      )?.[1];
    // The counts say half; the server's ratio wins.
    const counts = { watchedCount: 2, unplayedCount: 2 };
    expect(subtitle({ ...counts, sortProgressRatio: 0.25 })).toBe("25% watched");
    expect(subtitle({ ...counts, sortProgressRatio: 0 })).toBe("0% watched");
    expect(subtitle({ ...counts, sortProgressRatio: 0.29 })).toBe("29% watched");
    expect(subtitle({ ...counts, sortProgressRatio: 0.999 })).toBe("99% watched");
    expect(subtitle({ ...counts, sortPlayCount: 1 })).toBe("1 play");
    expect(subtitle({ ...counts, sortPlayCount: 1240 })).toBe("1,240 plays");
    expect(subtitle(counts)).toBe("2 seasons");
  });

  it("keeps an episode card's link to the episode", () => {
    const html = renderToStaticMarkup(
      <PosterCard
        card={card({
          kind: "episode",
          seriesID: "series:severance",
          subtitle: "S1 E1",
          sortPlayCount: 3,
        })}
        onOpen={() => {}}
      />,
    );
    expect(html).toContain("S1 E1");
    expect(html).not.toContain("3 plays");
  });
});
