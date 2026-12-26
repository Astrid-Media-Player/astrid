import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { EpisodeRow } from "../src/features/detail/TitleDetailScreen";
import type { DownloadRecord, TitleDetailState } from "../src/bridge/types";
import { AppearanceContext, type Appearance } from "../src/appearance";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Events } from "../src/bridge/types";
import { t } from "../src/i18n";

function episode(overrides: Partial<TitleDetailState["episodesBySeason"][string][number]> = {}) {
  return {
    id: "episode:s01e01",
    seasonNumber: 1,
    episodeNumber: 1,
    title: "Pilot",
    overview: "The first one.",
    runtimeMinutes: 45,
    airDate: "2022-02-18",
    stillURL: "https://example.invalid/s01e01.jpg",
    seriesTitle: "Severance",
    numbering: "S1 E1",
    runtimeLabel: "45 min",
    isPlayed: false,
    isFavorite: false,
    inWatchlist: false,
    ...overrides,
  };
}

const noop = () => {};

function renderRowMarkup(element: React.ReactElement): string {
  const container = document.createElement("div");
  const root = createRoot(container);
  try {
    act(() => root.render(element));
    return container.innerHTML;
  } finally {
    act(() => root.unmount());
  }
}

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

describe("EpisodeRow", () => {
  it("keeps episode details available without offering playback for a missing file", () => {
    const html = renderRowMarkup(
      <EpisodeRow episode={episode({ hasReadableFile: false })} onOpen={noop} onPlay={noop} />,
    );
    expect(html).toContain("View S1 E1: Pilot");
    expect(html).toContain("This episode is not available");
    expect(html).not.toContain("astrid-episode__still--play");
    expect(html).not.toContain("astrid-episode__still-veil");
  });

  it("labels the thumbnail for playback and the title for episode details", () => {
    const html = renderRowMarkup(
      <EpisodeRow episode={episode()} onOpen={noop} onPlay={noop} onToggleWatched={noop} />,
    );
    expect(html).toMatch(
      /<button[^>]*astrid-episode__still--play[^>]*aria-label="Play episode · S1 E1 · Pilot"/,
    );
    expect(html).toContain("astrid-episode__still-veil");
    expect(html).toMatch(
      /<button[^>]*astrid-episode__title--play[^>]*aria-label="View S1 E1: Pilot"[^>]*>Pilot<\/button>/,
    );
  });

  it("shows an empty check when unwatched and a filled green check when watched", () => {
    const unwatched = renderRowMarkup(
      <EpisodeRow episode={episode()} onOpen={noop} onPlay={noop} onToggleWatched={noop} />,
    );
    expect(unwatched).toContain('data-watched="false"');
    expect(unwatched).toContain("astrid-tooltip");
    expect(unwatched).toContain('data-tooltip="Not watched yet"');
    expect(unwatched).not.toContain("astrid-episode__still-progress");

    const watched = renderRowMarkup(
      <EpisodeRow
        episode={episode({ isPlayed: true })}
        onOpen={noop}
        onPlay={noop}
        onToggleWatched={noop}
      />,
    );
    expect(watched).toContain('data-watched="true"');
    expect(watched).toContain('data-tooltip="Watched"');
  });

  it("plays from the thumbnail and opens details from the title", () => {
    let opened = 0;
    let played = 0;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <EpisodeRow
          episode={episode()}
          onOpen={() => {
            opened += 1;
          }}
          onPlay={() => {
            played += 1;
          }}
          onToggleWatched={noop}
        />,
      );
    });
    act(() => container.querySelector<HTMLButtonElement>(".astrid-episode__still")?.click());
    expect(played).toBe(1);
    expect(opened).toBe(0);
    act(() => container.querySelector<HTMLButtonElement>(".astrid-episode__title")?.click());
    expect(opened).toBe(1);
    expect(played).toBe(1);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("offers an ellipsis menu trigger for the episode", () => {
    const html = renderRowMarkup(
      <EpisodeRow episode={episode()} onOpen={noop} onPlay={noop} onToggleWatched={noop} />,
    );
    expect(html).toContain("astrid-episode__more");
    expect(html).toContain('aria-haspopup="menu"');
    expect(html).toContain('aria-label="Options for S1 E1: Pilot"');
    expect(html).not.toContain(" title=");
  });

  it("hides the progress bar once the episode is watched", () => {
    const html = renderRowMarkup(
      <EpisodeRow
        episode={episode({
          isPlayed: true,
          progress: {
            played: false,
            isInProgress: true,
            positionSeconds: 600,
            durationSeconds: 2700,
            fraction: 0.22,
          },
        })}
        onOpen={noop}
        onPlay={noop}
        onToggleWatched={noop}
      />,
    );
    expect(html).not.toContain("astrid-episode__still-progress");
  });

  it("draws a progress bar for a partially watched episode", () => {
    const html = renderRowMarkup(
      <EpisodeRow
        episode={episode({
          progress: {
            played: false,
            isInProgress: true,
            positionSeconds: 600,
            durationSeconds: 2700,
            fraction: 0.222,
            resumePosition: 600,
          },
        })}
        onOpen={noop}
        onPlay={noop}
        onToggleWatched={noop}
      />,
    );
    expect(html).toContain("astrid-episode__still-progress");
    expect(html).toMatch(/width:\s*22%/);
  });

  it("hides an unwatched episode's still and description when the profile asks", () => {
    const appearance: Appearance = {
      "catalog.hide_unwatched_episode_images": true,
      "catalog.hide_unwatched_episode_overviews": true,
    };
    const html = renderRowMarkup(
      <AppearanceContext.Provider value={appearance}>
        <EpisodeRow
          episode={episode({ stillIsEpisodeStill: true })}
          onOpen={noop}
          onPlay={noop}
          onToggleWatched={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(html).toContain("astrid-spoiler-image");
    expect(html).not.toContain("The first one.");
  });

  it("shows a started episode's still, description and non-still fallback artwork", () => {
    const appearance: Appearance = {
      "catalog.hide_unwatched_episode_images": true,
      "catalog.hide_unwatched_episode_overviews": true,
    };
    const started = renderRowMarkup(
      <AppearanceContext.Provider value={appearance}>
        <EpisodeRow
          episode={episode({
            stillIsEpisodeStill: true,
            progress: {
              played: false,
              isInProgress: true,
              positionSeconds: 60,
              durationSeconds: 2700,
            },
          })}
          onOpen={noop}
          onPlay={noop}
          onToggleWatched={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(started).not.toContain("astrid-spoiler-image");
    expect(started).toContain("The first one.");
    const seriesArtwork = renderRowMarkup(
      <AppearanceContext.Provider value={appearance}>
        <EpisodeRow
          episode={episode({ stillIsEpisodeStill: false })}
          onOpen={noop}
          onPlay={noop}
          onToggleWatched={noop}
        />
      </AppearanceContext.Provider>,
    );
    expect(seriesArtwork).not.toContain("astrid-spoiler-image");
  });

  it("ignores a single click on the watched icon and stops it reaching the card", () => {
    let toggled = 0;
    let cardClicks = 0;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <div
          onClick={() => {
            cardClicks += 1;
          }}
        >
          <EpisodeRow
            episode={episode()}
            onOpen={noop}
            onPlay={noop}
            onToggleWatched={() => {
              toggled += 1;
            }}
          />
        </div>,
      );
    });
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    act(() => check.click());
    expect(toggled).toBe(0);
    expect(cardClicks).toBe(0);
    expect(check.getAttribute("data-watched")).toBe("false");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("toggles watched only on a double-click and stops the event propagating", () => {
    let toggled = 0;
    let opened = 0;
    let played = 0;
    let cardClicks = 0;
    let cardDoubleClicks = 0;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <div
          onClick={() => {
            cardClicks += 1;
          }}
          onDoubleClick={() => {
            cardDoubleClicks += 1;
          }}
        >
          <EpisodeRow
            episode={episode()}
            onOpen={() => {
              opened += 1;
            }}
            onPlay={() => {
              played += 1;
            }}
            onToggleWatched={() => {
              toggled += 1;
            }}
          />
        </div>,
      );
    });
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    act(() => {
      check.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
    });
    expect(toggled).toBe(1);
    expect(opened).toBe(0);
    expect(played).toBe(0);
    expect(cardClicks).toBe(0);
    expect(cardDoubleClicks).toBe(0);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("collapses rapid repeated double-clicks while the watched request is in flight", async () => {
    let toggled = 0;
    let finish!: () => void;
    const pending = new Promise<void>((resolve) => {
      finish = resolve;
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <EpisodeRow
          episode={episode()}
          onOpen={noop}
          onPlay={noop}
          onToggleWatched={() => {
            toggled += 1;
            return pending;
          }}
        />,
      );
    });
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    await act(async () => {
      check.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
    });
    expect(toggled).toBe(1);
    expect(check.getAttribute("data-pending")).toBe("true");
    expect(check.getAttribute("aria-busy")).toBe("true");
    await act(async () => {
      check.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
      check.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
    });
    expect(toggled).toBe(1);
    await act(async () => {
      finish();
      await pending;
    });
    expect(check.getAttribute("data-pending")).toBeNull();
    expect(check.getAttribute("aria-busy")).toBeNull();
    await act(async () => {
      check.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
    });
    expect(toggled).toBe(2);
    await act(async () => {
      finish();
    });
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("clears the pending state when a watched request fails", async () => {
    let toggled = 0;
    let reject!: (error: unknown) => void;
    const pending = new Promise<void>((_resolve, rejectPromise) => {
      reject = rejectPromise;
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <EpisodeRow
          episode={episode()}
          onOpen={noop}
          onPlay={noop}
          onToggleWatched={() => {
            toggled += 1;
            return pending;
          }}
        />,
      );
    });
    const check = container.querySelector<HTMLElement>(".astrid-episode__check")!;
    await act(async () => {
      check.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
    });
    expect(check.getAttribute("data-pending")).toBe("true");
    await act(async () => {
      reject(new Error("refused"));
      await pending.catch(() => {});
    });
    expect(check.getAttribute("data-pending")).toBeNull();
    expect(check.getAttribute("data-watched")).toBe("false");
    await act(async () => {
      check.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
    });
    expect(toggled).toBe(2);
    await act(async () => {
      reject(new Error("refused"));
      await pending.catch(() => {});
    });
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});

function downloadedRecord(overrides: Partial<DownloadRecord> = {}): DownloadRecord {
  return {
    downloadID: "dl-1",
    contentID: "series:severance",
    episodeID: "episode:s01e01",
    kind: "episode",
    title: "Pilot",
    quality: "original",
    effectiveQuality: "original",
    deliveryFormat: "original",
    serverStatus: "completed",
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

describe("EpisodeRow playback source menu", () => {
  async function openMenu(props: Partial<Parameters<typeof EpisodeRow>[0]> = {}) {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <EpisodeRow
          episode={episode()}
          onOpen={noop}
          onPlay={noop}
          onToggleWatched={noop}
          {...props}
        />,
      );
    });
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click();
    });
    return {
      container,
      root,
      cleanup: async () => {
        await act(async () => root.unmount());
        document.body.innerHTML = "";
      },
    };
  }

  function item(): HTMLButtonElement | undefined {
    return Array.from(document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]')).find(
      (button) => button.textContent?.trim() === t("Play from server"),
    );
  }

  it("offers Play from server only for a playable download and invokes it", async () => {
    let serverPlays = 0;
    const mounted = await openMenu({
      offlineRecord: downloadedRecord(),
      onPlayPreferred: noop,
      onPlayServer: () => {
        serverPlays += 1;
      },
    });
    const server = item();
    expect(server).not.toBeUndefined();
    expect(server?.querySelector("svg")).not.toBeNull();
    await act(async () => {
      server?.click();
    });
    expect(serverPlays).toBe(1);
    await mounted.cleanup();

    const withoutDownload = await openMenu({ onPlayPreferred: noop });
    expect(item()).toBeUndefined();
    await withoutDownload.cleanup();

    const missing = await openMenu({
      offlineRecord: downloadedRecord({ phase: "missing", isPlayable: false }),
      onPlayPreferred: noop,
    });
    expect(item()).toBeUndefined();
    await missing.cleanup();
  });

  it("disables Play from server when the server is unavailable", async () => {
    let serverPlays = 0;
    const mounted = await openMenu({
      offlineRecord: downloadedRecord(),
      onPlayPreferred: noop,
      serverUnavailable: true,
      onPlayServer: () => {
        serverPlays += 1;
      },
    });
    const server = item();
    expect(server?.disabled).toBe(true);
    expect(server?.getAttribute("aria-disabled")).toBe("true");
    await act(async () => {
      server?.click();
    });
    expect(serverPlays).toBe(0);
    await mounted.cleanup();
  });

  it("follows connection interruption and restoration events", async () => {
    let serverPlays = 0;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const { receive, bridge } = createShim(() => {});
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <EpisodeRow
            episode={episode()}
            onOpen={noop}
            onPlay={noop}
            onToggleWatched={noop}
            offlineRecord={downloadedRecord()}
            onPlayPreferred={noop}
            onPlayServer={() => {
              serverPlays += 1;
            }}
          />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({
        event: Events.connectionInterrupted,
        payload: { schema: "connection.interrupted.v1", playbackPreserved: false },
      });
    });
    await act(async () => {
      container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click();
    });
    expect(item()?.disabled).toBe(true);
    await act(async () => {
      receive({
        event: Events.connectionRestored,
        payload: { schema: "connection.restored.v1", playbackReacquired: false },
      });
    });
    expect(item()?.disabled).toBe(false);
    await act(async () => {
      item()?.click();
    });
    expect(serverPlays).toBe(1);
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });
});

it("renders the inline download control for available and downloaded states", () => {
  const downloadable = renderRowMarkup(
    <EpisodeRow
      episode={episode()}
      onOpen={noop}
      onPlay={noop}
      onDownload={noop}
      onToggleWatched={noop}
    />,
  );
  expect(downloadable).toContain("astrid-episode__download");
  expect(downloadable).toContain("Download…");
  expect(downloadable).toContain('data-download-state="available"');

  const record = {
    downloadID: "dl-1",
    contentID: "series:severance",
    episodeID: "episode:s01e01",
    kind: "episode",
    title: "Pilot",
    quality: "original",
    effectiveQuality: "original",
    deliveryFormat: "original",
    serverStatus: "completed",
    phase: "ready" as const,
    fileSize: 1000,
    bytesDownloaded: 1000,
    createdAt: "2026-01-01T00:00:00Z",
    updatedAt: "2026-01-01T00:00:00Z",
    isPlayable: true,
    pendingDelete: false,
    retrying: false,
  };
  const downloaded = renderRowMarkup(
    <EpisodeRow
      episode={episode()}
      onOpen={noop}
      onPlay={noop}
      onPlayPreferred={noop}
      offlineRecord={record}
      onDownload={noop}
      onToggleWatched={noop}
    />,
  );
  expect(downloaded).toContain('data-download-state="downloaded"');
  expect(downloaded).toContain("Downloaded");
  expect(downloaded).toContain('aria-label="Play Download"');
});
