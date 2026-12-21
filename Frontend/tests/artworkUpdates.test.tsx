import { afterEach, describe, expect, it } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { ArtworkChangedPayload, BridgeRequest, CatalogCardPayload } from "../src/bridge/types";
import {
  applyArtworkChanged,
  itemArtworkUpdate,
  resetArtworkUpdates,
  useArtworkChangedEvents,
  useArtworkImage,
} from "../src/components/media/ArtworkUpdates";
import { PosterCard } from "../src/components/media/PosterCard";
import { SeasonCard, EpisodeRow } from "../src/features/detail/TitleDetailScreen";
import type { SeasonSummaryPayload, TitleDetailState } from "../src/bridge/types";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  resetArtworkUpdates();
  document.body.innerHTML = "";
});

function artworkChanged(overrides: Partial<ArtworkChangedPayload> = {}): ArtworkChangedPayload {
  return {
    schema: "catalog.artworkChanged.v1",
    itemID: "movie:heat",
    posterURL: "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
    revision: 1,
    slot: "poster",
    ...overrides,
  };
}

function card(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "movie:heat",
    kind: "movie",
    title: "Heat",
    overview: "",
    genres: [],
    posterURL: "http://silo/api/v2/artwork/poster-old.jpg?exp=1&sig=old",
    headline: "Heat",
    subtitle: "1995",
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...overrides,
  };
}

const noop = () => {};

/** Two mounted poster cards for the same item, as a grid and a carousel
 * would show them at once. */
function mountTwoCards(item: CatalogCardPayload, other: CatalogCardPayload) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => {
    root.render(
      <>
        <div data-testid="grid">
          <PosterCard card={item} onOpen={noop} onEditMetadata={noop} />
        </div>
        <div data-testid="carousel">
          <PosterCard card={item} onOpen={noop} />
        </div>
        <div data-testid="other">
          <PosterCard card={other} onOpen={noop} />
        </div>
      </>,
    );
  });
  return { container, root };
}

/** The topmost (current) image inside a card: while a new artwork is loading
 * the previous frame stays painted underneath. */
function imgSrc(container: HTMLElement, selector: string): string | null {
  const images = container.querySelectorAll(`${selector} img`);
  return images[images.length - 1]?.getAttribute("src") ?? null;
}

describe("artwork update store", () => {
  it("records an item's confirmed artwork and merges slots for that item", () => {
    applyArtworkChanged(artworkChanged());
    expect(itemArtworkUpdate("movie:heat")?.posterURL).toContain("poster-new.jpg");
    expect(itemArtworkUpdate("movie:other")).toBeUndefined();

    // A later backdrop change for the same item keeps the fresh poster too.
    applyArtworkChanged(
      artworkChanged({
        backdropURL: "http://silo/api/v2/artwork/backdrop-new.jpg?astridArtworkRevision=2",
        revision: 2,
        slot: "backdrop",
      }),
    );
    const update = itemArtworkUpdate("movie:heat");
    expect(update?.posterURL).toContain("poster-new.jpg");
    expect(update?.backdropURL).toContain("backdrop-new.jpg");
    expect(update?.revision).toBe(2);
  });

  it("gives the same URL a new revision so the image still reloads", () => {
    const same = "http://silo/api/v2/artwork/poster.jpg?exp=1&sig=same";
    applyArtworkChanged(artworkChanged({ posterURL: same, revision: 1 }));
    const first = itemArtworkUpdate("movie:heat")!;
    applyArtworkChanged(artworkChanged({ posterURL: same, revision: 2 }));
    const second = itemArtworkUpdate("movie:heat")!;
    expect(second.posterURL).toBe(first.posterURL);
    expect(second.revision).not.toBe(first.revision);
  });

  it("clears every item's record on reset", () => {
    applyArtworkChanged(artworkChanged());
    resetArtworkUpdates();
    expect(itemArtworkUpdate("movie:heat")).toBeUndefined();
  });
});

describe("catalog.artworkChanged bridge event", () => {
  it("applies the event's item-scoped artwork while the shell listens", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const client = new BridgeClient(bridge);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    function Probe() {
      useArtworkChangedEvents();
      const image = useArtworkImage("movie:heat", "poster", "http://silo/old.jpg");
      return <span data-src={image.src} data-key={image.key} />;
    }
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <Probe />
        </BridgeProvider>,
      );
    });
    expect(container.querySelector("span")?.getAttribute("data-src")).toBe("http://silo/old.jpg");

    await act(async () => {
      receive({
        event: "catalog.artworkChanged",
        payload: artworkChanged({
          posterURL: "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
          revision: 1,
        }),
      });
    });
    const span = container.querySelector("span");
    expect(span?.getAttribute("data-src")).toBe("http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1");
    expect(span?.getAttribute("data-key")).toBe("movie:heat:poster:1");
    act(() => root.unmount());
  });

  it("ignores malformed payloads", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const client = new BridgeClient(bridge);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    function Probe() {
      useArtworkChangedEvents();
      return null;
    }
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <Probe />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ event: "catalog.artworkChanged", payload: { schema: "catalog.artworkChanged.v1" } });
    });
    expect(itemArtworkUpdate("")).toBeUndefined();
    act(() => root.unmount());
  });
});

describe("PosterCard artwork refresh", () => {
  it("updates a title's poster immediately after a confirmed change", () => {
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other", title: "Other", posterURL: "http://silo/other.jpg" }));
    expect(imgSrc(container, '[data-testid="grid"]')).toBe("http://silo/api/v2/artwork/poster-old.jpg?exp=1&sig=old");

    act(() => {
      applyArtworkChanged(artworkChanged());
    });
    expect(imgSrc(container, '[data-testid="grid"]')).toBe(
      "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
    );
    act(() => root.unmount());
  });

  it("updates every mounted representation of the same item", () => {
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other", title: "Other", posterURL: "http://silo/other.jpg" }));
    act(() => {
      applyArtworkChanged(artworkChanged());
    });
    // The grid card and the carousel card both show the new poster.
    expect(imgSrc(container, '[data-testid="grid"]')).toBe(
      "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
    );
    expect(imgSrc(container, '[data-testid="carousel"]')).toBe(
      "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
    );
    act(() => root.unmount());
  });

  it("leaves other titles' posters untouched", () => {
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other", title: "Other", posterURL: "http://silo/other.jpg" }));
    act(() => {
      applyArtworkChanged(artworkChanged());
    });
    expect(imgSrc(container, '[data-testid="other"]')).toBe("http://silo/other.jpg");
    act(() => root.unmount());
  });

  it("re-keys the image when the server returns the same URL", () => {
    const sameURL = "http://silo/api/v2/artwork/poster.jpg?exp=1&sig=same";
    const { container, root } = mountTwoCards(card({ posterURL: sameURL }), card({ id: "movie:other", posterURL: "http://silo/other.jpg" }));
    const before = container.querySelector('[data-testid="grid"] img');

    act(() => {
      applyArtworkChanged(artworkChanged({ posterURL: sameURL, revision: 1 }));
    });
    const after = container.querySelector('[data-testid="grid"] img:last-of-type');
    // The src is the same URL, yet the image element is a fresh one (keyed by
    // the revision) so WKWebView re-requests the bytes rather than reusing
    // the decoded image.
    expect(after?.getAttribute("src")).toBe(sameURL);
    expect(after).not.toBe(before);
    act(() => root.unmount());
  });

  it("ends the initial artwork placeholder even when the image fails", () => {
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other" }));
    const image = container.querySelector('[data-testid="grid"] img');
    expect(image?.hasAttribute("data-artwork-loading")).toBe(true);
    act(() => {
      image?.dispatchEvent(new Event("error"));
    });
    expect(image?.hasAttribute("data-artwork-loading")).toBe(false);
    act(() => root.unmount());
  });

  it("shows the previous poster until the new one has loaded, then swaps", () => {
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other", posterURL: "http://silo/other.jpg" }));
    act(() => {
      applyArtworkChanged(artworkChanged({ revision: 1 }));
    });
    const grid = container.querySelector('[data-testid="grid"]');
    const images = grid?.querySelectorAll("img") ?? [];
    // While the new image is loading, the previous frame stays painted
    // underneath, so the poster never empties or shows a broken glyph.
    expect(images.length).toBe(2);
    expect(images[0]?.getAttribute("src")).toBe("http://silo/api/v2/artwork/poster-old.jpg?exp=1&sig=old");
    expect(images[1]?.getAttribute("src")).toBe(
      "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
    );

    // Once it loads, the old layer is dropped.
    act(() => {
      images[1]!.dispatchEvent(new Event("load"));
    });
    const after = grid?.querySelectorAll("img") ?? [];
    expect(after.length).toBe(1);
    expect(after[0]?.getAttribute("src")).toBe(
      "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
    );
    act(() => root.unmount());
  });

  it("falls back to the previous poster if the new image fails to load", () => {
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other", posterURL: "http://silo/other.jpg" }));
    act(() => {
      applyArtworkChanged(artworkChanged({ revision: 1 }));
    });
    const grid = container.querySelector('[data-testid="grid"]');
    const images = grid?.querySelectorAll("img") ?? [];
    act(() => {
      images[1]!.dispatchEvent(new Event("error"));
    });
    const after = Array.from(grid?.querySelectorAll("img") ?? []);
    expect(after.some((img) => img.getAttribute("src") === "http://silo/api/v2/artwork/poster-old.jpg?exp=1&sig=old")).toBe(true);
    act(() => root.unmount());
  });

  it("remounting after navigation keeps the confirmed artwork (old payload URL)", () => {
    // Navigating away and back re-renders the card from its payload, which may
    // still carry the pre-change URL: the item-specific store keeps the new
    // poster rather than letting the old one reappear.
    act(() => {
      applyArtworkChanged(artworkChanged());
    });
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other", posterURL: "http://silo/other.jpg" }));
    expect(imgSrc(container, '[data-testid="grid"]')).toBe(
      "http://silo/api/v2/artwork/poster-new.jpg?astridArtworkRevision=1",
    );
    act(() => root.unmount());
  });

  it("updates a season card's poster and an episode's still for that item", () => {
    const season: SeasonSummaryPayload = {
      id: "season:series-1-s1",
      seasonNumber: 1,
      title: "Season 1",
      episodeCount: 8,
      airDate: "",
      overview: "",
      posterURL: "http://silo/season-old.jpg",
      isSpecials: false,
      isPlayed: false,
      label: "Season 1",
      playLabel: "Play",
    };
    const episode: TitleDetailState["episodesBySeason"][string][number] = {
      id: "episode:series-1-s1e1",
      seasonNumber: 1,
      episodeNumber: 1,
      title: "Pilot",
      overview: "",
      runtimeMinutes: 50,
      airDate: "",
      stillURL: "http://silo/still-old.jpg",
      seriesTitle: "Show",
      numbering: "S1 E1",
      runtimeLabel: "50 min",
      isPlayed: false,
      isFavorite: false,
      inWatchlist: false,
    };
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <>
          <SeasonCard season={season} selected={false} onSelect={noop} />
          <EpisodeRow episode={episode} onOpen={noop} onPlay={noop} onToggleWatched={noop} />
        </>,
      );
    });
    const pending = container.querySelectorAll("img[data-artwork-loading]");
    expect(pending).toHaveLength(2);
    act(() => {
      pending.forEach((image) => image.dispatchEvent(new Event("load")));
    });
    expect(container.querySelector("img[data-artwork-loading]")).toBeNull();
    act(() => {
      applyArtworkChanged(
        artworkChanged({
          itemID: season.id,
          posterURL: "http://silo/season-new.jpg?astridArtworkRevision=1",
          revision: 1,
        }),
      );
      applyArtworkChanged(
        artworkChanged({
          itemID: episode.id,
          posterURL: undefined,
          stillURL: "http://silo/still-new.jpg?astridArtworkRevision=1",
          revision: 1,
          slot: "still",
        }),
      );
    });
    const imgs = container.querySelectorAll("img");
    const srcs = Array.from(imgs).map((img) => img.getAttribute("src"));
    // The new artwork is painted on top; the previous frame stays underneath
    // until the new one finishes loading (jsdom never fires `load`).
    expect(srcs).toContain("http://silo/season-new.jpg?astridArtworkRevision=1");
    expect(srcs).toContain("http://silo/still-new.jpg?astridArtworkRevision=1");
    // Once loaded, the old layer is dropped.
    act(() => {
      for (const img of Array.from(imgs)) {
        if (img.getAttribute("src")?.includes("-new.jpg")) img.dispatchEvent(new Event("load"));
      }
    });
    const after = Array.from(container.querySelectorAll("img")).map((img) => img.getAttribute("src"));
    expect(after).toEqual([
      "http://silo/season-new.jpg?astridArtworkRevision=1",
      "http://silo/still-new.jpg?astridArtworkRevision=1",
    ]);
    act(() => root.unmount());
  });

  it("keeps showing the latest successfully saved poster across repeated updates", () => {
    const { container, root } = mountTwoCards(card(), card({ id: "movie:other", posterURL: "http://silo/other.jpg" }));
    act(() => {
      applyArtworkChanged(artworkChanged({
        posterURL: "http://silo/api/v2/artwork/poster-a.jpg?astridArtworkRevision=1",
        revision: 1,
      }));
    });
    expect(imgSrc(container, '[data-testid="grid"]')).toBe(
      "http://silo/api/v2/artwork/poster-a.jpg?astridArtworkRevision=1",
    );
    act(() => {
      applyArtworkChanged(artworkChanged({
        posterURL: "http://silo/api/v2/artwork/poster-b.jpg?astridArtworkRevision=2",
        revision: 2,
      }));
    });
    expect(imgSrc(container, '[data-testid="grid"]')).toBe(
      "http://silo/api/v2/artwork/poster-b.jpg?astridArtworkRevision=2",
    );
    act(() => root.unmount());
  });
});
