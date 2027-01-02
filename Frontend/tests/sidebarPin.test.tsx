import { ToastHost } from "../src/components/common/Toast";
import { beforeEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { AppShell } from "../src/app/AppShell";
import { Commands, Events } from "../src/bridge/types";
import type { AppStateSnapshot, BridgeError, BridgeRequest, HomeState } from "../src/bridge/types";
import { readSidebarLayout, writeSidebarLayout } from "../src/utils/sidebarLayout";
import { Sidebar } from "../src/components/layout/Sidebar";
import { t } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const SCOPE = { server: "srv-1", account: "a1", profile: "p1" };

function snapshot(): AppStateSnapshot {
  return {
    schema: "app.state.v1",
    stage: "home",
    server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
    account: { id: "a1", username: "laura", isAdministrator: false, canCurateMetadata: false },
    profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
  };
}

function homeState(overrides: Partial<HomeState> = {}): HomeState {
  return {
    schema: "home.state.v1",
    loading: "loaded",
    accountName: "laura",
    libraries: [
      { id: "1", name: "Movies", kind: "movies" },
      { id: "2", name: "Shows", kind: "tvShows" },
    ],
    rows: [],
    ...overrides,
  } as HomeState;
}

interface Harness {
  container: HTMLElement;
  posts: BridgeRequest[];
  unmount: () => Promise<void>;
}

/**
 * Mounts the real app shell over a bridge stub. `home` decides when the
 * `home.layout` request answers: pass `hold` to keep it in flight (the app's
 * real loading window), or an overrides object to script the answer.
 */
async function mountShell(
  options: {
    holdHome?: boolean;
    home?: Partial<HomeState> | (() => unknown);
    onCommand?: (
      request: BridgeRequest,
      respond: (result: unknown) => void,
      reject: (error: BridgeError) => void,
    ) => boolean;
  } = {},
): Promise<
  Harness & {
    resolveHome: (result?: unknown) => void;
    emit: (event: string, payload: unknown) => Promise<void>;
  }
> {
  const state = snapshot();
  const posts: BridgeRequest[] = [];
  let pendingHome: ((result: unknown) => void) | undefined;
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const respond = (result: unknown) => receive({ id: request.id, ok: true, result });
    const reject = (error: BridgeError) => receive({ id: request.id, ok: false, error });
    if (options.onCommand?.(request, respond, reject)) return;
    if (request.command === "app.getState") respond(state);
    else if (request.command === "home.layout") {
      if (options.holdHome) {
        pendingHome = respond;
        return;
      }
      const answer = typeof options.home === "function" ? options.home() : options.home;
      respond(answer ?? homeState());
    } else if (request.command === "metadata.capabilities") respond({ canCurate: false });
    else if (request.command === "admin.activity") {
      respond({
        schema: "admin.activity.v1",
        available: false,
        streams: [],
        jobs: [],
        watchingCount: 0,
      });
    } else if (request.command === "libraryAdmin.state") {
      respond({ schema: "library.admin.v1", available: false, libraries: [] });
    } else respond({});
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
  return {
    container,
    posts,
    emit: (event: string, payload: unknown) => act(async () => receive({ event, payload })),
    resolveHome: (result?: unknown) => pendingHome?.(result ?? homeState()),
    unmount: async () => {
      await act(async () => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

async function openRowMenu(container: HTMLElement, name: string): Promise<void> {
  const row = Array.from(container.querySelectorAll(".astrid-sidebar__row")).find(
    (node) => node.textContent?.trim() === name,
  ) as HTMLButtonElement | undefined;
  expect(row, `sidebar row "${name}"`).toBeTruthy();
  await act(async () => {
    row!.dispatchEvent(
      new MouseEvent("contextmenu", { bubbles: true, cancelable: true, clientX: 120, clientY: 80 }),
    );
  });
}

function menuItem(label: string): HTMLButtonElement | undefined {
  return Array.from(document.querySelectorAll(".astrid-context-menu [role='menuitem']")).find(
    (node) => node.textContent?.includes(label),
  ) as HTMLButtonElement | undefined;
}

async function pressMenu(label: string): Promise<void> {
  const item = menuItem(label);
  expect(item, `menu item "${label}"`).toBeTruthy();
  await act(async () => {
    item!.click();
  });
}

describe("Home sidebar actions", () => {
  beforeEach(() => window.localStorage.clear());

  it.each(["server failure", "bridge rejection"])(
    "offers a refresh retry after %s on another destination",
    async (failure) => {
      let finishRefresh: ((result: unknown) => void) | undefined;
      let rejectRefresh: ((error: BridgeError) => void) | undefined;
      const harness = await mountShell({
        onCommand: (request, respond, reject) => {
          if (request.command === Commands.browseGrid) {
            respond({ items: [], hasMore: false });
            return true;
          }
          const payload = request.payload as { refresh?: boolean } | undefined;
          if (request.command !== Commands.homeLayout || !payload?.refresh) {
            return false;
          }
          finishRefresh = respond;
          rejectRefresh = reject;
          return true;
        },
      });
      const { container, posts } = harness;
      const watchlist = Array.from(
        container.querySelectorAll<HTMLButtonElement>(".astrid-sidebar__row"),
      ).find((row) => row.textContent === "Watchlist")!;
      try {
        await act(async () => watchlist.click());
        await openRowMenu(container, "Home");
        await pressMenu("Refresh");
        const reads = posts.filter((post) => post.command === Commands.homeLayout);
        expect(reads[reads.length - 1]?.payload).toEqual({
          refresh: true,
        });
        await openRowMenu(container, "Home");
        expect(menuItem("Refreshing…")?.getAttribute("aria-disabled")).toBe("true");
        await act(async () => {
          const message = "Try again in a moment.";
          if (failure === "bridge rejection") {
            rejectRefresh?.({ code: "internal_error", message });
          } else {
            finishRefresh?.(
              homeState({
                failure: {
                  kind: "refused",
                  title: "The server couldn't load this",
                  message,
                  canRetry: true,
                },
              }),
            );
          }
        });
        expect(menuItem("Refresh")?.getAttribute("aria-disabled")).toBeNull();
        const notice = container.querySelector(".astrid-main__content .astrid-connection-notice");
        expect(notice?.textContent).toContain("Try again in a moment.");
        expect(container.querySelector(".astrid-sidebar")?.textContent).toContain("Movies");

        const retry = notice?.querySelector("button");
        expect(retry?.textContent).toBe("Try again");
        await act(async () => retry?.click());
        const attempts = posts.filter((post) => post.command === Commands.homeLayout);
        expect(attempts).toHaveLength(reads.length + 1);
        expect(attempts[attempts.length - 1]?.payload).toEqual({ refresh: true });
        await act(async () => finishRefresh?.(homeState()));
        expect(
          container.querySelector(".astrid-main__content .astrid-connection-notice"),
        ).toBeNull();
        expect(watchlist.getAttribute("aria-current")).toBe("page");
      } finally {
        await harness.unmount();
      }
    },
  );

  it("opens the layout editor from Home's menu", async () => {
    const harness = await mountShell({
      onCommand: (request, respond) => {
        if (request.command !== Commands.personalHomeLayout) return false;
        respond({ rows: [], presets: [] });
        return true;
      },
    });
    try {
      await openRowMenu(harness.container, "Home");
      await pressMenu("Edit Home");
      expect(harness.posts.some((post) => post.command === Commands.personalHomeLayout)).toBe(true);
      expect(document.querySelector('[role="dialog"].astrid-home-layout')?.textContent).toContain(
        "Edit Home",
      );
    } finally {
      await harness.unmount();
    }
  });
});

describe("sidebar pin flow", () => {
  beforeEach(() => window.localStorage.clear());

  it("stages inline edits, commits them together and lets Escape discard a reset", async () => {
    const harness = await mountShell();
    const { container } = harness;
    const click = async (label: string) => {
      const button = Array.from(
        container.querySelectorAll<HTMLButtonElement>(".astrid-sidebar button"),
      ).find((node) => (node.getAttribute("aria-label") ?? node.textContent) === label);
      expect(button, label).toBeTruthy();
      await act(async () => button!.click());
    };
    await click("Edit Sidebar");
    await click("Pin Watchlist");
    await click("Hide Movies from sidebar");
    await click("Show Movies in sidebar");
    await click("Hide History from sidebar");
    const shows = container.querySelector('[data-sidebar-row="library:2"] button')!;
    await act(async () => {
      shows.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowUp", bubbles: true }));
    });
    expect(readSidebarLayout(SCOPE)).toEqual({ pinned: [], hidden: [], order: null });
    await click("Done");
    const saved = readSidebarLayout(SCOPE);
    expect(saved.pinned).toEqual(["watchlist"]);
    expect(saved.hidden).toEqual(["history"]);
    expect(saved.order?.slice(0, 2)).toEqual(["library:2", "library:1"]);
    await click("Edit Sidebar");
    await click("Reset");
    expect(container.querySelector('[data-group="hidden"]')).toBeNull();
    await act(async () => {
      container
        .querySelector(".sidebar-editor")!
        .dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    expect(readSidebarLayout(SCOPE)).toEqual(saved);
    expect(container.querySelector('[data-group="pinned"]')?.textContent).toContain("Watchlist");
    await harness.unmount();
  });

  it("pins from the sidebar context menu, saves it, and confirms with a toast", async () => {
    const harness = await mountShell();
    await openRowMenu(harness.container, "Watchlist");
    expect(document.querySelector<HTMLElement>(".astrid-context-menu")?.dataset.surface).toBe(
      "chrome",
    );
    await pressMenu(t("Pin to Top"));
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 20));
    });

    // Saved locally, scoped per server/account/profile.
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["watchlist"]);
    // Drawn in the pinned group (right after Home) and still pinned after a
    // further render tick — the reported "quickly resets" regression.
    const pinnedGroup = harness.container.querySelector('[data-group="pinned"]');
    expect(pinnedGroup?.textContent).toContain("Watchlist");
    expect(harness.container.querySelector(".astrid-sidebar__label")?.textContent).toBe("Home");
    // Toast feedback names the action and the item.
    expect(document.querySelector(".astrid-toast")?.textContent).toContain(
      "“Watchlist” has been pinned to the top of the sidebar.",
    );

    // The menu now offers unpin; using it removes the pin and confirms.
    await openRowMenu(harness.container, "Watchlist");
    await pressMenu(t("Unpin from Top"));
    expect(readSidebarLayout(SCOPE).pinned).toEqual([]);
    expect(document.querySelector(".astrid-toast")?.textContent).toContain(
      "“Watchlist” has been unpinned from the sidebar.",
    );
    await harness.unmount();
  });

  it("keeps a saved library pin while Home is still loading (app launch / profile switch)", async () => {
    // The profile pinned "Movies" (a library) in an earlier session.
    writeSidebarLayout(SCOPE, { pinned: ["library:1"], order: null, hidden: [] });
    const harness = await mountShell({ holdHome: true });
    // Home has not answered yet: the saved arrangement must be untouched.
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["library:1"]);
    // When the libraries arrive, the pin is drawn and kept.
    await act(async () => {
      harness.resolveHome();
      await new Promise((resolve) => setTimeout(resolve, 20));
    });
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["library:1"]);
    const pinnedGroup = harness.container.querySelector('[data-group="pinned"]');
    expect(pinnedGroup?.textContent).toContain("Movies");
    await harness.unmount();
  });

  it("keeps a saved library pin when the library read failed (librariesLoaded: false)", async () => {
    writeSidebarLayout(SCOPE, { pinned: ["library:1"], order: null, hidden: [] });
    const harness = await mountShell({
      home: homeState({ libraries: [], librariesLoaded: false }),
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 20));
    });
    // An unread (empty) library list is not proof the library is gone.
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["library:1"]);
    await harness.unmount();
  });

  it("keeps a saved library pin when Home failed to load", async () => {
    writeSidebarLayout(SCOPE, { pinned: ["library:1"], order: null, hidden: [] });
    const harness = await mountShell({
      home: homeState({
        loading: "failed",
        failure: {
          kind: "unreachable",
          title: "Unable to load",
          message: "Offline",
          canRetry: true,
        },
        libraries: [],
      }),
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 20));
    });
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["library:1"]);
    await harness.unmount();
  });

  it("forgets a library the server no longer offers once the loaded list omits it", async () => {
    writeSidebarLayout(SCOPE, { pinned: ["library:2", "watchlist"], order: null, hidden: [] });
    const harness = await mountShell({
      home: homeState({ libraries: [{ id: "1", name: "Movies", kind: "movies" }] }),
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 20));
    });
    // Shows is really gone from the loaded list: pruned and forgotten.
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["watchlist"]);
    await harness.unmount();
  });

  it("pinning another item while Home is still loading keeps a saved library pin", async () => {
    writeSidebarLayout(SCOPE, { pinned: ["library:1"], order: null, hidden: [] });
    const harness = await mountShell({ holdHome: true });
    await openRowMenu(harness.container, "History");
    await pressMenu(t("Pin to Top"));
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["library:1", "history"]);
    await act(async () => {
      harness.resolveHome();
      await new Promise((resolve) => setTimeout(resolve, 20));
    });
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["library:1", "history"]);
    await harness.unmount();
  });

  it("hides from the sidebar context menu and confirms with a toast", async () => {
    const harness = await mountShell();
    await openRowMenu(harness.container, "History");
    await pressMenu(t("Hide from Sidebar"));
    expect(readSidebarLayout(SCOPE).hidden).toEqual(["history"]);
    expect(document.querySelector(".astrid-toast")?.textContent).toContain(
      "“History” has been hidden from the sidebar.",
    );
    await harness.unmount();
  });

  it("reports when the arrangement could not be saved", async () => {
    const harness = await mountShell();
    const original = Storage.prototype.setItem;
    Storage.prototype.setItem = () => {
      throw new DOMException("quota", "QuotaExceededError");
    };
    try {
      await openRowMenu(harness.container, "Watchlist");
      await pressMenu(t("Pin to Top"));
      await act(async () => {
        await new Promise((resolve) => setTimeout(resolve, 20));
      });
      expect(readSidebarLayout(SCOPE).pinned).toEqual([]);
      expect(document.querySelector(".astrid-toast")?.textContent).toContain(
        "Could not pin “Watchlist”. The sidebar layout could not be saved on this Mac.",
      );
    } finally {
      Storage.prototype.setItem = original;
      await harness.unmount();
    }
  });
});

describe("Sidebar with arranged groups", () => {
  it("shows Favourites beside Watchlist in the inline editor and preserves compact mode", async () => {
    const harness = await mountShell();
    const { container } = harness;
    const press = async (selector: string) => {
      await act(async () => container.querySelector<HTMLButtonElement>(selector)!.click());
    };
    const iconSize = container.querySelector(".astrid-sidebar__row svg")?.getAttribute("width");
    await press('[aria-label="Collapse sidebar"]');
    await press('[aria-label="Edit Sidebar"]');
    const favourite = container.querySelector(
      '[data-sidebar-row="watchlist"] + [data-sidebar-row="favorites"]',
    );
    expect(favourite?.textContent).toContain("Favourites");
    expect(favourite?.getAttribute("data-sidebar-icon")).toBe("heart");
    const reorder = favourite?.querySelector("button.astrid-nav-row");
    expect(reorder?.firstElementChild?.getAttribute("width")).toBe(iconSize);
    expect(reorder?.querySelector(".astrid-sidebar__label + svg")).toBeTruthy();
    await press('[aria-label="Pin Favourites"]');
    await press('.sidebar-editor footer [data-variant="primary"]');
    expect(container.querySelector(".astrid-sidebar")?.hasAttribute("data-compact")).toBe(true);
    expect(readSidebarLayout(SCOPE).pinned).toEqual(["favorites"]);
    await harness.unmount();
  });

  it("goes back from the menu bar only while a page is open, and never behind a dialog", async () => {
    window.localStorage.clear();
    const harness = await mountShell();
    const reported = () =>
      harness.posts.filter((post) => post.command === Commands.macSetCanGoBack).pop()?.payload;
    const back = () => harness.emit(Events.command, { schema: "app.command.v1", command: "back" });
    expect(reported()).toEqual({ canGoBack: false });

    await harness.emit(Events.navigation, { itemID: "movie:heat" });
    expect(reported()).toEqual({ canGoBack: true });
    const cover = document.createElement("div");
    cover.setAttribute("aria-modal", "true");
    document.body.append(cover);
    await back();
    expect(reported()).toEqual({ canGoBack: true });
    cover.remove();
    await back();
    expect(reported()).toEqual({ canGoBack: false });
    await harness.unmount();
  });

  it("offers to undo hiding a sidebar item", async () => {
    window.localStorage.clear();
    const harness = await mountShell();
    const rows = () =>
      [...harness.container.querySelectorAll(".astrid-sidebar__row")].map((row) => row.textContent);
    await openRowMenu(harness.container, "Watchlist");
    await pressMenu("Hide from Sidebar");
    expect(rows()).not.toContain("Watchlist");
    await act(async () =>
      document.querySelector<HTMLButtonElement>(".astrid-toast__action")?.click(),
    );
    expect(rows()).toContain("Watchlist");
    await harness.unmount();
  });

  it("works a right-click menu from the keyboard and hands focus back", async () => {
    window.localStorage.clear();
    const harness = await mountShell();
    const row = [
      ...harness.container.querySelectorAll<HTMLButtonElement>(".astrid-sidebar__row"),
    ].find((node) => node.textContent?.trim() === "Watchlist")!;
    row.focus();
    await openRowMenu(harness.container, "Watchlist");
    const menu = document.querySelector<HTMLElement>(".astrid-context-menu")!;
    expect(document.activeElement).toBe(menu);
    const press = (key: string) =>
      act(async () => {
        document.activeElement!.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true }));
      });
    await press("ArrowDown");
    expect(document.activeElement?.textContent).toBe("Pin to Top");
    await press("ArrowUp");
    expect(document.activeElement?.textContent).toBe("Hide from Sidebar");
    await press("Escape");
    expect(document.querySelector(".astrid-context-menu")).toBeNull();
    expect(document.activeElement).toBe(row);
    await harness.unmount();
  });

  it("opens the account menu with the keyboard and returns to its button on Escape", async () => {
    window.localStorage.clear();
    const harness = await mountShell();
    const button = harness.container.querySelector<HTMLButtonElement>(".astrid-toolbar__account")!;
    expect(button.getAttribute("aria-label")).toContain("account menu");
    await act(async () => button.click());
    const press = (key: string) =>
      act(async () => {
        document.activeElement!.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true }));
      });
    await press("ArrowDown");
    expect(document.activeElement?.getAttribute("role")).toBe("menuitem");
    await press("Escape");
    expect(document.querySelector(".astrid-account-menu")).toBeNull();
    expect(document.activeElement).toBe(button);
    await harness.unmount();
  });

  it("draws the pinned group under Home and the rest below", () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <Sidebar
          home={{ id: "home", title: "Home", icon: "home" }}
          groups={[
            {
              kind: "pinned",
              destinations: [{ id: "watchlist", title: "Watchlist", icon: "watchlist" }],
            },
            {
              kind: "visible",
              destinations: [
                { id: "collections", title: "Collections", icon: "collection" },
                { id: "history", title: "History", icon: "history" },
              ],
            },
          ]}
          onSelect={() => {}}
        />,
      );
    });
    const labels = Array.from(document.querySelectorAll(".astrid-sidebar__label")).map(
      (element) => element.textContent,
    );
    expect(labels).toEqual(["Home", "Watchlist", "Collections", "History"]);
    expect(document.querySelector('[data-group="pinned"]')).not.toBeNull();
    expect(
      document
        .querySelector('[data-group="visible"]')
        ?.classList.contains("astrid-sidebar__secondary"),
    ).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
