import { describe, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";
import { PosterCard } from "../src/components/media/PosterCard";
import { AppearanceContext, type Appearance } from "../src/appearance";
import type { CatalogCardPayload } from "../src/bridge/types";
import type { ContextMenuProps } from "../src/components/menus/ContextMenu";

const captureMenu = vi.fn((props: ContextMenuProps) => props.children);
vi.mock("../src/components/menus/ContextMenu", () => ({
  ContextMenu: (props: ContextMenuProps) => captureMenu(props),
}));

function card(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "episode:fam-s04e02",
    kind: "episode",
    title: "Have a Nice Sol",
    seriesTitle: "For All Mankind",
    seriesID: "series:fam",
    episodeNumber: 2,
    seasonNumber: 4,
    overview: "",
    genres: [],
    headline: "For All Mankind",
    subtitle: "S4 E2 · Have a Nice Sol",
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...overrides,
  };
}

const noop = () => {};

// An episode card names two things: the show on the headline/poster and the
// episode on the line underneath. The headline opens the show; the episode
// line opens that episode's own page.
describe("PosterCard", () => {
  it.each([false, true])("keeps separate Play and Open controls (landscape=%s)", (landscape) => {
    vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
    const container = document.createElement("div");
    document.body.append(container);
    const root = createRoot(container);
    const item = card();
    const onOpen = vi.fn();
    const onPlay = vi.fn();
    try {
      act(() => {
        root.render(
          <PosterCard card={item} landscape={landscape} onOpen={onOpen} onPlay={onPlay} />,
        );
      });
      const open = container.querySelector<HTMLButtonElement>(
        'button[aria-label="For All Mankind"]',
      )!;
      const play = container.querySelector<HTMLButtonElement>(
        'button[aria-label="Play For All Mankind"]',
      )!;
      expect(open).toBeInstanceOf(HTMLButtonElement);
      expect(play).toBeInstanceOf(HTMLButtonElement);
      expect(open.parentElement).toBe(play.parentElement);

      act(() => play.click());
      expect(onPlay).toHaveBeenCalledOnce();
      expect(onPlay).toHaveBeenCalledWith(item);
      expect(onOpen).not.toHaveBeenCalled();

      act(() => open.click());
      expect(onOpen).toHaveBeenCalledOnce();
      expect(onOpen).toHaveBeenCalledWith(item.seriesID, "series");
      expect(onPlay).toHaveBeenCalledOnce();
    } finally {
      act(() => root.unmount());
      container.remove();
      vi.unstubAllGlobals();
    }
  });

  it("keeps a history title visible without a play badge or playback menu actions", () => {
    const retained = card({ isPlayable: false, isDirectlyPlayable: false, progress: 0.5 });
    const html = renderToStaticMarkup(
      <PosterCard
        card={retained}
        onOpen={noop}
        onPlay={noop}
        onPlayFromBeginning={noop}
        onToggleFavorite={noop}
      />,
    );
    expect(html).toContain(retained.headline);
    expect(html).not.toContain("astrid-poster-card__play");
    const items = captureMenu.mock.lastCall?.[0].items ?? [];
    expect(items.map((item) => item.id)).not.toContain("play");
    expect(items.map((item) => item.id)).not.toContain("beginning");
  });

  it("makes the episode line a button of its own", () => {
    const html = renderToStaticMarkup(<PosterCard card={card()} onOpen={noop} />);
    expect(html).toContain("astrid-poster-card__subtitle--link");
    expect(html).toContain(">S4 E2 · Have a Nice Sol</button>");
  });

  it("keeps a non-episode subtitle as plain text", () => {
    const movie = card({
      id: "movie:heat",
      kind: "movie",
      title: "Heat",
      seriesTitle: undefined,
      seriesID: undefined,
      headline: "Heat",
      subtitle: "1995",
    });
    const html = renderToStaticMarkup(<PosterCard card={movie} onOpen={noop} />);
    expect(html).not.toContain("astrid-poster-card__subtitle--link");
    expect(html).toContain('<span class="astrid-poster-card__subtitle">1995</span>');
  });

  it.each([true, false])("marks watched cards in both layouts (landscape=%s)", (landscape) => {
    const html = renderToStaticMarkup(
      <PosterCard card={card({ isWatched: true })} landscape={landscape} onOpen={noop} />,
    );
    expect(html).toContain("astrid-watched-badge");
    expect(html).toContain('aria-label="Watched"');
    expect(html).toContain('fill="var(--success)"');
  });

  it("hides the progress bar on a watched card, even with a stale fraction", () => {
    const html = renderToStaticMarkup(
      <PosterCard card={card({ progress: 0.4, isWatched: true })} onOpen={noop} />,
    );
    expect(html).not.toContain("astrid-poster-card__progress");
  });

  it("shows the progress bar on an in-progress card", () => {
    const html = renderToStaticMarkup(
      <PosterCard card={card({ progress: 0.4, isWatched: false })} onOpen={noop} />,
    );
    expect(html).toContain("astrid-poster-card__progress");
    expect(html).toContain("width:40%");
  });

  it("leaves a movie headline a button opening the movie", () => {
    const movie = card({
      id: "movie:heat",
      kind: "movie",
      title: "Heat",
      seriesTitle: undefined,
      seriesID: undefined,
      headline: "Heat",
      subtitle: "1995",
    });
    const html = renderToStaticMarkup(<PosterCard card={movie} onOpen={noop} />);
    expect(html).toContain("astrid-poster-card__title");
  });

  it("blurs an unwatched episode's still while the profile asks for it", () => {
    const appearance: Appearance = { "catalog.hide_unwatched_episode_images": true };
    const html = renderToStaticMarkup(
      <AppearanceContext.Provider value={appearance}>
        <PosterCard
          card={card({
            posterURL: "https://example.invalid/still.jpg",
            posterIsEpisodeStill: true,
          })}
          onOpen={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(html).toContain("astrid-spoiler-image");
  });

  it("keeps a started episode's still and non-episode artwork visible", () => {
    const appearance: Appearance = { "catalog.hide_unwatched_episode_images": true };
    const started = renderToStaticMarkup(
      <AppearanceContext.Provider value={appearance}>
        <PosterCard
          card={card({
            posterURL: "https://example.invalid/still.jpg",
            posterIsEpisodeStill: true,
            positionSeconds: 120,
          })}
          onOpen={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(started).not.toContain("astrid-spoiler-image");
    const seriesArtwork = renderToStaticMarkup(
      <AppearanceContext.Provider value={appearance}>
        <PosterCard
          card={card({
            posterURL: "https://example.invalid/series.jpg",
            posterIsEpisodeStill: false,
          })}
          onOpen={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(seriesArtwork).not.toContain("astrid-spoiler-image");
  });

  it("selects the landscape backdrop's provenance for spoiler protection", () => {
    const appearance: Appearance = { "catalog.hide_unwatched_episode_images": true };
    const hidden = renderToStaticMarkup(
      <AppearanceContext.Provider value={appearance}>
        <PosterCard
          card={card({
            backdropURL: "https://example.invalid/still-wide.jpg",
            backdropIsEpisodeStill: true,
            posterURL: "https://example.invalid/series-poster.jpg",
            posterIsEpisodeStill: false,
          })}
          landscape
          onOpen={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(hidden).toContain("astrid-spoiler-image");
    const visible = renderToStaticMarkup(
      <AppearanceContext.Provider value={appearance}>
        <PosterCard
          card={card({
            backdropURL: "https://example.invalid/season-backdrop.jpg",
            backdropIsEpisodeStill: false,
            posterURL: "https://example.invalid/still.jpg",
            posterIsEpisodeStill: true,
          })}
          landscape
          onOpen={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(visible).not.toContain("astrid-spoiler-image");
  });

  it("describes a visible content_rating overlay on the poster open button", () => {
    const appearance: Appearance = {
      "ui.card_overlays_enabled": true,
      defaults: {
        order: ["content_rating"],
        items: { content_rating: { enabled: true, position: "top-left" } },
      },
    };
    const html = renderToStaticMarkup(
      <AppearanceContext.Provider value={appearance}>
        <PosterCard
          card={card({
            overlaySummary: { content_rating: "PG-13" },
            contentRatingGuidance: {
              original: "PG-13",
              status: "recognised",
              rating: {
                system: "mpa",
                authority: "Motion Picture Association (MPA)",
                country: "United States",
                medium: "film",
                classification: "PG-13",
                summary: "Parents strongly cautioned.",
                enforcement: "advisory",
              },
              possibilities: [],
            },
          })}
          onOpen={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(html).toContain("aria-describedby=");
    expect(html).toContain("astrid-visually-hidden");
    expect(html).toContain("PG-13 · United States");
    expect(html).toContain("Advisory only");
  });
});

function capturedMenu() {
  const menu = captureMenu.mock.lastCall?.[0];
  if (!menu) throw new Error("Expected a poster context menu");
  return menu;
}

describe("poster playback menu", () => {
  it.each(["movie", "series"])("plays the selected %s through the poster callback", (kind) => {
    const item = card({
      kind,
      id: kind + ":1",
      isSeries: kind === "series",
      isDirectlyPlayable: kind === "movie",
    });
    const play = vi.fn();
    captureMenu.mockClear();
    renderToStaticMarkup(<PosterCard card={item} onOpen={noop} onPlay={play} />);
    const menu = capturedMenu();
    expect(menu.items[0]).toMatchObject({ id: "play", label: "Play" });
    menu.onSelect("play");
    expect(play).toHaveBeenCalledWith(item);
  });

  it("offers restart without progress only for Continue Watching episodes", () => {
    const restart = vi.fn();
    for (const continuing of [false, true]) {
      captureMenu.mockClear();
      renderToStaticMarkup(
        <PosterCard
          card={card()}
          onOpen={noop}
          onPlay={noop}
          onPlayFromBeginning={restart}
          onRemoveFromContinueWatching={continuing ? noop : undefined}
        />,
      );
      const menu = capturedMenu();
      expect(menu.items.some((item) => item.id === "beginning")).toBe(continuing);
      if (continuing) menu.onSelect("beginning");
    }
    expect(restart).toHaveBeenCalledOnce();
  });
});
