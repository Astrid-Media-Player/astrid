import { act } from "react";
import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands, Events } from "../src/bridge/types";
import type { DownloadRecord, DownloadsLibraryState } from "../src/bridge/types";
import { DownloadActionButton } from "../src/features/downloads/DownloadActionButton";
import { summarizeDownloadActivity } from "../src/features/downloads/downloadActivity";
import { DownloadsStorageSettings } from "../src/features/settings/DownloadsStorageSettings";
import { Sidebar } from "../src/components/layout/Sidebar";
import {
  formatBytes,
  formatRemainingTime,
  formatSpeed,
  qualityOutcomeToast,
} from "../src/features/downloads";
import { t } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function record(overrides: Partial<DownloadRecord> = {}): DownloadRecord {
  return {
    downloadID: "dl-1",
    contentID: "movie:heat",
    title: "Heat",
    kind: "movie",
    quality: "original",
    effectiveQuality: "original",
    deliveryFormat: "original",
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

const emptyLibrary: DownloadsLibraryState = {
  schema: "downloads.library.v1",
  entries: [],
  subscriptions: [],
  totalBytes: 0,
  profileBytes: 0,
  pendingProgressCount: 0,
  isSyncing: false,
};

async function renderElement(element: React.ReactElement) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(element);
  });
  return {
    container,
    unmount: async () => {
      await act(async () => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

describe("Download state controls", () => {
  it("opens Downloads from a download that needs attention there", async () => {
    let managed = 0;
    const failed = record({
      downloadID: "failed",
      title: "Failed",
      phase: "failed",
      isPlayable: false,
    });
    const { container, unmount } = await renderElement(
      <DownloadActionButton
        record={failed}
        onDownload={() => {}}
        onManage={() => (managed += 1)}
      />,
    );
    const button = container.querySelector<HTMLButtonElement>(".astrid-download-action");
    expect(button?.disabled).toBe(false);
    await act(async () => button?.click());
    expect(managed).toBe(1);
    await unmount();
  });

  it("transitions the action through available, progress, paused, failed and downloaded", async () => {
    let downloads = 0;
    const states: DownloadRecord[] = [
      record({
        downloadID: "queued",
        title: "Queued",
        phase: "waiting",
        isPlayable: false,
        bytesDownloaded: 0,
      }),
      record({
        downloadID: "downloading",
        title: "Downloading",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 500,
        fileSize: 1000,
      }),
      record({
        downloadID: "paused",
        title: "Paused",
        phase: "paused",
        isPlayable: false,
        bytesDownloaded: 250,
        fileSize: 1000,
      }),
      record({
        downloadID: "failed",
        title: "Failed",
        phase: "failed",
        isPlayable: false,
        errorMessage: "The download failed.",
      }),
      record({ downloadID: "ready", title: "Ready" }),
    ];
    for (const state of states) {
      const { container, unmount } = await renderElement(
        <DownloadActionButton record={state} onDownload={() => {}} size="sm" />,
      );
      const button = container.querySelector<HTMLButtonElement>(".astrid-download-action");
      if (state.isPlayable) {
        expect(button?.disabled).toBe(false);
        expect(button?.getAttribute("aria-disabled")).toBe("true");
      } else {
        expect(button?.disabled).toBe(true);
      }
      expect(button?.getAttribute("data-download-state")).toBe(
        state.phase === "waiting" ? "queued" : state.phase === "ready" ? "downloaded" : state.phase,
      );
      if (state.phase === "waiting" || state.phase === "downloading") {
        expect(button?.getAttribute("aria-busy")).toBe("true");
      }
      if (state.phase === "downloading") {
        expect(button?.getAttribute("aria-label")).toContain("Downloading… 50%");
        expect(button?.querySelector(".astrid-circular-progress")).not.toBeNull();
      }
      if (state.phase === "paused") {
        expect(button?.getAttribute("aria-label")).toBe(t("Download paused"));
      }
      if (state.phase === "failed") {
        expect(button?.getAttribute("aria-label")).toContain("Download failed");
      }
      if (state.isPlayable) {
        expect(button?.getAttribute("aria-label")).toBe(t("Downloaded"));
      }
      await unmount();
    }

    const missing = record({
      downloadID: "missing",
      title: "Missing",
      phase: "missing",
      isPlayable: false,
      bytesDownloaded: 0,
      errorMessage: "The downloaded file was removed from this Mac.",
    });
    const missingOffered = await renderElement(
      <DownloadActionButton record={missing} canDownload onDownload={() => (downloads += 1)} />,
    );
    const missingButton =
      missingOffered.container.querySelector<HTMLButtonElement>(".astrid-download-action");
    expect(missingButton?.disabled).toBe(false);
    expect(missingButton?.getAttribute("data-download-state")).toBe("available");
    expect(missingButton?.getAttribute("aria-label")).toBe(t("Download again"));
    await act(async () => {
      missingButton?.click();
    });
    expect(downloads).toBe(1);
    await missingOffered.unmount();
    const missingUnavailable = await renderElement(
      <DownloadActionButton record={missing} onDownload={() => {}} />,
    );
    expect(
      missingUnavailable.container.querySelector<HTMLButtonElement>(".astrid-download-action")
        ?.disabled,
    ).toBe(true);
    await missingUnavailable.unmount();

    downloads = 0;
    const { container, unmount } = await renderElement(
      <DownloadActionButton canDownload onDownload={() => (downloads += 1)} size="lg" />,
    );
    const available = container.querySelector<HTMLButtonElement>(".astrid-download-action");
    expect(available?.disabled).toBe(false);
    expect(available?.getAttribute("data-download-state")).toBe("available");
    expect(available?.getAttribute("aria-label")).toBe(t("Download…"));
    await act(async () => {
      available?.click();
    });
    expect(downloads).toBe(1);
    await unmount();
  });

  it("exposes a concise Downloaded tooltip on the hoverable downloaded control", async () => {
    const { container, unmount } = await renderElement(
      <DownloadActionButton record={record({ isPlayable: true })} onDownload={() => {}} />,
    );
    const button = container.querySelector<HTMLButtonElement>(".astrid-download-action");
    expect(button?.disabled).toBe(false);
    expect(button?.getAttribute("aria-disabled")).toBe("true");
    expect(button?.getAttribute("aria-label")).toBe(t("Downloaded"));
    await act(async () => {
      button?.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 400));
    });
    expect(document.querySelector('[role="tooltip"]')?.textContent).toBe(t("Downloaded"));
    await unmount();
  });

  it("aggregates active progress and totals from native records", () => {
    const entries = [
      record({
        downloadID: "a",
        phase: "downloading",
        isPlayable: false,
        bytesDownloaded: 500,
        fileSize: 1000,
        bytesPerSecond: 2048,
        estimatedSecondsRemaining: 30,
      }),
      record({
        downloadID: "b",
        contentID: "movie:other",
        phase: "paused",
        isPlayable: false,
        bytesDownloaded: 250,
        fileSize: 1000,
      }),
      record({ downloadID: "c" }),
    ];
    const summary = summarizeDownloadActivity(entries);
    expect(summary.activeCount).toBe(2);
    expect(summary.downloadingCount).toBe(1);
    expect(summary.pausedCount).toBe(1);
    expect(summary.completedCount).toBe(1);
    expect(summary.aggregateProgress).toBeCloseTo(0.375);
    expect(summary.dockLikePercent).toBe(38);
    expect(summary.indeterminate).toBe(false);
    expect(formatBytes(2048)).toBe("2.0 KB");
    expect(formatSpeed(2048)).toBe(t("{size}/s", { size: "2.0 KB" }));
    expect(formatRemainingTime(120)).toBe(t("{min} min left", { min: "2" }));
  });

  it("formats quality replacement completion, failure and cancellation notices", () => {
    expect(
      qualityOutcomeToast({
        schema: "downloads.qualityOutcome.v1",
        downloadID: "dl-1",
        title: "Heat",
        outcome: "completed",
        quality: "10mbps",
        qualityBitrateKbps: 10000,
        qualityMaxHeight: 1080,
      }),
    ).toEqual({
      message: "The download quality of “Heat” has been changed to Full HD.",
      tone: "success",
      operation: "quality:dl-1",
    });
    expect(
      qualityOutcomeToast({
        schema: "downloads.qualityOutcome.v1",
        downloadID: "dl-1",
        title: "Heat",
        outcome: "failed",
        quality: "10mbps",
        errorMessage: "Original kept.",
      }),
    ).toMatchObject({
      message: "Could not change the download quality of “Heat”. Original kept.",
      tone: "error",
    });
    expect(
      qualityOutcomeToast({
        schema: "downloads.qualityOutcome.v1",
        downloadID: "dl-1",
        title: "Heat",
        outcome: "cancelled",
        quality: "10mbps",
      })?.tone,
    ).toBe("neutral");
  });

  it("shows a subtle progress ring on the Downloads sidebar item", async () => {
    const { container, unmount } = await renderElement(
      <Sidebar
        home={{ id: "home", title: "Home", icon: "home" }}
        secondary={[
          {
            id: "downloads",
            title: "Downloads",
            icon: "download",
            progress: 0.42,
            activityLabel: "1 active download · 42%",
          },
        ]}
        onSelect={() => {}}
      />,
    );
    const ring = container.querySelector('[role="progressbar"]');
    expect(ring?.getAttribute("aria-label")).toBe("1 active download · 42%");
    expect(ring?.getAttribute("aria-valuenow")).toBe("42");
    await unmount();
  });
});

describe("Downloads storage settings", () => {
  async function renderStorage(
    library: DownloadsLibraryState,
    onCommand?: (command: string, payload: unknown) => void,
    overrides: Record<string, unknown> = {},
  ) {
    const commands: { command: string; payload: unknown }[] = [];
    const { receive, bridge } = createShim((request) => {
      commands.push({ command: request.command, payload: request.payload });
      onCommand?.(request.command, request.payload);
      const result =
        request.command in overrides
          ? overrides[request.command]
          : request.command === Commands.downloadsLibrary
            ? library
            : request.command === Commands.downloadsDelete ||
                request.command === Commands.downloadsDeleteAll
              ? { ...library, entries: [] }
              : null;
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const rendered = await renderElement(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <DownloadsStorageSettings />
      </BridgeProvider>,
    );
    return { ...rendered, commands, receive };
  }

  it("shows total storage, free disk space and per-title sizes with deletion options", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        record({ downloadID: "movie", title: "Heat", fileSize: 1000 }),
        record({
          downloadID: "ep-1",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:1",
          kind: "episode",
          title: "Good News About Hell",
          subtitle: "Severance · S1 E1",
          seasonNumber: 1,
          episodeNumber: 1,
          fileSize: 2000,
        }),
        record({
          downloadID: "ep-2",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:2",
          kind: "episode",
          title: "Half Loop",
          subtitle: "Severance · S1 E2",
          seasonNumber: 1,
          episodeNumber: 2,
          fileSize: 3000,
        }),
      ],
      profileBytes: 6000,
      availableDiskBytes: 512 * 1024 * 1024,
      downloadDirectory: "/Users/test/Library/Application Support/Astrid/Downloads",
    };
    const { container, commands, unmount } = await renderStorage(library);
    expect(container.textContent).toContain(t("Downloads storage"));
    expect(container.textContent).toContain(formatBytes(6000));
    expect(container.textContent).toContain(t("Available disk space"));
    expect(container.textContent).toContain("512 MB");
    expect(container.textContent).toContain("Heat");
    expect(container.textContent).toContain("Severance");
    expect(container.textContent).toContain("S1 E2 · Half Loop");
    expect(container.textContent).toContain(formatBytes(5000));
    // A standalone movie is one row, not a group header plus a repeated row.
    expect(container.querySelectorAll(".astrid-storage-item")).toHaveLength(1);
    expect(container.querySelectorAll(".astrid-storage-group")).toHaveLength(1);
    expect(container.querySelectorAll(".astrid-storage-row")).toHaveLength(3);
    expect(
      container.querySelector(".astrid-storage-item .astrid-storage-row__title")?.textContent,
    ).toBe("Heat");
    expect(container.querySelector(".astrid-storage-group__title")?.textContent).toBe("Severance");
    expect(container.querySelector(".astrid-storage-group__title")?.tagName).toBe("H4");
    const text = container.textContent ?? "";
    expect(text.match(/Heat/g)).toHaveLength(1);
    expect(text.match(/Severance/g)).toHaveLength(1);
    expect(
      text.match(new RegExp(formatBytes(1000).replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "g")),
    ).toHaveLength(1);
    expect(container.querySelector(".astrid-storage-group__entries")?.textContent).not.toContain(
      "Severance",
    );
    expect(
      Array.from(container.querySelectorAll(".astrid-storage-row__title")).map(
        (node) => node.textContent,
      ),
    ).toEqual(["Heat", "S1 E1 · Good News About Hell", "S1 E2 · Half Loop"]);
    expect(container.textContent).toContain(
      t("Low disk space. Free up space before starting new downloads."),
    );

    expect(container.textContent).toContain(
      "/Users/test/Library/Application Support/Astrid/Downloads",
    );
    const removeOne = container.querySelector<HTMLButtonElement>(
      `button[aria-label="${t("Remove {title} download", { title: "Heat" })}"]`,
    );
    await act(async () => {
      removeOne?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Remove download?"),
    );
    expect(document.querySelector(".astrid-confirm__message")?.textContent).toBe(
      t("Remove this download from your Mac? You can download it again later."),
    );
    const confirmOne = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent?.trim() === t("Remove Download"));
    await act(async () => {
      confirmOne?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsDelete)).toBe(true);

    expect(commands.some((entry) => entry.command === Commands.downloadsDelete)).toBe(true);
    await unmount();
  });

  it("removes all downloads through the native delete-all command", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [record({ downloadID: "movie", title: "Heat", fileSize: 1000 })],
      profileBytes: 1000,
      availableDiskBytes: 512 * 1024 * 1024,
    };
    const { container, commands, unmount } = await renderStorage(library);
    const removeAll = Array.from(container.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Remove all downloads"),
    );
    await act(async () => {
      removeAll?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Remove all downloads?"),
    );
    const confirmAll = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent?.trim() === t("Remove All"));
    await act(async () => {
      confirmAll?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsDeleteAll)).toBe(true);
    await unmount();
  });

  it("chooses a new download folder and confirms moving existing downloads", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [record({ downloadID: "movie", title: "Heat", fileSize: 1000 })],
      profileBytes: 1000,
      availableDiskBytes: 10 * 1024 * 1024 * 1024,
      downloadDirectory: "/Users/test/Library/Application Support/Astrid/Downloads",
    };
    const movedLibrary: DownloadsLibraryState = {
      ...library,
      downloadDirectory: "/Volumes/Media/Astrid",
      migration: { state: "completed", progress: 1, copiedBytes: 1000, totalBytes: 1000 },
    };
    const { container, commands, receive, unmount } = await renderStorage(library, undefined, {
      [Commands.downloadsChooseDirectory]: {
        cancelled: false,
        path: "/Volumes/Media/Astrid",
        existingDownloadCount: 1,
        existingBytes: 1000,
      },
      [Commands.downloadsSetDirectory]: movedLibrary,
      [Commands.downloadsCancelDirectoryChoice]: library,
    });
    const change = Array.from(container.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Change Folder…"),
    );
    await act(async () => {
      change?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 0));
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsChooseDirectory)).toBe(
      true,
    );
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Move existing downloads to the new folder?"),
    );
    expect(document.querySelector(".astrid-confirm__message")?.textContent).toContain(
      "/Volumes/Media/Astrid",
    );
    const confirm = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent?.trim() === t("Move Downloads"));
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    const move = commands.find((entry) => entry.command === Commands.downloadsSetDirectory);
    expect(move?.payload).toEqual({ migrate: true });
    expect(container.textContent).toContain("/Volumes/Media/Astrid");

    await act(async () => {
      receive({
        event: Events.downloadsLibraryChanged,
        payload: {
          ...library,
          migration: { state: "running", progress: 0.5, copiedBytes: 500, totalBytes: 1000 },
        },
      });
    });
    expect(container.textContent).toContain(t("Moving downloads… 50%"));
    expect(container.querySelector('[aria-label="Moving downloads"]')).not.toBeNull();
    await unmount();
  });
  it("resets a custom folder to the default and reveals it with the Finder icon", async () => {
    const customLibrary: DownloadsLibraryState = {
      ...emptyLibrary,
      downloadDirectory: "/Volumes/Media/Astrid",
      downloadDirectoryIsDefault: false,
      storageAvailable: true,
    };
    const defaultLibrary: DownloadsLibraryState = {
      ...emptyLibrary,
      downloadDirectory: "/Users/test/Library/Application Support/Astrid/Downloads",
      downloadDirectoryIsDefault: true,
      storageAvailable: true,
    };
    const { container, commands, unmount } = await renderStorage(customLibrary, undefined, {
      [Commands.downloadsResetDirectory]: {
        cancelled: false,
        path: defaultLibrary.downloadDirectory,
        existingDownloadCount: 0,
        existingBytes: 0,
        isDefault: true,
      },
      [Commands.downloadsSetDirectory]: defaultLibrary,
      [Commands.downloadsRevealDirectory]: null,
    });
    const buttons = () => Array.from(container.querySelectorAll<HTMLButtonElement>("button"));
    const showInFinder = buttons().find(
      (button) => button.textContent?.trim() === t("Show in Finder"),
    );
    expect(showInFinder).not.toBeUndefined();
    expect(showInFinder?.querySelector("svg path")?.getAttribute("d")).toContain("M11.995 1H5");
    await act(async () => {
      showInFinder?.click();
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsRevealDirectory)).toBe(
      true,
    );

    const reset = buttons().find((button) => button.textContent?.trim() === t("Reset to Default"));
    expect(reset).not.toBeUndefined();
    await act(async () => {
      reset?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 0));
    });
    expect(commands.some((entry) => entry.command === Commands.downloadsResetDirectory)).toBe(true);
    const setDirectory = commands.find((entry) => entry.command === Commands.downloadsSetDirectory);
    expect(setDirectory?.payload).toEqual({ migrate: false });
    expect(container.textContent).toContain(defaultLibrary.downloadDirectory);
    expect(buttons().some((button) => button.textContent?.trim() === t("Reset to Default"))).toBe(
      false,
    );
    await unmount();
  });

  it("confirms moving downloads when resetting a custom folder with existing downloads", async () => {
    const customLibrary: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [record({ downloadID: "movie", title: "Heat", fileSize: 1000 })],
      profileBytes: 1000,
      downloadDirectory: "/Volumes/Media/Astrid",
      downloadDirectoryIsDefault: false,
    };
    const defaultRoot = "/Users/test/Library/Application Support/Astrid/Downloads";
    const { container, commands, unmount } = await renderStorage(customLibrary, undefined, {
      [Commands.downloadsResetDirectory]: {
        cancelled: false,
        path: defaultRoot,
        existingDownloadCount: 1,
        existingBytes: 1000,
        isDefault: true,
      },
      [Commands.downloadsSetDirectory]: {
        ...customLibrary,
        downloadDirectory: defaultRoot,
        downloadDirectoryIsDefault: true,
      },
    });
    const reset = Array.from(container.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Reset to Default"),
    );
    await act(async () => {
      reset?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 0));
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Move existing downloads to the default folder?"),
    );
    expect(document.querySelector(".astrid-confirm__message")?.textContent).toContain(defaultRoot);
    const confirm = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent?.trim() === t("Move Downloads"));
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 220));
    });
    expect(
      commands.find((entry) => entry.command === Commands.downloadsSetDirectory)?.payload,
    ).toEqual({ migrate: true });
    await unmount();
  });

  it("explains unavailable external storage and disables Show in Finder", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      downloadDirectory: "/Volumes/Media/Astrid",
      downloadDirectoryIsDefault: false,
      storageAvailable: false,
      storageIssue:
        "The download folder isn't available. Reconnect the drive or choose another folder in Settings.",
    };
    const { container, receive, unmount } = await renderStorage(library);
    expect(container.textContent).toContain(library.storageIssue);
    const showInFinder = Array.from(container.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Show in Finder"),
    );
    expect(showInFinder?.disabled).toBe(true);
    const reset = Array.from(container.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Reset to Default"),
    );
    expect(reset?.disabled).toBe(false);

    await act(async () => {
      receive({
        event: Events.downloadsLibraryChanged,
        payload: {
          ...library,
          storageAvailable: true,
          storageIssue: undefined,
        },
      });
    });
    expect(container.textContent).not.toContain(library.storageIssue);
    await unmount();
  });

  it("renders a lone downloaded episode as one complete row without a show header", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "movie-active",
          title: "Downloading Film",
          fileSize: 1500,
          isPlayable: false,
          phase: "paused",
        }),
        record({
          downloadID: "ep-single",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:1",
          kind: "episode",
          title: "Good News About Hell",
          subtitle: "Severance · S1 E1",
          seasonNumber: 1,
          episodeNumber: 1,
          fileSize: 2000,
        }),
      ],
      profileBytes: 3500,
      availableDiskBytes: 512 * 1024 * 1024,
    };
    const { container, unmount } = await renderStorage(library);
    expect(container.querySelectorAll(".astrid-storage-item")).toHaveLength(2);
    expect(container.querySelectorAll(".astrid-storage-group")).toHaveLength(0);
    const rows = Array.from(container.querySelectorAll(".astrid-storage-row"));
    expect(rows[0]?.textContent).toContain("Downloading Film");
    expect(rows[0]?.textContent).toContain(formatBytes(1500));
    expect(rows[0]?.textContent).toContain("Paused");
    expect(rows[1]?.querySelector(".astrid-storage-row__title")?.textContent).toBe(
      "Severance · S1 E1 · Good News About Hell",
    );
    expect(rows[1]?.textContent).toContain(formatBytes(2000));
    const text = container.textContent ?? "";
    expect(text.match(/Severance/g)).toHaveLength(1);
    expect(text.match(/Good News About Hell/g)).toHaveLength(1);
    expect(
      text.match(new RegExp(formatBytes(2000).replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "g")),
    ).toHaveLength(1);
    const removeEpisode = container.querySelector<HTMLButtonElement>(
      `button[aria-label="${t("Remove {title} download", {
        title: "Severance · S1 E1 · Good News About Hell",
      })}"]`,
    );
    expect(removeEpisode).not.toBeNull();
    await act(async () => {
      removeEpisode?.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe(
      t("Remove download?"),
    );
    const cancel = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent?.trim() === t("Cancel"));
    await act(async () => {
      cancel?.click();
    });
    await unmount();
  });

  it("groups multiple episodes by show and season without repeating show metadata", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "ep-batch",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:1",
          kind: "episode",
          title: "Good News About Hell",
          subtitle: "Severance · S1 E1",
          seasonNumber: 1,
          episodeNumber: 1,
          fileSize: 1000,
          isPlayable: false,
          phase: "downloading",
        }),
        record({
          downloadID: "ep-2",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:2",
          kind: "episode",
          title: "Half Loop",
          subtitle: "Severance · S1 E2",
          seasonNumber: 1,
          episodeNumber: 2,
          fileSize: 2000,
        }),
        record({
          downloadID: "ep-3",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:3",
          kind: "episode",
          title: "Hello, Ms. Cobel",
          subtitle: "Severance · S2 E1",
          seasonNumber: 2,
          episodeNumber: 1,
          fileSize: 3000,
        }),
      ],
      profileBytes: 6000,
      availableDiskBytes: 512 * 1024 * 1024,
    };
    const { container, unmount } = await renderStorage(library);
    expect(container.querySelectorAll(".astrid-storage-group")).toHaveLength(1);
    expect(container.querySelectorAll(".astrid-storage-item")).toHaveLength(0);
    expect(container.querySelector(".astrid-storage-group__title")?.textContent).toBe("Severance");
    expect(container.querySelector(".astrid-storage-group__size")?.textContent).toBe(
      formatBytes(6000),
    );
    expect(container.querySelectorAll(".astrid-storage-row")).toHaveLength(3);
    expect(
      Array.from(container.querySelectorAll(".astrid-storage-row__title")).map(
        (node) => node.textContent,
      ),
    ).toEqual(["S1 E1 · Good News About Hell", "S1 E2 · Half Loop", "S2 E1 · Hello, Ms. Cobel"]);
    expect(
      Array.from(container.querySelectorAll(".astrid-storage-row__size")).map(
        (node) => node.textContent,
      ),
    ).toEqual([formatBytes(1000), formatBytes(2000), formatBytes(3000)]);
    expect(container.querySelector(".astrid-storage-row__status")?.textContent).toBe(t("Active"));
    const groupText = container.querySelector(".astrid-storage-group")?.textContent ?? "";
    expect(groupText.match(/Severance/g)).toHaveLength(1);
    expect(
      groupText.match(new RegExp(formatBytes(6000).replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "g")),
    ).toHaveLength(1);
    expect(
      container.querySelector(
        `button[aria-label="${t("Remove {title} download", { title: "S2 E1 · Hello, Ms. Cobel" })}"]`,
      ),
    ).not.toBeNull();
    await unmount();
  });

  it("never uses a season label as an episode title in settings", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "legacy-1",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:1",
          kind: "episode",
          title: "Severance",
          subtitle: "Season 5",
          fileSize: 1000,
          bytesDownloaded: 500,
          isPlayable: false,
          phase: "downloading",
        }),
        record({
          downloadID: "legacy-2",
          contentID: "series:severance",
          seriesID: "series:severance",
          episodeID: "episode:2",
          kind: "episode",
          title: "Season 5",
          subtitle: "Season 5",
          fileSize: 2000,
          bytesDownloaded: 0,
          isPlayable: false,
          phase: "paused",
        }),
      ],
      profileBytes: 3000,
    };
    const { container, unmount } = await renderStorage(library);
    const labels = Array.from(container.querySelectorAll(".astrid-storage-row__title")).map(
      (node) => node.textContent,
    );
    expect(labels).toEqual([t("Episode"), t("Episode")]);
    expect(container.querySelector(".astrid-storage-group__title")?.textContent).toBe("Severance");
    expect(container.textContent).not.toContain("Season 5");
    await unmount();
  });

  it("labels a missing completed file in settings without counting it as active", async () => {
    const library: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        record({
          downloadID: "missing",
          title: "Removed Film",
          phase: "missing",
          isPlayable: false,
          bytesDownloaded: 0,
          errorMessage: "The downloaded file was removed from this Mac.",
        }),
      ],
      profileBytes: 0,
    };
    const { container, unmount } = await renderStorage(library);
    expect(container.textContent).toContain("Removed Film");
    expect(container.textContent).toContain(t("File missing"));
    expect(container.textContent).toContain(t("1 file missing"));
    expect(container.textContent).not.toContain(t("1 active"));
    await unmount();
  });

  it("handles an empty library and reacts to library events", async () => {
    const { container, receive, unmount } = await (async () => {
      const commands: { command: string; payload: unknown }[] = [];
      const { receive, bridge } = createShim((request) => {
        commands.push({ command: request.command, payload: request.payload });
        const result = request.command === Commands.downloadsLibrary ? emptyLibrary : null;
        queueMicrotask(() => receive({ id: request.id, ok: true, result }));
      });
      const rendered = await renderElement(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <DownloadsStorageSettings />
        </BridgeProvider>,
      );
      return { ...rendered, receive };
    })();
    expect(container.textContent).toContain(t("No downloads to manage yet."));
    await act(async () => {
      receive({
        event: Events.downloadsLibraryChanged,
        payload: {
          ...emptyLibrary,
          entries: [record({ downloadID: "new", title: "New film", fileSize: 4000 })],
          profileBytes: 4000,
        },
      });
    });
    expect(container.textContent).toContain("New film");
    await unmount();
  });
});
