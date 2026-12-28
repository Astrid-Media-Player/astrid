import { restrictions } from "./restrictionsFixture";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { describe, expect, it } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  AccountSecurityState,
  AppStateSnapshot,
  BridgeRequest,
  HomeState,
  LibraryCollectionsState,
  PreferencesState,
} from "../src/bridge/types";
import { Commands } from "../src/bridge/types";
import {
  normalizeDefaultLibraryTab,
  resolveDefaultLibraryTab,
  resolveLibraryEntryTab,
  type LibraryTab,
} from "../src/features/library/defaultLibraryTab";
import { LibraryScreen } from "../src/features/home/LibraryScreen";
import { HomeShell } from "../src/features/home/HomeShell";
import { SettingsPanel } from "../src/features/settings";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

describe("default library tab resolution", () => {
  it("keeps Recommended as the default for anyone without a stored choice", () => {
    expect(normalizeDefaultLibraryTab(undefined)).toBe("recommended");
    expect(normalizeDefaultLibraryTab("not-a-tab")).toBe("recommended");
    expect(resolveDefaultLibraryTab(undefined, false)).toBe("recommended");
    expect(resolveDefaultLibraryTab("recommended", true)).toBe("recommended");
  });

  it("offers Collections only when Silo reports collections available", () => {
    expect(resolveDefaultLibraryTab("collections", true)).toBe("collections");
    expect(resolveDefaultLibraryTab("collections", false)).toBe("library");
    expect(resolveDefaultLibraryTab("library", false)).toBe("library");
  });

  it("lets explicit navigation keep its tab, including genre-filtered library links", () => {
    expect(
      resolveLibraryEntryTab({
        explicitTab: "library",
        preference: "collections",
        collectionsAvailable: true,
      }),
    ).toBe("library");
    expect(
      resolveLibraryEntryTab({
        explicitTab: "collections",
        preference: "library",
        collectionsAvailable: true,
      }),
    ).toBe("collections");
    // An explicit Collections destination still falls back if the viewer
    // cannot use Collections.
    expect(
      resolveLibraryEntryTab({
        explicitTab: "collections",
        preference: "library",
        collectionsAvailable: false,
      }),
    ).toBe("library");
  });
});

const capabilities = {
  available: true,
  state: "available",
  canCreate: true,
  loginSharing: true,
  imports: true,
  importSources: [],
  artwork: true,
  itemReorder: true,
  displayFilterFields: ["type", "watched"],
  displayFilterPresets: { watched: ["all"], media: ["all"] },
  collectionDefaultSort: true,
  collectionSortPreferences: true,
  sortPreferenceKinds: [],
  mdblistSearch: false,
  mdblistAccountLists: false,
  mdblistAccountListsConnectable: false,
  syncScheduleEditable: false,
  containsItem: true,
  previewPosters: true,
  posterCollages: false,
  revision: "rev-1",
};

async function renderLibraryTab(tab: LibraryTab) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    let result: unknown;
    if (request.command === "library.page") {
      result = {
        schema: "library.state.v1",
        loading: "loaded",
        library: { id: "lib-movies", name: "Films", kind: "movies" },
        groups: [],
      };
    } else if (request.command === "library.filters") {
      result = { schema: "library.filters.v1", loading: "loaded", genres: [] };
    } else if (request.command === "library.browse") {
      result = {
        schema: "catalog.grid.v1",
        loading: "loaded",
        items: [],
        total: 0,
        totalExact: true,
        hasMore: false,
        isLoadingMore: false,
      };
    } else if (request.command === "library.letters") {
      result = {
        schema: "library.letters.v1",
        loading: "loaded",
        available: true,
        total: 0,
        letters: [],
        runs: [],
      };
    } else if (request.command === "library.collections") {
      result = { schema: "library.collections.v1", loading: "loaded", groups: [], ungrouped: [] };
    } else if (request.command === "collections.capabilities") {
      result = capabilities;
    }
    if (result !== undefined) {
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    }
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <LibraryScreen
          libraryID="lib-movies"
          libraryName="Films"
          libraryKind="movies"
          tab={tab}
          openTitle={() => {}}
          openSection={() => {}}
          playCard={() => {}}
        />
      </BridgeProvider>,
    );
    await Promise.resolve();
  });
  await act(async () => {
    await new Promise((resolve) => setTimeout(resolve, 0));
  });
  const commands = posts.map((post) => post.command);
  const unmount = async () => {
    await act(async () => root.unmount());
    container.remove();
  };
  return { commands, unmount };
}

describe("library page tab loading", () => {
  it("loads only the Library tab's data when Library is the entry tab", async () => {
    const { commands, unmount } = await renderLibraryTab("library");
    expect(commands).toContain(Commands.libraryBrowse);
    expect(commands).not.toContain(Commands.libraryPage);
    expect(commands).not.toContain(Commands.libraryCollections);
    await unmount();
  });

  it("loads only the Collections tab's data when Collections is the entry tab", async () => {
    const { commands, unmount } = await renderLibraryTab("collections");
    expect(commands).toContain(Commands.libraryCollections);
    expect(commands).not.toContain(Commands.libraryPage);
    expect(commands).not.toContain(Commands.libraryBrowse);
    await unmount();
  });

  it("loads the Recommended rows only when Recommended is the entry tab", async () => {
    const { commands, unmount } = await renderLibraryTab("recommended");
    expect(commands).toContain(Commands.libraryPage);
    expect(commands).not.toContain(Commands.libraryBrowse);
    expect(commands).not.toContain(Commands.libraryCollections);
    await unmount();
  });
});

describe("entering a library uses the preference", () => {
  function homeState(): HomeState {
    return {
      schema: "home.state.v1",
      loading: "loaded",
      profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
      accountName: "laura",
      libraries: [{ id: "lib-movies", name: "Films", kind: "movies" }],
      librariesLoaded: true,
      rows: [],
    };
  }

  function libraryCollections(): LibraryCollectionsState {
    return { schema: "library.collections.v1", loading: "loaded", groups: [], ungrouped: [] };
  }

  async function mountHome(snapshot: AppStateSnapshot) {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => {
      posts.push(request);
      let result: unknown;
      switch (request.command) {
        case Commands.homeLayout:
          result = homeState();
          break;
        case "preferences.appearance":
          result = {};
          break;
        case Commands.metadataCapabilities:
          result = {
            schema: "metadata.capabilities.v1",
            canCurate: false,
            offersReset: false,
            offersMatchHints: false,
          };
          break;
        case Commands.getFullScreen:
          result = false;
          break;
        case "library.page":
          result = {
            schema: "library.state.v1",
            loading: "loaded",
            library: { id: "lib-movies", name: "Films", kind: "movies" },
            groups: [],
          };
          break;
        case "library.filters":
          result = { schema: "library.filters.v1", loading: "loaded", genres: [] };
          break;
        case "library.browse":
          result = {
            schema: "catalog.grid.v1",
            loading: "loaded",
            items: [],
            total: 0,
            totalExact: true,
            hasMore: false,
            isLoadingMore: false,
          };
          break;
        case "library.letters":
          result = {
            schema: "library.letters.v1",
            loading: "loaded",
            available: true,
            total: 0,
            letters: [],
            runs: [],
          };
          break;
        case "library.collections":
          result = libraryCollections();
          break;
        case "collections.capabilities":
          result = capabilities;
          break;
        default:
          break;
      }
      if (result !== undefined) {
        queueMicrotask(() => receive({ id: request.id, ok: true, result }));
      }
    });
    const client = new BridgeClient(bridge);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const render = async (next: AppStateSnapshot) => {
      await act(async () => {
        root.render(
          <BridgeProvider bridge={client}>
            <HomeShell snapshot={next} />
          </BridgeProvider>,
        );
        await new Promise((resolve) => setTimeout(resolve, 0));
      });
    };
    await render(snapshot);
    const clickLibrary = async () => {
      const button = Array.from(
        container.querySelectorAll<HTMLButtonElement>(".astrid-sidebar__row"),
      ).find((row) => row.textContent?.includes("Films"));
      expect(button).toBeTruthy();
      await act(async () => {
        button?.click();
        await new Promise((resolve) => setTimeout(resolve, 0));
      });
    };
    return {
      container,
      posts,
      render,
      clickLibrary,
      unmount: async () => {
        await act(async () => root.unmount());
        container.remove();
      },
    };
  }

  function snapshot(overrides: Partial<AppStateSnapshot> = {}): AppStateSnapshot {
    return {
      schema: "app.state.v1",
      stage: "home",
      server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
      account: { id: "a1", username: "laura", isAdministrator: false, canCurateMetadata: false },
      profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
      ...overrides,
    };
  }

  it("opens a library on the stored Collections tab when available", async () => {
    const home = await mountHome(
      snapshot({ defaultLibraryTab: "collections", collectionsAvailable: true }),
    );
    await home.clickLibrary();
    const commands = home.posts.map((post) => post.command);
    expect(commands).toContain("library.collections");
    expect(commands).not.toContain("library.page");
    expect(commands).not.toContain("library.browse");
    await home.unmount();
  });

  it("falls back to Library when Collections is unavailable", async () => {
    const home = await mountHome(
      snapshot({ defaultLibraryTab: "collections", collectionsAvailable: false }),
    );
    await home.clickLibrary();
    const commands = home.posts.map((post) => post.command);
    expect(commands).toContain("library.browse");
    expect(commands).not.toContain("library.page");
    expect(commands).not.toContain("library.collections");
    await home.unmount();
  });

  it("opens Library when that is the stored preference and keeps a manual tab switch", async () => {
    const home = await mountHome(snapshot({ defaultLibraryTab: "library" }));
    await home.clickLibrary();
    expect(home.posts.map((post) => post.command)).toContain("library.browse");
    const recommendedTab = Array.from(
      home.container.querySelectorAll<HTMLButtonElement>('[role="tab"]'),
    ).find((tab) => tab.textContent?.includes("Recommended"));
    await act(async () => {
      recommendedTab?.click();
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    expect(
      home.container.querySelector<HTMLButtonElement>('[role="tab"][aria-selected="true"]')
        ?.textContent,
    ).toContain("Recommended");
    const layoutReads = home.posts.filter((post) => post.command === "home.layout").length;
    // A later snapshot (for example after changing the setting) does not pull
    // the viewer off the tab they are browsing.
    await home.render(snapshot({ defaultLibraryTab: "collections", collectionsAvailable: true }));
    expect(
      home.container.querySelector<HTMLButtonElement>('[role="tab"][aria-selected="true"]')
        ?.textContent,
    ).toContain("Recommended");
    expect(home.posts.filter((post) => post.command === "home.layout")).toHaveLength(layoutReads);
    expect(home.posts.some((post) => post.command === "preferences.set")).toBe(false);
    await home.unmount();
  });
});

function preferences(optionValues: string[], value: string): PreferencesState {
  return {
    schema: "settings.state.v1",
    loading: "loaded",
    accountName: "laura",
    accountEmail: "laura@example.com",
    role: "admin",
    account: {
      id: "a1",
      username: "laura",
      email: "laura@example.com",
      role: "admin",
      permissions: [],
      downloadAllowed: true,
      profileName: "Laura",
      profileID: "p1",
      profileHasPIN: false,
      profileIsChild: false,
    },
    server: {
      baseURL: "http://10.10.0.2:8090",
      serverID: "srv-1",
      version: "1.0.0",
      apiMajor: 2,
    },
    groups: [
      {
        id: "navigation",
        title: "Navigation",
        items: [
          {
            key: "astrid.defaultLibraryTab",
            title: "Default library tab",
            detail: "Choose which tab opens when entering a library.",
            category: "navigation",
            kind: "segmented",
            options: optionValues.map((option) => ({
              value: option,
              label:
                option === "recommended"
                  ? "Recommended"
                  : option === "library"
                    ? "Library"
                    : "Collections",
            })),
            value,
            defaultValue: "recommended",
            isSet: value !== "recommended",
            source: value === "recommended" ? "default" : "client_local",
            writeScope: "client_local",
            isWriting: false,
          },
        ],
      },
    ],
    profile: {
      id: "p1",
      name: "Laura",
      hasPIN: false,
      isChild: false,
      isPrimary: true,
      avatar: "preset:farm-cow",
      avatarSource: "preset",
      restrictions: restrictions(),
    },
    profilePhotoCategories: [],
    profilePhotoUploadEnabled: false,
    farmProfilePhotosSupported: true,
    isUpdatingProfile: false,
    isSyncing: false,
  };
}

function accountSecurity(): AccountSecurityState {
  return {
    password: {
      capability: {
        state: "available",
        allowed: true,
        requiresCurrentPassword: true,
        minimumPasswordLength: 8,
        maximumPasswordBytes: 72,
        signOutOtherSessions: true,
        addPassword: false,
        revision: "rev-1",
      },
      policy: {
        minimumLength: 8,
        maximumBytes: 72,
        requireUppercase: false,
        requireSpecial: false,
      },
    },
    sessions: {
      capabilities: {
        state: "available",
        available: true,
        lastSeen: true,
        revokeOtherSessions: true,
        revision: "rev-1",
      },
      sessions: [],
      currentSession: null,
      hasMore: false,
      nextCursor: null,
    },
    identities: { items: [], canUnlink: false, canLink: true },
    devices: [],
    failures: {},
  };
}

async function openNavigationSettings(optionValues: string[], value: string, offline = false) {
  const posts: { command: string; payload?: unknown }[] = [];
  const state = preferences(optionValues, value);
  if (offline) {
    state.loading = "failed";
    state.failure = {
      kind: "unreachable",
      canRetry: true,
      title: "Offline",
      message: "Unavailable",
    };
  }
  const bridge = new BridgeClient({
    send: (command, payload) => {
      posts.push({ command, payload });
      if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
      return Promise.resolve(state);
    },
    on: () => () => {},
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={bridge}>
        <SettingsPanel onClose={() => {}} serverUnavailable={offline} />
      </BridgeProvider>,
    );
  });
  const nav = Array.from(
    container.querySelectorAll<HTMLButtonElement>(".astrid-settings__nav-item"),
  );
  const navigation = nav.find((item) => item.textContent === "Navigation");
  expect(navigation).toBeTruthy();
  await act(async () => navigation?.click());
  return {
    container,
    posts,
    unmount: async () => {
      await act(async () => root.unmount());
      container.remove();
    },
  };
}

describe("default library tab setting", () => {
  it("renders the existing segmented control and writes the chosen tab", async () => {
    const { container, posts, unmount } = await openNavigationSettings(
      ["recommended", "library", "collections"],
      "recommended",
    );
    const row = container.querySelector('[data-key="astrid.defaultLibraryTab"]');
    expect(row).not.toBeNull();
    expect(row?.textContent).toContain("Default library tab");
    expect(row?.textContent).toContain("Choose which tab opens when entering a library.");
    const buttons = Array.from(
      row!.querySelectorAll<HTMLButtonElement>(".astrid-segmented__option"),
    );
    expect(buttons.map((button) => button.textContent)).toEqual([
      "Recommended",
      "Library",
      "Collections",
    ]);
    expect(buttons.map((button) => button.getAttribute("aria-pressed"))).toEqual([
      "true",
      "false",
      "false",
    ]);
    await act(async () => {
      buttons[1]?.click();
    });
    expect(
      posts.some(
        (entry) =>
          entry.command === Commands.preferencesSet &&
          (entry.payload as { key?: string; value?: unknown })?.key ===
            "astrid.defaultLibraryTab" &&
          (entry.payload as { value?: unknown })?.value === "library",
      ),
    ).toBe(true);
    await unmount();
  });

  it("keeps local navigation available offline without offering unavailable Collections", async () => {
    const { container, posts, unmount } = await openNavigationSettings(
      ["recommended", "library"],
      "library",
      true,
    );
    const row = container.querySelector('[data-key="astrid.defaultLibraryTab"]');
    expect(row?.closest("[inert]")).toBeNull();
    const labels = Array.from(
      row!.querySelectorAll<HTMLButtonElement>(".astrid-segmented__option"),
    ).map((button) => button.textContent);
    expect(labels).toEqual(["Recommended", "Library"]);
    expect(labels).not.toContain("Collections");
    const reset = row?.querySelector<HTMLButtonElement>(
      'button[aria-label="Reset Default library tab on this Mac"]',
    );
    expect(reset).toBeTruthy();
    await act(async () => reset?.click());
    expect(posts).toContainEqual({
      command: Commands.preferencesReset,
      payload: { key: "astrid.defaultLibraryTab" },
    });
    await unmount();
  });
});
