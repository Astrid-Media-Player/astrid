import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { BridgeProvider } from "../src/app/BridgeContext";
import { AppShell } from "../src/app/AppShell";
import type {
  AppStateSnapshot,
  BridgeRequest,
  CatalogCardPayload,
  HomeState,
  SearchFacets,
  SearchState,
  SearchSuggestions,
} from "../src/bridge/types";

// Clearing a search on a title page should leave the viewer on that title.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const snapshot: AppStateSnapshot = {
  schema: "app.state.v1",
  stage: "home",
  server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
  account: { id: "a1", username: "laura", isAdministrator: false, canCurateMetadata: false },
  profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
};

const homeState: HomeState = {
  schema: "home.state.v1",
  loading: "loaded",
  accountName: "Laura",
  libraries: [],
  rows: [],
};

const suggestions: SearchSuggestions = {
  schema: "search.suggestions.v1",
  scopes: [],
  scopesAvailable: false,
  topResults: [],
  people: [],
};

const facets: SearchFacets = { schema: "search.facets.v1", values: [] };

function card(id: string, headline: string): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title: headline,
    overview: "",
    genres: [],
    headline,
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
  };
}

function searchState(query: string, scope = "video"): SearchState {
  return {
    schema: "search.state.v1",
    query,
    scope,
    loading: "loaded",
    items: query ? [card("m1", "Severance")] : [],
    people: [],
    total: query ? 1 : undefined,
    totalExact: true,
    hasMore: false,
    isLoadingMore: false,
    semanticUsed: false,
    offersFacets: false,
  };
}

function harness(searchSuggestions = suggestions) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const answered = new Set<string>();

  // Answers every pending bridge command, then flushes the microtasks the
  // shim's promise resolutions queue (useCommandState folds them into React
  // state), so the DOM reflects the answers before the caller reads it.
  const answer = async () => {
    for (const post of posts.filter((item) => !answered.has(item.id))) {
      answered.add(post.id);
      if (post.command === "home.layout") {
        await act(async () => receive({ id: post.id, ok: true, result: homeState }));
      } else if (post.command === "search.query") {
        const payload = post.payload as { query?: string; scope?: string; preview?: boolean };
        const result = searchState(payload.query ?? "", payload.scope ?? "video");
        if (payload.preview) {
          result.items.push(
            ...Array.from({ length: 6 }, (_, i) => card("extra" + i, "Title " + i)),
          );
          result.people = Array.from({ length: 4 }, (_, i) => ({
            id: "person" + i,
            name: "Actor " + i,
          }));
        }
        await act(async () => {
          receive({
            id: post.id,
            ok: true,
            result,
          });
        });
      } else if (post.command === "search.suggestions") {
        await act(async () => receive({ id: post.id, ok: true, result: searchSuggestions }));
      } else if (post.command === "search.facets") {
        await act(async () => receive({ id: post.id, ok: true, result: facets }));
      }
    }
    // Lets the bridge promise continuations (React state from useCommandState)
    // run and flush before the DOM is read.
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
  };

  const mount = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <AppShell snapshot={snapshot} />
        </BridgeProvider>,
      );
    });
    await answer();
  };

  const focusSearch = () => {
    const input = document.querySelector<HTMLInputElement>(".astrid-search-field__input");
    expect(input).not.toBeNull();
    return input!;
  };

  const fill = async (input: HTMLInputElement, text: string) => {
    const descriptor = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value");
    const set = descriptor?.set;
    expect(set).toBeDefined();
    await act(async () => {
      set?.call(input, text);
      input.dispatchEvent(new Event("input", { bubbles: true }));
    });
  };

  const clickCard = async () => {
    const open = document.querySelector<HTMLButtonElement>(".astrid-poster-card__open");
    expect(open).not.toBeNull();
    await act(async () => {
      open?.click();
    });
  };

  const clickClear = async () => {
    const clear = document.querySelector<HTMLButtonElement>(".astrid-search-field__clear");
    expect(clear).not.toBeNull();
    await act(async () => {
      clear?.click();
    });
  };

  const settle = async (ms: number) => {
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, ms));
    });
  };

  const cleanup = () => {
    act(() => root.unmount());
    document.body.innerHTML = "";
  };

  return { posts, mount, answer, focusSearch, fill, clickCard, clickClear, settle, cleanup };
}

/** Preview results over Home before committing the query. */
async function toResults(h: ReturnType<typeof harness>) {
  const input = h.focusSearch();
  await act(async () => {
    input.focus();
  });
  await h.answer();
  await h.fill(input, "severance");
  await h.settle(300);
  await h.answer();
  expect(document.querySelector(".astrid-search")).toBeNull();
  expect(document.querySelector(".astrid-quick-search .quick-row strong")?.textContent).toBe(
    "Severance",
  );
  const list = document.querySelector(".astrid-quick-search__list");
  expect(list?.querySelectorAll(".quick-row")).toHaveLength(11);
  expect(list?.querySelectorAll(".quick-person")).toHaveLength(4);
  expect(list?.querySelector("footer")).toBeNull();
  expect(h.posts.find((post) => post.command === "search.query")?.payload).toMatchObject({
    preview: true,
    query: "severance",
  });
  await act(async () =>
    document.querySelector<HTMLButtonElement>(".astrid-quick-search footer button")?.click(),
  );
  expect(input.value).toBe("severance");
  await h.answer();
  await h.settle(300);
}

describe("clearing the search query", () => {
  it("previews edits without replacing the submitted search", async () => {
    const h = harness();
    try {
      await h.mount();
      await toResults(h);
      const input = h.focusSearch();
      await act(async () => input.focus());
      await h.fill(input, "other");
      await h.settle(300);
      await h.answer();
      const queries = h.posts
        .filter((post) => post.command === "search.query")
        .map((post) => post.payload);
      expect(queries).toEqual([
        expect.objectContaining({ query: "severance", preview: true }),
        { query: "", preview: true },
        expect.objectContaining({ query: "severance", scope: "video_with_episodes" }),
        expect.objectContaining({ query: "severance", preview: true }),
        expect.objectContaining({ query: "other", preview: true }),
      ]);
      await act(async () => {
        input.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
      });
      expect(input.value).toBe("severance");
      expect(input.getAttribute("aria-expanded")).toBe("false");
    } finally {
      h.cleanup();
    }
  });
  it("restores scroll per query and keeps the page and search field stable through scope changes", async () => {
    const h = harness({
      ...suggestions,
      scopesAvailable: true,
      scopes: [
        { id: "video_with_episodes", title: "All Video" },
        { id: "movie", title: "Movies" },
      ],
    });
    try {
      await h.mount();
      await toResults(h);
      const card = document.querySelector(".astrid-search [data-card-id]");
      expect(card).not.toBeNull();
      const page = document.querySelector<HTMLElement>("main.astrid-page")!;
      Object.defineProperties(page, {
        clientHeight: { value: 400 },
        scrollHeight: { value: 1600 },
      });
      page.scrollTop = 750;
      const input = h.focusSearch();
      const submit = async (query: string) => {
        await act(async () => input.focus());
        await h.fill(input, query);
        await act(async () =>
          input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true })),
        );
      };
      const switchScope = async (label: string) => {
        const button = Array.from(
          document.querySelectorAll<HTMLButtonElement>('[aria-label="Search scope"] button'),
        ).find((option) => option.textContent === label);
        expect(button).toBeDefined();
        await act(async () => button?.click());
      };

      await submit("other");
      expect(page.scrollTop).toBe(0);
      expect(document.querySelector(".astrid-search [data-card-id]")).toBe(card);
      expect(document.querySelector('.astrid-search [aria-label="Loading…"]')).toBeNull();
      await h.answer();
      expect(
        h.posts.some((post) => {
          const payload = post.payload as { query?: string; preview?: boolean };
          return post.command === "search.query" && payload.query === "other" && !payload.preview;
        }),
      ).toBe(true);

      page.scrollTop = 420;
      await switchScope("Movies");
      expect(page.scrollTop).toBe(420);
      expect(h.focusSearch()).toBe(input);
      expect(input.value).toBe("other");
      expect(document.querySelector(".astrid-search [data-card-id]")).toBe(card);
      await h.answer();

      page.scrollTop = 300;
      await switchScope("All Video");
      expect(page.scrollTop).toBe(300);
      await h.answer();

      await submit("severance");
      expect(page.scrollTop).toBe(750);
    } finally {
      h.cleanup();
    }
  });
  it("keeps the viewer on a title page reached from the results", async () => {
    const h = harness();
    try {
      await h.mount();
      await toResults(h);
      expect(document.querySelector(".astrid-search")).not.toBeNull();

      // Open a result: the current page is the title's, still with the query
      // showing in the field. Wait out the loading hint so the title page
      // paints before asserting.
      await h.clickCard();
      await h.answer();
      await h.settle(300);
      expect(document.querySelector(".astrid-detail")).not.toBeNull();
      expect(document.querySelector(".astrid-search")).toBeNull();
      const input = h.focusSearch();
      expect(input.value).toBe("severance");

      // Clearing the query empties the field but must not leave the title
      // page or reopen the preview.
      await h.clickClear();
      expect(input.value).toBe("");
      expect(document.querySelector(".astrid-search-field__clear")).toBeNull();
      expect(document.querySelector(".astrid-detail")).not.toBeNull();
      expect(document.querySelector(".astrid-search")).toBeNull();
      await act(async () => h.focusSearch().focus());
      expect(document.querySelector(".quick-row")?.textContent).toContain("severance");
      await act(async () =>
        document.querySelector<HTMLButtonElement>(".quick-row button + button")?.click(),
      );
      expect(document.querySelector(".quick-row")).toBeNull();
    } finally {
      h.cleanup();
    }
  });

  it("stays on the search page when the query is cleared there", async () => {
    const h = harness();
    try {
      await h.mount();
      await toResults(h);

      // Clearing on the search page empties the field, keeps its focus for a
      // new query, and the page settles on the empty-query (suggestions) view.
      const input = h.focusSearch();
      await h.clickClear();
      expect(input.value).toBe("");
      expect(document.activeElement).toBe(input);
      await h.settle(300);
      expect(document.querySelector(".astrid-search")).not.toBeNull();
      expect(document.querySelector(".astrid-page__title")?.textContent).toBe("Explore");
    } finally {
      h.cleanup();
    }
  });
});

describe("searching feedback", () => {
  it("shows a spinner beside the searching text while a preview is pending", async () => {
    const h = harness();
    try {
      await h.mount();
      const input = h.focusSearch();
      await act(async () => input.focus());
      await h.answer();
      await h.fill(input, "severance");
      expect(document.querySelector(".astrid-quick-search__status")).toBeNull();
      await h.settle(450);
      const status = document.querySelector(".astrid-quick-search__status");
      expect(status?.getAttribute("role")).toBe("status");
      expect(status?.textContent).toBe("Searching…");
      expect(status?.querySelector("svg.astrid-spin")).not.toBeNull();
    } finally {
      h.cleanup();
    }
  });
});
