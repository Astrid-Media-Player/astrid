import { act } from "react";
import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands, Events } from "../src/bridge/types";
import type {
  DownloadEligibility,
  DownloadRecord,
  DownloadsCapabilityState,
  DownloadsLibraryState,
  DownloadSubscriptionPayload,
} from "../src/bridge/types";
import { DownloadsScreen, qualityLabel, unavailableDetail } from "../src/features/downloads";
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
    ...overrides,
  };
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

describe("downloads bridge contract", () => {
  it("names the commands and events", () => {
    expect(Commands.downloadsCapability).toBe("downloads.capability");
    expect(Commands.downloadsEligibility).toBe("downloads.eligibility");
    expect(Commands.downloadsLibrary).toBe("downloads.library");
    expect(Commands.downloadsCreate).toBe("downloads.create");
    expect(Commands.downloadsDelete).toBe("downloads.delete");
    expect(Commands.downloadsRetry).toBe("downloads.retry");
    expect(Commands.downloadsPlay).toBe("downloads.play");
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
      "reason",
      "schema",
    ]);
  });

  it("locks the library shape the native side sends", () => {
    const state: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [record()],
      subscriptions: [subscription()],
      error: "Something went wrong",
    };
    expect(Object.keys(state).sort()).toEqual([
      "entries",
      "error",
      "isSyncing",
      "pendingProgressCount",
      "profileBytes",
      "schema",
      "subscriptions",
      "totalBytes",
    ]);
    expect(Object.keys(record()).sort()).toEqual(
      [
        "batchID",
        "bytesDownloaded",
        "completedAt",
        "contentID",
        "createdAt",
        "deliveryFormat",
        "downloadID",
        "durationSeconds",
        "effectiveQuality",
        "episodeID",
        "episodeNumber",
        "errorMessage",
        "fileSize",
        "isPlayable",
        "kind",
        "pendingDelete",
        "phase",
        "preparationProgress",
        "preparationQueuePosition",
        "preparationRemainingSeconds",
        "preparationState",
        "quality",
        "seasonNumber",
        "seriesID",
        "serverStatus",
        "subtitle",
        "title",
        "updatedAt",
      ].filter((key) => key in record()),
    );
  });
});

describe("downloads page strings", () => {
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

  it("labels presets with the limits the server reports, not assumed ones", () => {
    expect(qualityLabel({ preset: "original" })).toBe("Original");
    expect(qualityLabel({ preset: "20mbps", bitrateKbps: 20000, maxHeight: 1080 })).toBe(
      "20 Mbps · up to 1080p",
    );
    expect(qualityLabel({ preset: "2mbps", bitrateKbps: 2000 })).toBe("2 Mbps");
    expect(qualityLabel({ preset: "2mbps" })).toBe("2mbps");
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
  ) {
    const container = document.createElement("div");
    const root = createRoot(container);
    const commands: { command: string; payload: unknown }[] = [];
    const { receive, bridge } = createShim((request) => {
      commands.push({ command: request.command, payload: request.payload });
      const answer =
        overrides[request.command]?.(request.payload) ??
        (request.command === Commands.downloadsCapability
          ? capability
          : request.command === Commands.downloadsLibrary
            ? libraryState
            : libraryState);
      queueMicrotask(() => receive({ id: request.id, ok: true, result: answer }));
    });
    const client = new BridgeClient(bridge);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <DownloadsScreen />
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

  it("shows the available quality presets in server order when downloads are on", async () => {
    const { container, unmount } = await renderWith(availableState);
    const items = Array.from(container.querySelectorAll(".astrid-downloads__item")).map((node) =>
      node.textContent?.trim(),
    );
    expect(items.slice(0, 3)).toEqual(["Original", "10 Mbps · up to 1080p", "2 Mbps · up to 720p"]);
    expect(container.textContent).toContain(t("Download whole seasons"));
    expect(container.textContent).toContain(t("Nothing downloaded yet"));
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
    const { container, unmount } = await renderWith(disabledState, {
      ...emptyLibrary,
      entries: [record()],
      profileBytes: 1000,
    });
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).toContain(t("Play"));
    expect(container.textContent).toContain(unavailableDetail("serverDisabled"));
    await unmount();
  });

  it("shows transfer progress and starts play, retry and delete commands", async () => {
    const entries = [
      record({ downloadID: "dl-play" }),
      record({
        downloadID: "dl-fail",
        title: "Failed film",
        phase: "failed",
        isPlayable: false,
        errorMessage: "The download failed.",
      }),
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
      record({
        downloadID: "dl-download",
        title: "Downloading film",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 500,
        fileSize: 1000,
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
    expect(container.textContent).toContain(
      t("Offline watch progress will sync when the server is reachable."),
    );

    const play = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Play"),
    );
    const retry = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Retry"),
    );
    const deletes = Array.from(container.querySelectorAll('button[aria-label="Delete download"]'));
    await act(async () => {
      play?.click();
      retry?.click();
      (deletes[0] as HTMLButtonElement | undefined)?.click();
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsPlay)).toBe(true);
    expect(commands.some((entry) => entry.command === Commands.downloadsRetry)).toBe(true);
    expect(commands.some((entry) => entry.command === Commands.downloadsDelete)).toBe(true);
    await unmount();
  });

  it("renders series monitors and sends pause and delete commands", async () => {
    const { container, commands, unmount } = await renderWith(availableState, {
      ...emptyLibrary,
      subscriptions: [subscription()],
    });
    expect(container.textContent).toContain("Severance");
    expect(container.textContent).toContain(t("Latest season"));
    const pause = Array.from(container.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Pause"),
    );
    const remove = container.querySelector('button[aria-label="Delete monitor"]');
    await act(async () => {
      pause?.click();
      (remove as HTMLButtonElement | undefined)?.click();
    });
    const update = commands.find((entry) => entry.command === Commands.downloadsSubscriptionUpdate);
    expect(update?.payload).toEqual({ subscriptionID: "sub-1", active: false });
    expect(commands.some((entry) => entry.command === Commands.downloadsSubscriptionDelete)).toBe(
      true,
    );
    await unmount();
  });

  it("updates the library when a native library event arrives", async () => {
    const { container, announce, unmount } = await renderWith(availableState);
    expect(container.textContent).toContain(t("Nothing downloaded yet"));
    await announce(Events.downloadsLibraryChanged, {
      ...emptyLibrary,
      entries: [record()],
    });
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).toContain(t("Play"));
    await unmount();
  });

  it("withdraws the capability offer when the native capability changes", async () => {
    const { container, announce, unmount } = await renderWith(availableState);
    expect(container.textContent).toContain("10 Mbps · up to 1080p");
    await announce(Events.downloadsCapabilityChanged, {
      ...disabledState,
      availability: "unavailable",
      reason: "unknown",
    });
    expect(container.querySelector('[aria-busy="true"]')).not.toBeNull();
    await announce(Events.downloadsCapabilityChanged, {
      ...disabledState,
      reason: "accountNotAllowed",
    });
    expect(container.textContent).toContain(unavailableDetail("accountNotAllowed"));
    await unmount();
  });
});
