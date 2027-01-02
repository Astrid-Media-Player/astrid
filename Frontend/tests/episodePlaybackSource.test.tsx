import { act } from "react";
import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands, Events } from "../src/bridge/types";
import type {
  BridgeRequest,
  DownloadEligibility,
  DownloadRecord,
  DownloadsLibraryState,
  EpisodeSummaryPayload,
  SeasonSummaryPayload,
  TitleDetailPayload,
  TitleDetailState,
} from "../src/bridge/types";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";
import { t } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function localEpisodeRecord(): DownloadRecord {
  return {
    downloadID: "dl-ep",
    contentID: "series:severance",
    seriesID: "series:severance",
    episodeID: "episode:s01e01",
    kind: "episode",
    title: "Pilot",
    subtitle: "Severance · S1 E1",
    seasonNumber: 1,
    episodeNumber: 1,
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
  };
}

const season: SeasonSummaryPayload = {
  id: "series:severance-S01",
  seasonNumber: 1,
  title: "Season 1",
  episodeCount: 1,
  airDate: "2022-02-18",
  overview: "",
  isSpecials: false,
  isPlayed: false,
  label: "Season 1",
  playLabel: "Play Season 1",
};

const episode: EpisodeSummaryPayload = {
  id: "episode:s01e01",
  seasonNumber: 1,
  episodeNumber: 1,
  title: "Pilot",
  overview: "The first one.",
  runtimeMinutes: 45,
  airDate: "2022-02-18",
  seriesTitle: "Severance",
  numbering: "S1 E1",
  runtimeLabel: "45 min",
  isPlayed: false,
  isFavorite: false,
  inWatchlist: false,
};

const seriesDetail: TitleDetailPayload = {
  id: "series:severance",
  kind: "series",
  title: "Severance",
  overview: "",
  tagline: "",
  genres: [],
  backdropURL: undefined,
  posterURL: undefined,
  runtimeMinutes: undefined,
  year: 2022,
  contentRating: "TV-MA",
  seasonCount: 1,
  episodeCount: 1,
  airDate: "2022-02-18",
  showStatus: "Returning Series",
  seasonNumber: undefined,
  episodeNumber: undefined,
  seriesID: undefined,
  seriesTitle: "",
  cast: [],
  viewerState: { played: false, isFavorite: false, inWatchlist: false },
  rollup: undefined,
  isSeries: true,
  isEpisode: false,
  hasParentSeries: false,
  isFullyWatched: false,
  isSeriesWatched: false,
  playLabel: "Play",
  playUnavailableReason: undefined,
};

const resumingSeries: TitleDetailPayload = {
  ...seriesDetail,
  playItemID: episode.id,
  playLabel: "Resume",
  seriesResume: {
    title: episode.title,
    episodeLabel: "Season 1 Episode 1",
    seasonNumber: 1,
    episodeNumber: 1,
    fraction: 0.4,
    remainingMinutes: 27,
  },
};

const eligibility: DownloadEligibility = {
  schema: "downloads.eligibility.v1",
  itemID: "series:severance",
  eligible: true,
  qualities: [{ preset: "original" }],
  qualityChoices: [{ preset: "original", available: true }],
  acceptsVersion: true,
  canDownload: true,
  canDownloadSeasons: true,
  canMonitorSeries: true,
  monitoringModes: ["all"],
  availableQualities: [{ preset: "original" }],
};

const emptyLibrary: DownloadsLibraryState = {
  schema: "downloads.library.v1",
  entries: [],
  subscriptions: [],
  totalBytes: 0,
  profileBytes: 0,
  pendingProgressCount: 0,
  isSyncing: false,
};

async function mount(
  library: DownloadsLibraryState,
  serverUnavailable = false,
  {
    detail = seriesDetail,
    openTitle = () => {},
  }: { detail?: TitleDetailPayload; openTitle?: (id: string) => void } = {},
) {
  const requests: BridgeRequest[] = [];
  const state: TitleDetailState = {
    schema: "title.state.v1",
    loading: "loaded",
    itemID: seriesDetail.id,
    detail,
    seasons: [season],
    episodesBySeason: { "1": [episode] },
    isLoadingSeasons: false,
    isLoadingEpisodes: false,
    isLoadingCast: false,
    similar: [],
    isApplyingAction: false,
  };
  const { receive, bridge } = createShim((request) => {
    requests.push(request);
    let result: unknown = null;
    if (request.command === Commands.titleDetail) result = state;
    else if (request.command === Commands.downloadsEligibility) result = eligibility;
    else if (request.command === Commands.downloadsLibrary) result = library;
    queueMicrotask(() => receive({ id: request.id, ok: true, result }));
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <TitleDetailScreen
          itemID={seriesDetail.id}
          openPerson={() => {}}
          openTitle={openTitle}
          serverUnavailable={serverUnavailable}
        />
      </BridgeProvider>,
    );
  });
  await act(async () => {
    await new Promise((resolve) => window.setTimeout(resolve, 0));
  });
  return {
    container,
    root,
    requests,
    receive,
    cleanup: async () => {
      await act(async () => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

async function openSeasonAndEpisodeMenu(container: HTMLElement) {
  await act(async () => {
    container.querySelector<HTMLButtonElement>(".astrid-season-card__open")?.click();
  });
  await act(async () => {
    container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click();
  });
}

function menuItem(label: string): HTMLButtonElement | undefined {
  return Array.from(document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]')).find(
    (button) => button.textContent?.trim() === label,
  );
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Current episode in series detail", () => {
  it("opens the resolved episode separately from resuming series playback", async () => {
    const episodeID = "episode:double";
    const opened: string[] = [];
    const h = await mount(emptyLibrary, false, {
      detail: {
        ...resumingSeries,
        playItemID: episodeID,
        seriesResume: {
          title: "Crossing the Line",
          episodeLabel: "The Lost Voyages Episodes 4–5",
          seasonNumber: 2,
          episodeNumber: 4,
          episodeNumberEnd: 5,
          fraction: 0.4,
          remainingMinutes: 72,
        },
      },
      openTitle: (id) => opened.push(id),
    });
    const card = h.container.querySelector(".astrid-detail__resume");
    const title = card?.querySelector<HTMLButtonElement>("h2 button");
    const resume = card?.querySelector<HTMLButtonElement>('button[data-variant="primary"]');
    const progress = card?.querySelector('[role="progressbar"]');

    expect(card?.textContent).toContain("The Lost Voyages Episodes 4–5");
    expect(title?.textContent).toBe("Crossing the Line");
    expect(resume?.textContent).toBe("Resume");
    expect(resume?.getAttribute("aria-label")).toBe("Resume Crossing the Line");
    expect(progress?.getAttribute("aria-valuenow")).toBe("40");
    expect(progress?.getAttribute("aria-valuetext")).toBe("40% watched");
    expect(card?.textContent).toContain("1h 12m left");

    await act(async () => title?.click());
    expect(opened).toEqual([episodeID]);
    expect(h.requests.some(({ command }) => command === Commands.titlePlay)).toBe(false);
    expect(h.requests.some(({ command }) => command === Commands.downloadsPlay)).toBe(false);

    await act(async () => resume?.click());
    expect(opened).toEqual([episodeID]);
    expect(
      h.requests
        .filter(({ command }) => command === Commands.titlePlay)
        .map(({ payload }) => payload),
    ).toEqual([{ itemID: seriesDetail.id, target: "primary" }]);
    await h.cleanup();
  });

  it("keeps episode navigation and resume when the metadata and progress are missing", async () => {
    const opened: string[] = [];
    const h = await mount(emptyLibrary, false, {
      detail: { ...resumingSeries, seriesResume: {} },
      openTitle: (id) => opened.push(id),
    });
    const card = h.container.querySelector(".astrid-detail__resume");
    const title = card?.querySelector<HTMLButtonElement>("h2 button");
    expect(title?.textContent).toBe("Episode details");
    expect(card?.querySelector(".astrid-detail__resume-numbering")).toBeNull();
    expect(card?.querySelector(".astrid-detail__resume-time")).toBeNull();
    expect(card?.querySelector('button[data-variant="primary"]')?.textContent).toBe("Resume");
    await act(async () => title?.click());
    expect(opened).toEqual([episode.id]);
    await h.cleanup();
  });

  it("keeps navigation and local playback without showing server progress for a download", async () => {
    const opened: string[] = [];
    const h = await mount({ ...emptyLibrary, entries: [localEpisodeRecord()] }, false, {
      detail: resumingSeries,
      openTitle: (id) => opened.push(id),
    });
    const card = h.container.querySelector(".astrid-detail__resume");
    const title = card?.querySelector<HTMLButtonElement>("h2 button");
    const play = card?.querySelector<HTMLButtonElement>('button[data-variant="primary"]');
    expect(card?.textContent).toContain("Season 1 Episode 1");
    expect(play?.textContent).toBe("Play Download");
    expect(card?.querySelector('[role="progressbar"]')).toBeNull();
    expect(card?.textContent).not.toContain("27 min left");
    await act(async () => title?.click());
    expect(opened).toEqual([episode.id]);
    expect(h.requests.some(({ command }) => command === Commands.downloadsPlay)).toBe(false);
    await act(async () => play?.click());
    expect(
      h.requests
        .filter(({ command }) => command === Commands.downloadsPlay)
        .map(({ payload }) => payload),
    ).toEqual([{ downloadID: "dl-ep" }]);
    expect(h.requests.some(({ command }) => command === Commands.titlePlay)).toBe(false);

    const playOptions = card?.querySelector<HTMLButtonElement>('[aria-label="Play options"]');
    await act(async () => playOptions?.click());
    const fromServer = menuItem(t("Play from Server"));
    expect(fromServer).toBeDefined();
    await act(async () => fromServer?.click());
    expect(
      h.requests
        .filter(({ command }) => command === Commands.titlePlay)
        .map(({ payload }) => payload),
    ).toEqual([{ itemID: seriesDetail.id, target: "primary", source: "server" }]);
    await h.cleanup();
  });
});

describe("Episode listing playback source", () => {
  it("keeps local playback as the default and sends an explicit server source choice", async () => {
    const h = await mount({
      ...emptyLibrary,
      entries: [localEpisodeRecord()],
      profileBytes: 1000,
    });
    await act(async () => {
      h.container.querySelector<HTMLButtonElement>(".astrid-season-card__open")?.click();
    });
    const localPlay = h.container.querySelector<HTMLButtonElement>(".astrid-episode__still");
    expect(localPlay?.getAttribute("aria-label")).toBe("Play Download · S1 E1 · Pilot");
    await act(async () => {
      localPlay?.click();
    });
    expect(
      h.requests
        .filter((request) => request.command === Commands.downloadsPlay)
        .map((request) => request.payload),
    ).toEqual([{ downloadID: "dl-ep" }]);

    await act(async () => {
      h.container.querySelector<HTMLButtonElement>(".astrid-episode__more")?.click();
    });
    const server = menuItem(t("Play from Server"));
    expect(server).not.toBeUndefined();
    expect(server?.querySelector("svg")).not.toBeNull();
    expect(menuItem(t("Play offline"))).toBeUndefined();
    await act(async () => {
      server?.click();
    });
    expect(
      h.requests
        .filter((request) => request.command === Commands.downloadsPlay)
        .map((request) => request.payload),
    ).toEqual([{ downloadID: "dl-ep" }, { downloadID: "dl-ep", source: "server" }]);
    expect(h.requests.some((request) => request.command === Commands.titlePlay)).toBe(false);
    await h.cleanup();
  });

  it("hides Play from server until a playable local download exists", async () => {
    const h = await mount(emptyLibrary);
    await openSeasonAndEpisodeMenu(h.container);
    expect(menuItem(t("Play from Server"))).toBeUndefined();
    await h.cleanup();

    const missing = await mount({
      ...emptyLibrary,
      entries: [
        {
          ...localEpisodeRecord(),
          phase: "missing",
          isPlayable: false,
        },
      ],
      profileBytes: 0,
    });
    await openSeasonAndEpisodeMenu(missing.container);
    expect(menuItem(t("Play from Server"))).toBeUndefined();
    await missing.cleanup();
  });

  it("disables server playback while offline and re-enables it on restoration", async () => {
    const h = await mount({
      ...emptyLibrary,
      entries: [localEpisodeRecord()],
      profileBytes: 1000,
    });
    await act(async () => {
      h.receive({
        event: Events.connectionInterrupted,
        payload: { schema: "connection.interrupted.v1", playbackPreserved: false },
      });
    });
    await openSeasonAndEpisodeMenu(h.container);
    const disabled = menuItem(t("Play from Server"));
    expect(disabled).not.toBeUndefined();
    expect(disabled?.disabled).toBe(true);
    expect(disabled?.getAttribute("aria-disabled")).toBe("true");
    await act(async () => {
      disabled?.click();
    });
    expect(
      h.requests.some(
        (request) =>
          request.command === Commands.downloadsPlay &&
          (request.payload as { source?: string }).source === "server",
      ),
    ).toBe(false);

    await act(async () => {
      h.receive({
        event: Events.connectionRestored,
        payload: { schema: "connection.restored.v1", playbackReacquired: false },
      });
    });
    const enabled = menuItem(t("Play from Server"));
    expect(enabled?.disabled).toBe(false);
    await act(async () => {
      enabled?.click();
    });
    expect(
      h.requests
        .filter((request) => request.command === Commands.downloadsPlay)
        .map((request) => request.payload),
    ).toEqual([{ downloadID: "dl-ep", source: "server" }]);
    await h.cleanup();
  });

  it("respects an initial snapshot reporting the server unavailable", async () => {
    const h = await mount(
      { ...emptyLibrary, entries: [localEpisodeRecord()], profileBytes: 1000 },
      true,
    );
    await openSeasonAndEpisodeMenu(h.container);
    const server = menuItem(t("Play from Server"));
    expect(server?.disabled).toBe(true);
    await h.cleanup();
  });
});
