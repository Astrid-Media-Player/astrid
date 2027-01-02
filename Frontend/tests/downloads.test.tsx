import { libraryTerms, LibraryTermsProvider, type LibraryTerms } from "../src/libraryTerms";
import { act } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands, Events } from "../src/bridge/types";
import type {
  BridgeRequest,
  DownloadEligibility,
  DownloadQuality,
  DownloadRecord,
  DownloadsCapabilityState,
  DownloadsLibraryState,
  DownloadSubscriptionPayload,
} from "../src/bridge/types";
import {
  DownloadsScreen,
  formatBytes,
  qualityDetail,
  qualityLabel,
  unavailableDetail,
} from "../src/features/downloads";
import { t } from "../src/i18n";
import { Icon } from "../src/components/common/Icon";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const emptyLibrary: DownloadsLibraryState = {
  schema: "downloads.library.v1",
  entries: [],
  subscriptions: [],
  totalBytes: 0,
  profileBytes: 0,
  pendingProgressCount: 0,
  isSyncing: false,
};

function record(overrides: Partial<DownloadRecord> = {}): DownloadRecord {
  return {
    downloadID: "dl-1",
    contentID: "movie:heat",
    title: "Heat",
    kind: "movie",
    quality: "10mbps",
    effectiveQuality: "10mbps",
    deliveryFormat: "transcode",
    serverStatus: "ready",
    phase: "ready",
    fileSize: 1000,
    bytesDownloaded: 1000,
    createdAt: "2026-01-01T00:00:00Z",
    updatedAt: "2026-01-01T00:00:00Z",
    isPlayable: true,
    pendingDelete: false,
    retrying: false,
    ...overrides,
  };
}

function episodeRecord(
  episodeNumber: number,
  overrides: Partial<DownloadRecord> = {},
): DownloadRecord {
  return record({
    downloadID: `dl-ep-${episodeNumber}`,
    contentID: "series:severance",
    seriesID: "series:severance",
    episodeID: `episode:${episodeNumber}`,
    kind: "episode",
    title: `Episode ${episodeNumber}`,
    subtitle: `Severance · S1 E${episodeNumber}`,
    seasonNumber: 1,
    episodeGroupLabel: "Season 1",
    episodeNumber,
    ...overrides,
  });
}

function subscription(
  overrides: Partial<DownloadSubscriptionPayload> = {},
): DownloadSubscriptionPayload {
  return {
    subscriptionID: "sub-1",
    seriesID: "series:1",
    seriesTitle: "Severance",
    mode: "latest_season",
    seasonNumbers: [],
    deleteWatched: false,
    maxStorageBytes: 0,
    quality: "original",
    active: true,
    ...overrides,
  };
}

const flush = async () => {
  await act(async () => {
    await new Promise((resolve) => window.setTimeout(resolve, 0));
  });
};

afterEach(() => {
  window.localStorage.clear();
});

function posterCard(container: ParentNode, title: string): HTMLElement | undefined {
  return Array.from(container.querySelectorAll<HTMLElement>(".astrid-poster-card")).find(
    (card) => card.querySelector(".astrid-poster-card__title")?.textContent === title,
  );
}

async function openPosterMenu(container: ParentNode, title: string): Promise<void> {
  const card = posterCard(container, title);
  expect(card).not.toBeUndefined();
  const trigger = card?.querySelector<HTMLElement>(".astrid-poster-card__open");
  expect(trigger).not.toBeNull();
  await act(async () => {
    document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
  });
  await act(async () => {
    trigger?.dispatchEvent(
      new MouseEvent("contextmenu", {
        bubbles: true,
        cancelable: true,
        clientX: 40,
        clientY: 40,
      }),
    );
  });
}

function menuItem(label: string): HTMLButtonElement | undefined {
  return Array.from(document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]')).find(
    (button) => button.textContent?.trim() === label,
  );
}

async function hoverPlay(container: ParentNode, title: string): Promise<void> {
  const card = posterCard(container, title);
  const play = card?.querySelector<HTMLButtonElement>(".astrid-poster-card__play");
  expect(play).not.toBeNull();
  await act(async () => {
    play?.click();
  });
}

describe("downloads bridge contract", () => {
  it("names the commands and events", () => {
    expect(Commands.downloadsCapability).toBe("downloads.capability");
    expect(Commands.downloadsEligibility).toBe("downloads.eligibility");
    expect(Commands.downloadsLibrary).toBe("downloads.library");
    expect(Commands.downloadsCreate).toBe("downloads.create");
    expect(Commands.downloadsDelete).toBe("downloads.delete");
    expect(Commands.downloadsRetry).toBe("downloads.retry");
    expect(Commands.downloadsPause).toBe("downloads.pause");
    expect(Commands.downloadsResume).toBe("downloads.resume");
    expect(Commands.downloadsPauseAll).toBe("downloads.pauseAll");
    expect(Commands.downloadsResumeAll).toBe("downloads.resumeAll");
    expect(Commands.downloadsPrioritize).toBe("downloads.prioritize");
    expect(Commands.downloadsDeleteAll).toBe("downloads.deleteAll");
    expect(Commands.downloadsPlay).toBe("downloads.play");
    expect(Commands.downloadsReveal).toBe("downloads.reveal");
    expect(Commands.downloadsArtwork).toBe("downloads.artwork");
    expect(Commands.downloadsChooseDirectory).toBe("downloads.chooseDirectory");
    expect(Commands.downloadsSetDirectory).toBe("downloads.setDirectory");
    expect(Commands.downloadsCancelDirectoryChoice).toBe("downloads.cancelDirectoryChoice");
    expect(Commands.downloadsResetDirectory).toBe("downloads.resetDirectory");
    expect(Commands.downloadsRevealDirectory).toBe("downloads.revealDirectory");
    expect(Commands.downloadsSubscriptionCreate).toBe("downloads.subscriptionCreate");
    expect(Commands.downloadsSubscriptionUpdate).toBe("downloads.subscriptionUpdate");
    expect(Commands.downloadsSubscriptionDelete).toBe("downloads.subscriptionDelete");
    expect(Events.downloadsCapabilityChanged).toBe("downloads.capabilityChanged");
    expect(Events.downloadsLibraryChanged).toBe("downloads.libraryChanged");
  });

  it("locks the capability shape the native side sends", () => {
    const state: DownloadsCapabilityState = {
      schema: "downloads.capability.v2",
      availability: "available",
      qualities: [{ preset: "original" }, { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720 }],
      canDownload: true,
      canDownloadSeasons: true,
      canMonitorSeries: false,
    };
    expect(Object.keys(state).sort()).toEqual([
      "availability",
      "canDownload",
      "canDownloadSeasons",
      "canMonitorSeries",
      "qualities",
      "schema",
    ]);
  });

  it("locks the eligibility shape the native side sends", () => {
    const refused: DownloadEligibility = {
      schema: "downloads.eligibility.v1",
      itemID: "series:1",
      episodeID: "episode:1",
      eligible: false,
      reason: "noFile",
      qualities: [],
      acceptsVersion: false,
      canDownload: false,
      canDownloadSeasons: false,
      canMonitorSeries: false,
      monitoringModes: [],
      availableQualities: [],
      qualityChoices: [],
    };
    expect(Object.keys(refused).sort()).toEqual([
      "acceptsVersion",
      "availableQualities",
      "canDownload",
      "canDownloadSeasons",
      "canMonitorSeries",
      "eligible",
      "episodeID",
      "itemID",
      "monitoringModes",
      "qualities",
      "qualityChoices",
      "reason",
      "schema",
    ]);
  });

  it("locks the library shape the native side sends", () => {
    const state: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [record()],
      subscriptions: [subscription()],
      availableDiskBytes: 500000,
      downloadDirectory: "/Users/test/Library/Application Support/Astrid/Downloads",
      downloadDirectoryIsDefault: false,
      storageAvailable: true,
      storageIssue: "Folder unavailable",
      migration: {
        state: "running",
        progress: 0.5,
        copiedBytes: 500,
        totalBytes: 1000,
      },
      error: "Something went wrong",
    };
    expect(Object.keys(state).sort()).toEqual([
      "availableDiskBytes",
      "downloadDirectory",
      "downloadDirectoryIsDefault",
      "entries",
      "error",
      "isSyncing",
      "migration",
      "pendingProgressCount",
      "profileBytes",
      "schema",
      "storageAvailable",
      "storageIssue",
      "subscriptions",
      "totalBytes",
    ]);
    expect(Object.keys(record())).toContain("retrying");
  });
});

describe("downloads formatting", () => {
  it("labels the sidebar destination", () => {
    expect(t("Downloads")).toBe("Downloads");
  });

  it("gives every unavailable reason its own friendly explanation", () => {
    const reasons = [
      "serverDisabled",
      "accountNotAllowed",
      "unsupported",
      "operationUnavailable",
      "mediaNotSupported",
      "noFile",
      "unknown",
      "qualityUnavailable",
    ] as const;
    const details = reasons.map((reason) => unavailableDetail(reason));
    for (const detail of details) {
      expect(detail.length).toBeGreaterThan(20);
      expect(detail.startsWith("downloads.")).toBe(false);
    }
    expect(new Set(details).size).toBe(reasons.length);
    expect(unavailableDetail("serverDisabled")).toBe(
      t(
        "Downloads are turned off on this server. If you'd expect to download, ask your server admin to enable this for you.",
      ),
    );
    expect(unavailableDetail(undefined)).toBe(
      t(
        "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
      ),
    );
  });

  it("uses Netflix-style quality names instead of bitrate jargon", () => {
    expect(qualityLabel({ preset: "original" })).toBe("Best quality");
    expect(qualityLabel({ preset: "20mbps", bitrateKbps: 20000, maxHeight: 2160 })).toBe(
      "4K Ultra HD",
    );
    expect(qualityLabel({ preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 })).toBe("Full HD");
    expect(qualityLabel({ preset: "2mbps", bitrateKbps: 2000, maxHeight: 720 })).toBe("HD");
    expect(qualityLabel({ preset: "1mbps", bitrateKbps: 1000, maxHeight: 480 })).toBe("Data saver");
    expect(qualityLabel({ preset: "10mbps" })).toBe("Full HD");
    const original: DownloadQuality = { preset: "original" };
    const full: DownloadQuality = { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 };
    const smaller: DownloadQuality = { preset: "5mbps", bitrateKbps: 5000, maxHeight: 1080 };
    const qualities = [original, full, smaller];
    expect(qualityDetail(original, qualities, 7200)).toBe("Original file · largest download");
    expect(qualityDetail(full, qualities, 7200)).toContain("1080p");
    expect(qualityDetail(full, qualities, 7200)).toContain("GB");
    expect(qualityDetail(full, qualities, 7200)).not.toContain("Mbps");
    expect(qualityDetail(full, qualities)).toContain("Better picture");
    expect(qualityDetail(smaller, qualities)).toContain("Smaller file");
  });

  it("draws the downloads icon from the shared Phosphor map", () => {
    const markup = renderToStaticMarkup(<Icon name="download" />);
    expect(markup).toContain("<svg");
  });
});

describe("DownloadsScreen", () => {
  const disabledState: DownloadsCapabilityState = {
    schema: "downloads.capability.v2",
    availability: "disabled",
    reason: "serverDisabled",
    qualities: [],
    canDownload: false,
    canDownloadSeasons: false,
    canMonitorSeries: false,
  };
  const availableState: DownloadsCapabilityState = {
    ...disabledState,
    availability: "available",
    reason: undefined,
    qualities: [
      { preset: "original" },
      { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 },
      { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720 },
    ],
    canDownload: true,
    canDownloadSeasons: true,
  };

  async function renderWith(
    capability: DownloadsCapabilityState,
    libraryState: DownloadsLibraryState = emptyLibrary,
    overrides: Record<string, (payload: unknown) => unknown> = {},
    terminology?: LibraryTerms,
    onOpenSettings?: () => void,
  ) {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const commands: { command: string; payload: unknown }[] = [];
    const { receive, bridge } = createShim((request) => {
      commands.push({ command: request.command, payload: request.payload });
      const override = overrides[request.command];
      if (override) {
        const custom = override(request.payload);
        queueMicrotask(() =>
          receive(
            custom instanceof Error
              ? {
                  id: request.id,
                  ok: false,
                  error: { code: "internal_error", message: custom.message },
                }
              : { id: request.id, ok: true, result: custom },
          ),
        );
        return;
      }
      let answer: unknown;
      if (request.command === Commands.downloadsCapability) answer = capability;
      else if (request.command === Commands.downloadsLibrary) answer = libraryState;
      else if (request.command === Commands.downloadsArtwork) answer = null;
      else answer = libraryState;
      queueMicrotask(() => receive({ id: request.id, ok: true, result: answer }));
    });
    const client = new BridgeClient(bridge);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <LibraryTermsProvider value={terminology}>
            <DownloadsScreen onOpenSettings={onOpenSettings} />
          </LibraryTermsProvider>
        </BridgeProvider>,
      );
    });
    return {
      container,
      commands,
      announce: async (event: string, payload: unknown) => {
        await act(async () => receive({ event, payload }));
      },
      unmount: async () => {
        await act(async () => root.unmount());
        document.body.innerHTML = "";
      },
    };
  }

  async function renderPending(layout?: "list" | "grid") {
    if (layout) window.localStorage.setItem("astrid.downloads.layout.v1", layout);
    else window.localStorage.removeItem("astrid.downloads.layout.v1");
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const requests: BridgeRequest[] = [];
    const answered = new Set<string>();
    const { receive, bridge } = createShim((request) => {
      requests.push(request);
    });
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <DownloadsScreen />
        </BridgeProvider>,
      );
      await Promise.resolve();
    });
    const findPending = (command: string) => {
      const request = [...requests]
        .reverse()
        .find((candidate) => candidate.command === command && !answered.has(candidate.id));
      expect(request).toBeDefined();
      if (!request) throw new Error(`no pending ${command} request`);
      return request;
    };
    return {
      container,
      requests,
      respond: async (command: string, result: unknown) => {
        const request = findPending(command);
        answered.add(request.id);
        await act(async () => {
          receive({ id: request.id, ok: true, result });
          await Promise.resolve();
        });
      },
      fail: async (command: string, message: string) => {
        const request = findPending(command);
        answered.add(request.id);
        await act(async () => {
          receive({
            id: request.id,
            ok: false,
            error: { code: "internal_error", message },
          });
          await Promise.resolve();
        });
      },
      unmount: async () => {
        await act(async () => root.unmount());
        document.body.innerHTML = "";
      },
    };
  }

  it("shows the friendly message when the server has downloads switched off", async () => {
    const { container, unmount } = await renderWith(disabledState);
    expect(container.textContent).toContain("Downloads");
    expect(container.textContent).toContain(t("Downloads aren't available right now"));
    expect(container.textContent).toContain(unavailableDetail("serverDisabled"));
    expect(container.textContent).not.toContain("Try again");
    await unmount();
  });

  it("shows a minimal empty state without quality lists or folder details", async () => {
    const { container, unmount } = await renderWith(availableState);
    expect(container.querySelector(".astrid-downloads__empty .astrid-state")).not.toBeNull();
    expect(container.querySelector(".astrid-downloads__empty-icon")).toBeNull();
    expect(container.querySelector(".astrid-state__title")?.textContent).toBe(
      t("No downloads yet"),
    );
    expect(container.textContent).toContain(t("No downloads yet"));
    expect(container.textContent).toContain(
      t("Open any movie or episode and choose Download to watch it offline."),
    );
    expect(container.querySelector(".astrid-downloads__item")).toBeNull();
    expect(container.textContent).not.toContain("Downloads/Astrid");
    expect(container.textContent).not.toContain(t("Available disk space"));
    await unmount();
  });

  it("shows and cancels a pending registration in an otherwise empty library", async () => {
    const { container, commands, unmount } = await renderWith(
      availableState,
      {
        ...emptyLibrary,
        pendingRegistrations: [
          {
            id: "registration:heat",
            title: "Heat",
            message: "Your account has reached its download limit. Astrid will try again.",
          },
        ],
      },
      { [Commands.downloadsDelete]: () => emptyLibrary },
    );
    expect(container.textContent).not.toContain(t("No downloads yet"));
    expect(container.textContent).toContain(t("Waiting for the server"));
    expect(container.textContent).toContain("Your account has reached its download limit.");
    const cancel = container.querySelector<HTMLButtonElement>(
      `button[aria-label="${t("Cancel request for {title}", { title: "Heat" })}"]`,
    );
    expect(cancel).not.toBeNull();
    await act(async () => cancel?.click());
    expect(commands).toContainEqual({
      command: Commands.downloadsDelete,
      payload: { downloadID: "registration:heat" },
    });
    expect(container.textContent).toContain(t("No downloads yet"));
    await unmount();
  });

  it("describes why a transfer is waiting and preserves the displayed byte count", async () => {
    const { container, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [
        record({
          phase: "waiting",
          isPlayable: false,
          bytesDownloaded: 250,
          errorMessage: "Your account has reached its download limit.",
        }),
      ],
    });
    expect(container.textContent).toContain("Your account has reached its download limit.");
    expect(container.textContent).toContain("250 B / 1000 B");
    expect(container.textContent).not.toContain(t("Download next"));
    expect(container.textContent).toContain(t("Cancel"));
    await unmount();
  });

  it("shows a list skeleton until initial reads complete without flashing the empty state", async () => {
    const pending = await renderPending();
    const skeleton = pending.container.querySelector(".astrid-downloads__skeleton");
    expect(skeleton).not.toBeNull();
    expect(skeleton?.getAttribute("role")).toBe("status");
    expect(skeleton?.getAttribute("aria-busy")).toBe("true");
    expect(skeleton?.getAttribute("aria-label")).toBe(t("Loading downloads…"));
    expect(skeleton?.getAttribute("data-layout")).toBe("list");
    expect(pending.container.querySelectorAll(".astrid-download-card--skeleton")).toHaveLength(3);
    expect(pending.container.querySelectorAll(".astrid-skeleton").length).toBeGreaterThan(6);
    expect(pending.container.querySelector(".astrid-downloads__empty")).toBeNull();
    expect(pending.container.textContent).not.toContain(t("No downloads yet"));
    expect(pending.container.textContent).not.toContain(t("Downloads aren't available right now"));

    await pending.respond(Commands.downloadsLibrary, {
      ...emptyLibrary,
      entries: [],
    });
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).not.toBeNull();
    expect(pending.container.textContent).not.toContain(t("No downloads yet"));
    await pending.respond(Commands.downloadsCapability, availableState);
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).toBeNull();
    expect(pending.container.textContent).toContain(t("No downloads yet"));
    expect(pending.container.querySelector(".astrid-downloads__empty")).not.toBeNull();
    await pending.unmount();
  });

  it("matches the grid skeleton to the selected layout and transitions to loaded cards", async () => {
    const pending = await renderPending("grid");
    const skeleton = pending.container.querySelector(".astrid-downloads__skeleton");
    expect(skeleton?.getAttribute("data-layout")).toBe("grid");
    expect(
      pending.container.querySelector(
        ".astrid-downloads__skeleton .astrid-grid.astrid-download-cards[data-layout='grid']",
      ),
    ).not.toBeNull();
    expect(pending.container.querySelectorAll(".astrid-download-card--skeleton")).toHaveLength(6);
    expect(pending.container.textContent).not.toContain(t("No downloads yet"));

    await pending.respond(Commands.downloadsLibrary, {
      ...emptyLibrary,
      entries: [record({ downloadID: "movie", title: "Heat" })],
      profileBytes: 1000,
    });
    await pending.respond(Commands.downloadsCapability, availableState);
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).toBeNull();
    const loaded = pending.container.querySelector(
      ".astrid-download-cards[data-layout='grid'] .astrid-poster-card",
    );
    expect(loaded).not.toBeNull();
    expect(loaded?.querySelector(".astrid-poster-card__title")?.textContent).toBe("Heat");
    expect(loaded?.querySelector(".astrid-visually-hidden")?.textContent).toContain(
      "Available to play offline",
    );
    expect(
      pending.container
        .querySelector<HTMLButtonElement>('button[aria-label="Grid view"]')
        ?.getAttribute("aria-pressed"),
    ).toBe("true");
    await pending.unmount();
  });

  it("shows a retryable error when the download library read fails", async () => {
    const pending = await renderPending();
    await pending.fail(Commands.downloadsLibrary, "The local download library could not be read.");
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).toBeNull();
    expect(pending.container.querySelector(".astrid-downloads__empty")).toBeNull();
    expect(pending.container.textContent).toContain(t("Unable to load downloads"));
    expect(pending.container.textContent).toContain(
      "The local download library could not be read.",
    );
    const retry = Array.from(pending.container.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Try again"),
    );
    expect(retry).not.toBeUndefined();
    await act(async () => {
      retry?.click();
    });
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).not.toBeNull();
    expect(pending.container.textContent).not.toContain(t("Unable to load downloads"));
    await pending.respond(Commands.downloadsLibrary, {
      ...emptyLibrary,
      entries: [record({ downloadID: "movie", title: "Heat" })],
      profileBytes: 1000,
    });
    await pending.respond(Commands.downloadsCapability, availableState);
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).toBeNull();
    expect(pending.container.textContent).toContain("Heat");
    await pending.unmount();
  });

  it("shows a retryable error when the capability read fails after loading", async () => {
    const pending = await renderPending();
    await pending.respond(Commands.downloadsLibrary, emptyLibrary);
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).not.toBeNull();
    await pending.fail(Commands.downloadsCapability, "The capability request failed.");
    expect(pending.container.querySelector(".astrid-downloads__skeleton")).toBeNull();
    expect(pending.container.querySelector(".astrid-downloads__empty")).toBeNull();
    expect(pending.container.textContent).toContain(t("Downloads aren't available right now"));
    expect(pending.container.textContent).toContain(t("Try again"));
    await pending.unmount();
  });

  it("does not show a skeleton during routine progress updates or background syncs", async () => {
    const downloading = record({
      downloadID: "dl-active",
      title: "Downloading film",
      phase: "downloading",
      isPlayable: false,
      bytesDownloaded: 200,
      fileSize: 1000,
    });
    const { container, announce, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [downloading],
      isSyncing: true,
    });
    expect(container.querySelector(".astrid-downloads__skeleton")).toBeNull();
    expect(container.textContent).toContain("20%");
    await announce(Events.downloadsLibraryChanged, {
      ...emptyLibrary,
      entries: [{ ...downloading, bytesDownloaded: 600 }],
      isSyncing: true,
    });
    expect(container.querySelector(".astrid-downloads__skeleton")).toBeNull();
    expect(container.textContent).toContain("60%");
    expect(container.querySelector(".astrid-downloads__empty")).toBeNull();
    await unmount();
  });

  it("offers a retry when the capability could not be read", async () => {
    const { container, unmount } = await renderWith({
      ...disabledState,
      availability: "unavailable",
      reason: "error",
      failure: {
        kind: "unreachable",
        title: "Unable to connect",
        message: "Check the server.",
        canRetry: true,
      },
    });
    expect(container.textContent).toContain(
      t(
        "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
      ),
    );
    expect(container.textContent).toContain("Try again");
    await unmount();
  });

  it("keeps downloaded items playable when the server switches downloads off", async () => {
    const { container, commands, unmount } = await renderWith(disabledState, {
      ...emptyLibrary,
      entries: [record()],
      profileBytes: 1000,
    });
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).toContain(unavailableDetail("serverDisabled"));
    expect(container.textContent).not.toContain("On this Mac");
    expect(container.querySelector(".astrid-download-card__actions")).toBeNull();
    await hoverPlay(container, "Heat");
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsPlay &&
          (command.payload as { downloadID: string }).downloadID === "dl-1",
      ),
    ).toBe(true);
    await unmount();
  });

  it("offers Change Quality only when alternatives exist and applies the chosen quality", async () => {
    const entry = record({
      downloadID: "dl-1",
      title: "Heat",
      quality: "10mbps",
      effectiveQuality: "10mbps",
      deliveryFormat: "transcode",
    });
    const options = {
      schema: "downloads.qualityOptions.v1" as const,
      downloadID: "dl-1",
      currentQuality: { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 },
      currentEffectiveQuality: "10mbps",
      runtimeSeconds: 3600,
      qualityChoices: [
        { preset: "original", available: true },
        { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080, available: true },
      ],
      playbackCeiling: 1080,
      maxSourceHeight: 1080,
      canChange: true,
    };
    const activeLibrary: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        {
          ...entry,
          replacement: {
            quality: "original",
            state: "downloading",
            bytesDownloaded: 500,
            totalBytes: 1000,
            progress: 0.5,
          },
        },
      ],
      profileBytes: 1000,
    };
    const { container, commands, unmount } = await renderWith(
      availableState,
      { ...emptyLibrary, entries: [entry], profileBytes: 1000 },
      {
        [Commands.downloadsQualityOptions]: () => options,
        [Commands.downloadsChangeQuality]: () => activeLibrary,
        [Commands.downloadsCancelQualityChange]: () => emptyLibrary,
      },
    );
    await openPosterMenu(container, "Heat");
    const changeQuality = menuItem(t("Change Quality…"));
    expect(changeQuality).not.toBeUndefined();
    await act(async () => {
      changeQuality?.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    expect(commands.some((command) => command.command === Commands.downloadsQualityOptions)).toBe(
      true,
    );
    expect(document.body.textContent).toContain(
      t("Current quality: {quality}", { quality: t("Full HD") }),
    );
    const radios = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    );
    expect(radios.map((input) => input.value)).toEqual(["original"]);
    const confirm = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Change Quality"),
    );
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    expect(
      commands.find((command) => command.command === Commands.downloadsChangeQuality)?.payload,
    ).toEqual({ downloadID: "dl-1", quality: "original" });
    expect(container.textContent).toContain(
      t("Changing quality to {quality}…", { quality: t("Best quality") }),
    );
    expect(container.textContent).toContain(t("50%"));
    await unmount();

    const noAlternatives = await renderWith(
      { ...availableState, qualities: [{ preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 }] },
      { ...emptyLibrary, entries: [entry], profileBytes: 1000 },
    );
    await openPosterMenu(noAlternatives.container, "Heat");
    expect(menuItem(t("Change Quality…"))).toBeUndefined();
    await noAlternatives.unmount();
  });

  it("cancels an active quality change from the completed card menu", async () => {
    const entry = record({
      downloadID: "dl-1",
      title: "Heat",
      replacement: {
        quality: "10mbps",
        state: "preparing",
        bytesDownloaded: 0,
        totalBytes: 1000,
      },
    });
    const { container, commands, unmount } = await renderWith(
      availableState,
      { ...emptyLibrary, entries: [entry], profileBytes: 1000 },
      { [Commands.downloadsCancelQualityChange]: () => emptyLibrary },
    );
    await openPosterMenu(container, "Heat");
    const cancel = menuItem(t("Cancel Quality Change"));
    expect(cancel).not.toBeUndefined();
    await act(async () => {
      cancel?.click();
    });
    expect(
      commands.some((command) => command.command === Commands.downloadsCancelQualityChange),
    ).toBe(true);
    await unmount();
  });

  it("changes quality across a completed season group", async () => {
    const entries = [
      episodeRecord(1, {
        quality: "10mbps",
        effectiveQuality: "10mbps",
        deliveryFormat: "transcode",
      }),
      episodeRecord(2, {
        quality: "10mbps",
        effectiveQuality: "10mbps",
        deliveryFormat: "transcode",
      }),
    ];
    const options = {
      schema: "downloads.qualityOptions.v1" as const,
      downloadID: "dl-ep-1",
      currentQuality: { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 },
      runtimeSeconds: 3600,
      qualityChoices: [
        { preset: "original", available: true },
        { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080, available: true },
        { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720, available: true },
      ],
      playbackCeiling: 1080,
      maxSourceHeight: 1080,
      canChange: true,
    };
    const { container, commands, unmount } = await renderWith(
      availableState,
      { ...emptyLibrary, entries, profileBytes: 3000 },
      {
        [Commands.downloadsQualityOptions]: () => options,
        [Commands.downloadsChangeQuality]: () => ({
          ...emptyLibrary,
          entries: entries.map((entry) => ({
            ...entry,
            replacement: {
              quality: "original",
              state: "preparing",
              bytesDownloaded: 0,
              totalBytes: 1000,
            },
          })),
          profileBytes: 3000,
        }),
      },
    );
    await openPosterMenu(container, "Severance");
    const change = menuItem(t("Change Quality…"));
    expect(change).not.toBeUndefined();
    await act(async () => {
      change?.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    expect(document.body.textContent).toContain(
      t("Current quality: {quality}", { quality: t("Full HD") }),
    );
    const original = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    ).find((input) => input.value === "original");
    await act(async () => {
      original?.click();
    });
    const confirm = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Change Quality"),
    );
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    const changes = commands.filter(
      (command) => command.command === Commands.downloadsChangeQuality,
    );
    expect(changes.map((command) => command.payload)).toEqual([
      { downloadID: "dl-ep-1", quality: "original" },
      { downloadID: "dl-ep-2", quality: "original" },
    ]);
    await unmount();
  });

  it("shows a missing completed file as missing and offers an explicit download again", async () => {
    const entry = record({
      downloadID: "dl-missing",
      title: "Removed film",
      phase: "missing",
      isPlayable: false,
      bytesDownloaded: 0,
      errorMessage:
        "The downloaded file was removed from this Mac. Download it again to watch offline.",
    });
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [entry],
    });
    expect(container.textContent).toContain("Removed film");
    expect(container.textContent).toContain(entry.errorMessage!);
    expect(container.textContent).toContain(t("1 file missing"));
    expect(container.querySelector(".astrid-download-card__progress")).toBeNull();
    expect(container.textContent).not.toContain(t("Play Download"));
    const downloadAgain = Array.from(container.querySelectorAll<HTMLButtonElement>("button")).find(
      (node) => node.textContent?.trim() === t("Download again"),
    );
    expect(downloadAgain).not.toBeUndefined();
    await act(async () => {
      downloadAgain?.click();
    });
    expect(commands.some((command) => command.command === Commands.downloadsRetry)).toBe(true);

    const remove = Array.from(container.querySelectorAll<HTMLButtonElement>("button")).find(
      (node) => node.textContent?.trim() === t("Remove"),
    );
    await act(async () => {
      remove?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Remove download?"),
    );
    expect(document.querySelector(".astrid-confirm__message")?.textContent).toBe(
      t("Remove this download from your Mac? You can download it again later."),
    );
    await unmount();
  });

  it("shows transfer progress and distinct retrying and failed states", async () => {
    const entries = [
      record({
        downloadID: "dl-fail",
        contentID: "movie:fail",
        title: "Failed film",
        phase: "failed",
        isPlayable: false,
        errorMessage: "The download failed.",
      }),
      record({
        downloadID: "dl-retry",
        contentID: "movie:retry",
        title: "Retrying film",
        phase: "failed",
        isPlayable: false,
        retrying: true,
        errorMessage: "The download failed.",
      }),
      record({
        downloadID: "dl-prep",
        contentID: "movie:prep",
        title: "Preparing film",
        phase: "preparing",
        serverStatus: "preparing",
        isPlayable: false,
        preparationState: "running",
        preparationProgress: 0.4,
        bytesDownloaded: 0,
      }),
      record({
        downloadID: "dl-download",
        contentID: "movie:download",
        title: "Downloading film",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 500,
        fileSize: 1000,
        bytesPerSecond: 2048,
        estimatedSecondsRemaining: 120,
      }),
    ];
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
      pendingProgressCount: 1,
    });
    expect(container.textContent).toContain("Preparing… 40%");
    expect(container.textContent).toContain("Downloading… 50%");
    expect(container.textContent).toContain("Failed film");
    expect(container.textContent).toContain("The download failed.");
    expect(container.textContent).toContain(t("Interrupted. Retrying…"));
    expect(container.textContent).toContain(t("500 B / 1000 B"));
    expect(container.textContent).toContain("2.0 KB/s");
    expect(container.textContent).toContain(t("2 min left"));
    const retry = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Retry"),
    );
    await act(async () => {
      retry?.click();
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsRetry)).toBe(true);
    const pause = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Pause"),
    );
    await act(async () => {
      pause?.click();
    });
    expect(
      commands.some(
        (entry) =>
          entry.command === Commands.downloadsPause &&
          (entry.payload as { downloadID: string }).downloadID === "dl-download",
      ),
    ).toBe(true);
    await unmount();
  });

  it("separates active monitoring from the completed library and opens local series episodes", async () => {
    const entries = [
      episodeRecord(1, { downloadID: "dl-ep-1" }),
      episodeRecord(2, {
        downloadID: "dl-ep-2",
        seasonNumber: 2,
        episodeGroupLabel: "Series 2",
        subtitle: "Severance · S2 E2",
        episodeNumber: 2,
      }),
      episodeRecord(3, {
        downloadID: "dl-ep-3",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 400,
      }),
    ];
    const { container, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
      profileBytes: 3000,
      availableDiskBytes: 9 * 1024 * 1024,
    });
    expect(container.textContent).toContain("Active downloads");
    expect(container.textContent).toContain("Completed");
    expect(container.textContent).toContain("2.9 KB used");
    expect(container.textContent).not.toContain("9.0 MB available");
    expect(container.textContent).not.toContain("Saved in Downloads/Astrid");
    expect(container.querySelectorAll(".astrid-download-card[data-section='active']")).toHaveLength(
      1,
    );
    expect(container.textContent).toContain("S1 E3 · Episode 3");
    expect(container.querySelectorAll(".astrid-poster-card")).toHaveLength(1);
    const seriesCard = posterCard(container, "Severance");
    expect(seriesCard?.querySelector(".astrid-poster-card__subtitle")?.textContent).toContain(
      "2 episodes",
    );
    expect(container.textContent?.match(/2 episodes/g)).toHaveLength(1);

    await act(async () => {
      seriesCard?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")?.click();
    });
    const series = container.querySelector(".astrid-downloads__series");
    expect(series).not.toBeNull();
    expect(container.textContent).toContain("Season 1");
    expect(container.textContent).toContain("Series 2");
    expect(container.textContent).toContain("Episode 1");
    expect(container.textContent).not.toContain("Episode 2");
    expect(container.textContent).not.toContain("Episode 3");
    expect(container.querySelectorAll(".astrid-episode")).toHaveLength(1);

    await act(async () => {
      Array.from(container.querySelectorAll<HTMLButtonElement>(".astrid-season-card__open"))
        .find((button) => button.textContent?.includes("Series 2"))
        ?.click();
    });
    expect(container.querySelectorAll(".astrid-episode")).toHaveLength(1);
    expect(container.querySelector(".astrid-episode__title")?.textContent).toBe("Episode 2");
    expect(container.textContent).not.toContain("Episode 1");

    await act(async () => {
      container.querySelector<HTMLButtonElement>('button[aria-label="Back to Downloads"]')?.click();
    });
    expect(container.querySelector(".astrid-downloads__series")).toBeNull();
    expect(posterCard(container, "Severance")).not.toBeUndefined();
    await unmount();
  });

  it("does not repeat progress text in an active preparing row", async () => {
    const entries = [
      record({
        downloadID: "dl-prep",
        title: "Preparing film",
        phase: "preparing",
        serverStatus: "preparing",
        isPlayable: false,
        preparationState: "running",
        preparationProgress: 0.4,
        bytesDownloaded: 0,
      }),
    ];
    const { container, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
    });
    const activeCard = container.querySelector(".astrid-download-card[data-section='active']");
    expect(activeCard?.textContent?.match(/Preparing… 40%/g)).toHaveLength(1);
    expect(activeCard?.querySelector(".astrid-download-card__detail")).toBeNull();
    await unmount();
  });

  it("offers pause, resume and cancel controls for active downloads", async () => {
    const downloading = record({
      downloadID: "dl-active",
      title: "Active film",
      phase: "downloading",
      isPlayable: false,
      bytesDownloaded: 300,
      fileSize: 1000,
      bytesPerSecond: 1024,
      estimatedSecondsRemaining: 75,
    });
    const paused = record({
      downloadID: "dl-paused",
      contentID: "movie:paused",
      title: "Paused film",
      phase: "paused",
      isPlayable: false,
      bytesDownloaded: 400,
      fileSize: 1000,
    });
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [downloading, paused],
    });
    const pause = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Pause"),
    );
    await act(async () => {
      pause?.click();
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsPause)).toBe(true);
    expect(container.textContent).toContain(t("Paused film"));
    expect(container.textContent).toContain(t("Paused"));
    const resume = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Resume"),
    );
    await act(async () => {
      resume?.click();
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsResume)).toBe(true);
    const cancel = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Cancel"),
    );
    await act(async () => {
      cancel?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Cancel download?"),
    );
    expect(document.querySelector(".astrid-confirm__message")?.textContent).toBe(
      t("This cancels the download and removes it from your Mac."),
    );
    await act(async () => {
      (document.querySelector(".astrid-confirm") as HTMLElement | null)?.dispatchEvent(
        new KeyboardEvent("keydown", { key: "Escape", bubbles: true }),
      );
    });
    await unmount();
  });

  it("shows a subtle offline notice when the server cannot be reached but local downloads exist", async () => {
    const { container, unmount } = await renderWith(
      { ...disabledState, availability: "unavailable", reason: "error" },
      { ...emptyLibrary, entries: [record()], profileBytes: 1000 },
    );
    expect(container.textContent).toContain("Heat");
    expect(posterCard(container, "Heat")).not.toBeUndefined();
    expect(container.querySelector(".astrid-download-card__actions")).toBeNull();
    expect(container.textContent).toContain(t("Offline. Showing the downloads saved on this Mac."));
    expect(container.textContent).not.toContain(
      t(
        "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
      ),
    );
    await unmount();
  });

  it("asks before deleting a single download and can reveal it in Finder", async () => {
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [record()],
      profileBytes: 1000,
    });
    await openPosterMenu(container, "Heat");
    const reveal = menuItem(t("Show in Finder"));
    expect(reveal).not.toBeUndefined();
    expect(reveal?.querySelector("svg path")?.getAttribute("d")).toContain("M11.995 1H5");
    await act(async () => {
      reveal?.click();
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsReveal)).toBe(true);
    await openPosterMenu(container, "Heat");
    const remove = menuItem(t("Remove Download"));
    expect(remove).not.toBeUndefined();
    await act(async () => {
      remove?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Remove download?"),
    );
    expect(document.querySelector(".astrid-confirm__message")?.textContent).toBe(
      t("Remove this download from your Mac? You can download it again later."),
    );
    expect(commands.some((entry) => entry.command === Commands.downloadsDelete)).toBe(false);
    const confirm = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((node) => node.textContent?.trim() === t("Remove Download"));
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    await flush();
    expect(commands.some((entry) => entry.command === Commands.downloadsDelete)).toBe(true);
    await unmount();
  });

  it("renders series monitors and confirms before removing one", async () => {
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      subscriptions: [subscription()],
    });
    expect(container.textContent).toContain("Severance");
    expect(container.textContent).toContain(t("Latest season"));
    const pause = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Pause"),
    );
    await act(async () => {
      pause?.click();
    });
    const update = commands.find((entry) => entry.command === Commands.downloadsSubscriptionUpdate);
    expect(update?.payload).toEqual({ subscriptionID: "sub-1", active: false });
    const remove = container.querySelector(
      'button[aria-label="Stop automatic downloads"]',
    ) as HTMLButtonElement;
    await act(async () => {
      remove.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Stop automatic downloads?"),
    );
    const confirm = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((node) => node.textContent?.trim() === t("Stop Downloading"));
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    await flush();
    expect(commands.some((entry) => entry.command === Commands.downloadsSubscriptionDelete)).toBe(
      true,
    );
    await unmount();
  });

  it("updates the library when a native library event arrives", async () => {
    const { container, announce, unmount } = await renderWith(availableState);
    expect(container.textContent).toContain(t("No downloads yet"));
    await announce(Events.downloadsLibraryChanged, {
      ...emptyLibrary,
      entries: [record()],
    });
    expect(container.textContent).toContain("Heat");
    expect(posterCard(container, "Heat")).not.toBeUndefined();
    expect(container.querySelector(".astrid-download-card__actions")).toBeNull();
    await unmount();
  });

  it("withdraws the capability offer when the native capability changes", async () => {
    const { container, announce, unmount } = await renderWith(availableState);
    expect(container.textContent).toContain(t("No downloads yet"));
    await announce(Events.downloadsCapabilityChanged, {
      ...disabledState,
      availability: "unavailable",
      reason: "unknown",
    });
    await announce(Events.downloadsCapabilityChanged, {
      ...disabledState,
      reason: "accountNotAllowed",
    });
    expect(container.textContent).toContain(unavailableDetail("accountNotAllowed"));
    await unmount();
  });
  it("uses the profile's own library names for downloads wording", async () => {
    const terminology = libraryTerms([
      { kind: "movies", name: "Films" },
      { kind: "tvShows", name: "TV Shows" },
    ]);
    expect(libraryTerms([{ kind: "movies", name: "Movies" }]).movies.singular).toBe("Movie");
    expect(terminology.movies).toEqual({ plural: "Films", singular: "Film" });
    expect(terminology.shows).toEqual({ plural: "TV Shows", singular: "TV Show" });
    expect(libraryTerms().menu.movies).toEqual({ plural: "Movies", singular: "Movie" });
    expect(libraryTerms([{ kind: "movies", name: "iFilms" }]).menu.movies).toEqual({
      plural: "iFilms",
      singular: "iFilm",
    });
    expect(libraryTerms().movies).toEqual({ plural: "movies", singular: "movie" });
    expect(libraryTerms().shows).toEqual({ plural: "series", singular: "series" });
    const { container, announce, unmount } = await renderWith(
      { ...availableState, canMonitorSeries: true },
      emptyLibrary,
      {},
      terminology,
    );
    expect(container.textContent).toContain(t("No downloads yet"));
    await announce(Events.downloadsLibraryChanged, {
      ...emptyLibrary,
      subscriptions: [subscription()],
    });
    expect(container.textContent).toContain("Automatic downloads");
    const remove = container.querySelector(
      'button[aria-label="Stop automatic downloads"]',
    ) as HTMLButtonElement;
    await act(async () => {
      remove.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      "Stop automatic downloads?",
    );
    await unmount();
  });
  it("offers global pause/resume and per-item queue priority", async () => {
    const entries = [
      record({
        downloadID: "dl-downloading",
        contentID: "movie:downloading",
        title: "Downloading film",
        phase: "downloading",
        isPlayable: false,
        fileSize: 1000,
        bytesDownloaded: 200,
      }),
      record({
        downloadID: "dl-queued",
        contentID: "movie:queued",
        title: "Queued film",
        phase: "waiting",
        serverStatus: "ready",
        isPlayable: false,
        fileSize: 0,
        bytesDownloaded: 0,
        queuePosition: 2,
      }),
      record({
        downloadID: "dl-paused",
        contentID: "movie:paused",
        title: "Paused film",
        phase: "paused",
        isPlayable: false,
        fileSize: 1000,
        bytesDownloaded: 400,
      }),
    ];
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
    });
    expect(container.textContent).toContain(t("Queued · position 2"));
    const queueButton = (label: string) =>
      [...container.querySelectorAll("button")].find((node) => node.textContent?.trim() === label);
    const pauseAll = queueButton(t("Pause all downloads"));
    expect(pauseAll).toBeDefined();
    await act(async () => {
      pauseAll?.click();
    });
    expect(
      commands.some(
        (entry) =>
          entry.command === Commands.downloadsPauseAll && JSON.stringify(entry.payload) === "{}",
      ),
    ).toBe(true);
    const resumeAll = queueButton(t("Resume all downloads"));
    expect(resumeAll).toBeDefined();
    await act(async () => {
      resumeAll?.click();
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsResumeAll)).toBe(true);

    const prioritize = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Download next"),
    );
    expect(prioritize).not.toBeUndefined();
    await act(async () => {
      prioritize?.click();
    });
    expect(
      commands.some(
        (entry) =>
          entry.command === Commands.downloadsPrioritize &&
          (entry.payload as { downloadID: string }).downloadID === "dl-queued",
      ),
    ).toBe(true);
    await unmount();
  });
  it("filters completed downloads by media type and shows downloaded dates", async () => {
    const entries = [
      record({
        downloadID: "movie",
        contentID: "movie:heat",
        title: "Heat",
        completedAt: "2026-03-15T03:04:05.000Z",
      }),
      episodeRecord(1, {
        downloadID: "ep-1",
        completedAt: "2026-04-20T03:04:05.000Z",
      }),
    ];
    const { container, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
    });
    expect(container.textContent).toContain(t("Downloaded {date}", { date: "Mar 15, 2026" }));
    const filterButton = (label: string) =>
      Array.from(
        container.querySelectorAll<HTMLButtonElement>('[aria-label="Media type"] button'),
      ).find((button) => button.textContent?.trim() === label);
    await act(async () => {
      filterButton("Movies")?.click();
    });
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).not.toContain("Severance");
    await act(async () => {
      filterButton("Series")?.click();
    });
    expect(container.textContent).toContain("Severance");
    expect(container.textContent).not.toContain("Heat");
    await act(async () => {
      filterButton("All")?.click();
    });
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).toContain("Severance");
    await unmount();
  });

  it("positions the icon view toggle beside completed filters and persists the chosen layout", async () => {
    const populatedLibrary: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        record({ downloadID: "movie", title: "Heat" }),
        episodeRecord(1, { downloadID: "ep-1", completedAt: "2026-04-20T03:04:05.000Z" }),
      ],
      profileBytes: 2000,
    };
    const first = await renderWith(availableState, populatedLibrary);
    const toolbar = first.container.querySelector(
      '.astrid-downloads__library-section [aria-label="Filter downloads"]',
    );
    expect(toolbar?.querySelector('[aria-label="Media type"]')).not.toBeNull();
    const toggle = toolbar?.querySelector<HTMLDivElement>('[aria-label="Download layout"]');
    expect(toggle).not.toBeNull();
    const listButton = toggle?.querySelector<HTMLButtonElement>('button[aria-label="List view"]');
    const gridButton = toggle?.querySelector<HTMLButtonElement>('button[aria-label="Grid view"]');
    expect(listButton?.getAttribute("aria-pressed")).toBe("true");
    expect(gridButton?.getAttribute("aria-pressed")).toBe("false");
    expect(listButton?.querySelector("svg")).not.toBeNull();
    expect(gridButton?.querySelector("svg")).not.toBeNull();

    await act(async () => {
      gridButton?.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 400));
    });
    expect(document.querySelector('[role="tooltip"]')?.textContent).toBe("Grid view");

    const commandsBeforeToggle = first.commands.length;
    await act(async () => {
      gridButton?.click();
    });
    await flush();
    expect(window.localStorage.getItem("astrid.downloads.layout.v1")).toBe("grid");
    expect(gridButton?.getAttribute("aria-pressed")).toBe("true");
    expect(
      first.container.querySelector(".astrid-download-cards[data-layout='grid']"),
    ).not.toBeNull();
    expect(first.container.querySelector(".astrid-grid")).not.toBeNull();
    expect(first.commands.length).toBe(commandsBeforeToggle);
    await first.unmount();

    const second = await renderWith(availableState, populatedLibrary);
    const persistedGrid = second.container.querySelector<HTMLButtonElement>(
      'button[aria-label="Grid view"]',
    );
    expect(persistedGrid?.getAttribute("aria-pressed")).toBe("true");
    expect(
      second.container.querySelector(".astrid-download-cards[data-layout='grid']"),
    ).not.toBeNull();
    await act(async () => {
      second.container.querySelector<HTMLButtonElement>('button[aria-label="List view"]')?.click();
    });
    expect(window.localStorage.getItem("astrid.downloads.layout.v1")).toBe("list");
    expect(
      second.container.querySelector(".astrid-download-cards[data-layout='list']"),
    ).not.toBeNull();
    await second.unmount();

    window.localStorage.setItem("astrid.downloads.layout.v1", "not-a-layout");
    const corrupt = await renderWith(availableState, populatedLibrary);
    expect(
      corrupt.container
        .querySelector<HTMLButtonElement>('button[aria-label="List view"]')
        ?.getAttribute("aria-pressed"),
    ).toBe("true");
    await corrupt.unmount();
  });

  it("uses shared poster cards for grid and list views with filtering, playback and menus", async () => {
    const entries = [
      record({
        downloadID: "movie",
        contentID: "movie:heat",
        title: "Heat",
        completedAt: "2026-04-20T03:04:05.000Z",
        updatedAt: "2026-04-20T03:04:05.000Z",
      }),
      episodeRecord(1, {
        downloadID: "ep-1",
        completedAt: "2026-04-10T03:04:05.000Z",
        updatedAt: "2026-04-10T03:04:05.000Z",
      }),
      episodeRecord(2, {
        downloadID: "ep-2",
        completedAt: "2026-04-10T03:04:05.000Z",
        updatedAt: "2026-04-10T03:04:05.000Z",
      }),
    ];
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
      profileBytes: 3000,
    });
    const titles = () =>
      Array.from(container.querySelectorAll(".astrid-poster-card__title")).map(
        (node) => node.textContent,
      );
    expect(titles()).toEqual(["Heat", "Severance"]);
    expect(container.querySelector(".astrid-download-library--list")).not.toBeNull();

    await act(async () => {
      container.querySelector<HTMLButtonElement>('button[aria-label="Grid view"]')?.click();
    });
    const grid = container.querySelector(".astrid-download-cards[data-layout='grid']");
    expect(grid).not.toBeNull();
    expect(grid?.classList.contains("astrid-grid")).toBe(true);
    expect(grid?.querySelectorAll(".astrid-poster-card")).toHaveLength(2);
    expect(titles()).toEqual(["Heat", "Severance"]);
    expect(
      posterCard(container, "Severance")?.querySelector(".astrid-poster-card__subtitle")
        ?.textContent,
    ).toContain("2 episodes");
    expect(grid?.querySelector(".astrid-download-episodes")).toBeNull();
    expect(grid?.querySelector(".astrid-download-card__actions")).toBeNull();
    expect(grid?.querySelector(".astrid-quick-actions")).toBeNull();
    expect(
      Array.from(grid?.querySelectorAll<HTMLButtonElement>("button") ?? []).some(
        (button) => button.textContent?.trim() === t("Show episodes"),
      ),
    ).toBe(false);

    await act(async () => {
      posterCard(container, "Severance")
        ?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")
        ?.click();
    });
    expect(container.querySelector(".astrid-downloads__series")).not.toBeNull();
    expect(container.textContent).toContain("Episode 1");
    expect(container.textContent).toContain("Episode 2");
    await act(async () => {
      container.querySelector<HTMLButtonElement>('button[aria-label="Back to Downloads"]')?.click();
    });

    const filterButton = (label: string) =>
      Array.from(
        container.querySelectorAll<HTMLButtonElement>('[aria-label="Media type"] button'),
      ).find((button) => button.textContent?.trim() === label);
    await act(async () => {
      filterButton("Movies")?.click();
    });
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).not.toContain("Severance");
    await act(async () => {
      container.querySelector<HTMLButtonElement>('button[aria-label="List view"]')?.click();
    });
    expect(filterButton("Movies")?.getAttribute("aria-pressed")).toBe("true");
    expect(container.querySelector(".astrid-download-library--list")).not.toBeNull();
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).not.toContain("Severance");
    await act(async () => {
      filterButton("All")?.click();
    });
    expect(container.textContent).toContain("Severance");

    await act(async () => {
      container.querySelector<HTMLButtonElement>('button[aria-label="Grid view"]')?.click();
    });
    await hoverPlay(container, "Heat");
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsPlay &&
          (command.payload as { downloadID: string }).downloadID === "movie",
      ),
    ).toBe(true);

    await openPosterMenu(container, "Heat");
    expect(menuItem(t("Show in Finder"))).not.toBeUndefined();
    expect(menuItem(t("Remove Download"))).not.toBeUndefined();
    expect(menuItem(t("Play"))).not.toBeUndefined();
    await act(async () => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    await unmount();
  });

  it("keeps active monitoring as a distinct list section in grid view", async () => {
    const { container, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "active",
          contentID: "movie:active",
          title: "Downloading Film",
          phase: "downloading",
          isPlayable: false,
          bytesDownloaded: 400,
          fileSize: 1000,
        }),
        record({
          downloadID: "ready",
          contentID: "movie:ready",
          title: "Ready Film",
        }),
      ],
      profileBytes: 1000,
    });
    await act(async () => {
      container.querySelector<HTMLButtonElement>('button[aria-label="Grid view"]')?.click();
    });
    const active = container.querySelector(".astrid-download-card[data-section='active']");
    expect(active?.getAttribute("data-layout")).toBe("list");
    expect(active?.textContent).toContain("Downloading Film");
    expect(active?.textContent).toContain("40%");
    expect(active?.querySelector(".astrid-download-card__actions")).not.toBeNull();
    expect(container.querySelector(".astrid-download-card[data-layout='grid']")).toBeNull();
    expect(
      container.querySelector(".astrid-download-library[data-layout='grid'] .astrid-poster-card"),
    ).not.toBeNull();
    expect(container.textContent).toContain("Completed");
    await unmount();
  });

  it("omits primary download state actions from item menus while keeping those controls", async () => {
    const entries = [
      record({
        downloadID: "dl-down",
        contentID: "movie:down",
        title: "Downloading film",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 300,
        fileSize: 1000,
      }),
      record({
        downloadID: "dl-paused",
        contentID: "movie:paused",
        title: "Paused film",
        phase: "paused",
        isPlayable: false,
        bytesDownloaded: 400,
        fileSize: 1000,
      }),
      record({
        downloadID: "dl-failed",
        contentID: "movie:failed",
        title: "Failed film",
        phase: "failed",
        isPlayable: false,
        errorMessage: "The download failed.",
      }),
      record({
        downloadID: "dl-missing",
        contentID: "movie:missing",
        title: "Missing film",
        phase: "missing",
        isPlayable: false,
      }),
      record({
        downloadID: "dl-waiting",
        contentID: "movie:waiting",
        title: "Waiting film",
        phase: "waiting",
        isPlayable: false,
        queuePosition: 2,
      }),
    ];
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
    });
    const cardFor = (title: string) =>
      Array.from(container.querySelectorAll<HTMLLIElement>(".astrid-download-card")).find(
        (card) => card.querySelector(".astrid-download-card__title")?.textContent === title,
      );
    const openMenuLabels = async (card: HTMLLIElement) => {
      const trigger = card.querySelector<HTMLButtonElement>(
        'button[aria-label="Download options"]',
      );
      await act(async () => {
        trigger?.click();
      });
      const labels = Array.from(
        document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]'),
      ).map((item) => item.textContent?.trim());
      await act(async () => {
        document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
      });
      return labels;
    };

    for (const title of [
      "Downloading film",
      "Paused film",
      "Failed film",
      "Missing film",
      "Waiting film",
    ]) {
      const card = cardFor(title);
      expect(card).not.toBeUndefined();
      const labels = await openMenuLabels(card!);
      for (const redundant of [
        t("Pause"),
        t("Pause all"),
        t("Resume"),
        t("Resume all"),
        t("Retry"),
        t("Retry failed"),
        t("Download again"),
        t("Download next"),
      ]) {
        expect(labels).not.toContain(redundant);
      }
    }

    const actionsText = (title: string) =>
      Array.from(
        cardFor(title)?.querySelectorAll<HTMLButtonElement>(
          ".astrid-download-card__actions button",
        ) ?? [],
      ).map((button) => button.textContent?.trim());
    expect(actionsText("Downloading film")).toContain(t("Pause"));
    expect(actionsText("Paused film")).toContain(t("Resume"));
    expect(actionsText("Failed film")).toContain(t("Retry"));
    expect(actionsText("Missing film")).toContain(t("Download again"));
    expect(actionsText("Waiting film")).toContain(t("Download next"));

    const primary = (title: string, label: string) =>
      Array.from(
        cardFor(title)?.querySelectorAll<HTMLButtonElement>(
          ".astrid-download-card__actions button",
        ) ?? [],
      ).find((button) => button.textContent?.trim() === label);
    await act(async () => {
      primary("Downloading film", t("Pause"))?.click();
    });
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsPause &&
          (command.payload as { downloadID: string }).downloadID === "dl-down",
      ),
    ).toBe(true);
    await act(async () => {
      primary("Paused film", t("Resume"))?.click();
    });
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsResume &&
          (command.payload as { downloadID: string }).downloadID === "dl-paused",
      ),
    ).toBe(true);
    await unmount();
  });

  it("omits pause and resume from episode and group menus while retaining the controls", async () => {
    const entries = [
      episodeRecord(1, {
        downloadID: "ep-down",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 300,
        fileSize: 1000,
      }),
      episodeRecord(2, {
        downloadID: "ep-paused",
        phase: "paused",
        isPlayable: false,
        bytesDownloaded: 400,
        fileSize: 1000,
      }),
      episodeRecord(3, {
        downloadID: "ep-failed",
        phase: "failed",
        isPlayable: false,
        errorMessage: "The download failed.",
      }),
      episodeRecord(4, {
        downloadID: "ep-missing",
        phase: "missing",
        isPlayable: false,
      }),
      episodeRecord(5, {
        downloadID: "ep-waiting",
        phase: "waiting",
        isPlayable: false,
        queuePosition: 2,
      }),
    ];
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
    });
    const group = container.querySelector<HTMLLIElement>(".astrid-download-card")!;
    const groupMenuTrigger = group.querySelector<HTMLButtonElement>(
      'button[aria-label="Download options"]',
    );
    await act(async () => {
      groupMenuTrigger?.click();
    });
    const groupMenu = Array.from(
      document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]'),
    ).map((item) => item.textContent?.trim());
    expect(groupMenu).not.toContain(t("Pause all"));
    expect(groupMenu).not.toContain(t("Resume all"));
    expect(groupMenu).not.toContain(t("Retry failed"));
    expect(groupMenu).not.toContain(t("Download Again"));
    await act(async () => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    const groupActions = Array.from(
      group.querySelectorAll<HTMLButtonElement>(".astrid-download-card__actions button"),
    ).map((button) => button.textContent?.trim());
    expect(groupActions).toContain(t("Pause all"));
    expect(groupActions).toContain(t("Resume all"));
    expect(groupActions).toContain(t("Retry failed"));
    expect(groupActions).toContain(t("Download again"));

    const expand = Array.from(group.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Show episodes"),
    );
    await act(async () => {
      expand?.click();
    });
    const rowFor = (title: string) =>
      Array.from(container.querySelectorAll<HTMLLIElement>(".astrid-download-episode")).find(
        (row) => row.querySelector(".astrid-download-episode__title")?.textContent?.includes(title),
      );
    for (const [title, primaryLabel, removeLabel] of [
      ["Episode 1", t("Pause"), t("Cancel Download")],
      ["Episode 2", t("Resume"), t("Cancel Download")],
      ["Episode 3", t("Retry"), t("Remove Failed Download")],
      ["Episode 4", t("Download again"), t("Remove Download")],
      ["Episode 5", t("Download next"), t("Cancel Download")],
    ] as const) {
      const row = rowFor(title)!;
      expect(row.querySelector(`button[aria-label="${primaryLabel}"]`)).not.toBeNull();
      const trigger = row.querySelector<HTMLButtonElement>('button[aria-label="Episode options"]');
      await act(async () => {
        trigger?.click();
      });
      const labels = Array.from(
        document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]'),
      ).map((item) => item.textContent?.trim());
      expect(labels).not.toContain(t("Pause"));
      expect(labels).not.toContain(t("Resume"));
      expect(labels).not.toContain(t("Retry"));
      expect(labels).not.toContain(t("Download Again"));
      expect(labels).not.toContain(t("Download Next"));
      expect(labels).toContain(removeLabel);
      await act(async () => {
        document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
      });
    }
    await act(async () => {
      rowFor("Episode 1")?.querySelector<HTMLButtonElement>('button[aria-label="Pause"]')?.click();
    });
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsPause &&
          (command.payload as { downloadID: string }).downloadID === "ep-down",
      ),
    ).toBe(true);
    await act(async () => {
      rowFor("Episode 2")?.querySelector<HTMLButtonElement>('button[aria-label="Resume"]')?.click();
    });
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsResume &&
          (command.payload as { downloadID: string }).downloadID === "ep-paused",
      ),
    ).toBe(true);
    await unmount();
  });

  it("renders list view with shared media cards, concise metadata and no permanent action buttons", async () => {
    const entries = [
      record({
        downloadID: "movie",
        contentID: "movie:heat",
        title: "Heat",
        fileSize: 2048,
        bytesDownloaded: 2048,
        completedAt: "2026-03-15T03:04:05.000Z",
      }),
      episodeRecord(1, {
        downloadID: "ep-1",
        completedAt: "2026-04-20T03:04:05.000Z",
      }),
    ];
    const { container, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
      profileBytes: 3024,
    });
    const library = container.querySelector(
      ".astrid-download-library.astrid-download-library--list",
    );
    expect(library).not.toBeNull();
    expect(library?.querySelector(".astrid-grid")).toBeNull();
    const card = posterCard(container, "Heat");
    expect(card).not.toBeUndefined();
    expect(card?.querySelector(".astrid-download-card__actions")).toBeNull();
    expect(card?.querySelector(".astrid-poster-card__play")).not.toBeNull();
    expect(card?.querySelector(".astrid-poster-card__subtitle")?.textContent).toBe(
      [t("Full HD"), formatBytes(2048), t("Downloaded {date}", { date: "Mar 15, 2026" })].join(
        " · ",
      ),
    );
    expect(card?.querySelector(".astrid-quick-actions")).toBeNull();
    await unmount();
  });

  it("separates global queue controls from series controls and avoids duplicate global actions", async () => {
    const episodes = [
      episodeRecord(1, {
        downloadID: "ep-down-1",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 200,
        fileSize: 1000,
      }),
      episodeRecord(2, {
        downloadID: "ep-down-2",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 300,
        fileSize: 1000,
      }),
    ];
    const singleGroup = await renderWith(availableState, {
      ...emptyLibrary,
      entries: episodes,
    });
    expect(
      [...singleGroup.container.querySelectorAll("button")].find(
        (node) => node.textContent?.trim() === t("Pause all downloads"),
      ) ?? null,
    ).toBeNull();
    expect(singleGroup.container.querySelector(".astrid-downloads__aggregate")).toBeNull();
    expect(
      singleGroup.container.querySelector('button[aria-label="Pause all episodes"]'),
    ).not.toBeNull();
    expect(singleGroup.container.querySelectorAll(".astrid-download-card__progress")).toHaveLength(
      1,
    );
    expect(
      singleGroup.container.querySelector(".astrid-downloads__section-meta")?.textContent,
    ).toBe(t("{count} active", { count: "2" }));
    await singleGroup.unmount();

    const multiple = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "movie-down",
          contentID: "movie:down",
          title: "Downloading film",
          phase: "downloading",
          isPlayable: false,
          bytesDownloaded: 400,
          fileSize: 1000,
        }),
        record({
          downloadID: "movie-wait",
          contentID: "movie:wait",
          title: "Queued film",
          phase: "waiting",
          isPlayable: false,
          queuePosition: 2,
        }),
      ],
    });
    expect(multiple.container.textContent).toContain(t("Pause all downloads"));
    expect(multiple.container.querySelector(".astrid-downloads__aggregate")).not.toBeNull();
    expect(
      multiple.container.querySelector(".astrid-downloads__section-meta")?.textContent,
    ).toContain(`${t("1 active")} · ${t("1 queued")}`);
    await multiple.unmount();
  });

  it("keeps a filter message visible when no completed downloads match", async () => {
    const { container, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [
        record({ downloadID: "movie", title: "Heat", completedAt: "2026-03-15T03:04:05.000Z" }),
      ],
    });
    const filterButton = (label: string) =>
      Array.from(
        container.querySelectorAll<HTMLButtonElement>('[aria-label="Media type"] button'),
      ).find((button) => button.textContent?.trim() === label);
    await act(async () => {
      filterButton("Series")?.click();
    });
    expect(container.textContent).toContain(t("No downloads match this filter."));
    expect(filterButton("Series")?.getAttribute("aria-pressed")).toBe("true");
    await unmount();
  });

  it("reuses the season and episode view for a downloaded series, including playback and removal", async () => {
    const entries = [
      episodeRecord(1, {
        downloadID: "ep-1",
        title: "Good News About Hell",
        fileSize: 2048,
        bytesDownloaded: 2048,
        completedAt: "2026-03-15T03:04:05.000Z",
      }),
      episodeRecord(2, {
        downloadID: "ep-2",
        title: "Half Loop",
        completedAt: "2026-03-15T03:04:05.000Z",
      }),
    ];
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
      profileBytes: 2848,
    });
    await act(async () => {
      posterCard(container, "Severance")
        ?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")
        ?.click();
    });
    expect(container.querySelector(".astrid-downloads__series-header")).not.toBeNull();
    expect(container.querySelector(".astrid-downloads__series-header")?.textContent).toContain(
      "Severance",
    );
    expect(container.querySelectorAll(".astrid-season-card")).toHaveLength(1);
    expect(container.querySelectorAll(".astrid-episode")).toHaveLength(2);
    expect(container.querySelector(".astrid-episode__meta")?.textContent).toBe(
      [t("Full HD"), formatBytes(2048), t("Downloaded {date}", { date: "Mar 15, 2026" })].join(
        " · ",
      ),
    );
    expect(container.textContent).not.toContain(t("Play Download"));
    expect(container.querySelector(".astrid-episode__download")).toBeNull();
    expect(container.querySelector(".astrid-episode__check")).toBeNull();

    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__still")?.click();
    });
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsPlay &&
          (command.payload as { downloadID: string }).downloadID === "ep-1",
      ),
    ).toBe(true);

    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click();
    });
    const remove = menuItem(t("Remove Download"));
    expect(remove).not.toBeUndefined();
    await act(async () => {
      remove?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Remove download?"),
    );
    const confirm = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent?.trim() === t("Remove Download"));
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    await flush();
    expect(
      commands
        .filter((entry) => entry.command === Commands.downloadsDelete)
        .map((entry) => (entry.payload as { downloadID: string }).downloadID),
    ).toEqual(["ep-1"]);
    await unmount();
  });

  it("navigates and plays a downloaded series while the server is offline", async () => {
    const { container, commands, unmount } = await renderWith(
      { ...disabledState, availability: "unavailable", reason: "error" },
      {
        ...emptyLibrary,
        entries: [episodeRecord(1), episodeRecord(2)],
        profileBytes: 2000,
      },
    );
    expect(container.textContent).toContain(t("Offline. Showing the downloads saved on this Mac."));
    await act(async () => {
      posterCard(container, "Severance")
        ?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")
        ?.click();
    });
    expect(container.querySelector(".astrid-downloads__series")).not.toBeNull();
    expect(container.querySelectorAll(".astrid-episode")).toHaveLength(2);
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__title")?.click();
    });
    expect(
      commands.some(
        (command) =>
          command.command === Commands.downloadsPlay &&
          (command.payload as { downloadID: string }).downloadID === "dl-ep-1",
      ),
    ).toBe(true);
    await act(async () => {
      container.querySelector<HTMLButtonElement>('button[aria-label="Back to Downloads"]')?.click();
    });
    expect(posterCard(container, "Severance")).not.toBeUndefined();
    expect(container.textContent).toContain(t("Offline. Showing the downloads saved on this Mac."));
    await unmount();
  });

  it("keeps local playback available when native reports an outage despite cached capabilities", async () => {
    const { container, announce, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [episodeRecord(1, { downloadID: "dl-ep-1" })],
    });
    await announce(Events.connectionInterrupted, { playbackPreserved: false });
    expect(container.querySelector(".astrid-downloads__offline-notice")).toBeNull();
    await act(async () => {
      posterCard(container, "Severance")
        ?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")
        ?.click();
    });
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__title")?.click();
    });
    expect(commands).toContainEqual({
      command: Commands.downloadsPlay,
      payload: { downloadID: "dl-ep-1" },
    });
    await unmount();
  });

  it("reports a failed local playback during an outage", async () => {
    const { container, announce, unmount } = await renderWith(
      availableState,
      { ...emptyLibrary, entries: [episodeRecord(1, { downloadID: "dl-ep-1" })] },
      { [Commands.downloadsPlay]: () => new Error("The file is damaged.") },
    );
    await announce(Events.connectionInterrupted, { playbackPreserved: false });
    await act(async () => {
      posterCard(container, "Severance")
        ?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")
        ?.click();
    });
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__title")?.click();
    });
    expect(container.querySelector(".astrid-notice__text")?.textContent).toBe(
      "The file is damaged.",
    );
    await unmount();
  });

  it("says why native refused a queue action, and lets the message be dismissed", async () => {
    const { container, unmount } = await renderWith(
      availableState,
      {
        ...emptyLibrary,
        entries: [record({ downloadID: "dl-1", phase: "downloading", isPlayable: false })],
      },
      { [Commands.downloadsPause]: () => new Error("Sign in again to download.") },
    );
    const button = (label: string) =>
      [...container.querySelectorAll("button")].find((node) => node.textContent?.trim() === label);
    await act(async () => button(t("Pause"))?.click());
    expect(container.querySelector('.astrid-notice[role="alert"]')?.textContent).toContain(
      "Sign in again to download.",
    );
    await act(async () => button(t("Dismiss"))?.click());
    expect(container.querySelector(".astrid-notice")).toBeNull();
    await unmount();
  });

  it("offers Settings beside a problem that is put right there", async () => {
    const onOpenSettings = vi.fn();
    const { container, unmount } = await renderWith(
      availableState,
      { ...emptyLibrary, storageAvailable: false, storageIssue: "Reconnect the drive." },
      {},
      undefined,
      onOpenSettings,
    );
    await act(async () =>
      [...container.querySelectorAll("button")]
        .find((node) => node.textContent === t("Open Settings"))
        ?.click(),
    );
    expect(onOpenSettings).toHaveBeenCalledOnce();
    await unmount();
  });

  it("offers Play from server from a downloaded episode menu and disables it offline", async () => {
    const entries = [episodeRecord(1, { downloadID: "dl-ep-1" })];
    const online = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
      profileBytes: 1000,
    });
    await act(async () => {
      posterCard(online.container, "Severance")
        ?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")
        ?.click();
    });
    await act(async () => {
      online.container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click();
    });
    const server = menuItem(t("Play from Server"));
    expect(server).not.toBeUndefined();
    expect(server?.querySelector("svg")).not.toBeNull();
    await act(async () => {
      server?.click();
    });
    expect(
      online.commands
        .filter((command) => command.command === Commands.downloadsPlay)
        .map((command) => command.payload),
    ).toEqual([{ downloadID: "dl-ep-1", source: "server" }]);
    await online.unmount();

    const offlineRender = await renderWith(
      { ...disabledState, availability: "unavailable", reason: "error" },
      { ...emptyLibrary, entries, profileBytes: 1000 },
    );
    await act(async () => {
      posterCard(offlineRender.container, "Severance")
        ?.querySelector<HTMLButtonElement>(".astrid-poster-card__open")
        ?.click();
    });
    await act(async () => {
      offlineRender.container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click();
    });
    const disabledServer = menuItem(t("Play from Server"));
    expect(disabledServer?.disabled).toBe(true);
    await act(async () => {
      disabledServer?.click();
    });
    expect(
      offlineRender.commands.some(
        (command) =>
          command.command === Commands.downloadsPlay &&
          (command.payload as { source?: string }).source === "server",
      ),
    ).toBe(false);
    await offlineRender.unmount();
  });

  it("removes every episode of a downloaded series from its card menu", async () => {
    const entries = [episodeRecord(1), episodeRecord(2)];
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      entries,
      profileBytes: 2000,
    });
    await openPosterMenu(container, "Severance");
    const remove = menuItem(t("Remove Downloads"));
    expect(remove).not.toBeUndefined();
    await act(async () => {
      remove?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Remove selected downloads?"),
    );
    const confirm = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent?.trim() === t("Remove Downloads"));
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    await flush();
    expect(
      commands
        .filter((entry) => entry.command === Commands.downloadsDelete)
        .map((entry) => (entry.payload as { downloadID: string }).downloadID),
    ).toEqual(["dl-ep-1", "dl-ep-2"]);
    await unmount();
  });

  it("removes the Completed heading when only completed downloads exist", async () => {
    const completed = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [record({ downloadID: "movie", title: "Heat" })],
      profileBytes: 1000,
    });
    expect(completed.container.querySelector("#astrid-downloads-completed")).toBeNull();
    expect(completed.container.querySelector(".astrid-downloads__library-section")).not.toBeNull();
    await completed.unmount();

    const withActive = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "active",
          contentID: "movie:active",
          title: "Downloading Film",
          phase: "downloading",
          isPlayable: false,
          bytesDownloaded: 400,
          fileSize: 1000,
        }),
        record({ downloadID: "movie", title: "Heat" }),
      ],
      profileBytes: 2000,
    });
    expect(
      withActive.container.querySelector("#astrid-downloads-completed")?.textContent?.trim(),
    ).toBe(t("Completed"));
    await withActive.unmount();
  });

  it("shows aggregate progress only when more than one download is active", async () => {
    const single = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "one",
          title: "One film",
          phase: "downloading",
          isPlayable: false,
          bytesDownloaded: 400,
          fileSize: 1000,
        }),
      ],
    });
    expect(single.container.querySelector(".astrid-downloads__aggregate")).toBeNull();
    expect(single.container.querySelectorAll(".astrid-download-card__progress")).toHaveLength(1);
    await single.unmount();

    const multiple = await renderWith(availableState, {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "one",
          title: "One film",
          phase: "downloading",
          isPlayable: false,
          bytesDownloaded: 400,
          fileSize: 1000,
        }),
        record({
          downloadID: "two",
          contentID: "movie:two",
          title: "Two film",
          phase: "downloading",
          isPlayable: false,
          bytesDownloaded: 200,
          fileSize: 1000,
        }),
      ],
    });
    expect(multiple.container.querySelector(".astrid-downloads__aggregate")).not.toBeNull();
    expect(
      multiple.container.querySelector(
        ".astrid-downloads__aggregate .astrid-download-card__progress",
      ),
    ).not.toBeNull();
    await multiple.unmount();
  });
});
