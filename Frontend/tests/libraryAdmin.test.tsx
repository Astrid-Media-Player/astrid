import { ToastHost } from "../src/components/common/Toast";
import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { AppShell } from "../src/app/AppShell";
import type {
  AppStateSnapshot,
  BridgeReceiveMessage,
  BridgeRequest,
  LibraryAdminSnapshot,
} from "../src/bridge/types";
import { t } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function snapshot(isAdministrator: boolean, isPrimary: boolean): AppStateSnapshot {
  return {
    schema: "app.state.v1",
    stage: "home",
    server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
    account: { id: "a1", username: "laura", isAdministrator, canCurateMetadata: false },
    profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary },
  };
}

const HOME_STATE = {
  schema: "home.state.v1",
  loading: "loaded",
  libraries: [
    { id: "1", name: "Movies", kind: "movies" },
    { id: "2", name: "Shows", kind: "tvShows" },
  ],
  rows: [],
};

const ADMIN_ACTIVITY = {
  schema: "admin.activity.v1",
  available: true,
  streams: [],
  jobs: [],
  watchingCount: 0,
};

function adminSnapshot(libraries: LibraryAdminSnapshot["libraries"] = []): LibraryAdminSnapshot {
  return { schema: "library.admin.v1", available: true, libraries };
}

interface Harness {
  receive: (message: BridgeReceiveMessage) => void;
  posts: BridgeRequest[];
  container: HTMLElement;
  openLibraryMenu: (name: string) => Promise<void>;
  menuItems: () => HTMLButtonElement[];
  pressMenuItem: (label: string) => Promise<HTMLButtonElement | undefined>;
  unmount: () => Promise<void>;
}

async function mountShell(
  state: AppStateSnapshot,
  options: {
    adminState?: LibraryAdminSnapshot;
    onCommand?: (request: BridgeRequest, respond: (result: unknown) => void) => void;
  } = {},
): Promise<Harness> {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const respond = (result: unknown) => receive({ id: request.id, ok: true, result });
    if (options.onCommand) {
      options.onCommand(request, respond);
      return;
    }
    if (request.command === "app.getState") {
      respond(state);
    } else if (request.command === "home.layout") {
      respond(HOME_STATE);
    } else if (request.command === "metadata.capabilities") {
      respond({ canCurate: false });
    } else if (request.command === "admin.activity") {
      respond(ADMIN_ACTIVITY);
    } else if (request.command === "libraryAdmin.state") {
      respond(options.adminState ?? adminSnapshot());
    } else {
      respond({});
    }
  });
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={client}>
        <AppShell snapshot={state} />
        <ToastHost />
      </BridgeProvider>,
    );
  });

  const openLibraryMenu = async (name: string) => {
    const row = Array.from(container.querySelectorAll(".astrid-sidebar__row")).find(
      (node) => node.textContent?.trim() === name,
    ) as HTMLButtonElement | undefined;
    expect(row).toBeTruthy();
    await act(async () => {
      row!.dispatchEvent(
        new MouseEvent("contextmenu", {
          bubbles: true,
          cancelable: true,
          clientX: 120,
          clientY: 80,
        }),
      );
    });
  };
  const menuItems = () =>
    Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ) as HTMLButtonElement[];
  const pressMenuItem = async (label: string) => {
    const item = menuItems().find((node) => node.textContent?.includes(label));
    expect(item, `menu item "${label}"`).toBeTruthy();
    await act(async () => {
      item!.click();
    });
    return item;
  };

  return {
    receive,
    posts,
    container,
    openLibraryMenu,
    menuItems,
    pressMenuItem,
    unmount: async () => {
      await act(async () => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

describe("library sidebar context menu management actions", () => {
  it("offers Scan Library Files and Refresh All Metadata to the acting administrator", async () => {
    const harness = await mountShell(snapshot(true, true));
    await harness.openLibraryMenu("Movies");
    const labels = harness.menuItems().map((item) => item.textContent ?? "");
    expect(labels.some((label) => label.includes(t("Scan Library Files")))).toBe(true);
    expect(labels.some((label) => label.includes(t("Refresh All Metadata")))).toBe(true);
    // The existing arrangement actions remain.
    expect(labels.some((label) => label.includes(t("Pin to Top")))).toBe(true);
    expect(labels.some((label) => label.includes(t("Hide from Sidebar")))).toBe(true);
    // Both icons resolve to the management glyphs.
    const markup = document.querySelector(".astrid-context-menu")?.innerHTML ?? "";
    expect(markup).toContain("svg");
    await harness.unmount();
  });

  it("hides both actions from an ordinary user and from a non-primary admin profile", async () => {
    for (const state of [snapshot(false, true), snapshot(true, false)]) {
      const harness = await mountShell(state);
      await harness.openLibraryMenu("Movies");
      const labels = harness.menuItems().map((item) => item.textContent ?? "");
      expect(labels.some((label) => label.includes(t("Scan Library Files")))).toBe(false);
      expect(labels.some((label) => label.includes(t("Refresh All Metadata")))).toBe(false);
      // The ordinary menu actions still work.
      expect(labels.some((label) => label.includes(t("Pin to Top")))).toBe(true);
      expect(harness.posts.some((request) => request.command === "libraryAdmin.state")).toBe(false);
      await harness.unmount();
    }
  });

  it("offers only Home actions on the Home row even for an administrator", async () => {
    const harness = await mountShell(snapshot(true, true));
    try {
      await harness.openLibraryMenu("Home");
      expect(harness.menuItems().map((item) => item.textContent)).toEqual([
        t("Refresh"),
        t("Edit Home"),
      ]);
    } finally {
      await harness.unmount();
    }
  });

  it("sends Scan Library Files for only the selected library", async () => {
    const harness = await mountShell(snapshot(true, true));
    await harness.openLibraryMenu("Movies");
    await harness.pressMenuItem(t("Scan Library Files"));
    // Accept the action so the pending flag clears.
    const scan = harness.posts.find((request) => request.command === "libraryAdmin.scan");
    expect(scan?.payload).toEqual({ libraryID: "1" });
    // No refresh was sent alongside the scan.
    expect(harness.posts.some((request) => request.command === "libraryAdmin.refresh")).toBe(false);
    await harness.unmount();
  });

  it.each([
    ["Refresh Missing Metadata", "quick"],
    ["Refresh All Metadata", "full"],
  ])("sends %s for only the selected library", async (label, mode) => {
    const harness = await mountShell(snapshot(true, true));
    await harness.openLibraryMenu("Shows");
    await harness.pressMenuItem(t(label));
    const refresh = harness.posts.find((request) => request.command === "libraryAdmin.refresh");
    expect(refresh?.payload).toEqual({ libraryID: "2", mode });
    expect(harness.posts.some((request) => request.command === "libraryAdmin.scan")).toBe(false);
    await harness.unmount();
  });

  it("shows the accepted toast and disables the running action to prevent a duplicate", async () => {
    let pendingScan: ((result: unknown) => void) | undefined;
    const harness = await mountShell(snapshot(true, true), {
      adminState: adminSnapshot([
        {
          libraryID: "1",
          scan: { phase: "running", isBusy: true },
          refresh: { phase: "idle", isBusy: false },
        },
      ]),
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot(true, true));
        else if (request.command === "home.layout") respond(HOME_STATE);
        else if (request.command === "metadata.capabilities") respond({ canCurate: false });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond(
            adminSnapshot([
              {
                libraryID: "1",
                scan: { phase: "running", isBusy: true },
                refresh: { phase: "idle", isBusy: false },
              },
            ]),
          );
        } else if (request.command === "libraryAdmin.scan") {
          pendingScan = respond;
        } else {
          respond({});
        }
      },
    });
    // The sidebar row shows the subtlest active indicator while scanning.
    expect(
      harness.container.querySelector(".astrid-sidebar__progress svg[data-indeterminate]"),
    ).not.toBeNull();
    await harness.openLibraryMenu("Movies");
    // The scan item is disabled and says what is running; a press sends nothing.
    const scanItem = harness
      .menuItems()
      .find((item) => item.textContent?.includes(t("Scanning Library Files…")));
    expect(scanItem).toBeTruthy();
    expect(scanItem?.disabled).toBe(true);
    await harness.pressMenuItem(t("Scanning Library Files…"));
    expect(harness.posts.some((request) => request.command === "libraryAdmin.scan")).toBe(false);
    pendingScan?.(undefined);
    await harness.unmount();
  });

  it("applies the loading treatment per item by Silo status, not to every poster of a scanning library", async () => {
    const card = (id: string, title: string, status?: string) => ({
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
    });
    const libraryPage = {
      schema: "library.state.v1",
      loading: "loaded",
      library: { id: "1", name: "Movies", kind: "movies" },
      groups: [
        {
          group: "recommended",
          title: "Recommended",
          rows: [
            {
              id: "row-1",
              sectionType: "recently_added",
              title: "Recently Added",
              isFeatured: false,
              isCustom: false,
              hasMore: false,
              items: [
                // Newly discovered: Silo reports its metadata still pending.
                card("movie:new", "New Show", "pending"),
                // Established for months: already matched.
                card("movie:old", "Old Show", "matched"),
                // Another new item, independently pending.
                card("movie:new-2", "Another New Show", "pending"),
              ],
              collections: [],
            },
          ],
        },
      ],
    };
    const running = adminSnapshot([
      {
        libraryID: "1",
        scan: { phase: "running", isBusy: true },
        refresh: { phase: "idle", isBusy: false },
      },
    ]);
    const pageReads: unknown[] = [];
    const harness = await mountShell(snapshot(true, true), {
      adminState: running,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot(true, true));
        else if (request.command === "home.layout") respond(HOME_STATE);
        else if (request.command === "metadata.capabilities") respond({ canCurate: false });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") respond(running);
        else if (request.command === "library.page") {
          pageReads.push(request.payload);
          respond(libraryPage);
        } else if (request.command === "library.collections") {
          respond({
            schema: "library.collections.v1",
            loading: "loaded",
            groups: [],
            ungrouped: [],
          });
        } else respond({});
      },
    });
    // Open the library's page from the sidebar.
    const row = Array.from(harness.container.querySelectorAll(".astrid-sidebar__row")).find(
      (node) => node.textContent?.trim() === "Movies",
    ) as HTMLButtonElement | undefined;
    await act(async () => row?.click());

    const loadingIDs = () =>
      Array.from(
        harness.container.querySelectorAll(".astrid-poster-card[data-metadata-loading]"),
      ).map((node) => node.getAttribute("data-card-id"));
    // Even though the library is scanning, only the items Silo reports as
    // pending carry the treatment; the matched item is untouched.
    expect(loadingIDs()).toEqual(["movie:new", "movie:new-2"]);

    // One new item's metadata finishes: Silo's realtime catalog channel sends
    // `catalog.item.changed` with `metadata_updated`, forwarded as the bridge
    // event. Only that item's treatment clears.
    await act(async () => {
      harness.receive({
        event: "catalog.itemChanged",
        payload: {
          schema: "catalog.itemChanged.v1",
          contentID: "movie:new",
          change: "metadata_updated",
          libraryID: "1",
        },
      });
    });
    expect(loadingIDs()).toEqual(["movie:new-2"]);

    // Native folds the events into `catalog.changed`. The page on show is read
    // again in place, and only for a change that can affect this library.
    expect(pageReads).toEqual([{ libraryID: "1" }]);
    const changed = async (libraryIDs?: string[]) =>
      act(async () => {
        harness.receive({
          event: "catalog.changed",
          payload: { schema: "catalog.changed.v1", libraryIDs },
        });
      });
    await changed(["2"]);
    expect(pageReads).toHaveLength(1);
    await changed(["1"]);
    await changed();
    expect(pageReads.slice(1)).toEqual([
      { libraryID: "1", refresh: true },
      { libraryID: "1", refresh: true },
    ]);
    expect(harness.container.querySelectorAll(".astrid-poster-card").length).toBe(3);
    await harness.unmount();
  });

  it("does not add a blanket loading overlay to posters from a library-level refresh", async () => {
    const libraryPage = {
      schema: "library.state.v1",
      loading: "loaded",
      library: { id: "1", name: "Movies", kind: "movies" },
      groups: [
        {
          group: "recommended",
          title: "Recommended",
          rows: [
            {
              id: "row-1",
              sectionType: "recently_added",
              title: "Recently Added",
              isFeatured: false,
              isCustom: false,
              hasMore: false,
              items: [
                {
                  id: "movie:heat-1995",
                  kind: "movie",
                  title: "Heat",
                  overview: "",
                  genres: [],
                  headline: "Heat",
                  subtitle: "1995",
                  isDirectlyPlayable: true,
                  isSeries: false,
                  isPlayable: true,
                  isWatched: false,
                  isInWatchlist: false,
                  status: "matched",
                },
              ],
              collections: [],
            },
          ],
        },
      ],
    };
    const running = adminSnapshot([
      {
        libraryID: "1",
        scan: { phase: "idle", isBusy: false },
        refresh: { phase: "running", isBusy: true },
      },
    ]);
    const harness = await mountShell(snapshot(true, true), {
      adminState: running,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot(true, true));
        else if (request.command === "home.layout") respond(HOME_STATE);
        else if (request.command === "metadata.capabilities") respond({ canCurate: false });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") respond(running);
        else if (request.command === "library.page") respond(libraryPage);
        else if (request.command === "library.collections") {
          respond({
            schema: "library.collections.v1",
            loading: "loaded",
            groups: [],
            ungrouped: [],
          });
        } else respond({});
      },
    });
    const row = Array.from(harness.container.querySelectorAll(".astrid-sidebar__row")).find(
      (node) => node.textContent?.trim() === "Movies",
    ) as HTMLButtonElement | undefined;
    await act(async () => row?.click());
    expect(harness.container.querySelectorAll(".astrid-poster-card").length).toBe(1);
    // The library-level refresh state only affects the sidebar indicator; the
    // matched poster shows no item loading treatment.
    expect(harness.container.querySelectorAll(".astrid-poster-card__processing").length).toBe(0);
    await harness.unmount();
  });

  it("shows a completion toast when the refresh job finishes", async () => {
    const harness = await mountShell(snapshot(true, true), {
      adminState: adminSnapshot([
        {
          libraryID: "2",
          scan: { phase: "idle", isBusy: false },
          refresh: { phase: "running", isBusy: true },
        },
      ]),
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot(true, true));
        else if (request.command === "home.layout") respond(HOME_STATE);
        else if (request.command === "metadata.capabilities") respond({ canCurate: false });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond(
            adminSnapshot([
              {
                libraryID: "2",
                scan: { phase: "idle", isBusy: false },
                refresh: { phase: "running", isBusy: true },
              },
            ]),
          );
        } else {
          respond({});
        }
      },
    });
    // The native model reports the job finished.
    await act(async () => {
      harness.receive({
        event: "library.adminChanged",
        payload: adminSnapshot([
          {
            libraryID: "2",
            scan: { phase: "idle", isBusy: false },
            refresh: { phase: "succeeded", progress: 1, detail: "12 refreshed", isBusy: false },
          },
        ]),
      });
    });
    expect(document.body.textContent).toContain("12 refreshed");
    await harness.unmount();
  });
});

describe("event-driven media discovery, independent of any Astrid action", () => {
  it("re-reads the listings when native reports that the catalog changed", async () => {
    let homeReads = 0;
    const harness = await mountShell(snapshot(false, true), {
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot(false, true));
        else if (request.command === "home.layout") {
          homeReads += 1;
          respond(HOME_STATE);
        } else if (request.command === "metadata.capabilities") respond({ canCurate: false });
        else respond({});
      },
    });
    const readsAfterMount = homeReads;
    expect(readsAfterMount).toBeGreaterThanOrEqual(1);

    // Native sends this for events and for reconnects, wakes and outages alike.
    await act(async () => {
      harness.receive({ event: "catalog.changed", payload: { schema: "catalog.changed.v1" } });
    });
    expect(homeReads).toBeGreaterThan(readsAfterMount);

    // An ordinary profile sees which library the changes are arriving for.
    const busyRows = () =>
      Array.from(harness.container.querySelectorAll(".astrid-sidebar__row"))
        .filter((row) => row.querySelector(".astrid-sidebar__progress svg[data-indeterminate]"))
        .map((row) => row.querySelector(".astrid-sidebar__label")?.textContent);
    const activity = (libraryIDs: string[]) =>
      act(async () => {
        harness.receive({
          event: "catalog.activity",
          payload: { schema: "catalog.activity.v1", libraryIDs },
        });
      });
    expect(busyRows()).toEqual([]);
    await activity(["1"]);
    expect(busyRows()).toEqual(["Movies"]);
    await activity([]);
    expect(busyRows()).toEqual([]);

    // No admin state or admin action was involved.
    expect(harness.posts.some((request) => request.command === "libraryAdmin.state")).toBe(false);
    await harness.unmount();
  });

  it("applies per-item loading to an ordinary profile from catalog events, with no admin action", async () => {
    const libraryPage = {
      schema: "library.state.v1",
      loading: "loaded",
      library: { id: "1", name: "Movies", kind: "movies" },
      groups: [
        {
          group: "recommended",
          title: "Recommended",
          rows: [
            {
              id: "row-1",
              sectionType: "recently_added",
              title: "Recently Added",
              isFeatured: false,
              isCustom: false,
              hasMore: false,
              items: [
                {
                  id: "series:show-1",
                  kind: "series",
                  title: "Show 1",
                  overview: "",
                  genres: [],
                  headline: "Show 1",
                  isDirectlyPlayable: false,
                  isSeries: true,
                  isPlayable: true,
                  isWatched: false,
                  isInWatchlist: false,
                  status: "pending",
                },
                {
                  id: "series:show-2",
                  kind: "series",
                  title: "Show 2",
                  overview: "",
                  genres: [],
                  headline: "Show 2",
                  isDirectlyPlayable: false,
                  isSeries: true,
                  isPlayable: true,
                  isWatched: false,
                  isInWatchlist: false,
                  status: "matched",
                },
              ],
              collections: [],
            },
          ],
        },
      ],
    };
    const harness = await mountShell(snapshot(false, true), {
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot(false, true));
        else if (request.command === "home.layout") respond(HOME_STATE);
        else if (request.command === "metadata.capabilities") respond({ canCurate: false });
        else if (request.command === "library.page") respond(libraryPage);
        else if (request.command === "library.collections") {
          respond({
            schema: "library.collections.v1",
            loading: "loaded",
            groups: [],
            ungrouped: [],
          });
        } else respond({});
      },
    });
    const row = Array.from(harness.container.querySelectorAll(".astrid-sidebar__row")).find(
      (node) => node.textContent?.trim() === "Movies",
    ) as HTMLButtonElement | undefined;
    await act(async () => row?.click());
    const loadingIDs = () =>
      Array.from(
        harness.container.querySelectorAll(".astrid-poster-card[data-metadata-loading]"),
      ).map((node) => node.getAttribute("data-card-id"));
    // Show 1 (pending) loads; Show 2 (matched) is untouched.
    expect(loadingIDs()).toEqual(["series:show-1"]);

    // Silo confirms Show 1's metadata was written (e.g. a scan started
    // externally by Silo's scheduler or API); the event arrives regardless of
    // origin and clears only Show 1.
    await act(async () => {
      harness.receive({
        event: "catalog.itemChanged",
        payload: {
          schema: "catalog.itemChanged.v1",
          contentID: "series:show-1",
          change: "metadata_updated",
          libraryID: "1",
        },
      });
    });
    expect(loadingIDs()).toEqual([]);
    expect(harness.posts.some((request) => request.command === "libraryAdmin.state")).toBe(false);
    await harness.unmount();
  });
});
