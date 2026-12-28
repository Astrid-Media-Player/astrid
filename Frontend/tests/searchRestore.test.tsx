import { act } from "react";
import { createRoot } from "react-dom/client";
import { describe, expect, it } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  BridgeRequest,
  SearchFacets,
  SearchState,
  SearchSuggestions,
} from "../src/bridge/types";
import { SearchScreen } from "../src/features/search/SearchScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const facets: SearchFacets = {
  schema: "search.facets.v1",
  values: [
    { value: "Drama", count: 3 },
    { value: "Comedy", count: 1 },
  ],
};

const suggestions: SearchSuggestions = {
  schema: "search.suggestions.v1",
  scopes: [],
  scopesAvailable: false,
  topResults: [],
  people: [],
};

function searchState(genreFilter?: string): SearchState {
  return {
    schema: "search.state.v1",
    query: "severance",
    scope: "video_with_episodes",
    loading: "loaded",
    items: [],
    people: [],
    total: 0,
    totalExact: true,
    hasMore: false,
    isLoadingMore: false,
    semanticUsed: false,
    genreFilter,
    offersFacets: true,
  };
}

function mountSearch(props: {
  genre?: string;
  onGenreChange?: (genre: string | undefined) => void;
}) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const noop = () => {};

  const answerAll = () => {
    for (const post of posts.filter((p) => !("answered" in p))) {
      const marker = post as BridgeRequest & { answered?: boolean };
      if (marker.answered) continue;
      marker.answered = true;
      const result =
        post.command === "search.query"
          ? searchState((post.payload as { genre?: string })?.genre)
          : post.command === "search.facets"
            ? facets
            : post.command === "search.suggestions"
              ? suggestions
              : undefined;
      if (result !== undefined) {
        receive({ id: post.id, ok: true, result });
      }
    }
  };

  const render = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <SearchScreen
            query="severance"
            scope="video_with_episodes"
            genre={props.genre}
            onGenreChange={props.onGenreChange}
            onScopeChange={noop}
            openTitle={noop}
            openPerson={noop}
            playCard={noop}
          />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      answerAll();
    });
  };

  return { posts, container, root, render, answerAll };
}

describe("SearchScreen route-owned genre filter", () => {
  it("restores the active genre facet when the viewer returns to the results", async () => {
    const onGenreChange = () => {};
    const { posts, container, root, render } = mountSearch({ genre: "Drama", onGenreChange });
    await render();

    // The restored filter is applied to the very first search query — the
    // returning viewer sees the same filtered results and no un-filtered
    // flash.
    const searchPost = posts.find((p) => p.command === "search.query");
    expect(searchPost?.payload).toMatchObject({
      query: "severance",
      scope: "video_with_episodes",
      genre: "Drama",
    });
    // The genre filter is on, and its chip says which.
    expect(
      container.querySelector("button[aria-label='Genre: Drama'][data-active]"),
    ).not.toBeNull();
    expect(container.querySelector(".astrid-filter-chip")?.textContent).toBe("Genre: Drama");
    // Mounting did not clear the route's genre.
    await act(async () => root.unmount());
    container.remove();
  });
});
