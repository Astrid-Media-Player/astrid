import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest, CatalogCardPayload, SearchState } from "../src/bridge/types";
import { SearchScreen } from "../src/features/search/SearchScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let cleanup: (() => Promise<void>) | undefined;
afterEach(async () => cleanup?.());

const card: CatalogCardPayload = {
  id: "movie:1",
  kind: "movie",
  title: "Santa",
  headline: "Santa",
  overview: "",
  genres: [],
  isDirectlyPlayable: true,
  isSeries: false,
  isPlayable: true,
  isWatched: false,
  isInWatchlist: false,
};

async function mount({
  available,
  letter,
  items = [card],
}: {
  available: boolean;
  letter?: string;
  items?: CatalogCardPayload[];
}) {
  const posts: BridgeRequest[] = [];
  const answered = new Set<string>();
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const onLetterChange = vi.fn();
  const noop = () => {};
  const state: SearchState = {
    schema: "search.state.v1",
    query: "christmas",
    scope: "video",
    loading: "loaded",
    items,
    people: [],
    total: items.length,
    totalExact: true,
    hasMore: false,
    isLoadingMore: false,
    semanticUsed: false,
    offersFacets: false,
    letterFilter: letter,
  };
  const answers: Record<string, unknown> = {
    "search.query": state,
    "search.facets": { schema: "search.facets.v1", values: [] },
    "search.letters": { schema: "search.letters.v1", available },
    "search.suggestions": {
      schema: "search.suggestions.v1",
      scopes: [],
      scopesAvailable: false,
      topResults: [],
      people: [],
    },
  };
  await act(async () => {
    root.render(
      <BridgeProvider bridge={client}>
        <SearchScreen
          query="christmas"
          scope="video"
          letter={letter}
          onLetterChange={onLetterChange}
          onScopeChange={noop}
          openTitle={noop}
          openPerson={noop}
          playCard={noop}
        />
      </BridgeProvider>,
    );
  });
  // The letter check follows the results, so answer in two rounds.
  for (let round = 0; round < 2; round += 1) {
    await act(async () => {
      for (const post of [...posts]) {
        if (answered.has(post.id) || !(post.command in answers)) continue;
        answered.add(post.id);
        receive({ id: post.id, ok: true, result: answers[post.command] });
      }
    });
  }
  cleanup = async () => {
    await act(async () => root.unmount());
    container.remove();
    cleanup = undefined;
  };
  const select = () =>
    container.querySelector<HTMLSelectElement>('select[aria-label="Titles starting with"]');
  return { posts, container, select, onLetterChange };
}

describe("search letter filter", () => {
  it("offers every initial once the server is known to apply it", async () => {
    const { select, onLetterChange } = await mount({ available: true });
    const values = Array.from(select()?.options ?? []).map((option) => option.value);
    expect(values).toEqual(["", "#", ..."ABCDEFGHIJKLMNOPQRSTUVWXYZ"]);
    await act(async () => {
      select()!.value = "S";
      select()!.dispatchEvent(new Event("change", { bubbles: true }));
    });
    expect(onLetterChange).toHaveBeenCalledWith("S");
  });

  it("stays hidden on a server that ignores the letter", async () => {
    const { posts, select } = await mount({ available: false });
    expect(posts.some((post) => post.command === "search.letters")).toBe(true);
    expect(select()).toBeNull();
  });

  it("applies a restored letter to the first search", async () => {
    const { posts, select } = await mount({ available: true, letter: "S" });
    const first = posts.find((post) => post.command === "search.query");
    expect(first?.payload).toMatchObject({ query: "christmas", letter: "S" });
    expect(select()?.value).toBe("S");
  });

  it("offers a way back when no title starts with the letter", async () => {
    const { container, onLetterChange } = await mount({ available: true, letter: "X", items: [] });
    const button = Array.from(container.querySelectorAll("button")).find(
      (element) => element.textContent === "Show any letter",
    );
    expect(button).toBeDefined();
    await act(async () => button!.click());
    expect(onLetterChange).toHaveBeenCalledWith(undefined);
  });
});
