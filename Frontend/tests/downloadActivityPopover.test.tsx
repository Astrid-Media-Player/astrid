import { act } from "react";
import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type { AppStateSnapshot, DownloadRecord, DownloadsLibraryState } from "../src/bridge/types";
import { Sidebar } from "../src/components/layout/Sidebar";
import { DownloadActivityButton } from "../src/features/downloads/DownloadActivityButton";
import { HomeShell } from "../src/features/home/HomeShell";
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
    serverStatus: "queued",
    phase: "downloading",
    fileSize: 1000,
    bytesDownloaded: 420,
    createdAt: "2026-01-01T00:00:00Z",
    updatedAt: "2026-01-01T00:00:00Z",
    isPlayable: false,
    pendingDelete: false,
    retrying: false,
    ...overrides,
  };
}

const queuedEpisode = record({
  downloadID: "dl-ep-2",
  contentID: "series:severance",
  seriesID: "series:severance",
  episodeID: "episode:2",
  kind: "episode",
  title: "Half Loop",
  subtitle: "Severance · S1 E2",
  seasonNumber: 1,
  episodeNumber: 2,
  phase: "waiting",
  serverStatus: "queued",
  queuePosition: 2,
  fileSize: 2000,
  bytesDownloaded: 0,
});

const pausedEpisode = record({
  downloadID: "dl-ep-1",
  contentID: "series:severance",
  seriesID: "series:severance",
  episodeID: "episode:1",
  kind: "episode",
  title: "Good News About Hell",
  subtitle: "Severance · S1 E1",
  seasonNumber: 1,
  episodeNumber: 1,
  phase: "paused",
  serverStatus: "paused",
  fileSize: 1000,
  bytesDownloaded: 250,
});

async function renderElement(element: React.ReactElement) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const render = async (next: React.ReactElement) => {
    await act(async () => {
      root.render(next);
    });
  };
  await render(element);
  return {
    container,
    render,
    unmount: async () => {
      await act(async () => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Download activity popover", () => {
  it("shows a download request waiting for the server even before a registry row exists", async () => {
    const rendered = await renderElement(
      <DownloadActivityButton
        entries={[]}
        pendingRegistrations={[
          {
            id: "registration:heat",
            title: "Heat",
            message: "Your account has reached its download limit.",
          },
        ]}
        onViewDownloads={() => undefined}
      />,
    );
    const trigger = rendered.container.querySelector<HTMLButtonElement>(
      ".astrid-download-activity__trigger",
    );
    expect(trigger).not.toBeNull();
    await act(async () => trigger?.click());
    const dialog = document.querySelector('[role="dialog"]');
    expect(dialog?.textContent).toContain("1 queued");
    expect(dialog?.textContent).toContain("Heat");
    expect(dialog?.textContent).toContain("Your account has reached its download limit.");
    expect(dialog?.querySelector("[role='progressbar']")).toBeNull();
    await rendered.unmount();
  });

  it("opens from the sidebar ring with queue counts, titles and individual progress", async () => {
    const entries = [record(), queuedEpisode, pausedEpisode];
    const viewed: number[] = [];
    const rendered = await renderElement(
      <DownloadActivityButton
        entries={entries}
        activityLabel="3 active downloads · 42%"
        onViewDownloads={() => viewed.push(1)}
      />,
    );
    const trigger = rendered.container.querySelector<HTMLButtonElement>(
      ".astrid-download-activity__trigger",
    );
    expect(trigger?.getAttribute("aria-label")).toBe(
      "Show download activity, 3 active downloads · 42%",
    );
    expect(trigger?.getAttribute("aria-haspopup")).toBe("dialog");
    expect(trigger?.getAttribute("aria-expanded")).toBe("false");
    expect(trigger?.querySelector(".astrid-circular-progress")).not.toBeNull();
    expect(document.querySelector('[role="dialog"]')).toBeNull();

    await act(async () => {
      trigger?.click();
    });
    expect(trigger?.getAttribute("aria-expanded")).toBe("true");
    const dialog = document.querySelector<HTMLDivElement>('[role="dialog"]');
    expect(dialog?.className).toContain("astrid-activity-popover");
    expect(dialog?.getAttribute("aria-label")).toBe(t("Downloads"));
    expect(dialog?.textContent).toContain(t("Downloads"));
    expect(dialog?.textContent).toContain("1 active · 1 queued · 1 paused");
    expect(dialog?.textContent).toContain("Heat");
    expect(dialog?.textContent).toContain("Half Loop");
    expect(dialog?.textContent).toContain("Severance · S1 E2");
    expect(dialog?.textContent).toContain("Good News About Hell");
    expect(dialog?.textContent).toContain("42%");
    expect(dialog?.textContent).toContain("25%");
    expect(dialog?.textContent).toContain(t("Downloading"));
    expect(dialog?.textContent).toContain(t("Queued · position {position}", { position: "2" }));
    expect(dialog?.textContent).toContain(t("Paused"));

    const rows = dialog?.querySelectorAll(".astrid-download-activity-row") ?? [];
    expect(rows).toHaveLength(3);
    expect(
      dialog?.querySelectorAll(".astrid-download-activity-row [role='progressbar']"),
    ).toHaveLength(3);
    expect(rows[0]?.querySelector("[role='progressbar']")?.getAttribute("aria-valuenow")).toBe(
      "42",
    );
    expect(
      rows[1]?.querySelector("[role='progressbar']")?.getAttribute("aria-valuenow"),
    ).toBeNull();
    expect(rows[2]?.querySelector("[role='progressbar']")?.getAttribute("aria-valuenow")).toBe(
      "25",
    );

    const viewButton = Array.from(dialog?.querySelectorAll<HTMLButtonElement>("button") ?? []).find(
      (button) => button.textContent?.trim() === t("View Downloads"),
    );
    expect(viewButton).toBeDefined();
    await act(async () => {
      viewButton?.click();
    });
    expect(viewed).toEqual([1]);
    expect(document.querySelector('[role="dialog"]')).toBeNull();
    expect(trigger?.getAttribute("aria-expanded")).toBe("false");
    await rendered.unmount();
  });

  it("updates progress in place, scrolls a long queue and dismisses like server activity", async () => {
    const onView = () => {};
    const many = Array.from({ length: 8 }, (_, index) =>
      record({
        downloadID: `dl-${index}`,
        title: `Movie ${index + 1}`,
        fileSize: 1000,
        bytesDownloaded: 100 * (index + 1),
      }),
    );
    const rendered = await renderElement(
      <DownloadActivityButton entries={many} onViewDownloads={onView} />,
    );
    const trigger = rendered.container.querySelector<HTMLButtonElement>(
      ".astrid-download-activity__trigger",
    );
    await act(async () => {
      trigger?.click();
    });
    const dialog = document.querySelector<HTMLDivElement>('[role="dialog"]');
    const list = dialog?.querySelector<HTMLUListElement>(".astrid-activity-popover__body");
    expect(list?.className).toContain("astrid-activity-list");
    expect(list?.querySelectorAll("li")).toHaveLength(8);
    expect(dialog?.querySelector(".astrid-activity-popover__header")).not.toBeNull();
    expect(dialog?.querySelector(".astrid-activity-popover__footer")).not.toBeNull();
    const firstRow = list?.querySelector("li");

    const updated = many.map((item, index) =>
      index === 0 ? { ...item, bytesDownloaded: 600 } : item,
    );
    await rendered.render(<DownloadActivityButton entries={updated} onViewDownloads={onView} />);
    expect(document.querySelector('[role="dialog"]')).not.toBeNull();
    expect(list?.querySelector("li")).toBe(firstRow);
    expect(list?.textContent).toContain("60%");

    await act(async () => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    expect(document.querySelector('[role="dialog"]')).toBeNull();

    await act(async () => {
      trigger?.click();
    });
    expect(document.querySelector('[role="dialog"]')).not.toBeNull();
    await act(async () => {
      document.body.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(document.querySelector('[role="dialog"]')).toBeNull();

    await act(async () => {
      trigger?.click();
    });
    await act(async () => {
      trigger?.click();
    });
    expect(document.querySelector('[role="dialog"]')).toBeNull();
    await rendered.unmount();
  });

  it("shows a hover/focus tooltip and never duplicates the sidebar ring", async () => {
    const viewed: number[] = [];
    const rendered = await renderElement(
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
        destinationAccessory={(destination) =>
          destination.id === "downloads" ? (
            <DownloadActivityButton
              entries={[record()]}
              activityLabel={destination.activityLabel}
              onViewDownloads={() => viewed.push(1)}
            />
          ) : null
        }
      />,
    );
    expect(rendered.container.querySelector(".astrid-sidebar__progress")).toBeNull();
    const trigger = rendered.container.querySelector<HTMLButtonElement>(
      ".astrid-download-activity__trigger",
    );
    await act(async () => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Tab" }));
      trigger?.dispatchEvent(new FocusEvent("focusin", { bubbles: true }));
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 380));
    });
    const tooltip = document.querySelector('[role="tooltip"]');
    expect(tooltip?.textContent).toBe("1 active download · 42%");
    await act(async () => {
      trigger?.dispatchEvent(new FocusEvent("focusout", { bubbles: true }));
    });
    await rendered.unmount();
  });

  it("selects the Downloads destination from the row button without the popover trigger navigating", async () => {
    const selected: string[] = [];
    const viewed: number[] = [];
    const rendered = await renderElement(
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
        onSelect={(id) => selected.push(id)}
        destinationAccessory={(destination) => (
          <DownloadActivityButton
            entries={[record()]}
            activityLabel={destination.activityLabel}
            onViewDownloads={() => viewed.push(1)}
          />
        )}
      />,
    );
    const trigger = rendered.container.querySelector<HTMLButtonElement>(
      ".astrid-download-activity__trigger",
    );
    await act(async () => {
      trigger?.click();
    });
    expect(selected).toEqual([]);
    expect(document.querySelector('[role="dialog"]')).not.toBeNull();
    const viewButton = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("View Downloads"),
    );
    await act(async () => {
      viewButton?.click();
    });
    expect(viewed).toEqual([1]);
    expect(selected).toEqual([]);

    const row = rendered.container.querySelector<HTMLButtonElement>(
      ".astrid-sidebar__secondary .astrid-sidebar__row",
    );
    await act(async () => {
      row?.click();
    });
    expect(selected).toEqual(["downloads"]);
    await rendered.unmount();
  });

  it("opens from the HomeShell sidebar and navigates to the Downloads page", async () => {
    const library: DownloadsLibraryState = {
      schema: "downloads.library.v1",
      entries: [record()],
      subscriptions: [],
      totalBytes: 1000,
      profileBytes: 1000,
      pendingProgressCount: 0,
      isSyncing: false,
    };
    const snapshot: AppStateSnapshot = {
      schema: "app.state.v1",
      stage: "home",
      server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
      account: { id: "a1", username: "laura", isAdministrator: false, canCurateMetadata: false },
      profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
    };
    const { receive, bridge } = createShim((request) => {
      let result: unknown;
      switch (request.command) {
        case Commands.homeLayout:
          result = {
            schema: "home.state.v1",
            loading: "loaded",
            profile: snapshot.profile,
            accountName: snapshot.account?.username,
            libraries: [{ id: "lib-movies", name: "Films", kind: "movies" }],
            librariesLoaded: true,
            rows: [],
          };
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
        case Commands.downloadsLibrary:
          result = library;
          break;
        case Commands.downloadsCapability:
          result = {
            schema: "downloads.capability.v2",
            availability: "available",
            qualities: [{ preset: "original" }],
            canDownload: true,
            canDownloadSeasons: true,
            canMonitorSeries: true,
          };
          break;
        case Commands.downloadsArtwork:
          result = null;
          break;
        default:
          break;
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
          <HomeShell snapshot={snapshot} />
        </BridgeProvider>,
      );
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    const trigger = container.querySelector<HTMLButtonElement>(
      ".astrid-download-activity__trigger",
    );
    expect(trigger).not.toBeNull();
    await act(async () => {
      trigger?.click();
    });
    expect(document.querySelector(".astrid-download-activity-popover")?.textContent).toContain(
      "Heat",
    );
    const viewButton = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("View Downloads"),
    );
    await act(async () => {
      viewButton?.click();
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    expect(document.querySelector(".astrid-download-activity-popover")).toBeNull();
    expect(container.querySelector(".astrid-sidebar__row[data-selected]")?.textContent).toContain(
      t("Downloads"),
    );
    await act(async () => root.unmount());
    container.remove();
  });
});
