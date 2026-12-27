import { describe, expect, it, afterEach } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { AppShell } from "../src/app/AppShell";
import { Commands, Events } from "../src/bridge/types";
import type {
  AppStateSnapshot,
  BridgeReceiveMessage,
  BridgeRequest,
  CatalogCardPayload,
} from "../src/bridge/types";
import { PosterCard } from "../src/components/media/PosterCard";
import {
  EpisodeRow,
  SeasonCard,
  TitleDetailScreen,
} from "../src/features/detail/TitleDetailScreen";
import type { TitleDetailPayload, TitleDetailState } from "../src/bridge/types";
import { resetItemRefreshStates } from "../src/features/metadata/useItemMetadataRefresh";
import { t } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  resetItemRefreshStates();
  document.body.innerHTML = "";
});

function snapshot(isAdministrator = false, isPrimary = true): AppStateSnapshot {
  return {
    schema: "app.state.v1",
    stage: "home",
    server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
    account: { id: "a1", username: "laura", isAdministrator, canCurateMetadata: false },
    profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary },
  };
}

function card(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "movie:heat",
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
    ...overrides,
  };
}

const HOME_WITH_CARDS = {
  schema: "home.state.v1",
  loading: "loaded",
  libraries: [{ id: "1", name: "Movies", kind: "movies" }],
  rows: [
    {
      id: "row-1",
      sectionType: "recently_added",
      title: "Recently Added",
      isFeatured: false,
      isCustom: false,
      hasMore: false,
      items: [
        card({ id: "movie:heat" }),
        card({ id: "movie:other", title: "Other", headline: "Other" }),
      ],
      collections: [],
    },
  ],
};

const ADMIN_ACTIVITY = {
  schema: "admin.activity.v1",
  available: true,
  streams: [],
  jobs: [],
  watchingCount: 0,
};

interface Harness {
  receive: (message: BridgeReceiveMessage) => void;
  posts: BridgeRequest[];
  container: HTMLElement;
  openCardMenu: (title: string) => Promise<void>;
  menuItems: () => HTMLButtonElement[];
  unmount: () => Promise<void>;
}

async function mountShell(
  state: AppStateSnapshot,
  options: {
    canCurate?: boolean;
    onCommand?: (
      request: BridgeRequest,
      respond: (result: unknown) => void,
      reject: (message: string) => void,
    ) => void;
  } = {},
): Promise<Harness> {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const respond = (result: unknown) => receive({ id: request.id, ok: true, result });
    const reject = (message: string) =>
      receive({ id: request.id, ok: false, error: { code: "internal_error", message } });
    if (options.onCommand) {
      options.onCommand(request, respond, reject);
      return;
    }
    if (request.command === "app.getState") respond(state);
    else if (request.command === "home.layout") respond(HOME_WITH_CARDS);
    else if (request.command === "metadata.capabilities")
      respond({ canCurate: options.canCurate ?? false });
    else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
    else if (request.command === "libraryAdmin.state") {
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
      </BridgeProvider>,
    );
  });

  const openCardMenu = async (title: string) => {
    const cardNode = Array.from(container.querySelectorAll(".astrid-poster-card")).find(
      (node) => node.querySelector(".astrid-poster-card__title")?.textContent === title,
    ) as HTMLElement | undefined;
    expect(cardNode, `card "${title}"`).toBeTruthy();
    await act(async () => {
      cardNode!.querySelector(".astrid-poster-card__open")!.dispatchEvent(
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

  return {
    receive,
    posts,
    container,
    openCardMenu,
    menuItems,
    unmount: async () => {
      await act(async () => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

describe("per-item Refresh Metadata bridge contract", () => {
  it("names the command and event", () => {
    expect(Commands.metadataItemRefresh).toBe("metadata.itemRefresh");
    expect(Events.itemMetadataRefreshChanged).toBe("metadata.itemRefreshChanged");
  });

  it("locks the per-item payload shape", () => {
    const payload: import("../src/bridge/types").ItemMetadataRefreshPayload = {
      schema: "metadata.itemRefreshChanged.v1",
      itemID: "movie:heat",
      outcome: "accepted",
      jobID: "job-7",
      state: { phase: "running", isBusy: true },
    };
    expect(JSON.parse(JSON.stringify(payload))).toEqual({
      schema: "metadata.itemRefreshChanged.v1",
      itemID: "movie:heat",
      outcome: "accepted",
      jobID: "job-7",
      state: { phase: "running", isBusy: true },
    });
  });
});

describe("PosterCard Refresh Metadata menu item", () => {
  it("offers Refresh Metadata alongside Edit Metadata and calls back for that card", async () => {
    let refreshed = 0;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <PosterCard
          card={card()}
          onOpen={() => {}}
          onEditMetadata={() => {}}
          onRefreshMetadata={() => {
            refreshed += 1;
          }}
        />,
      );
    });
    act(() => {
      container.querySelector(".astrid-poster-card__open")?.dispatchEvent(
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
    ).map((el) => el.textContent ?? "");
    expect(labels.some((label) => label.includes(t("Refresh Metadata")))).toBe(true);
    expect(labels.some((label) => label.includes(t("Edit Metadata…")))).toBe(true);
    const item = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((el) => el.textContent?.includes(t("Refresh Metadata"))) as HTMLElement;
    act(() => item.click());
    expect(refreshed).toBe(1);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("omits Refresh Metadata when no callback is offered (the permission guard)", () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    try {
      act(() => {
        root.render(<PosterCard card={card()} onOpen={() => {}} onEditMetadata={() => {}} />);
      });
      const trigger = container.querySelector(".astrid-poster-card__open")!;
      act(() => {
        trigger.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, cancelable: true }));
      });
      const labels = Array.from(
        document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
        (item) => item.textContent,
      );
      expect(labels).toContain(t("Edit Metadata…"));
      expect(labels).not.toContain(t("Refresh Metadata"));
    } finally {
      act(() => root.unmount());
    }
  });
});

describe("Refresh Metadata in the shell (permission guard, single-item, toasts)", () => {
  it("offers Refresh Metadata on a poster card only when the account may curate metadata", async () => {
    const allowed = await mountShell(snapshot(), { canCurate: true });
    await allowed.openCardMenu("Heat");
    expect(
      allowed.menuItems().some((item) => item.textContent?.includes(t("Refresh Metadata"))),
    ).toBe(true);
    await allowed.unmount();

    const denied = await mountShell(snapshot(), { canCurate: false });
    await denied.openCardMenu("Heat");
    expect(
      denied.menuItems().some((item) => item.textContent?.includes(t("Refresh Metadata"))),
    ).toBe(false);
    // Ordinary actions remain.
    expect(
      denied.menuItems().some((item) => item.textContent?.includes(t("Add to Favourites"))),
    ).toBe(true);
    await denied.unmount();
  });

  it("requests a refresh for the clicked item only and never the library-wide route", async () => {
    let pending: ((result: unknown) => void) | undefined;
    const harness = await mountShell(snapshot(), {
      canCurate: true,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot());
        else if (request.command === "home.layout") respond(HOME_WITH_CARDS);
        else if (request.command === "metadata.capabilities") respond({ canCurate: true });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond({ schema: "library.admin.v1", available: false, libraries: [] });
        } else if (request.command === "metadata.itemRefresh") {
          pending = respond;
        } else respond({});
      },
    });
    await harness.openCardMenu("Other");
    const item = harness
      .menuItems()
      .find((node) => node.textContent?.includes(t("Refresh Metadata")));
    expect(item).toBeTruthy();
    await act(async () => item!.click());

    const sent = harness.posts.filter((request) => request.command === "metadata.itemRefresh");
    expect(sent).toHaveLength(1);
    expect(sent[0]?.payload).toEqual({ itemID: "movie:other", mode: "quick" });
    // Neither the library-wide refresh nor any scan was started.
    expect(harness.posts.some((request) => request.command === "libraryAdmin.refresh")).toBe(false);
    expect(harness.posts.some((request) => request.command === "libraryAdmin.scan")).toBe(false);

    // Accepted: the toast says the refresh is running, not that it finished.
    await act(async () => {
      pending?.({
        schema: "metadata.itemRefreshChanged.v1",
        itemID: "movie:other",
        outcome: "accepted",
        jobID: "job-9",
        state: { phase: "running", isBusy: true },
      });
    });
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.textContent).toContain(
      t("Refreshing metadata for “{title}”…", { title: "Other" }),
    );
    expect(toast?.getAttribute("data-tone")).toBe("neutral");
    await harness.unmount();
  });

  it("prevents a duplicate submission while the first is pending and says so while running", async () => {
    let pending: ((result: unknown) => void) | undefined;
    const harness = await mountShell(snapshot(), {
      canCurate: true,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot());
        else if (request.command === "home.layout") respond(HOME_WITH_CARDS);
        else if (request.command === "metadata.capabilities") respond({ canCurate: true });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond({ schema: "library.admin.v1", available: false, libraries: [] });
        } else if (request.command === "metadata.itemRefresh") pending = respond;
        else respond({});
      },
    });
    await harness.openCardMenu("Heat");
    const refreshItem = () =>
      harness
        .menuItems()
        .find(
          (node) =>
            node.textContent?.includes(t("Refresh Metadata")) ||
            node.textContent?.includes(t("Refreshing metadata…")),
        );
    await act(async () => refreshItem()!.click());
    expect(
      harness.posts.filter((request) => request.command === "metadata.itemRefresh"),
    ).toHaveLength(1);

    // Still pending: native answered nothing yet; the menu item says it is
    // refreshing, is disabled, and pressing it sends nothing.
    await harness.openCardMenu("Heat");
    const pendingItem = harness
      .menuItems()
      .find((node) => node.textContent?.includes(t("Refreshing metadata…")));
    expect(pendingItem?.disabled).toBe(true);
    await act(async () => pendingItem?.click());
    expect(
      harness.posts.filter((request) => request.command === "metadata.itemRefresh"),
    ).toHaveLength(1);

    // Accepted: the item reads "Refreshing metadata…" and stays disabled.
    await act(async () => {
      pending?.({
        schema: "metadata.itemRefreshChanged.v1",
        itemID: "movie:heat",
        outcome: "accepted",
        jobID: "job-9",
        state: { phase: "running", isBusy: true },
      });
    });
    await harness.openCardMenu("Heat");
    const running = harness
      .menuItems()
      .find((node) => node.textContent?.includes(t("Refreshing metadata…")));
    expect(running).toBeTruthy();
    expect(running?.disabled).toBe(true);
    await harness.unmount();
  });

  it("shows a success toast only when the monitored job completes, and keeps the item's state in step", async () => {
    const harness = await mountShell(snapshot(), {
      canCurate: true,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot());
        else if (request.command === "home.layout") respond(HOME_WITH_CARDS);
        else if (request.command === "metadata.capabilities") respond({ canCurate: true });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond({ schema: "library.admin.v1", available: false, libraries: [] });
        } else if (request.command === "metadata.itemRefresh") {
          respond({
            schema: "metadata.itemRefreshChanged.v1",
            itemID: "movie:heat",
            outcome: "accepted",
            jobID: "job-9",
            state: { phase: "running", isBusy: true },
          });
        } else respond({});
      },
    });
    await harness.openCardMenu("Heat");
    await act(async () => {
      harness
        .menuItems()
        .find((node) => node.textContent?.includes(t("Refresh Metadata")))!
        .click();
    });
    expect(document.querySelector(".astrid-toast")?.getAttribute("data-tone")).toBe("neutral");

    // The job finishes: native emits the terminal state.
    await act(async () => {
      harness.receive({
        event: "metadata.itemRefreshChanged",
        payload: {
          schema: "metadata.itemRefreshChanged.v1",
          itemID: "movie:heat",
          state: { phase: "succeeded", progress: 1, isBusy: false },
        },
      });
    });
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.textContent).toContain(
      t("Finished refreshing metadata for “{title}”.", { title: "Heat" }),
    );
    expect(toast?.getAttribute("data-tone")).toBe("success");

    // A repeated terminal state is not toasted again (same toast remains —
    // the message is unchanged, and no second toast stacks).
    await act(async () => {
      harness.receive({
        event: "metadata.itemRefreshChanged",
        payload: {
          schema: "metadata.itemRefreshChanged.v1",
          itemID: "movie:heat",
          state: { phase: "succeeded", progress: 1, isBusy: false },
        },
      });
    });
    expect(document.querySelectorAll(".astrid-toast")).toHaveLength(1);

    // The menu is no longer busy.
    await harness.openCardMenu("Heat");
    const item = harness
      .menuItems()
      .find((node) => node.textContent?.includes(t("Refresh Metadata")));
    expect(item).toBeTruthy();
    expect(item?.disabled).toBe(false);
    await harness.unmount();
  });

  it("shows an error toast when the job fails", async () => {
    const harness = await mountShell(snapshot(), {
      canCurate: true,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot());
        else if (request.command === "home.layout") respond(HOME_WITH_CARDS);
        else if (request.command === "metadata.capabilities") respond({ canCurate: true });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond({ schema: "library.admin.v1", available: false, libraries: [] });
        } else if (request.command === "metadata.itemRefresh") {
          respond({
            schema: "metadata.itemRefreshChanged.v1",
            itemID: "movie:heat",
            outcome: "accepted",
            jobID: "job-9",
            state: { phase: "running", isBusy: true },
          });
        } else respond({});
      },
    });
    await harness.openCardMenu("Heat");
    await act(async () => {
      harness
        .menuItems()
        .find((node) => node.textContent?.includes(t("Refresh Metadata")))!
        .click();
    });
    await act(async () => {
      harness.receive({
        event: "metadata.itemRefreshChanged",
        payload: {
          schema: "metadata.itemRefreshChanged.v1",
          itemID: "movie:heat",
          state: { phase: "failed", message: "Provider unavailable", isBusy: false },
        },
      });
    });
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.textContent).toContain(
      t("Couldn't refresh metadata for “{title}”: {message}", {
        title: "Heat",
        message: "Provider unavailable",
      }),
    );
    expect(toast?.getAttribute("data-tone")).toBe("error");
    await harness.unmount();
  });

  it("shows the server's reason when the submission fails", async () => {
    const harness = await mountShell(snapshot(), {
      canCurate: true,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot());
        else if (request.command === "home.layout") respond(HOME_WITH_CARDS);
        else if (request.command === "metadata.capabilities") respond({ canCurate: true });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond({ schema: "library.admin.v1", available: false, libraries: [] });
        } else if (request.command === "metadata.itemRefresh") {
          respond({
            schema: "metadata.itemRefreshChanged.v1",
            itemID: "movie:heat",
            outcome: "failed",
            state: {
              phase: "failed",
              message: "cannot determine scan scope because this item has no indexed files",
              isBusy: false,
            },
          });
        } else respond({});
      },
    });
    await harness.openCardMenu("Heat");
    await act(async () => {
      harness
        .menuItems()
        .find((node) => node.textContent?.includes(t("Refresh Metadata")))!
        .click();
    });
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.getAttribute("data-tone")).toBe("error");
    expect(toast?.textContent).toContain("no indexed files");
    await harness.unmount();
  });

  it("reports an already-running refresh gracefully rather than as an unexpected failure", async () => {
    const harness = await mountShell(snapshot(), {
      canCurate: true,
      onCommand: (request, respond) => {
        if (request.command === "app.getState") respond(snapshot());
        else if (request.command === "home.layout") respond(HOME_WITH_CARDS);
        else if (request.command === "metadata.capabilities") respond({ canCurate: true });
        else if (request.command === "admin.activity") respond(ADMIN_ACTIVITY);
        else if (request.command === "libraryAdmin.state") {
          respond({ schema: "library.admin.v1", available: false, libraries: [] });
        } else if (request.command === "metadata.itemRefresh") {
          respond({
            schema: "metadata.itemRefreshChanged.v1",
            itemID: "movie:heat",
            outcome: "alreadyInProgress",
            state: { phase: "running", isBusy: true },
          });
        } else respond({});
      },
    });
    await harness.openCardMenu("Heat");
    await act(async () => {
      harness
        .menuItems()
        .find((node) => node.textContent?.includes(t("Refresh Metadata")))!
        .click();
    });
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.textContent).toContain(
      t("A metadata refresh of “{title}” is already running.", { title: "Heat" }),
    );
    expect(toast?.getAttribute("data-tone")).toBe("neutral");
    await harness.unmount();
  });
});

describe("Refresh Metadata on title, season and episode menus", () => {
  it("adds Refresh Metadata to the title's options menu when permitted", async () => {
    const detail: TitleDetailPayload = {
      id: "movie:heat-1995",
      kind: "movie",
      title: "Heat",
      overview: "",
      tagline: "",
      genres: [],
      backdropURL: undefined,
      posterURL: undefined,
      runtimeMinutes: 170,
      year: 1995,
      contentRating: "R",
      seasonCount: undefined,
      episodeCount: undefined,
      airDate: "",
      showStatus: "",
      seasonNumber: undefined,
      episodeNumber: undefined,
      seriesID: undefined,
      seriesTitle: "",
      cast: [],
      viewerState: { played: false, isFavorite: false, inWatchlist: false },
      rollup: undefined,
      isSeries: false,
      isEpisode: false,
      hasParentSeries: false,
      isFullyWatched: false,
      isSeriesWatched: false,
      playLabel: "Play",
      playUnavailableReason: undefined,
    };
    const payload: TitleDetailState = {
      schema: "title.state.v1",
      loading: "loaded",
      itemID: "movie:heat-1995",
      detail,
      seasons: [],
      episodesBySeason: {},
      isLoadingSeasons: false,
      isLoadingEpisodes: false,
      isLoadingCast: false,
      similar: [],
      isApplyingAction: false,
    };
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    let refreshed: [string, string] | undefined;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <TitleDetailScreen
            itemID="movie:heat-1995"
            openPerson={() => {}}
            openTitle={() => {}}
            onEditItemMetadata={() => {}}
            onMatchItem={() => {}}
            onRefreshItemMetadata={(itemID, title) => {
              refreshed = [itemID, title];
            }}
          />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ id: posts[0]!.id, ok: true, result: payload });
    });
    const trigger = container.querySelector<HTMLButtonElement>('button[aria-haspopup="menu"]');
    expect(trigger).toBeTruthy();
    await act(async () => trigger!.click());
    const item = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((el) => el.textContent?.includes(t("Refresh Metadata"))) as HTMLElement | undefined;
    expect(item).toBeTruthy();
    await act(async () => item!.click());
    expect(refreshed).toEqual(["movie:heat-1995", "Heat"]);
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });

  it("adds Refresh Metadata to the episode's ellipsis menu when permitted", () => {
    const episode = {
      id: "episode:s01e01",
      seasonNumber: 1,
      episodeNumber: 1,
      title: "Pilot",
      overview: "",
      runtimeMinutes: 45,
      airDate: "2022-02-18",
      seriesTitle: "Severance",
      numbering: "S1 E1",
      runtimeLabel: "45 min",
      isPlayed: false,
      isFavorite: false,
      inWatchlist: false,
    };
    let refreshed: [string, string] | undefined;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <EpisodeRow
          episode={episode}
          onOpen={() => {}}
          onPlay={() => {}}
          onToggleWatched={() => {}}
          onRefreshMetadata={() => {
            refreshed = [
              episode.id,
              episode.numbering ? `${episode.numbering} · ${episode.title}` : episode.title,
            ];
          }}
        />,
      );
    });
    act(() => container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click());
    const item = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((el) => el.textContent?.includes(t("Refresh Metadata"))) as HTMLElement | undefined;
    expect(item).toBeTruthy();
    act(() => item!.click());
    expect(refreshed).toEqual(["episode:s01e01", "S1 E1 · Pilot"]);
    // Reopen the menu without the refresh callback. The regular actions still appear.
    act(() => {
      root.render(
        <EpisodeRow
          episode={episode}
          onOpen={() => {}}
          onPlay={() => {}}
          onToggleWatched={() => {}}
        />,
      );
    });
    act(() => container.querySelector<HTMLButtonElement>(".astrid-episode__more")!.click());
    const labels = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
      (item) => item.textContent,
    );
    expect(labels).toContain(t("Mark episode watched"));
    expect(labels).not.toContain(t("Refresh Metadata"));
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("adds Refresh Metadata to a season's context menu when permitted", () => {
    const season = {
      id: "series:x-S01",
      seasonNumber: 1,
      title: "Season 1",
      episodeCount: 3,
      airDate: "2026-01-01",
      overview: "",
      isSpecials: false,
      isPlayed: false,
      label: "Season 1",
      playLabel: "Play Season 1",
    };
    let refreshed = 0;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <SeasonCard
          season={season}
          selected={false}
          onSelect={() => {}}
          onToggleWatched={() => {}}
          onRefreshMetadata={() => {
            refreshed += 1;
          }}
        />,
      );
    });
    act(() => {
      container
        .querySelector(".astrid-season-card__open")
        ?.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true }));
    });
    const labels = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).map((el) => el.textContent ?? "");
    expect(labels.some((label) => label.includes(t("Refresh Metadata")))).toBe(true);
    const item = Array.from(
      document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
    ).find((el) => el.textContent?.includes(t("Refresh Metadata"))) as HTMLElement;
    act(() => item.click());
    expect(refreshed).toBe(1);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
