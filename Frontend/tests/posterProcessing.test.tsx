import { afterEach, describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { PosterCard, PosterGrid } from "../src/components/media/PosterCard";
import {
  isItemMetadataLoading,
  isItemMetadataUpdated,
  markItemMetadataUpdated,
  resetItemProcessing,
  useItemMetadataLoading,
} from "../src/components/media/ItemProcessing";
import type { CatalogCardPayload } from "../src/bridge/types";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function card(id: string, title: string, status?: string): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title,
    overview: "",
    genres: [],
    headline: title,
    subtitle: "1995",
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...(status !== undefined ? { status } : {}),
  };
}

const noop = () => {};

afterEach(() => {
  resetItemProcessing();
  document.body.innerHTML = "";
});

describe("per-item metadata loading state", () => {
  it("is driven only by the item's own Silo status being pending", () => {
    expect(isItemMetadataLoading("movie:a", "pending")).toBe(true);
    expect(isItemMetadataLoading("movie:a", "PENDING")).toBe(true);
    // Established / settled items are untouched.
    expect(isItemMetadataLoading("movie:a", "matched")).toBe(false);
    expect(isItemMetadataLoading("movie:a", "unmatched")).toBe(false);
    expect(isItemMetadataLoading("movie:a", "ambiguous")).toBe(false);
    // No reliable status on the item: never assume it is loading.
    expect(isItemMetadataLoading("movie:a", undefined)).toBe(false);
  });

  it("records metadata_updated per item and clears only that item", () => {
    expect(isItemMetadataUpdated("movie:a")).toBe(false);
    markItemMetadataUpdated("movie:a");
    expect(isItemMetadataUpdated("movie:a")).toBe(true);
    expect(isItemMetadataUpdated("movie:b")).toBe(false);
    expect(isItemMetadataLoading("movie:a", "pending")).toBe(false);
    expect(isItemMetadataLoading("movie:b", "pending")).toBe(true);
    // Items without a pending status never load, updated or not.
    expect(isItemMetadataLoading("movie:c", "matched")).toBe(false);
    resetItemProcessing();
    expect(isItemMetadataUpdated("movie:a")).toBe(false);
    expect(isItemMetadataLoading("movie:a", "pending")).toBe(true);
  });

  it("notifies subscribers only when an item's loading state changes", () => {
    let calls = 0;
    function Probe() {
      const loading = useItemMetadataLoading("movie:a", "pending");
      calls += 1;
      return <span data-value={String(loading)} />;
    }
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => root.render(<Probe />));
    expect(container.querySelector("span")?.getAttribute("data-value")).toBe("true");
    const before = calls;
    // A different item's update does not rerender this card.
    act(() => markItemMetadataUpdated("movie:other"));
    expect(calls).toBe(before);
    act(() => markItemMetadataUpdated("movie:a"));
    expect(container.querySelector("span")?.getAttribute("data-value")).toBe("false");
    expect(calls).toBeGreaterThan(before);
    act(() => root.unmount());
  });
});

describe("PosterCard per-item loading treatment", () => {
  it("shows the treatment only on the pending item, not on established items", () => {
    const pending = renderToStaticMarkup(
      <PosterCard card={card("movie:new", "New Show", "pending")} onOpen={noop} />,
    );
    expect(pending).toContain("astrid-poster-card__processing");
    expect(pending).toContain("astrid-spin");
    expect(pending).toContain('data-metadata-loading="true"');

    const matched = renderToStaticMarkup(
      <PosterCard card={card("movie:old", "Old Show", "matched")} onOpen={noop} />,
    );
    expect(matched).not.toContain("astrid-poster-card__processing");
    expect(matched).not.toContain("data-metadata-loading");

    const noStatus = renderToStaticMarkup(
      <PosterCard card={card("movie:plain", "Plain")} onOpen={noop} />,
    );
    expect(noStatus).not.toContain("astrid-poster-card__processing");
  });

  it("keeps independent loading state per item in a grid", () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const cards = [
      card("movie:new-a", "New A", "pending"),
      card("movie:old", "Old", "matched"),
      card("movie:new-b", "New B", "pending"),
    ];
    act(() => {
      root.render(<PosterGrid items={cards} onOpen={noop} />);
    });
    const loadingIDs = () =>
      Array.from(container.querySelectorAll(".astrid-poster-card[data-metadata-loading]")).map(
        (node) => node.getAttribute("data-card-id"),
      );
    expect(loadingIDs()).toEqual(["movie:new-a", "movie:new-b"]);
    // Both new items animate simultaneously; the old one never does.

    // New A's metadata finishes: only its treatment clears.
    act(() => markItemMetadataUpdated("movie:new-a"));
    expect(loadingIDs()).toEqual(["movie:new-b"]);
    // The grid's card DOM nodes stay mounted (no remount).
    expect(container.querySelectorAll(".astrid-poster-card").length).toBe(3);

    // New B finishes too: nothing is left loading.
    act(() => markItemMetadataUpdated("movie:new-b"));
    expect(loadingIDs()).toEqual([]);
    act(() => root.unmount());
  });

  it("derives the treatment from the central store, so a remounted (virtualised) card is correct", () => {
    const pending = card("movie:new", "New", "pending");
    expect(renderToStaticMarkup(<PosterCard card={pending} onOpen={noop} />)).toContain(
      "astrid-poster-card__processing",
    );
    markItemMetadataUpdated("movie:new");
    // A card mounted fresh after completion reads the store and shows nothing.
    expect(renderToStaticMarkup(<PosterCard card={pending} onOpen={noop} />)).not.toContain(
      "astrid-poster-card__processing",
    );
    resetItemProcessing();
    // A card mounted fresh while the item is still pending shows the treatment.
    expect(renderToStaticMarkup(<PosterCard card={pending} onOpen={noop} />)).toContain(
      "astrid-poster-card__processing",
    );
  });

  it("keeps the poster button the card's only clickable target (overlay is passive)", () => {
    const html = renderToStaticMarkup(
      <PosterCard card={card("movie:new", "New", "pending")} onOpen={noop} />,
    );
    expect(html).toContain('aria-hidden="true"><svg');
    expect(html).not.toContain('astrid-poster-card__processing" role');
  });
});
