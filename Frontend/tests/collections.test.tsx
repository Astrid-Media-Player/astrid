import { ToastHost } from "../src/components/common/Toast";
import { currentToasts } from "../src/components/common/toasts";
import { act } from "react";
import { describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type {
  CollectionDetailState,
  CollectionsState,
  TitleCollectionsState,
} from "../src/bridge/types";
import {
  CollectionsScreen,
  CollectionDetailScreen,
  TitleCollectionsRow,
  countLabel,
} from "../src/features/collections";
import { ruleIsComplete, queryHasCompleteRule } from "../src/features/collections/SmartRulesEditor";
import { t } from "../src/i18n";
import { Icon } from "../src/components/common/Icon";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const capabilityDefaults = {
  available: true,
  state: "available",
  canCreate: true,
  loginSharing: true,
  imports: true,
  importSources: ["mdblist", "tmdb", "tmdb_list"],
  artwork: true,
  itemReorder: true,
  displayFilterFields: ["type", "watched"],
  displayFilterPresets: {
    watched: ["all", "watched", "unwatched"],
    media: ["all", "movie", "series"],
  },
  collectionDefaultSort: true,
  collectionSortPreferences: true,
  sortPreferenceKinds: ["library", "user", "watchlist", "favorites"],
  mdblistSearch: true,
  mdblistAccountLists: false,
  mdblistAccountListsConnectable: false,
  syncScheduleEditable: true,
  containsItem: true,
  previewPosters: true,
  posterCollages: true,
  revision: "rev-1",
};

function collectionPayload(overrides: Record<string, unknown> = {}) {
  return {
    id: "c1",
    profileID: "p1",
    creatorProfileID: "p1",
    name: "Rainy days",
    description: "For wet afternoons",
    collectionType: "manual",
    isShared: false,
    isOwned: true,
    itemCount: 3,
    includeInServerCollections: false,
    posterURL: undefined,
    posterIsCollage: false,
    sortOrder: 0,
    sourceURL: "",
    syncSchedule: "",
    syncCadence: "",
    nextSyncAt: undefined,
    lastSyncAt: undefined,
    lastSyncStatus: "",
    lastSyncMessage: "",
    createdAt: "2026-01-02T03:04:05.678Z",
    updatedAt: "2026-01-02T03:04:05.678Z",
    ...overrides,
  };
}

/** Clicks the button in the open confirm dialog whose label matches. */
async function pressDialogButton(label: string) {
  const button = Array.from(document.querySelectorAll(".astrid-confirm button")).find(
    (node) => node.textContent?.trim() === label,
  ) as HTMLButtonElement | undefined;
  expect(button).toBeTruthy();
  await act(async () => {
    button?.click();
  });
}

/** Waits out ConfirmDialog's exit transition and its action timer. */
async function waitForDialogExit() {
  await act(async () => {
    await new Promise((resolve) => window.setTimeout(resolve, 260));
  });
}

const listState: CollectionsState = {
  schema: "collections.state.v1",
  loading: "loaded",
  capabilities: capabilityDefaults,
  own: [collectionPayload()],
  shared: [
    {
      creatorProfileID: "p2",
      creatorName: "Alex",
      collections: [
        collectionPayload({
          id: "c2",
          creatorProfileID: "p2",
          profileID: "p2",
          name: "Family night",
          isShared: true,
          isOwned: false,
        }),
      ],
    },
  ],
  serverLibraries: [
    {
      libraryID: "1",
      libraryName: "Movies",
      totalCount: 1,
      collections: [
        {
          id: "s1",
          title: "Oscar Winners",
          posterURL: "/api/v2/images/collections/s1/poster",
          posterIsCollage: false,
          itemCount: 12,
          libraryID: "1",
        },
      ],
    },
  ],
};

async function renderWith<T>(result: T, element: React.ReactElement, command = "") {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const { receive, bridge } = createShim((request) => {
    // Every collection command answers the same scripted payload.
    queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    void command;
  });
  const client = new BridgeClient(bridge);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={client}>
        {element}
        <ToastHost />
      </BridgeProvider>,
    );
  });
  return {
    container,
    unmount: async () => {
      await act(async () => root.unmount());
      container.remove();
    },
  };
}

describe("collections bridge contract", () => {
  it("names the collections commands", () => {
    expect(Commands.collectionsList).toBe("collections.list");
    expect(Commands.collectionsCapabilities).toBe("collections.capabilities");
    expect(Commands.collectionsSchema).toBe("collections.schema");
    expect(Commands.collectionsReorder).toBe("collections.reorder");
    expect(Commands.collectionsDiscovery).toBe("collections.discovery");
    expect(Commands.collectionsMDBSearch).toBe("collections.mdbSearch");
    expect(Commands.collectionsCreate).toBe("collections.create");
    expect(Commands.collectionsImport).toBe("collections.import");
    expect(Commands.collectionsSetShared).toBe("collections.setShared");
    expect(Commands.collectionDetail).toBe("collections.detail");
    expect(Commands.collectionMore).toBe("collections.more");
    expect(Commands.collectionDraft).toBe("collections.draft");
    expect(Commands.collectionUpdate).toBe("collections.update");
    expect(Commands.collectionDiscard).toBe("collections.discard");
    expect(Commands.collectionDelete).toBe("collections.delete");
    expect(Commands.collectionDeleteRecord).toBe("collections.deleteRecord");
    expect(Commands.collectionAddItem).toBe("collections.addItem");
    expect(Commands.collectionRemoveItem).toBe("collections.removeItem");
    expect(Commands.collectionReorderItems).toBe("collections.reorderItems");
    expect(Commands.collectionUploadPoster).toBe("collections.uploadPoster");
    expect(Commands.collectionRemovePoster).toBe("collections.removePoster");
    expect(Commands.collectionSync).toBe("collections.sync");
    expect(Commands.collectionSearchTitles).toBe("collections.searchTitles");
    expect(Commands.titleCollections).toBe("collections.titleCollections");
  });

  it("is unique across the command registry", () => {
    const values = Object.values(Commands);
    expect(new Set(values).size).toBe(values.length);
  });

  it("locks the CollectionsState schema shape", () => {
    const object = JSON.parse(JSON.stringify(listState));
    expect(object.schema).toBe("collections.state.v1");
    expect(Object.keys(object).sort()).toEqual(
      ["capabilities", "failure", "loading", "own", "schema", "serverLibraries", "shared"]
        .filter((key) => key in object || key !== "failure")
        .sort(),
    );
    expect(listState.own[0]?.collectionType).toBe("manual");
    expect(listState.serverLibraries[0]?.libraryName).toBe("Movies");
  });
});

describe("collections strings", () => {
  it("labels the sidebar destination and the page", () => {
    expect(t("Collections")).toBe("Collections");
    expect(t("Collections")).toBe("Collections");
    expect(t("New collection")).toBe("New collection");
  });

  it("counts titles in singular and plural", () => {
    expect(countLabel(1)).toBe("1 title");
    expect(countLabel(3)).toBe("3 titles");
  });

  it("draws the collection icon from the shared Phosphor map", () => {
    const markup = renderToStaticMarkup(<Icon name="collection" />);
    expect(markup).toContain("<svg");
  });
});

describe("smart rule helpers", () => {
  it("treats blank values and half ranges as incomplete", () => {
    expect(ruleIsComplete({ field: "genre", op: "is", value: "Drama" })).toBe(true);
    expect(ruleIsComplete({ field: "genre", op: "is", value: "  " })).toBe(false);
    expect(ruleIsComplete({ field: "year", op: "between", value: "1990" })).toBe(false);
    expect(ruleIsComplete({ field: "year", op: "between", value: "1990", valueMax: "1999" })).toBe(
      true,
    );
    expect(ruleIsComplete({ field: "watched", op: "is", value: "", isBoolean: true })).toBe(true);
  });

  it("needs at least one complete rule in the query", () => {
    expect(queryHasCompleteRule({ match: "all", groups: [], libraryIDs: [], mediaScope: "" })).toBe(
      false,
    );
    expect(
      queryHasCompleteRule({
        match: "all",
        groups: [{ match: "all", rules: [{ field: "genre", op: "is", value: "Drama" }] }],
        libraryIDs: [],
        mediaScope: "",
      }),
    ).toBe(true);
  });
});

describe("CollectionsScreen", () => {
  it("draws the profile's own, shared and server collections grouped", async () => {
    const { container, unmount } = await renderWith(
      listState,
      <CollectionsScreen openCollection={() => {}} />,
    );
    expect(container.textContent).not.toContain(t("My collections"));
    expect(container.textContent).toContain("Rainy days");
    expect(container.textContent).toContain("Alex");
    expect(container.textContent).toContain("Family night");
    expect(container.textContent).toContain("Movies");
    expect(container.textContent).toContain("Oscar Winners");
    expect(container.textContent).toContain(t("Mine"));
    await unmount();
  });

  it("shows the friendly unavailable state when the server has no collections feature", async () => {
    const unavailable: CollectionsState = {
      ...listState,
      capabilities: { ...capabilityDefaults, available: false, state: "unsupported" },
      own: [],
      shared: [],
      serverLibraries: [],
    };
    const { container, unmount } = await renderWith(
      unavailable,
      <CollectionsScreen openCollection={() => {}} />,
    );
    expect(container.textContent).toContain(t("Collections aren't available here"));
    await unmount();
  });

  it("shows an empty state with a create action and hides the header button when the profile has none", async () => {
    const empty: CollectionsState = { ...listState, own: [], shared: [], serverLibraries: [] };
    const { container, unmount } = await renderWith(
      empty,
      <CollectionsScreen openCollection={() => {}} />,
    );
    expect(container.textContent).toContain(t("No collections yet"));
    // The header's New collection button is only for a page with collections;
    // the empty state offers the same action instead.
    expect(container.querySelector(".astrid-collections__header .astrid-button")).toBeNull();
    const action = container.querySelector(".astrid-state .astrid-button");
    expect(action?.textContent).toContain(t("New collection"));
    expect(action?.querySelector("svg")).toBeNull();
    await unmount();
  });

  it("hides the All / Mine switcher when there are only our own collections, and has no subtitle", async () => {
    const ownOnly: CollectionsState = {
      ...listState,
      own: [collectionPayload()],
      shared: [],
      serverLibraries: [],
    };
    const { container, unmount } = await renderWith(
      ownOnly,
      <CollectionsScreen openCollection={() => {}} />,
    );
    expect(container.querySelector("[role='tablist']")).toBeNull();
    expect(container.querySelector(".astrid-collections__subtitle")).toBeNull();
    expect(container.textContent).toContain("Rainy days");
    await unmount();
  });

  it("narrows server collections to one library without a tab for each", async () => {
    const [movies] = listState.serverLibraries;
    const { container, unmount } = await renderWith(
      {
        ...listState,
        serverLibraries: [
          movies!,
          {
            libraryID: "2",
            libraryName: "Anime",
            totalCount: 1,
            collections: [
              { ...movies!.collections[0]!, id: "s2", title: "Ghibli", libraryID: "2" },
            ],
          },
        ],
      },
      <CollectionsScreen openCollection={() => {}} />,
    );
    const selected = () => container.querySelector('[role="tab"][aria-selected="true"]');
    expect(container.querySelectorAll('[role="tab"]')).toHaveLength(4);
    await act(async () =>
      container.querySelector<HTMLButtonElement>('button[aria-label="Library"]')!.click(),
    );
    await act(async () =>
      document.querySelector<HTMLElement>('[role="option"][data-value="2"]')!.click(),
    );
    expect(container.textContent).toContain("Ghibli");
    expect(container.textContent).not.toContain("Oscar Winners");
    expect(selected()?.textContent).toContain("Server collections");
    await act(async () =>
      container.querySelector<HTMLButtonElement>('[aria-label="Remove Library: Anime"]')!.click(),
    );
    expect(container.textContent).toContain("Oscar Winners");
    expect(selected()?.textContent).toContain("Server collections");
    await unmount();
  });

  it("shows the header New collection button when there are collections", async () => {
    const { container, unmount } = await renderWith(
      listState,
      <CollectionsScreen openCollection={() => {}} />,
    );
    expect(container.querySelector(".astrid-collections__header .astrid-button svg")).toBeNull();
    expect(
      container.querySelector(".astrid-collections__header .astrid-button")?.textContent,
    ).toContain(t("New collection"));
    await unmount();
  });

  it("renders the page title with the shared page-title class and no dimming heading class", async () => {
    const { container, unmount } = await renderWith(
      listState,
      <CollectionsScreen openCollection={() => {}} />,
    );
    const title = container.querySelector(".astrid-collections__header .astrid-page__title");
    expect(title?.textContent).toBe("Collections");
    expect(title?.classList.contains("astrid-collections__heading")).toBe(false);
    await unmount();
  });
});

function detailState(overrides: Partial<CollectionDetailState> = {}): CollectionDetailState {
  return {
    schema: "collection.detail.v1",
    loading: "loaded",
    source: "user",
    collectionID: "c1",
    collection: collectionPayload() as CollectionDetailState["collection"],
    canEdit: true,
    capabilities: capabilityDefaults,
    items: [
      {
        itemID: "movie:heat-1995",
        title: "Heat",
        kind: "movie",
        year: 1995,
        posterURL: undefined,
        overview: "",
        isSeries: false,
        isDirectlyPlayable: true,
        canRemove: true,
      },
    ],
    itemsLoading: false,
    total: 1,
    totalExact: true,
    hasMoreItems: false,
    isLoadingMoreItems: false,
    busyItemIDs: [],
    itemsOrder: ["movie:heat-1995"],
    isSaving: false,
    hasConflict: false,
    previewLoading: false,
    searchQuery: "",
    searchResults: [],
    searchLoading: false,
    ...overrides,
  };
}

/** Two episodes, one without a known show, beside titles of other kinds. */
const mixedItems: CollectionDetailState["items"] = [
  {
    itemID: "episode:severance-s01e02",
    title: "Half Loop",
    kind: "episode",
    seriesTitle: "Severance",
    seriesID: "series:severance",
    episodeLine: "The Final Season Episode 2 · Half Loop",
    compactEpisodeLine: "E2 · Half Loop",
    year: 2022,
    overview: "",
    isSeries: false,
    isDirectlyPlayable: true,
    canRemove: true,
  },
  {
    itemID: "episode:unknown",
    title: "Pilot",
    kind: "episode",
    episodeLine: "Season 1 Episode 1",
    compactEpisodeLine: "S1 E1",
    year: 2004,
    overview: "",
    isSeries: false,
    isDirectlyPlayable: true,
    canRemove: true,
  },
  {
    itemID: "movie:heat-1995",
    title: "Heat",
    kind: "movie",
    year: 1995,
    overview: "",
    isSeries: false,
    isDirectlyPlayable: true,
    canRemove: true,
  },
];

describe("CollectionDetailScreen", () => {
  const sheetText = () => {
    const overlays = document.querySelectorAll(".astrid-collection-overlay");
    return overlays[overlays.length - 1]?.textContent ?? "";
  };

  it("asks before unsaved changes are lost", async () => {
    const onBack = vi.fn();
    const { unmount } = await renderWith(
      detailState(),
      <CollectionDetailScreen collectionID="c1" source="user" title="Rainy days" onBack={onBack} />,
    );
    const button = (label: string, scope = ".astrid-collection-overlay") =>
      [...document.querySelectorAll<HTMLElement>(`${scope} button`)].find(
        (node) => node.textContent?.trim() === label,
      );
    await act(async () => button("Details")?.click());
    const name = document.querySelector<HTMLInputElement>(".astrid-collection-form input")!;
    await act(async () => {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(
        name,
        "Sunny",
      );
      name.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(sheetText()).toContain("Unsaved changes");
    await act(async () => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    expect(onBack).not.toHaveBeenCalled();
    await act(async () => {
      button("Discard", ".astrid-confirm")?.click();
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(onBack).toHaveBeenCalledOnce();
    await unmount();
  });

  it("opens on the collection's titles (into the collection), with the editing sections in the sidebar", async () => {
    const { unmount } = await renderWith(
      detailState(),
      <CollectionDetailScreen
        collectionID="c1"
        source="user"
        title="Rainy days"
        onBack={() => {}}
      />,
    );
    expect(sheetText()).toContain("Rainy days");
    // Landing page is the collection's contents, not its edit form.
    expect(sheetText()).toContain("Heat");
    expect(sheetText()).toContain(t("The titles in this collection and their order."));
    // The owner's sidebar offers every editing section.
    for (const label of [t("Details"), t("Titles"), t("Display"), t("Poster")]) {
      expect(sheetText()).toContain(label);
    }
    const titlesTab = Array.from(
      document.querySelectorAll(".astrid-collection-overlay [role='tab']"),
    ).find((node) => node.textContent?.includes(t("Titles"))) as HTMLButtonElement | undefined;
    expect(titlesTab?.getAttribute("aria-selected")).toBe("true");
    // Details still opens the edit form.
    const detailsTab = Array.from(
      document.querySelectorAll(".astrid-collection-overlay [role='tab']"),
    ).find((node) => node.textContent?.includes(t("Details"))) as HTMLButtonElement | undefined;
    expect(detailsTab).toBeTruthy();
    await act(async () => {
      detailsTab?.click();
    });
    expect(sheetText()).toContain(t("Name"));
    await unmount();
  });

  it("keeps the Display section to the display filter (no Default sort subtext)", async () => {
    const { unmount } = await renderWith(
      detailState(),
      <CollectionDetailScreen
        collectionID="c1"
        source="user"
        title="Rainy days"
        onBack={() => {}}
      />,
    );
    const displayTab = Array.from(
      document.querySelectorAll(".astrid-collection-overlay [role='tab']"),
    ).find((node) => node.textContent?.includes(t("Display"))) as HTMLButtonElement | undefined;
    expect(displayTab).toBeTruthy();
    await act(async () => {
      displayTab?.click();
    });
    expect(sheetText()).toContain(
      t("Hides titles from view without removing them from the collection."),
    );
    expect(sheetText()).not.toContain("Default sort");
    expect(sheetText()).not.toContain("Sort by");
    await unmount();
  });

  it("does not make the editor's title cards clickable (opening one would drop unsaved edits)", async () => {
    const { unmount } = await renderWith(
      detailState(),
      <CollectionDetailScreen
        collectionID="c1"
        source="user"
        title="Rainy days"
        onBack={() => {}}
      />,
    );
    const overlays = document.querySelectorAll(".astrid-collection-overlay");
    const overlay = overlays[overlays.length - 1]!;
    const cards = overlay.querySelectorAll(
      ".astrid-collection-detail__titles-grid .astrid-collection-title",
    );
    expect(cards).toHaveLength(1);
    const card = cards[0]!;
    expect(card.querySelector("div.astrid-collection-title__open")?.textContent).toContain("Heat");
    const buttons = Array.from(card.querySelectorAll("button"));
    expect(buttons.map((button) => button.getAttribute("aria-label"))).toEqual([
      t("Move earlier"),
      t("Move later"),
      t("Remove {title} from the collection", { title: "Heat" }),
    ]);
    expect(buttons.every((button) => button.closest(".astrid-collection-title__actions"))).toBe(
      true,
    );
    await unmount();
  });

  it("names an episode's show in the editor, with the episode underneath", async () => {
    const { unmount } = await renderWith(
      detailState({ items: mixedItems, total: 3 }),
      <CollectionDetailScreen
        collectionID="c1"
        source="user"
        title="Rainy days"
        onBack={() => {}}
      />,
    );
    const lines = Array.from(document.querySelectorAll(".astrid-collection-title__open")).map(
      (card) => [
        card.querySelector(".astrid-collection-card__title")?.textContent,
        card.querySelector(".astrid-collection-card__count")?.textContent,
      ],
    );
    expect(lines).toEqual([
      ["Severance", "E2 · Half Loop"],
      ["Pilot", "S1 E1"],
      ["Heat", "1995"],
    ]);
    // A shortened line is reachable by keyboard and read out in full.
    const counts = Array.from(document.querySelectorAll(".astrid-collection-card__count"));
    expect(
      counts.map((line) => [line.getAttribute("aria-label"), line.hasAttribute("tabindex")]),
    ).toEqual([
      ["The Final Season Episode 2 · Half Loop", true],
      ["Season 1 Episode 1", true],
      [null, false],
    ]);
    vi.useFakeTimers();
    await act(async () => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Tab" }));
      (counts[0] as HTMLElement).focus();
      vi.advanceTimersByTime(500);
    });
    vi.useRealTimers();
    expect(document.querySelector('[role="tooltip"]')?.textContent).toBe(
      "The Final Season Episode 2 · Half Loop",
    );
    // The actions change the episode, so they still name it.
    expect(
      document.querySelector(
        `[aria-label="${t("Remove {title} from the collection", { title: "Half Loop" })}"]`,
      ),
    ).toBeTruthy();
    await unmount();
  });

  it("draws a shared collection read-only with the creator named and no editing sections", async () => {
    const shared = detailState({
      canEdit: false,
      items: [],
      collection: collectionPayload({
        isOwned: false,
        isShared: true,
        creatorProfileID: "p2",
        creatorName: "Alex",
      }) as CollectionDetailState["collection"],
    });
    const { unmount } = await renderWith(
      shared,
      <CollectionDetailScreen
        collectionID="c2"
        source="user"
        title="Family night"
        onBack={() => {}}
      />,
    );
    // Read-only opens on Titles and has only Details + Titles in the sidebar.
    const overlays = document.querySelectorAll(".astrid-collection-overlay");
    const overlay = overlays[overlays.length - 1]!;
    expect(overlay.textContent).not.toContain(t("Display"));
    expect(overlay.textContent).not.toContain(t("Save changes"));
    const detailsTab = Array.from(overlay.querySelectorAll("[role='tab']")).find((node) =>
      node.textContent?.includes(t("Details")),
    ) as HTMLButtonElement | undefined;
    await act(async () => {
      detailsTab?.click();
    });
    expect(sheetText()).toContain(t("Shared by {name}", { name: "Alex" }));
    expect(sheetText()).toContain(t("Only {name} can change this collection.", { name: "Alex" }));
    expect(overlay.querySelector(".astrid-collection-note")).toBeTruthy();
    await unmount();
  });

  it("draws the conflict banner on a stale save", async () => {
    const conflict = detailState({ hasConflict: true });
    const { unmount } = await renderWith(
      conflict,
      <CollectionDetailScreen
        collectionID="c1"
        source="user"
        title="Rainy days"
        onBack={() => {}}
      />,
    );
    expect(sheetText()).toContain(t("This collection has changed since you last opened it."));
    await unmount();
  });
});

describe("TitleCollectionsRow", () => {
  it("renders the Also in row with collections and opens them", async () => {
    const state: TitleCollectionsState = {
      schema: "collections.title.v1",
      itemID: "movie:heat-1995",
      loading: "loaded",
      collections: [
        {
          id: "s1",
          title: "Crime classics",
          posterIsCollage: false,
          itemCount: 24,
          libraryID: "1",
        },
        { id: "c1", title: "Favorites", posterIsCollage: true, itemCount: 7 },
      ],
      previewItems: [],
    };
    const { container, unmount } = await renderWith(
      state,
      <TitleCollectionsRow
        itemID="movie:heat-1995"
        openCollection={() => {}}
        openTitle={() => {}}
      />,
    );
    expect(container.textContent).toContain(t("Also in"));
    expect(container.textContent).toContain("Crime classics");
    expect(container.textContent).toContain("Favorites");
    await unmount();
  });

  it("renders nothing for a title in no collection", async () => {
    const state: TitleCollectionsState = {
      schema: "collections.title.v1",
      itemID: "movie:heat-1995",
      loading: "loaded",
      collections: [],
      previewItems: [],
    };
    const { container, unmount } = await renderWith(
      state,
      <TitleCollectionsRow
        itemID="movie:heat-1995"
        openCollection={() => {}}
        openTitle={() => {}}
      />,
    );
    expect(container.textContent).toBe("");
    await unmount();
  });
});

// The library page's Collections tab: the library's curated collections with
// a New collection entry, and cards that open the full collection page.
describe("Library Collections tab", () => {
  const libraryState = {
    schema: "library.state.v1",
    loading: "loaded",
    library: { id: "1", name: "Movies", kind: "movies" },
    groups: [],
  };

  const libraryCollections = {
    schema: "library.collections.v1",
    loading: "loaded",
    groups: [
      {
        id: "g1",
        name: "Admin",
        kind: "admin",
        collections: [{ id: "s1", title: "Oscar Winners", itemCount: 12, source: "library" }],
      },
    ],
    ungrouped: [
      { id: "c1", title: "Rainy days", itemCount: 3, source: "user", creatorProfileID: "p1" },
    ],
  };

  async function renderLibrary(
    answers: Record<string, unknown>,
    openCollection: (target: {
      id: string;
      source: "user" | "library";
      title: string;
    }) => void = () => {},
  ) {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const { receive, bridge } = createShim((request) => {
      queueMicrotask(() => receive({ id: request.id, ok: true, result: answers[request.command] }));
    });
    const client = new BridgeClient(bridge);
    const { LibraryScreen } = await import("../src/features/home/LibraryScreen");
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <LibraryScreen
            libraryID="1"
            openTitle={() => {}}
            openSection={() => {}}
            playCard={() => {}}
            openCollection={openCollection}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    return {
      container,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
    };
  }

  it("shows a New collection button and opens the collection page from a card", async () => {
    const opened: { id: string; source: string; title: string }[] = [];
    const { container, unmount } = await renderLibrary(
      {
        [Commands.libraryPage]: libraryState,
        [Commands.libraryCollections]: libraryCollections,
        [Commands.collectionsCapabilities]: capabilityDefaults,
      },
      (target) => opened.push(target),
    );
    const tab = Array.from(container.querySelectorAll('[role="tab"]')).find((node) =>
      node.textContent?.includes(t("Collections")),
    ) as HTMLButtonElement | undefined;
    expect(tab).toBeTruthy();
    await act(async () => {
      tab?.click();
    });
    const newButton = Array.from(container.querySelectorAll("button")).find((node) =>
      node.textContent?.includes(t("New collection")),
    );
    expect(newButton).toBeTruthy();
    expect(newButton?.getAttribute("data-size")).not.toBe("sm");
    const card = Array.from(container.querySelectorAll(".astrid-collection-card")).find((node) =>
      node.textContent?.includes("Rainy days"),
    ) as HTMLButtonElement | undefined;
    expect(card).toBeTruthy();
    await act(async () => {
      card?.click();
    });
    expect(opened).toEqual([{ id: "c1", source: "user", title: "Rainy days" }]);
    await unmount();
  });

  it("offers New collection from the empty state and hides the toolbar button when empty", async () => {
    const { container, unmount } = await renderLibrary({
      [Commands.libraryPage]: libraryState,
      [Commands.libraryCollections]: {
        schema: "library.collections.v1",
        loading: "loaded",
        groups: [],
        ungrouped: [],
      },
      [Commands.collectionsCapabilities]: capabilityDefaults,
    });
    const tab = Array.from(container.querySelectorAll('[role="tab"]')).find((node) =>
      node.textContent?.includes(t("Collections")),
    ) as HTMLButtonElement | undefined;
    await act(async () => {
      tab?.click();
    });
    expect(container.querySelector(".astrid-library__collections-toolbar")).toBeNull();
    const action = container.querySelector(".astrid-state .astrid-button");
    expect(action?.textContent).toContain(t("New collection"));
    expect(action?.querySelector("svg")).toBeNull();
    await unmount();
  });
});

// The synced-list step: a compact, scrollable picker (tabs + search) instead
// of a tall chip cloud.
describe("New synced list picker", () => {
  const discovery = {
    schema: "collections.discovery.v1",
    loading: false,
    templates: [
      {
        id: "t1",
        title: "Trending Movies",
        description: "Hot right now",
        source: "tmdb",
        mediaKind: "movie",
        category: "charts",
      },
      {
        id: "t2",
        title: "Top 100 Crime",
        description: "Crime classics",
        source: "mdblist",
        mediaKind: "movie",
        category: "charts",
      },
    ],
    accountLists: [
      {
        name: "My Watchlist",
        url: "https://mdblist.com/lists/me/watchlist",
        mediaTypes: ["movie"],
        itemCount: 12,
        isPrivate: true,
        isDynamic: false,
        isOwned: true,
      },
    ],
    accountListsConfigured: true,
    topLists: [
      {
        id: "top1",
        name: "Popular list",
        userName: "sam",
        description: "Everyone likes it",
        mediaType: "movie",
        itemCount: 30,
        likes: 99,
        url: "https://mdblist.com/lists/sam/popular",
      },
    ],
    topListsConfigured: true,
    searchResults: [],
    searchConfigured: true,
    isSearching: false,
  };

  async function openSynced() {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const { receive, bridge } = createShim((request) => {
      const result =
        request.command === Commands.collectionsDiscovery
          ? discovery
          : request.command === Commands.collectionsSchema
            ? {
                schema: "collections.schema.v1",
                fields: [],
                operatorLabels: {},
                sorts: [],
                displayFilterPresets: { watched: [], media: [] },
                importSources: [],
                syncSchedules: [],
              }
            : {};
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    const { NewCollectionFlow } = await import("../src/features/collections");
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <NewCollectionFlow
            capabilities={{ ...capabilityDefaults, mdblistSearch: true }}
            onClose={() => {}}
            onCreated={() => {}}
            onRefresh={() => {}}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    const synced = Array.from(
      document.querySelectorAll(".astrid-collection-overlay [role='tab']"),
    ).find((node) => node.textContent?.includes(t("Synced list"))) as HTMLButtonElement | undefined;
    await act(async () => {
      synced?.click();
    });
    return {
      container,
      root,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
    };
  }

  it("lists templates as a compact scrollable list with tabs and a search box", async () => {
    const { unmount } = await openSynced();
    const picker = document.querySelector(".astrid-collection-overlay .astrid-synced-picker");
    expect(picker).toBeTruthy();
    const rows = document.querySelectorAll(
      ".astrid-collection-overlay .astrid-synced-picker__list .astrid-synced-picker__row",
    );
    expect(rows.length).toBe(2);
    expect(picker?.textContent).toContain("Trending Movies");
    // Tabs offer the templates, the account's lists and the popular lists.
    const tabs = Array.from(
      document.querySelectorAll(".astrid-collection-overlay .astrid-synced-picker [role='tab']"),
    );
    expect(tabs.length).toBe(3);
    // The search field is always present and filters the visible rows.
    const search = document.querySelector(
      ".astrid-collection-overlay .astrid-synced-picker__search input",
    ) as HTMLInputElement | null;
    expect(search).toBeTruthy();
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(
        window.HTMLInputElement.prototype,
        "value",
      )?.set;
      setter?.call(search, "crime");
      search?.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const filtered = document.querySelectorAll(
      ".astrid-collection-overlay .astrid-synced-picker__list .astrid-synced-picker__row",
    );
    expect(filtered.length).toBe(1);
    expect(filtered[0]?.textContent).toContain("Top 100 Crime");
    await unmount();
  });

  it("switches to the account's own MDBList lists", async () => {
    const { unmount } = await openSynced();
    const accountTab = Array.from(
      document.querySelectorAll(".astrid-collection-overlay .astrid-synced-picker [role='tab']"),
    ).find((node) => node.textContent?.includes(t("Your MDBList lists"))) as
      | HTMLButtonElement
      | undefined;
    await act(async () => {
      accountTab?.click();
    });
    const rows = document.querySelectorAll(
      ".astrid-collection-overlay .astrid-synced-picker__list .astrid-synced-picker__row",
    );
    expect(rows.length).toBe(1);
    expect(rows[0]?.textContent).toContain("My Watchlist");
    expect(rows[0]?.textContent).toContain(t("Private"));
    await unmount();
  });
});

// The create/edit dialogs: an accidental backdrop click must not throw away a
// filled-in form; the Show-only filters are segmented buttons; boolean options
// are switches rather than small checkboxes.
describe("New collection sheet ergonomics", () => {
  async function renderFlow() {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const { receive, bridge } = createShim((request) => {
      const result =
        request.command === Commands.collectionsSchema
          ? {
              schema: "collections.schema.v1",
              fields: [],
              operatorLabels: {},
              sorts: [],
              displayFilterPresets: { watched: [], media: [] },
              importSources: [],
              syncSchedules: [],
            }
          : request.command === Commands.collectionsDiscovery
            ? {
                schema: "collections.discovery.v1",
                loading: false,
                templates: [],
                accountLists: [],
                accountListsConfigured: false,
                topLists: [],
                topListsConfigured: false,
                searchResults: [],
                searchConfigured: false,
                isSearching: false,
              }
            : {};
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    const { NewCollectionFlow } = await import("../src/features/collections");
    const onClose = vi.fn();
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <NewCollectionFlow
            capabilities={capabilityDefaults}
            onClose={onClose}
            onCreated={() => {}}
            onRefresh={() => {}}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    return {
      onClose,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
    };
  }

  it("uses the settings-style sheet with the kinds in the sidebar and Manual by default", async () => {
    const { unmount } = await renderFlow();
    const sheet = document.querySelector(".astrid-collection-overlay .astrid-collection-sheet");
    expect(sheet).toBeTruthy();
    const navTabs = Array.from(
      sheet?.querySelectorAll(".astrid-settings__nav-item[role='tab']") ?? [],
    );
    expect(navTabs.map((node) => node.textContent)).toEqual([
      t("Manual"),
      t("Smart"),
      t("Synced list"),
    ]);
    expect(navTabs[0]?.getAttribute("aria-selected")).toBe("true");
    expect(sheet?.querySelector(".astrid-collection-form")).toBeTruthy();
    expect(sheet?.textContent).toContain(t("New manual collection"));
    const actions = sheet?.querySelectorAll(
      '.astrid-collection-footer .astrid-button[data-size="md"]',
    );
    expect(Array.from(actions ?? [], (action) => action.textContent)).toEqual([
      t("Cancel"),
      t("Create collection"),
    ]);
    expect(actions?.[1]?.getAttribute("data-variant")).toBe("primary");
    await unmount();
  });

  it("never closes on a backdrop click, even when the form is untouched; Cancel closes", async () => {
    const { onClose, unmount } = await renderFlow();
    const overlay = document.querySelector(".astrid-collection-overlay") as HTMLElement | null;
    expect(overlay).toBeTruthy();
    await act(async () => {
      overlay?.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(onClose).not.toHaveBeenCalled();
    const cancel = Array.from(
      document.querySelectorAll(".astrid-collection-overlay .astrid-collection-footer button"),
    ).find((node) => node.textContent?.includes(t("Cancel"))) as HTMLButtonElement | undefined;
    expect(cancel).toBeTruthy();
    await act(async () => {
      cancel?.click();
    });
    expect(onClose).toHaveBeenCalledTimes(1);
    await unmount();
  });

  it("keeps a filled-in form when the backdrop is clicked", async () => {
    const { onClose, unmount } = await renderFlow();
    const name = document.querySelector(
      ".astrid-collection-overlay .astrid-collection-form input.astrid-input",
    ) as HTMLInputElement | null;
    expect(name).toBeTruthy();
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(
        window.HTMLInputElement.prototype,
        "value",
      )?.set;
      setter?.call(name, "Rainy days");
      name?.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const overlay = document.querySelector(".astrid-collection-overlay") as HTMLElement | null;
    await act(async () => {
      overlay?.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(onClose).not.toHaveBeenCalled();
    await unmount();
  });

  it("uses switches rather than checkboxes for boolean options", async () => {
    const { unmount } = await renderFlow();
    expect(
      document.querySelectorAll(".astrid-collection-overlay input[type='checkbox']").length,
    ).toBe(0);
    const switches = document.querySelectorAll(".astrid-collection-overlay [role='switch']");
    expect(switches.length).toBeGreaterThanOrEqual(1);
    await unmount();
  });

  it("renders the Show-only filters as segmented buttons that change value on click", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const { DisplayFilterEditor } = await import("../src/features/collections/SmartRulesEditor");
    let current = { watched: "all", media: "all" };
    const onChange = vi.fn((next) => {
      current = next;
    });
    await act(async () => {
      root.render(
        <DisplayFilterEditor
          filter={current}
          presets={{ watched: ["all", "watched", "unwatched"], media: ["all", "movie", "series"] }}
          onChange={onChange}
        />,
      );
    });
    expect(container.querySelectorAll("select").length).toBe(0);
    const options = Array.from(
      container.querySelectorAll(".astrid-segmented__option"),
    ) as HTMLButtonElement[];
    expect(options.map((node) => node.textContent)).toEqual([
      t("All"),
      t("Watched"),
      t("Unwatched"),
      t("All"),
      t("Movies"),
      t("Series"),
    ]);
    expect(options[0]?.getAttribute("aria-pressed")).toBe("true");
    await act(async () => {
      options[1]?.click();
    });
    expect(onChange).toHaveBeenCalledWith({ watched: "watched", media: "all" });
    await act(async () => root.unmount());
    container.remove();
  });
});

// The own-collection card's right-click actions menu (the same ContextMenu
// poster cards use): there is no ellipsis trigger, right-click opens it, and
// its actions fire and confirm with a toast.
describe("Collection card context menu", () => {
  const ownSynced = collectionPayload({
    id: "synced1",
    name: "Trending",
    collectionType: "mdblist",
    itemCount: 20,
    isShared: false,
  });
  const menuState: CollectionsState = {
    ...listState,
    own: [collectionPayload(), ownSynced],
    shared: [],
    serverLibraries: [],
  };

  async function renderMenu(openCollection = vi.fn()) {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const sent: string[] = [];
    const { receive, bridge } = createShim((request) => {
      sent.push(request.command);
      const result =
        request.command === Commands.collectionSync
          ? detailState({ notice: "“Trending” has been synced. 20 titles were matched." })
          : menuState;
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <CollectionsScreen openCollection={openCollection} />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    return {
      sent,
      openCollection,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
      menuItems: () =>
        Array.from(
          document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
        ) as HTMLButtonElement[],
      openContextMenuFor: async (name: string) => {
        const card = Array.from(document.querySelectorAll(".astrid-collections__card")).find(
          (node) => node.textContent?.includes(name),
        );
        const target = card?.querySelector(".astrid-collection-card") as HTMLButtonElement | null;
        expect(target).toBeTruthy();
        await act(async () => {
          target!.dispatchEvent(
            new MouseEvent("contextmenu", {
              bubbles: true,
              cancelable: true,
              clientX: 120,
              clientY: 80,
            }),
          );
        });
      },
      pressMenuItem: async (label: string) => {
        const item = Array.from(
          document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
        ).find((node) => node.textContent?.includes(label)) as HTMLButtonElement | undefined;
        expect(item).toBeTruthy();
        await act(async () => {
          item!.click();
        });
      },
    };
  }

  it("marks a shared collection with a Shared badge instead of a cut-off caption", async () => {
    const sharedOwn: CollectionsState = {
      ...listState,
      own: [collectionPayload({ isShared: true })],
      shared: [],
      serverLibraries: [],
    };
    const { container, unmount } = await renderWith(
      sharedOwn,
      <CollectionsScreen openCollection={() => {}} />,
    );
    const badge = container.querySelector(".astrid-collection-card__shared");
    expect(badge?.textContent).toContain(t("Shared"));
    // The old caption mixed in the full menu label and was truncated.
    expect(container.textContent).not.toContain(t("Show to Other Profiles"));
    expect(container.querySelector(".astrid-collection-card__count")?.textContent).toBe("3 titles");
    await unmount();
  });

  it("has no ellipsis trigger on the card", async () => {
    const menu = await renderMenu();
    expect(document.querySelector(".astrid-collections__menu")).toBeNull();
    expect(document.querySelector("[aria-label='" + t("Collection actions") + "']")).toBeNull();
    await menu.unmount();
  });

  it("offers Edit collection in the right-click menu", async () => {
    const menu = await renderMenu();
    await menu.openContextMenuFor("Rainy days");
    await menu.pressMenuItem(t("Edit Collection"));
    expect(menu.openCollection).toHaveBeenCalledWith({
      id: "c1",
      source: "user",
      title: "Rainy days",
      edit: true,
    });
    await menu.unmount();
  });

  it("opens on right-click and fires Open collection", async () => {
    const menu = await renderMenu();
    await menu.openContextMenuFor("Rainy days");
    expect(document.querySelector(".astrid-context-menu")).toBeTruthy();
    await menu.pressMenuItem(t("Open Collection"));
    expect(menu.openCollection).toHaveBeenCalledWith({
      id: "c1",
      source: "user",
      title: "Rainy days",
    });
    expect(document.querySelector(".astrid-context-menu")).toBeNull();
    await menu.unmount();
  });

  it("closes on an outside press without firing an item", async () => {
    const menu = await renderMenu();
    await menu.openContextMenuFor("Rainy days");
    expect(document.querySelector(".astrid-context-menu")).toBeTruthy();
    await act(async () => {
      document.body.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(document.querySelector(".astrid-context-menu")).toBeNull();
    expect(menu.openCollection).not.toHaveBeenCalled();
    await menu.unmount();
  });

  it("asks before showing a collection to other profiles, then confirms with a toast", async () => {
    const menu = await renderMenu();
    await menu.openContextMenuFor("Rainy days");
    await menu.pressMenuItem(t("Show to Other Profiles"));
    // The change waits for the confirmation dialog.
    const dialog = document.querySelector(".astrid-confirm");
    expect(dialog?.textContent).toContain(
      t("Show “{name}” to other profiles?", { name: "Rainy days" }),
    );
    expect(dialog?.textContent).toContain(
      t("Other profiles on this account can see it, but only you can make changes."),
    );
    expect(menu.sent).not.toContain(Commands.collectionsSetShared);
    await pressDialogButton(t("Show to other profiles"));
    await waitForDialogExit();
    expect(menu.sent).toContain(Commands.collectionsSetShared);
    expect(document.querySelector(".astrid-toast")?.textContent).toContain("Rainy days");
    await menu.unmount();
  });

  it("asks before stopping sharing from the menu", async () => {
    const sharedOwn: CollectionsState = {
      ...listState,
      own: [collectionPayload({ isShared: true })],
      shared: [],
      serverLibraries: [],
    };
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const sent: { command: string; payload?: unknown }[] = [];
    const { receive, bridge } = createShim((request) => {
      sent.push({ command: request.command, payload: request.payload });
      queueMicrotask(() => receive({ id: request.id, ok: true, result: sharedOwn }));
    });
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <CollectionsScreen openCollection={() => {}} />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    const card = container.querySelector(
      ".astrid-collections__card .astrid-collection-card",
    ) as HTMLButtonElement;
    await act(async () => {
      card.dispatchEvent(
        new MouseEvent("contextmenu", {
          bubbles: true,
          cancelable: true,
          clientX: 120,
          clientY: 80,
        }),
      );
    });
    const item = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((node) => node.textContent?.includes(t("Stop Sharing"))) as
      | HTMLButtonElement
      | undefined;
    expect(item).toBeTruthy();
    await act(async () => {
      item?.click();
    });
    const dialog = document.querySelector(".astrid-confirm");
    expect(dialog?.textContent).toContain(t("Stop sharing “{name}”?", { name: "Rainy days" }));
    expect(dialog?.textContent).toContain(
      t("Other profiles on this account will no longer see “{name}”.", { name: "Rainy days" }),
    );
    await pressDialogButton(t("Stop sharing"));
    await waitForDialogExit();
    const change = sent.find((entry) => entry.command === Commands.collectionsSetShared);
    expect(change?.payload).toEqual({ collectionID: "c1", shared: false });
    await act(async () => root.unmount());
    container.remove();
  });

  it("starts a sync from the synced card's menu and confirms with a toast", async () => {
    const menu = await renderMenu();
    await menu.openContextMenuFor("Trending");
    await menu.pressMenuItem(t("Sync Now"));
    expect(menu.sent).toContain(Commands.collectionSync);
    expect(document.querySelector(".astrid-toast")?.textContent).toContain("Trending");
    await menu.unmount();
  });

  it("asks before deleting from the menu", async () => {
    const menu = await renderMenu();
    await menu.openContextMenuFor("Rainy days");
    await menu.pressMenuItem(t("Delete Collection"));
    const dialog = document.querySelector(".astrid-confirm");
    expect(dialog).toBeTruthy();
    expect(dialog?.textContent).toContain(t("Delete “{name}”?", { name: "Rainy days" }));
    await menu.unmount();
  });
});

// The placeholder poster: a tinted tile with the collection's initial.
describe("Collection placeholder poster", () => {
  it("shows the collection's initial on its placeholder tile", async () => {
    const noPoster: CollectionsState = {
      ...listState,
      own: [collectionPayload({ name: "Rainy days", posterURL: undefined })],
      shared: [],
      serverLibraries: [],
    };
    const { container, unmount } = await renderWith(
      noPoster,
      <CollectionsScreen openCollection={() => {}} />,
    );
    const placeholder = container.querySelector(".astrid-collection-placeholder");
    expect(placeholder).toBeTruthy();
    expect(placeholder?.querySelector(".astrid-collection-placeholder__initial")?.textContent).toBe(
      "R",
    );
    expect(placeholder?.getAttribute("data-tint")).toMatch(/^[0-3]$/);
    await unmount();
  });
});

// The smart rules editor: grouped query options in the sheet's field grid,
// one tidy row per rule (field · operator · value · remove).
describe("SmartRulesEditor", () => {
  it("renders the query options as labelled fields and each rule as a row", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const { SmartRulesEditor } = await import("../src/features/collections/SmartRulesEditor");
    const schema = {
      schema: "collections.schema.v1",
      fields: [
        {
          id: "genre",
          label: "Genre",
          ops: ["is", "is_not"],
          valueKind: "text",
          isPersonalized: false,
          isExtended: false,
        },
        {
          id: "year",
          label: "Year",
          ops: ["is", "between"],
          valueKind: "year",
          isPersonalized: false,
          isExtended: false,
        },
      ],
      operatorLabels: { is: "is", is_not: "is not", between: "is between" },
      sorts: [],
      displayFilterPresets: { watched: [], media: [] },
      importSources: [],
      syncSchedules: [],
    };
    const query = {
      match: "all",
      groups: [{ match: "all", rules: [{ field: "genre", op: "is", value: "Drama" }] }],
      libraryIDs: [],
      mediaScope: "",
    };
    await act(async () => {
      root.render(
        <SmartRulesEditor
          query={query}
          schema={schema as never}
          libraries={[]}
          onChange={() => {}}
        />,
      );
    });
    // Labelled options in the shared field grid, not inline selects.
    expect(container.querySelector(".astrid-collection-form__grid")).toBeTruthy();
    expect(container.textContent).toContain(t("Combine groups"));
    expect(container.textContent).toContain(t("Media type"));
    // One rule row with field, operator, value and remove in its own cells.
    const row = container.querySelector(".astrid-rules__row");
    expect(row).toBeTruthy();
    expect(row?.querySelectorAll("select").length).toBe(2);
    expect(row?.querySelector("input.astrid-input")).toBeTruthy();
    expect(row?.querySelector(".astrid-rules__icon-button")).toBeTruthy();
    expect(container.querySelector(".astrid-rules__add")?.textContent).toContain(t("Add rule"));
    expect(container.textContent).toContain(t("Add rule group"));
    await act(async () => root.unmount());
    container.remove();
  });

  it("names the visibility group naturally", () => {
    expect(t("Visibility")).toBe("Visibility");
  });
});

// Saving fields and deleting from inside the editor sheet.
describe("CollectionDetailScreen actions", () => {
  async function renderEditor(overrides: Partial<CollectionDetailState> = {}) {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const sent: { command: string; payload?: unknown }[] = [];
    const onBack = vi.fn();
    const detail = detailState(overrides);
    const updated = detailState({
      collection: collectionPayload({ name: "Sunny days" }) as CollectionDetailState["collection"],
      notice: "The changes to “Sunny days” have been saved.",
    });
    const { receive, bridge } = createShim((request) => {
      sent.push({ command: request.command, payload: request.payload });
      const result =
        request.command === Commands.collectionUpdate
          ? updated
          : request.command === Commands.collectionDeleteRecord
            ? listState
            : request.command === Commands.collectionsSchema
              ? {
                  schema: "collections.schema.v1",
                  fields: [],
                  operatorLabels: {},
                  sorts: [],
                  displayFilterPresets: { watched: [], media: [] },
                  importSources: [],
                  syncSchedules: [],
                }
              : detail;
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <CollectionDetailScreen
            collectionID="c1"
            source="user"
            title="Rainy days"
            onBack={onBack}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    const overlay = () => {
      const all = document.querySelectorAll(".astrid-collection-overlay");
      return all[all.length - 1]!;
    };
    return {
      sent,
      onBack,
      overlay,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
      clickTab: async (label: string) => {
        const tab = Array.from(overlay().querySelectorAll("[role='tab']")).find((node) =>
          node.textContent?.includes(label),
        ) as HTMLButtonElement | undefined;
        expect(tab).toBeTruthy();
        await act(async () => {
          tab?.click();
        });
      },
    };
  }

  it("saves changed details with the draft and confirms with a toast", async () => {
    const editor = await renderEditor();
    await editor.clickTab(t("Details"));
    const nameInput = editor
      .overlay()
      .querySelector(".astrid-collection-form input.astrid-input") as HTMLInputElement | null;
    expect(nameInput).toBeTruthy();
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(
        window.HTMLInputElement.prototype,
        "value",
      )?.set;
      setter?.call(nameInput, "Sunny days");
      nameInput?.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const saveButton = Array.from(
      editor.overlay().querySelectorAll(".astrid-collection-footer button"),
    ).find((node) => node.textContent?.includes(t("Save changes"))) as
      | HTMLButtonElement
      | undefined;
    expect(saveButton).toBeTruthy();
    expect(saveButton?.disabled).toBe(false);
    await act(async () => {
      saveButton?.click();
    });
    const update = editor.sent.find((entry) => entry.command === Commands.collectionUpdate);
    expect(update).toBeTruthy();
    expect(document.body.textContent).toContain("The changes to “Sunny days” have been saved.");
    expect(document.body.textContent).toContain("The changes to “Sunny days” have been saved.");
    await editor.unmount();
  });

  it("uploads a poster from the Poster section (base64 data + content type)", async () => {
    const editor = await renderEditor();
    await editor.clickTab(t("Poster"));
    const input = editor.overlay().querySelector("input[type='file']") as HTMLInputElement | null;
    expect(input).toBeTruthy();
    const file = new File([new Uint8Array([137, 80, 78, 71])], "poster.png", { type: "image/png" });
    Object.defineProperty(input, "files", { value: [file], configurable: true });
    await act(async () => {
      input!.dispatchEvent(new Event("change", { bubbles: true }));
    });
    // FileReader resolves asynchronously: let its load event fire.
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 10));
    });
    const upload = editor.sent.find((entry) => entry.command === Commands.collectionUploadPoster);
    expect(upload).toBeTruthy();
    const payload = upload?.payload as
      | { data?: string; contentType?: string; filename?: string }
      | undefined;
    expect(payload?.contentType).toBe("image/png");
    expect(payload?.filename).toBe("poster.png");
    expect((payload?.data ?? "").length).toBeGreaterThan(0);
    await editor.unmount();
  });

  it("offers Upload new poster and a confirmed remove button when a custom poster is set", async () => {
    const editor = await renderEditor({
      collection: collectionPayload({
        posterURL: "/api/v2/images/user-collections/c1/poster",
        posterIsCollage: false,
      }) as CollectionDetailState["collection"],
    });
    await editor.clickTab(t("Poster"));
    const upload = Array.from(
      editor.overlay().querySelectorAll(".astrid-collection-detail__artwork-buttons button"),
    ).find((node) => node.textContent?.includes(t("Upload new poster"))) as
      | HTMLButtonElement
      | undefined;
    expect(upload).toBeTruthy();
    const remove = editor
      .overlay()
      .querySelector(".astrid-collection-detail__artwork-remove") as HTMLButtonElement | null;
    expect(remove).toBeTruthy();
    await act(async () => {
      remove?.click();
    });
    const dialog = document.querySelector(".astrid-confirm");
    expect(dialog).toBeTruthy();
    expect(dialog?.textContent).toContain(t("Remove poster?"));
    const confirm = Array.from(document.querySelectorAll(".astrid-confirm button")).find(
      (node) => node.textContent?.trim() === t("Remove poster"),
    ) as HTMLButtonElement | undefined;
    await act(async () => {
      confirm?.click();
    });
    // The dialog plays its exit transition before the action runs.
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 250));
    });
    expect(editor.sent.some((entry) => entry.command === Commands.collectionRemovePoster)).toBe(
      true,
    );
    await editor.unmount();
  });

  it("shows Upload poster without a remove button when no custom poster is set", async () => {
    const editor = await renderEditor();
    await editor.clickTab(t("Poster"));
    expect(editor.overlay().textContent).toContain(t("Upload poster"));
    expect(editor.overlay().textContent).not.toContain(t("Upload new poster"));
    expect(editor.overlay().querySelector(".astrid-collection-detail__artwork-remove")).toBeNull();
    await editor.unmount();
  });

  it("deletes the collection after confirming and leaves the sheet", async () => {
    const editor = await renderEditor();
    const deleteButton = Array.from(
      editor.overlay().querySelectorAll(".astrid-collection-footer button"),
    ).find((node) => node.textContent?.includes(t("Delete collection"))) as
      | HTMLButtonElement
      | undefined;
    expect(deleteButton).toBeTruthy();
    expect(editor.overlay().querySelector(".astrid-collection-footer button svg")).toBeNull();
    await act(async () => {
      deleteButton?.click();
    });
    const confirm = Array.from(document.querySelectorAll(".astrid-confirm button")).find(
      (node) => node.textContent?.trim() === t("Delete"),
    ) as HTMLButtonElement | undefined;
    expect(confirm).toBeTruthy();
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 250));
    });
    expect(editor.sent.some((entry) => entry.command === Commands.collectionDeleteRecord)).toBe(
      true,
    );
    expect(editor.onBack).toHaveBeenCalled();
    // The confirmation outlives the sheet.
    expect(currentToasts()).toMatchObject([
      { message: "“Rainy days” has been deleted.", tone: "success" },
    ]);
    await editor.unmount();
  });
});

// A collection's own page: its poster heading, the titles grid with the
// standard poster-card right-click menu plus "Remove from Collection", and
// the ⋯ menu with Edit collection / Delete collection.
describe("CollectionViewScreen", () => {
  async function renderView(overrides: Partial<CollectionDetailState> = {}) {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const sent: string[] = [];
    const onEdit = vi.fn();
    const onBack = vi.fn();
    const onDeleted = vi.fn();
    const openTitle = vi.fn();
    const detail = detailState(overrides);
    const { receive, bridge } = createShim((request) => {
      sent.push(request.command);
      const result =
        request.command === Commands.collectionsSchema
          ? {
              schema: "collections.schema.v1",
              fields: [],
              operatorLabels: {},
              sorts: [],
              displayFilterPresets: { watched: [], media: [] },
              importSources: [],
              syncSchedules: [],
            }
          : detail;
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    const { CollectionViewScreen } = await import("../src/features/collections");
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <CollectionViewScreen
            collectionID="c1"
            source="user"
            title="Rainy days"
            onBack={onBack}
            onEdit={onEdit}
            onDeleted={onDeleted}
            openTitle={openTitle}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    return {
      container,
      sent,
      onEdit,
      onBack,
      onDeleted,
      openTitle,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
    };
  }

  it("shows the collection's poster heading and its titles grid", async () => {
    const view = await renderView();
    expect(view.container.textContent).toContain("Rainy days");
    expect(view.container.textContent).toContain("Heat");
    expect(view.container.querySelector(".astrid-grid .astrid-poster-card")).toBeTruthy();
    await view.unmount();
  });

  it("does not offer a title the collection already holds in the add-titles search", async () => {
    const typeInto = async (input: HTMLInputElement, value: string) => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
      await act(async () => {
        setter?.call(input, value);
        input.dispatchEvent(new Event("input", { bubbles: true }));
      });
    };
    const view = await renderView({
      searchResults: [
        {
          itemID: "movie:heat-1995",
          title: "Heat",
          kind: "movie",
          subtitle: "1995",
          posterURL: undefined,
          isSeries: false,
        },
        {
          itemID: "movie:collateral-2004",
          title: "Collateral",
          kind: "movie",
          subtitle: "2004",
          posterURL: undefined,
          isSeries: false,
        },
      ],
      searchQuery: "c",
    });
    const input = view.container.querySelector(
      ".astrid-collection-view__add input",
    ) as HTMLInputElement | null;
    expect(input).toBeTruthy();
    await typeInto(input!, "c");
    const rows = Array.from(
      view.container.querySelectorAll(".astrid-collection-detail__search-row"),
    );
    const titles = rows.map((row) => row.querySelector("strong")?.textContent);
    expect(titles).toEqual(["Collateral"]);
    await view.unmount();

    // Only an already-present hit: nothing to add, with a clear explanation.
    const onlyPresent = await renderView({
      searchResults: [
        {
          itemID: "movie:heat-1995",
          title: "Heat",
          kind: "movie",
          subtitle: "1995",
          posterURL: undefined,
          isSeries: false,
        },
      ],
    });
    const input2 = onlyPresent.container.querySelector(
      ".astrid-collection-view__add input",
    ) as HTMLInputElement | null;
    await typeInto(input2!, "heat");
    expect(
      onlyPresent.container.querySelectorAll(".astrid-collection-detail__search-row").length,
    ).toBe(0);
    expect(onlyPresent.container.textContent).toContain(
      t("All matching titles are already in this collection."),
    );
    await onlyPresent.unmount();
  });

  it("does not show a sharing banner to the owner of a shared collection", async () => {
    const shared = detailState({
      collection: collectionPayload({ isShared: true }) as CollectionDetailState["collection"],
    });
    const view = await renderView(shared);
    expect(view.container.querySelector(".astrid-collection-note")).toBeNull();
    await view.unmount();
  });

  it("shows a shared-with-me visitor who the creator is in a readable note", async () => {
    const shared = detailState({
      canEdit: false,
      collection: collectionPayload({
        isOwned: false,
        isShared: true,
        creatorProfileID: "p2",
        creatorName: "Alex",
      }) as CollectionDetailState["collection"],
    });
    const view = await renderView(shared);
    const note = view.container.querySelector(".astrid-collection-note");
    expect(note?.textContent).toContain(t("Shared by {name}", { name: "Alex" }));
    expect(note?.textContent).toContain(
      t("Only {name} can change this collection.", { name: "Alex" }),
    );
    await view.unmount();
  });

  it("shows the collection kind as an icon beside the title with a tooltip explaining what it means", async () => {
    const manual = await renderView();
    const manualKind = manual.container.querySelector(
      ".astrid-collection-view__title-row .astrid-collection-view__kind",
    );
    expect(manualKind).toBeTruthy();
    expect(manualKind?.getAttribute("aria-label")).toBe(
      t("Manual collection. You search and add the titles yourself."),
    );
    expect(manualKind?.textContent).toBe("");
    expect(manualKind?.querySelector("svg")).toBeTruthy();
    // The icon sits on the title line, not in the count row.
    expect(
      manual.container.querySelector(".astrid-collection-view__meta .astrid-collection-view__kind"),
    ).toBeNull();
    await manual.unmount();

    const smart = await renderView({
      collection: collectionPayload({
        collectionType: "smart",
      }) as CollectionDetailState["collection"],
    });
    const smartKind = smart.container.querySelector(".astrid-collection-view__kind");
    expect(smartKind?.getAttribute("aria-label")).toBe(
      t("Smart collection. Titles that match its rules are added automatically."),
    );
    await smart.unmount();

    const synced = await renderView({
      collection: collectionPayload({
        collectionType: "mdblist",
      }) as CollectionDetailState["collection"],
    });
    const syncedKind = synced.container.querySelector(".astrid-collection-view__kind");
    expect(syncedKind?.getAttribute("aria-label")).toBe(
      t("Synced list. Follows an MDBList or TMDB list, or a TMDB chart."),
    );
    await synced.unmount();
  });

  it("shows a friendly count sentence instead of the small '1 title' caption", async () => {
    const one = await renderView();
    expect(one.container.querySelector(".astrid-collection-view__count")?.textContent).toBe(
      t("There is 1 title in this collection."),
    );
    expect(one.container.textContent).toContain("There is 1 title in this collection.");
    await one.unmount();

    const many = await renderView({ total: 20 });
    expect(many.container.querySelector(".astrid-collection-view__count")?.textContent).toBe(
      "There are 20 titles in this collection.",
    );
    await many.unmount();

    const none = await renderView({ total: 0, items: [] });
    expect(none.container.querySelector(".astrid-collection-view__count")?.textContent).toBe(
      t("There are no titles in this collection yet."),
    );
    await none.unmount();
  });

  it("relies on the shell's back button (no second back button in the page) and shows the custom poster", async () => {
    const withPoster = detailState({
      collection: collectionPayload({
        posterURL: "https://cdn.example/poster.jpg",
        posterIsCollage: false,
      }) as CollectionDetailState["collection"],
    });
    const view = await renderView(withPoster);
    expect(view.container.querySelector(".astrid-collection-view .astrid-back-button")).toBeNull();
    const poster = view.container.querySelector(
      ".astrid-collection-view__poster img",
    ) as HTMLImageElement | null;
    expect(poster?.getAttribute("src")).toBe("https://cdn.example/poster.jpg");
    await view.unmount();
  });

  it("names an episode's show, opens both pages and filters by either name", async () => {
    const view = await renderView({ items: mixedItems, total: 3 });
    const cards = () =>
      Array.from(view.container.querySelectorAll(".astrid-poster-card")).map((card) => [
        card.querySelector(".astrid-poster-card__title")?.textContent,
        card.querySelector(".astrid-poster-card__subtitle")?.textContent,
      ]);
    expect(cards()).toEqual([
      ["Severance", "E2 · Half Loop"],
      ["Pilot", "S1 E1"],
      ["Heat", "1995"],
    ]);
    const first = view.container.querySelector(".astrid-poster-card")!;
    await act(async () => {
      first.querySelector<HTMLButtonElement>(".astrid-poster-card__title")!.click();
      first.querySelector<HTMLButtonElement>(".astrid-poster-card__subtitle--link")!.click();
    });
    expect(view.openTitle.mock.calls.map(([id]) => id)).toEqual([
      "series:severance",
      "episode:severance-s01e02",
    ]);

    const input = view.container.querySelector<HTMLInputElement>(
      `[aria-label="Search this collection's titles"]`,
    )!;
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
    for (const query of ["severance", "half loop"]) {
      await act(async () => {
        setter?.call(input, query);
        input.dispatchEvent(new Event("input", { bubbles: true }));
      });
      expect(cards()).toEqual([["Severance", "E2 · Half Loop"]]);
    }
    await view.unmount();
  });

  it("filters the titles shown in the collection by name, with an empty state and clear", async () => {
    const twoTitles = detailState({
      items: [
        {
          itemID: "movie:heat-1995",
          title: "Heat",
          kind: "movie",
          year: 1995,
          posterURL: undefined,
          overview: "",
          isSeries: false,
          isDirectlyPlayable: true,
          canRemove: true,
        },
        {
          itemID: "movie:collateral-2004",
          title: "Collateral",
          kind: "movie",
          year: 2004,
          posterURL: undefined,
          overview: "",
          isSeries: false,
          isDirectlyPlayable: true,
          canRemove: true,
        },
      ],
      total: 2,
    });
    const view = await renderView(twoTitles);
    const input = view.container.querySelector(
      `[aria-label="Search this collection's titles"]`,
    ) as HTMLInputElement | null;
    expect(input).toBeTruthy();
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
    await act(async () => {
      setter?.call(input, "heat");
      input!.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const titles = Array.from(view.container.querySelectorAll(".astrid-poster-card__title")).map(
      (node) => node.textContent,
    );
    expect(titles).toEqual(["Heat"]);
    // No match: a clear message and a way back to the full grid.
    await act(async () => {
      setter?.call(input, "zzz");
      input!.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(view.container.textContent).toContain(t("No titles match “{query}”.", { query: "zzz" }));
    const clear = Array.from(view.container.querySelectorAll(".astrid-state button")).find((node) =>
      node.textContent?.includes(t("Clear search")),
    ) as HTMLButtonElement | undefined;
    expect(clear).toBeTruthy();
    await act(async () => {
      clear?.click();
    });
    expect(input!.value).toBe("");
    expect(document.activeElement).toBe(input);
    expect(view.container.querySelectorAll(".astrid-poster-card").length).toBe(2);
    await view.unmount();

    // An empty collection has nothing to filter.
    const emptyView = await renderView({ items: [], total: 0 });
    expect(emptyView.container.querySelector(".astrid-collection-view__filter")).toBeNull();
    await emptyView.unmount();
  });

  it("offers Edit collection and Delete collection from the ⋯ menu", async () => {
    const view = await renderView();
    const menuButton = view.container.querySelector(
      ".astrid-collection-view__menu",
    ) as HTMLButtonElement | null;
    expect(menuButton).toBeTruthy();
    await act(async () => {
      menuButton?.click();
    });
    const items = Array.from(document.querySelectorAll(".astrid-context-menu [role='menuitem']"));
    expect(items.map((node) => node.textContent)).toEqual([
      t("Edit Collection"),
      t("Show to Other Profiles"),
      t("Delete Collection"),
    ]);
    const edit = items.find((node) => node.textContent?.includes(t("Edit Collection"))) as
      | HTMLButtonElement
      | undefined;
    await act(async () => {
      edit?.click();
    });
    expect(view.onEdit).toHaveBeenCalledTimes(1);
    await view.unmount();
  });

  it("shows the sharing dialog from the ⋯ menu, then refreshes the collection page", async () => {
    const view = await renderView();
    const menuButton = view.container.querySelector(
      ".astrid-collection-view__menu",
    ) as HTMLButtonElement;
    await act(async () => {
      menuButton.click();
    });
    const shareItem = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((node) => node.textContent?.includes(t("Show to Other Profiles"))) as
      | HTMLButtonElement
      | undefined;
    expect(shareItem).toBeTruthy();
    await act(async () => {
      shareItem?.click();
    });
    const dialog = document.querySelector(".astrid-confirm");
    expect(dialog?.textContent).toContain(
      t("Show “{name}” to other profiles?", { name: "Rainy days" }),
    );
    expect(view.sent).not.toContain(Commands.collectionsSetShared);
    await pressDialogButton(t("Show to other profiles"));
    await waitForDialogExit();
    expect(view.sent).toContain(Commands.collectionsSetShared);
    // The page re-reads the collection so its shared note reflects the change.
    expect(
      view.sent.filter((command) => command === Commands.collectionDetail).length,
    ).toBeGreaterThanOrEqual(2);
    await view.unmount();
  });

  it("syncs a synced list from the ⋯ menu and lets the new titles arrive with a toast", async () => {
    const synced = detailState({
      collection: collectionPayload({
        collectionType: "mdblist",
        itemCount: 1,
      }) as CollectionDetailState["collection"],
    });
    const syncedAfter: CollectionDetailState = {
      ...synced,
      collection: collectionPayload({
        collectionType: "mdblist",
        itemCount: 2,
      }) as CollectionDetailState["collection"],
      items: [
        ...synced.items,
        {
          itemID: "movie:collateral-2004",
          title: "Collateral",
          kind: "movie",
          year: 2004,
          posterURL: undefined,
          overview: "",
          isSeries: false,
          isDirectlyPlayable: true,
          canRemove: true,
        },
      ],
      total: 2,
      notice: "“Rainy days” has been synced. 2 titles were matched.",
    };
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const sent: string[] = [];
    let release: () => void = () => {};
    const gate = new Promise<void>((resolve) => (release = resolve));
    const { receive, bridge } = createShim((request) => {
      sent.push(request.command);
      const result =
        request.command === Commands.collectionsSchema
          ? {
              schema: "collections.schema.v1",
              fields: [],
              operatorLabels: {},
              sorts: [],
              displayFilterPresets: { watched: [], media: [] },
              importSources: [],
              syncSchedules: [],
            }
          : request.command === Commands.collectionSync
            ? syncedAfter
            : synced;
      if (request.command === Commands.collectionSync) {
        queueMicrotask(() => void gate.then(() => receive({ id: request.id, ok: true, result })));
      } else {
        queueMicrotask(() => receive({ id: request.id, ok: true, result }));
      }
    });
    const { CollectionViewScreen } = await import("../src/features/collections");
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <CollectionViewScreen
            collectionID="c1"
            source="user"
            title="Rainy days"
            onBack={() => {}}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    const menuButton = container.querySelector(
      ".astrid-collection-view__menu",
    ) as HTMLButtonElement;
    await act(async () => {
      menuButton.click();
    });
    const syncItem = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((node) => node.textContent?.includes(t("Sync Now"))) as HTMLButtonElement | undefined;
    expect(syncItem).toBeTruthy();
    expect(syncItem?.disabled).toBe(false);
    await act(async () => {
      syncItem?.click();
    });
    // In flight: the meta row says it is syncing.
    expect(container.querySelector(".astrid-collection-view__syncing")?.textContent).toContain(
      t("Syncing…"),
    );
    expect(sent).toContain(Commands.collectionSync);
    await act(async () => {
      release();
      await new Promise((resolve) => window.setTimeout(resolve, 30));
    });
    // The new title arrived and is marked for the pop-in animation.
    const arrived = container.querySelector(".astrid-poster-card[data-arrived]");
    expect(arrived?.getAttribute("data-card-id")).toBe("movie:collateral-2004");
    expect(container.querySelector(".astrid-collection-view__syncing")).toBeNull();
    expect(document.querySelector(".astrid-toast")?.textContent).toContain(
      "“Rainy days” has been synced. 2 titles were matched.",
    );
    await act(async () => root.unmount());
    container.remove();
  });

  it("offers Stop sharing in the ⋯ menu of a shared collection", async () => {
    const view = await renderView({
      collection: collectionPayload({ isShared: true }) as CollectionDetailState["collection"],
    });
    const menuButton = view.container.querySelector(
      ".astrid-collection-view__menu",
    ) as HTMLButtonElement;
    await act(async () => {
      menuButton.click();
    });
    const unshareItem = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((node) => node.textContent?.includes(t("Stop Sharing"))) as
      | HTMLButtonElement
      | undefined;
    expect(unshareItem).toBeTruthy();
    await act(async () => {
      unshareItem?.click();
    });
    const dialog = document.querySelector(".astrid-confirm");
    expect(dialog?.textContent).toContain(t("Stop sharing “{name}”?", { name: "Rainy days" }));
    expect(dialog?.textContent).toContain(
      t("Other profiles on this account will no longer see “{name}”.", { name: "Rainy days" }),
    );
    await pressDialogButton(t("Stop sharing"));
    await waitForDialogExit();
    expect(view.sent).toContain(Commands.collectionsSetShared);
    await view.unmount();
  });

  it("asks before removing a title from the collection, then confirms with a toast", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const sent: string[] = [];
    const detail = detailState();
    const afterRemove = detailState({
      items: [],
      total: 0,
      notice: "“Heat” has been removed from “Rainy days”",
    });
    const { receive, bridge } = createShim((request) => {
      sent.push(request.command);
      const result =
        request.command === Commands.collectionsSchema
          ? {
              schema: "collections.schema.v1",
              fields: [],
              operatorLabels: {},
              sorts: [],
              displayFilterPresets: { watched: [], media: [] },
              importSources: [],
              syncSchedules: [],
            }
          : request.command === Commands.collectionRemoveItem
            ? afterRemove
            : detail;
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const { CollectionViewScreen } = await import("../src/features/collections");
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <CollectionViewScreen
            collectionID="c1"
            source="user"
            title="Rainy days"
            onBack={() => {}}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    const card = container.querySelector(".astrid-poster-card__open") as HTMLElement | null;
    await act(async () => {
      card!.dispatchEvent(
        new MouseEvent("contextmenu", {
          bubbles: true,
          cancelable: true,
          clientX: 60,
          clientY: 60,
        }),
      );
    });
    const remove = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((node) => node.textContent?.includes(t("Remove from Collection"))) as
      | HTMLButtonElement
      | undefined;
    expect(remove).toBeTruthy();
    expect(remove?.disabled).toBe(false);
    await act(async () => {
      remove?.click();
    });
    // Nothing is removed until the dialog is confirmed.
    const dialog = document.querySelector(".astrid-confirm");
    expect(dialog?.textContent).toContain(
      t("Remove “{title}” from “{collection}”?", { title: "Heat", collection: "Rainy days" }),
    );
    expect(dialog?.textContent).toContain(t("The title stays in your library."));
    expect(sent).not.toContain(Commands.collectionRemoveItem);
    await pressDialogButton(t("Remove"));
    await waitForDialogExit();
    expect(sent).toContain(Commands.collectionRemoveItem);
    expect(document.querySelector(".astrid-toast")?.textContent).toContain(
      "“Heat” has been removed from “Rainy days”",
    );
    await act(async () => root.unmount());
    container.remove();
  });

  it("keeps Remove from Collection visible but greyed out on a smart or read-only collection", async () => {
    for (const overrides of [
      {
        collection: collectionPayload({
          collectionType: "smart",
        }) as CollectionDetailState["collection"],
      },
      {
        collection: collectionPayload({
          collectionType: "mdblist",
        }) as CollectionDetailState["collection"],
      },
      {
        canEdit: false,
        collection: collectionPayload({
          isOwned: false,
          isShared: true,
          creatorName: "Alex",
        }) as CollectionDetailState["collection"],
      },
    ]) {
      const view = await renderView(overrides);
      const card = view.container.querySelector(".astrid-poster-card__open") as HTMLElement | null;
      await act(async () => {
        card!.dispatchEvent(
          new MouseEvent("contextmenu", {
            bubbles: true,
            cancelable: true,
            clientX: 60,
            clientY: 60,
          }),
        );
      });
      const remove = Array.from(
        document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
      ).find((node) => node.textContent?.includes(t("Remove from Collection"))) as
        | HTMLButtonElement
        | undefined;
      expect(remove).toBeTruthy();
      expect(remove?.disabled).toBe(true);
      expect(remove?.getAttribute("aria-disabled")).toBe("true");
      await act(async () => {
        remove?.click();
      });
      expect(document.querySelector(".astrid-confirm")).toBeNull();
      expect(view.sent).not.toContain(Commands.collectionRemoveItem);
      await view.unmount();
    }
  });

  it("gives the in-collection titles the standard poster actions (favourites, watchlist, metadata)", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const detail = detailState();
    const { receive, bridge } = createShim((request) => {
      const result =
        request.command === Commands.collectionsSchema
          ? {
              schema: "collections.schema.v1",
              fields: [],
              operatorLabels: {},
              sorts: [],
              displayFilterPresets: { watched: [], media: [] },
              importSources: [],
              syncSchedules: [],
            }
          : detail;
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    const { CollectionViewScreen } = await import("../src/features/collections");
    const toggleFavorite = vi.fn();
    const onEditMetadata = vi.fn();
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <CollectionViewScreen
            collectionID="c1"
            source="user"
            title="Rainy days"
            onBack={() => {}}
            toggleFavorite={toggleFavorite}
            toggleWatchlist={() => {}}
            onEditMetadata={onEditMetadata}
            onMatch={() => {}}
          />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    const card = container.querySelector(".astrid-poster-card__open") as HTMLElement | null;
    await act(async () => {
      card!.dispatchEvent(
        new MouseEvent("contextmenu", {
          bubbles: true,
          cancelable: true,
          clientX: 60,
          clientY: 60,
        }),
      );
    });
    const labels = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).map((node) => node.textContent ?? "");
    expect(labels.some((label) => label.includes(t("Add to Favourites")))).toBe(true);
    expect(labels.some((label) => label.includes(t("Add to Watchlist")))).toBe(true);
    expect(labels.some((label) => label.includes(t("Edit Metadata…")))).toBe(true);
    expect(labels.some((label) => label.includes(t("Remove from Collection")))).toBe(true);
    await act(async () => root.unmount());
    container.remove();
  });
});

// Drag reordering of the profile's own collections: a pointer press on a
// card lifts it, crossing a neighbour reorders live, and dropping persists
// the order; the drag handle also supports the arrow keys.
describe("Collection drag reorder", () => {
  const second = collectionPayload({ id: "c2", name: "Sunny days", sortOrder: 1 });
  const twoOwn: CollectionsState = {
    ...listState,
    own: [collectionPayload(), second],
    shared: [],
    serverLibraries: [],
  };

  async function renderOwn() {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const sent: { command: string; payload?: unknown }[] = [];
    const { receive, bridge } = createShim((request) => {
      sent.push({ command: request.command, payload: request.payload });
      queueMicrotask(() => receive({ id: request.id, ok: true, result: twoOwn }));
    });
    const client = new BridgeClient(bridge);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <CollectionsScreen openCollection={() => {}} />
          <ToastHost />
        </BridgeProvider>,
      );
    });
    return {
      container,
      sent,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
    };
  }

  it("lifts a card, reorders live over a neighbour and persists the drop", async () => {
    const view = await renderOwn();
    const first = view.container.querySelector('[data-collection-id="c1"]') as HTMLElement | null;
    const target = view.container.querySelector('[data-collection-id="c2"]') as HTMLElement | null;
    expect(first).toBeTruthy();
    expect(target).toBeTruthy();
    const original = document.elementFromPoint;
    document.elementFromPoint = () => target;

    await act(async () => {
      first!.dispatchEvent(
        new MouseEvent("pointerdown", { bubbles: true, button: 0, clientX: 10, clientY: 10 }),
      );
    });
    await act(async () => {
      window.dispatchEvent(
        new MouseEvent("pointermove", { bubbles: true, clientX: 200, clientY: 10 }),
      );
    });
    // The lifted copy follows the pointer; the original slot is a placeholder.
    expect(document.querySelector(".astrid-collections__ghost")).toBeTruthy();
    expect(
      view.container.querySelector('[data-collection-id="c1"]')?.getAttribute("data-dragging"),
    ).not.toBeNull();
    // Live reorder: c2 now comes before c1.
    const cells = Array.from(view.container.querySelectorAll("[data-collection-id]")).map((node) =>
      node.getAttribute("data-collection-id"),
    );
    expect(cells).toEqual(["c2", "c1"]);

    await act(async () => {
      window.dispatchEvent(
        new MouseEvent("pointerup", { bubbles: true, clientX: 200, clientY: 10 }),
      );
    });
    const reorder = view.sent.find((entry) => entry.command === Commands.collectionsReorder);
    expect(reorder?.payload).toEqual({ orderedIDs: ["c2", "c1"] });
    expect(document.querySelector(".astrid-collections__ghost")).toBeNull();
    document.elementFromPoint = original;
    await view.unmount();
  });

  it("tracks the pointer smoothly and reorders by grid slot once the page is laid out", async () => {
    const view = await renderOwn();
    const grid = view.container.querySelector(
      ".astrid-collections__own-grid",
    ) as HTMLElement | null;
    const cell1 = view.container.querySelector('[data-collection-id="c1"]') as HTMLElement | null;
    const cell2 = view.container.querySelector('[data-collection-id="c2"]') as HTMLElement | null;
    expect(grid).toBeTruthy();
    // Lay out a 2-column row: c1 at x 0-200, c2 at x 210-410, both 200x400.
    const rect = (left: number, top: number, width: number, height: number) =>
      ({
        left,
        top,
        width,
        height,
        right: left + width,
        bottom: top + height,
        x: left,
        y: top,
        toJSON: () => ({}),
      }) as DOMRect;
    grid!.getBoundingClientRect = () => rect(0, 0, 410, 400);
    cell1!.getBoundingClientRect = () => rect(0, 0, 200, 400);
    cell2!.getBoundingClientRect = () => rect(210, 0, 200, 400);

    await act(async () => {
      cell1!.dispatchEvent(
        new MouseEvent("pointerdown", { bubbles: true, button: 0, clientX: 50, clientY: 50 }),
      );
    });
    await act(async () => {
      window.dispatchEvent(
        new MouseEvent("pointermove", { bubbles: true, clientX: 120, clientY: 50 }),
      );
    });
    // Still over its own slot: nothing reordered yet.
    expect(
      Array.from(view.container.querySelectorAll("[data-collection-id]")).map((n) =>
        n.getAttribute("data-collection-id"),
      ),
    ).toEqual(["c1", "c2"]);

    await act(async () => {
      window.dispatchEvent(
        new MouseEvent("pointermove", { bubbles: true, clientX: 300, clientY: 50 }),
      );
    });
    // Over the second column: live reorder, no elementFromPoint involved.
    expect(
      Array.from(view.container.querySelectorAll("[data-collection-id]")).map((n) =>
        n.getAttribute("data-collection-id"),
      ),
    ).toEqual(["c2", "c1"]);

    await act(async () => {
      window.dispatchEvent(
        new MouseEvent("pointerup", { bubbles: true, clientX: 300, clientY: 50 }),
      );
    });
    const reorder = view.sent.find((entry) => entry.command === Commands.collectionsReorder);
    expect(reorder?.payload).toEqual({ orderedIDs: ["c2", "c1"] });
    await view.unmount();
  });

  it("reorders with the drag handle's arrow keys", async () => {
    const view = await renderOwn();
    const handle = view.container.querySelector(
      '[data-collection-id="c1"] .astrid-collections__drag',
    ) as HTMLButtonElement | null;
    expect(handle).toBeTruthy();
    // The label uses the app's custom tooltip, not the stock HTML title hint.
    expect(handle?.getAttribute("aria-label")).toBe(
      "Reorder Rainy days with the left and right arrow keys",
    );
    expect(handle?.hasAttribute("title")).toBe(false);
    await act(async () => {
      handle!.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowRight", bubbles: true }));
    });
    const reorder = view.sent.find((entry) => entry.command === Commands.collectionsReorder);
    expect(reorder?.payload).toEqual({ orderedIDs: ["c2", "c1"] });
    await view.unmount();
  });
});
