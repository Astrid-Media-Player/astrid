import { act, useState } from "react";
import { createRoot } from "react-dom/client";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  BridgeRequest,
  CatalogCardPayload,
  CatalogGridState,
  LibraryFilterPayload,
  LibraryFiltersState,
  LibraryLettersState,
  LibrarySortPayload,
  LibraryState,
} from "../src/bridge/types";
import { LibraryScreen } from "../src/features/home/LibraryScreen";
import {
  ALPHABET_LETTERS,
  availableLetters,
  letterAtPosition,
} from "../src/features/library/alphabet";
import {
  DEFAULT_LIBRARY_SORT,
  genreFilter,
  isTitleLibrarySort,
  librarySortFromID,
  librarySortID,
  normalizeLibrarySort,
} from "../src/features/library/filters";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

class ControlledIntersectionObserver implements IntersectionObserver {
  readonly root = null;
  readonly rootMargin = "";
  readonly thresholds: readonly number[] = [];
  private callback: IntersectionObserverCallback;
  target: Element | null = null;
  constructor(callback: IntersectionObserverCallback) {
    this.callback = callback;
    observers.push(this);
  }
  observe(target: Element) {
    this.target = target;
  }
  unobserve() {}
  disconnect() {
    this.target = null;
  }
  takeRecords(): IntersectionObserverEntry[] {
    return [];
  }
  trigger(intersecting = true) {
    if (!this.target) return;
    this.callback(
      [{ isIntersecting: intersecting, target: this.target } as IntersectionObserverEntry],
      this,
    );
  }
}
const observers: ControlledIntersectionObserver[] = [];
const originalIntersectionObserver = globalThis.IntersectionObserver;

beforeAll(() => {
  globalThis.IntersectionObserver =
    ControlledIntersectionObserver as unknown as typeof IntersectionObserver;
});
afterAll(() => {
  globalThis.IntersectionObserver = originalIntersectionObserver;
});

function card(index: number, id = `movie:${index}`): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title: `Title ${index}`,
    overview: "",
    genres: ["Drama"],
    headline: `Title ${index}`,
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
  };
}

function libraryState(): LibraryState {
  return {
    schema: "library.state.v1",
    loading: "loaded",
    library: { id: "lib-movies", name: "Films", kind: "movies" },
    groups: [],
  };
}

function filterOptions(): LibraryFiltersState {
  return { schema: "library.filters.v1", loading: "loaded", genres: ["Drama", "Comedy"] };
}

function grid(
  items: CatalogCardPayload[],
  overrides: Partial<CatalogGridState> = {},
): CatalogGridState {
  return {
    schema: "catalog.grid.v1",
    loading: "loaded",
    items,
    total: Math.max(items.length, 100),
    totalExact: true,
    hasMore: false,
    isLoadingMore: false,
    windowStart: 0,
    hasEarlier: false,
    ...overrides,
  };
}

function lettersState(overrides: Partial<LibraryLettersState> = {}): LibraryLettersState {
  return {
    schema: "library.letters.v1",
    loading: "loaded",
    available: true,
    total: 100,
    letters: [
      { letter: "#", count: 1, position: 0 },
      { letter: "A", count: 2, position: 1 },
      { letter: "B", count: 1, position: 3 },
      { letter: "Z", count: 1, position: 80 },
    ],
    runs: [
      { letter: "#", position: 0 },
      { letter: "A", position: 1 },
      { letter: "B", position: 3 },
      { letter: "Z", position: 80 },
    ],
    ...overrides,
  };
}

type HarnessOptions = {
  initialFilters?: LibraryFilterPayload[];
  initialSort?: LibrarySortPayload;
  letters?: (payload: Record<string, unknown>) => LibraryLettersState;
  browse?: (payload: Record<string, unknown>) => CatalogGridState;
  jump?: (payload: Record<string, unknown>) => CatalogGridState;
  earlier?: (payload: Record<string, unknown>) => CatalogGridState;
  onFiltersChange?: (filters: LibraryFilterPayload[] | undefined) => void;
  onSortChange?: (sort: LibrarySortPayload) => void;
};

function mountLibrary(options: HarnessOptions = {}) {
  const posts: BridgeRequest[] = [];
  const answered = new Set<string>();
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const noop = () => {};
  const defaultGrid = grid([0, 1, 2, 3, 4].map((index) => card(index)));

  function Harness() {
    const [filters, setFilters] = useState<LibraryFilterPayload[] | undefined>(
      options.initialFilters,
    );
    const [sort, setSort] = useState<LibrarySortPayload>(
      options.initialSort ?? DEFAULT_LIBRARY_SORT,
    );
    return (
      <BridgeProvider bridge={client}>
        <main className="astrid-page">
          <LibraryScreen
            libraryID="lib-movies"
            libraryName="Films"
            tab="library"
            filters={filters}
            onFiltersChange={(next) => {
              options.onFiltersChange?.(next);
              setFilters(next);
            }}
            sort={sort}
            onSortChange={(next) => {
              options.onSortChange?.(next);
              setSort(next);
            }}
            openTitle={noop}
            openSection={noop}
            playCard={noop}
          />
        </main>
      </BridgeProvider>
    );
  }

  const answerAll = async () => {
    for (let pass = 0; pass < 10; pass += 1) {
      const pending = posts.filter((post) => !answered.has(post.id));
      if (pending.length === 0) break;
      await act(async () => {
        for (const post of pending) {
          answered.add(post.id);
          const payload = (post.payload ?? {}) as Record<string, unknown>;
          let result: unknown;
          if (post.command === "library.page") result = libraryState();
          else if (post.command === "library.filters") result = filterOptions();
          else if (post.command === "library.letters") {
            result = options.letters ? options.letters(payload) : lettersState();
          } else if (post.command === "library.browse") {
            result = options.browse ? options.browse(payload) : defaultGrid;
          } else if (post.command === "library.jump") {
            result = options.jump ? options.jump(payload) : defaultGrid;
          } else if (post.command === "library.earlier") {
            result = options.earlier ? options.earlier(payload) : defaultGrid;
          }
          if (result !== undefined) {
            receive({ id: post.id, ok: true, result });
          }
        }
      });
    }
  };

  const render = async () => {
    await act(async () => {
      root.render(<Harness />);
    });
    await answerAll();
  };

  return { posts, container, root, render, answerAll };
}

const nextFrame = () => new Promise((resolve) => window.requestAnimationFrame(resolve));

describe("alphabet helpers", () => {
  it("builds the A–Z entries with # and finds letters from runs", () => {
    expect(ALPHABET_LETTERS).toHaveLength(27);
    expect(ALPHABET_LETTERS[0]).toBe("#");
    expect(ALPHABET_LETTERS[26]).toBe("Z");
    const runs = [
      { letter: "#", position: 0 },
      { letter: "A", position: 2 },
      { letter: "B", position: 8 },
      { letter: "A", position: 12 },
    ];
    expect(letterAtPosition(runs, 0)).toBe("#");
    expect(letterAtPosition(runs, 2)).toBe("A");
    expect(letterAtPosition(runs, 9)).toBe("B");
    expect(letterAtPosition(runs, 12)).toBe("A");
    expect(letterAtPosition(runs, 99)).toBe("A");
    expect(letterAtPosition([], 1)).toBeUndefined();
  });

  it("lists available letters in display order and hides missing ones", () => {
    expect(
      availableLetters([
        { letter: "Z", count: 1, position: 10 },
        { letter: "A", count: 2, position: 0 },
        { letter: "#", count: 1, position: 5 },
      ]),
    ).toEqual(["#", "A", "Z"]);
    expect(availableLetters([])).toEqual([]);
    expect(availableLetters(undefined)).toEqual([]);
  });

  it("normalises the supported library sorts", () => {
    expect(normalizeLibrarySort(undefined)).toEqual({ field: "title", order: "asc" });
    expect(normalizeLibrarySort({ field: "title", order: "desc" })).toEqual({
      field: "title",
      order: "desc",
    });
    expect(normalizeLibrarySort({ field: "added_at", order: "asc" })).toEqual({
      field: "added_at",
      order: "asc",
    });
    expect(isTitleLibrarySort(DEFAULT_LIBRARY_SORT)).toBe(true);
    expect(isTitleLibrarySort({ field: "added_at", order: "desc" })).toBe(false);
    expect(librarySortID({ field: "title", order: "desc" })).toBe("title:desc");
    expect(librarySortFromID("added_at:desc")).toEqual({ field: "added_at", order: "desc" });
    expect(librarySortFromID("unknown")).toEqual(DEFAULT_LIBRARY_SORT);
    for (const field of ["progress", "plays"] as const) {
      expect(normalizeLibrarySort({ field, order: "desc" })).toEqual({ field, order: "desc" });
      expect(librarySortFromID(`${field}:desc`)).toEqual({ field, order: "desc" });
      expect(isTitleLibrarySort({ field, order: "desc" })).toBe(false);
    }
  });
});

describe("library alphabet navigation", () => {
  it("renders a compact A–Z bar, dims missing letters and labels entries", async () => {
    const harness = mountLibrary();
    await harness.render();

    const buttons = Array.from(
      harness.container.querySelectorAll<HTMLButtonElement>(".astrid-alphabet__letter"),
    );
    expect(buttons.map((button) => button.dataset.letter)).toEqual([...ALPHABET_LETTERS]);
    const toolbar = harness.container.querySelector('[role="toolbar"]');
    expect(toolbar?.getAttribute("aria-label")).toBe("Alphabetical index");
    expect(toolbar?.getAttribute("aria-orientation")).toBe("vertical");
    expect(
      buttons.find((button) => button.dataset.letter === "A")?.getAttribute("aria-label"),
    ).toBe("A, 2 titles");
    expect(
      buttons.find((button) => button.dataset.letter === "Z")?.getAttribute("aria-label"),
    ).toBe("Z, 1 title");
    expect(
      buttons.find((button) => button.dataset.letter === "C")?.getAttribute("aria-disabled"),
    ).toBe("true");
    expect(buttons.find((button) => button.dataset.letter === "C")?.dataset.unavailable).toBe(
      "true",
    );
    expect(
      buttons.find((button) => button.dataset.letter === "A")?.getAttribute("aria-disabled"),
    ).toBeNull();

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("jumps within the loaded window without a request and seeks the server for an unloaded letter", async () => {
    const harness = mountLibrary({
      jump: () =>
        grid([card(0, "movie:before"), card(1, "movie:target"), card(2, "movie:after")], {
          windowStart: 79,
          hasEarlier: true,
        }),
    });
    await harness.render();
    const lettersPost = harness.posts.find((post) => post.command === "library.letters");
    expect(lettersPost?.payload).toEqual({
      libraryID: "lib-movies",
      sort: { field: "title", order: "asc" },
    });

    const button = (letter: string) =>
      harness.container.querySelector<HTMLButtonElement>(
        `.astrid-alphabet__letter[data-letter="${letter}"]`,
      );

    // B's position 3 is already in the loaded window: scroll only.
    await act(async () => button("B")!.click());
    await harness.answerAll();
    expect(harness.posts.some((post) => post.command === "library.jump")).toBe(false);
    expect(button("B")?.getAttribute("aria-current")).toBe("true");

    // Z's position 80 is outside the loaded window: seek it on the server.
    await act(async () => button("Z")!.click());
    await harness.answerAll();
    const jump = harness.posts.find((post) => post.command === "library.jump");
    expect(jump?.payload).toEqual({
      libraryID: "lib-movies",
      sort: { field: "title", order: "asc" },
      position: 80,
    });
    expect(button("Z")?.getAttribute("aria-current")).toBe("true");
    expect(harness.container.querySelector('[data-card-id="movie:target"]')).not.toBeNull();

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("keeps active filters through the letter index and the jump", async () => {
    const harness = mountLibrary({
      initialFilters: [genreFilter("Drama")],
      jump: () => grid([card(0, "movie:jump")], { windowStart: 80, hasEarlier: true }),
    });
    await harness.render();

    const letters = harness.posts.find((post) => post.command === "library.letters");
    expect(letters?.payload).toEqual({
      libraryID: "lib-movies",
      filters: [{ kind: "genre", value: "Drama" }],
      sort: { field: "title", order: "asc" },
    });
    const z = harness.container.querySelector<HTMLButtonElement>(
      '.astrid-alphabet__letter[data-letter="Z"]',
    );
    await act(async () => z!.click());
    await harness.answerAll();
    expect(harness.posts.find((post) => post.command === "library.jump")?.payload).toEqual({
      libraryID: "lib-movies",
      filters: [{ kind: "genre", value: "Drama" }],
      sort: { field: "title", order: "asc" },
      position: 80,
    });
    expect(harness.container.querySelector(".astrid-filter-chip")?.textContent).toContain(
      "Genre: Drama",
    );

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("follows ascending and descending title order and hides for non-title sorts", async () => {
    const harness = mountLibrary();
    await harness.render();
    const sortSelect = () =>
      harness.container.querySelector<HTMLSelectElement>('select[aria-label="Sort"]');

    await act(async () => {
      const select = sortSelect()!;
      select.value = "title:desc";
      select.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await harness.answerAll();
    const descBrowse = harness.posts.filter((post) => post.command === "library.browse");
    expect(descBrowse[descBrowse.length - 1]?.payload).toMatchObject({
      sort: { field: "title", order: "desc" },
    });
    const descLetters = harness.posts.filter((post) => post.command === "library.letters");
    expect(descLetters[descLetters.length - 1]?.payload).toMatchObject({
      sort: { field: "title", order: "desc" },
    });
    expect(harness.container.querySelector(".astrid-alphabet")).not.toBeNull();

    const lettersBefore = harness.posts.filter((post) => post.command === "library.letters").length;
    await act(async () => {
      const select = sortSelect()!;
      select.value = "added_at:desc";
      select.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await harness.answerAll();
    const recentBrowse = harness.posts.filter((post) => post.command === "library.browse");
    expect(recentBrowse[recentBrowse.length - 1]?.payload).toMatchObject({
      sort: { field: "added_at", order: "desc" },
    });
    expect(harness.container.querySelector(".astrid-alphabet")).toBeNull();
    expect(harness.posts.filter((post) => post.command === "library.letters").length).toBe(
      lettersBefore,
    );

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("hides the rail when the server does not offer a letter index", async () => {
    const harness = mountLibrary({
      letters: () => lettersState({ available: false, total: 0, letters: [], runs: [] }),
    });
    await harness.render();
    expect(harness.container.querySelector(".astrid-alphabet")).toBeNull();
    expect(harness.container.querySelector("[data-card-id]")).not.toBeNull();
    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("supports keyboard navigation across available letters and jumps on activation", async () => {
    const harness = mountLibrary();
    await harness.render();
    const toolbar = harness.container.querySelector<HTMLElement>('[role="toolbar"]')!;
    const button = (letter: string) =>
      harness.container.querySelector<HTMLButtonElement>(
        `.astrid-alphabet__letter[data-letter="${letter}"]`,
      );
    const key = async (keyValue: string) => {
      await act(async () => {
        toolbar.dispatchEvent(new KeyboardEvent("keydown", { key: keyValue, bubbles: true }));
      });
    };

    expect(button("#")?.tabIndex).toBe(0);
    expect(button("A")?.tabIndex).toBe(-1);
    await act(async () => button("#")!.focus());
    await key("ArrowDown");
    expect(document.activeElement).toBe(button("A"));
    expect(button("A")?.tabIndex).toBe(0);
    await key("ArrowDown");
    expect(document.activeElement).toBe(button("B"));
    await key("End");
    expect(document.activeElement).toBe(button("Z"));
    await key("Home");
    expect(document.activeElement).toBe(button("#"));
    await key("b");
    expect(document.activeElement).toBe(button("B"));
    // Disabled letters are skipped by focus.
    await key("ArrowUp");
    expect(document.activeElement).toBe(button("A"));

    await act(async () => button("A")!.click());
    await harness.answerAll();
    expect(
      harness.container
        .querySelector(".astrid-alphabet__letter[data-active]")
        ?.getAttribute("data-letter"),
    ).toBe("A");

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("supports dragging across letters, previewing the letter and jumping on release", async () => {
    const harness = mountLibrary();
    await harness.render();
    const toolbar = harness.container.querySelector<HTMLElement>('[role="toolbar"]')!;
    const button = (letter: string) =>
      harness.container.querySelector<HTMLButtonElement>(
        `.astrid-alphabet__letter[data-letter="${letter}"]`,
      );
    let hovered = button("A")!;
    const originalElementFromPoint = document.elementFromPoint;
    document.elementFromPoint = () => hovered;
    try {
      await act(async () => {
        toolbar.dispatchEvent(
          new PointerEvent("pointerdown", {
            bubbles: true,
            cancelable: true,
            pointerId: 1,
            pointerType: "touch",
            clientX: 1,
            clientY: 1,
          }),
        );
      });
      expect(harness.container.querySelector(".astrid-alphabet__preview")?.textContent).toBe("A");
      hovered = button("B")!;
      await act(async () => {
        toolbar.dispatchEvent(
          new PointerEvent("pointermove", {
            bubbles: true,
            pointerId: 1,
            pointerType: "touch",
            clientX: 2,
            clientY: 2,
          }),
        );
      });
      expect(harness.container.querySelector(".astrid-alphabet__preview")?.textContent).toBe("B");
      await act(async () => {
        toolbar.dispatchEvent(
          new PointerEvent("pointerup", {
            bubbles: true,
            pointerId: 1,
            pointerType: "touch",
            clientX: 2,
            clientY: 2,
          }),
        );
      });
      await harness.answerAll();
      expect(harness.container.querySelector(".astrid-alphabet__preview")).toBeNull();
      expect(
        harness.container
          .querySelector(".astrid-alphabet__letter[data-active]")
          ?.getAttribute("data-letter"),
      ).toBe("B");
    } finally {
      document.elementFromPoint = originalElementFromPoint;
    }
    // B was already in the loaded window: dragging commits one scroll jump
    // without a server request.
    expect(harness.posts.filter((post) => post.command === "library.jump")).toHaveLength(0);
    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("highlights the top visible letter as the page scrolls", async () => {
    const originalRect = HTMLElement.prototype.getBoundingClientRect;
    const cardIndex = new Map<string, number>();
    for (let index = 0; index < 5; index += 1) cardIndex.set(`movie:${index}`, index);
    let pageElement: HTMLElement | null = null;
    HTMLElement.prototype.getBoundingClientRect = function getRect() {
      if (this.classList.contains("astrid-page")) {
        return {
          top: 0,
          bottom: 600,
          left: 0,
          right: 800,
          width: 800,
          height: 600,
          x: 0,
          y: 0,
          toJSON() {},
        } as DOMRect;
      }
      const id = this.getAttribute("data-card-id");
      if (id && cardIndex.has(id)) {
        const index = cardIndex.get(id)!;
        const scrollTop = pageElement?.scrollTop ?? 0;
        const top = index * 100 - scrollTop;
        return {
          top,
          bottom: top + 100,
          left: 0,
          right: 100,
          width: 100,
          height: 100,
          x: 0,
          y: top,
          toJSON() {},
        } as DOMRect;
      }
      return originalRect.call(this);
    };
    try {
      const harness = mountLibrary({
        letters: () =>
          lettersState({
            total: 5,
            letters: [
              { letter: "#", count: 1, position: 0 },
              { letter: "A", count: 2, position: 1 },
              { letter: "B", count: 2, position: 3 },
            ],
            runs: [
              { letter: "#", position: 0 },
              { letter: "A", position: 1 },
              { letter: "B", position: 3 },
            ],
          }),
        browse: () =>
          grid(
            [0, 1, 2, 3, 4].map((index) => card(index)),
            { total: 5 },
          ),
      });
      await harness.render();
      pageElement = harness.container.querySelector<HTMLElement>(".astrid-page");
      await act(async () => {
        await nextFrame();
      });
      const active = () =>
        harness.container
          .querySelector(".astrid-alphabet__letter[data-active]")
          ?.getAttribute("data-letter");
      expect(active()).toBe("#");
      await act(async () => {
        pageElement!.scrollTop = 150;
        pageElement!.dispatchEvent(new Event("scroll"));
        await nextFrame();
      });
      expect(active()).toBe("A");
      await act(async () => {
        pageElement!.scrollTop = 350;
        pageElement!.dispatchEvent(new Event("scroll"));
        await nextFrame();
      });
      expect(active()).toBe("B");
      await act(async () => harness.root.unmount());
      harness.container.remove();
    } finally {
      HTMLElement.prototype.getBoundingClientRect = originalRect;
    }
  });

  it("loads earlier pages when a jumped-to window reaches its top", async () => {
    observers.length = 0;
    const harness = mountLibrary({
      jump: () =>
        grid([card(0, "movie:before"), card(1, "movie:target")], {
          windowStart: 79,
          hasEarlier: true,
          total: 100,
        }),
      earlier: () =>
        grid([card(0, "movie:earlier"), card(0, "movie:before"), card(1, "movie:target")], {
          windowStart: 78,
          hasEarlier: true,
          total: 100,
        }),
    });
    await harness.render();
    const z = harness.container.querySelector<HTMLButtonElement>(
      '.astrid-alphabet__letter[data-letter="Z"]',
    );
    await act(async () => z!.click());
    await harness.answerAll();
    expect(harness.container.querySelector('[data-card-id="movie:before"]')).not.toBeNull();

    const beforeObserver = observers.find(
      (observer) =>
        observer.target?.classList.contains("astrid-page-continuation") &&
        observer.target?.getAttribute("data-direction") === "before",
    );
    expect(beforeObserver?.target?.getAttribute("data-direction")).toBe("before");
    await act(async () => {
      beforeObserver!.trigger(true);
    });
    await harness.answerAll();
    const earlier = harness.posts.find((post) => post.command === "library.earlier");
    expect(earlier?.payload).toEqual({
      libraryID: "lib-movies",
      sort: { field: "title", order: "asc" },
    });
    expect(harness.container.querySelector('[data-card-id="movie:earlier"]')).not.toBeNull();

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });
});
