import { ToastHost } from "../src/components/common/Toast";
import { libraryTerms, LibraryTermsProvider } from "../src/libraryTerms";
import { act } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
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
  TitleDetailPayload,
  TitleDetailState,
} from "../src/bridge/types";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";
import { t } from "../src/i18n";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function episodeDetail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return {
    id: "episode:spooks-s05e10",
    kind: "episode",
    title: "Aftermath",
    overview: "The team faces the fallout.",
    tagline: "",
    genres: [],
    backdropURL: undefined,
    posterURL: undefined,
    runtimeMinutes: 60,
    year: undefined,
    contentRating: "TV-MA",
    seasonCount: undefined,
    episodeCount: undefined,
    airDate: "2010-10-18",
    showStatus: "",
    seasonNumber: 5,
    episodeNumber: 10,
    episodeLabel: "Series 5 Episode 10",
    seriesID: "series:spooks",
    seriesTitle: "Spooks",
    cast: [],
    viewerState: { played: false, isFavorite: false, inWatchlist: false },
    rollup: undefined,
    isSeries: false,
    isEpisode: true,
    hasParentSeries: true,
    isFullyWatched: false,
    isSeriesWatched: false,
    playLabel: "Play Episode",
    playUnavailableReason: undefined,
    ...overrides,
  };
}

function seriesDetail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
  return {
    ...episodeDetail(),
    id: "series:spooks",
    kind: "series",
    title: "Spooks",
    year: 2002,
    seasonCount: 1,
    episodeCount: 2,
    airDate: "",
    showStatus: "Returning Series",
    seasonNumber: undefined,
    episodeNumber: undefined,
    seriesID: undefined,
    seriesTitle: "",
    isSeries: true,
    isEpisode: false,
    hasParentSeries: false,
    playLabel: "Play",
    ...overrides,
  };
}

function state(
  detail: TitleDetailPayload,
  seasons: TitleDetailState["seasons"] = [],
): TitleDetailState {
  return {
    schema: "title.state.v1",
    loading: "loaded",
    itemID: detail.id,
    detail,
    seasons,
    episodesBySeason: {},
    isLoadingSeasons: false,
    isLoadingEpisodes: false,
    isLoadingCast: false,
    similar: [],
    isApplyingAction: false,
  };
}

const qualities = [
  { preset: "original" },
  { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 },
];

const eligibility: DownloadEligibility = {
  schema: "downloads.eligibility.v1",
  itemID: "episode:spooks-s05e10",
  eligible: true,
  qualities,
  qualityChoices: [
    { preset: "original", available: true },
    { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080, available: true },
  ],
  acceptsVersion: true,
  canDownload: true,
  canDownloadSeasons: true,
  canMonitorSeries: true,
  monitoringModes: ["all"],
  availableQualities: qualities,
};

function localEpisodeRecord(): DownloadRecord {
  return {
    downloadID: "dl-ep",
    contentID: "series:spooks",
    seriesID: "series:spooks",
    episodeID: "episode:spooks-s05e10",
    kind: "episode",
    title: "Aftermath",
    subtitle: "Spooks · S5 E10",
    seasonNumber: 5,
    episodeNumber: 10,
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
  detail: TitleDetailPayload,
  library: DownloadsLibraryState,
  eligibilityOverride: DownloadEligibility = eligibility,
  seasons: TitleDetailState["seasons"] = [],
  terminology = libraryTerms(),
  overrides: Record<string, unknown> = {},
  onOpenDownloads?: () => void,
) {
  const requests: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    requests.push(request);
    let result: unknown = null;
    if (request.command in overrides) result = overrides[request.command];
    else if (request.command === Commands.titleDetail) result = state(detail, seasons);
    else if (request.command === Commands.downloadsEligibility) result = eligibilityOverride;
    else if (request.command === Commands.downloadsLibrary) result = library;
    else if (request.command === Commands.downloadsCreate) result = { created: 1, skipped: 0 };
    queueMicrotask(() => receive({ id: request.id, ok: true, result }));
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <LibraryTermsProvider value={terminology}>
          <TitleDetailScreen
            itemID={detail.id}
            openPerson={() => {}}
            openTitle={() => {}}
            onOpenDownloads={onOpenDownloads}
          />
        </LibraryTermsProvider>
        <ToastHost />
      </BridgeProvider>,
    );
  });
  await act(async () => {
    await new Promise((resolve) => window.setTimeout(resolve, 0));
  });
  return { container, root, requests, receive };
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Title page download actions", () => {
  it.each([
    ["waiting", true],
    ["paused", true],
    ["failed", true],
    ["ready", false],
  ] as const)(
    "shows Open Downloads for a %s season transfer when manageable",
    async (phase, manageable) => {
      const openDownloads = vi.fn();
      const { container, root } = await mount(
        seriesDetail(),
        {
          ...emptyLibrary,
          entries: [{ ...localEpisodeRecord(), phase, isPlayable: phase === "ready" }],
        },
        eligibility,
        [
          {
            id: "season:spooks-s05",
            seasonNumber: 5,
            title: "Season 5",
            episodeCount: 2,
            airDate: "",
            overview: "",
            isSpecials: false,
            isPlayed: false,
            label: "Season 5",
            playLabel: "Play Season 5",
          },
        ],
        libraryTerms(),
        {},
        openDownloads,
      );
      act(() => {
        container
          .querySelector(".astrid-season-card__open")
          ?.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true }));
      });
      const items = Array.from(
        document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu [role=menuitem]"),
      );
      expect(items.length).toBeGreaterThan(0);
      const action = items.find((item) => item.textContent?.trim() === t("Open Downloads"));
      expect(Boolean(action)).toBe(manageable);
      act(() => action?.click());
      expect(openDownloads).toHaveBeenCalledTimes(manageable ? 1 : 0);
      act(() => root.unmount());
    },
  );

  it("places an icon-only download button after Mark watched and opens the options dialog", async () => {
    const detail = episodeDetail();
    const { container, root, requests } = await mount(detail, emptyLibrary);
    const labels = Array.from(
      container.querySelectorAll<HTMLButtonElement>(".astrid-detail__actions button"),
    ).map((button) => button.getAttribute("aria-label") ?? button.textContent?.trim());
    const watchedIndex = labels.indexOf(t("Mark as watched"));
    const downloadIndex = labels.indexOf(t("Download…"));
    expect(watchedIndex).toBeGreaterThanOrEqual(0);
    expect(downloadIndex).toBeGreaterThan(watchedIndex);
    const downloadButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Download…")}"]`,
    );
    expect(downloadButton?.textContent).toBe("");
    expect(downloadButton?.getAttribute("data-icon-only")).toBe("true");

    await act(async () => {
      downloadButton?.click();
    });
    expect(document.body.textContent).toContain(t("Download options"));
    expect(document.body.textContent).toContain(t("Best quality"));
    expect(document.body.textContent).toContain(t("Full HD"));
    expect(document.body.textContent).not.toContain("Mbps");
    const confirm = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent?.trim() === t("Download episode"),
    );
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 0));
    });
    const create = requests.find((request) => request.command === Commands.downloadsCreate);
    expect(create?.payload).toEqual({
      itemID: "episode:spooks-s05e10",
      quality: "original",
    });
    await act(async () => root.unmount());
  });

  it("shows the downloaded state only through the download button and plays the local copy", async () => {
    const detail = episodeDetail();
    const { container, root, requests } = await mount(detail, {
      ...emptyLibrary,
      entries: [localEpisodeRecord()],
      profileBytes: 1000,
    });
    expect(container.querySelector(".astrid-detail__downloaded")).toBeNull();
    expect(container.textContent).not.toContain(t("Available offline"));
    expect(document.body.textContent).not.toContain("Downloaded on this Mac");
    const downloadButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Downloaded")}"]`,
    );
    expect(downloadButton?.disabled).toBe(false);
    expect(downloadButton?.getAttribute("aria-disabled")).toBe("true");
    expect(downloadButton?.textContent).toBe("");
    expect(downloadButton?.querySelector("svg")).not.toBeNull();
    const playButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[data-variant="primary"]`,
    );
    expect(playButton?.textContent).toContain(t("Play Download"));
    await act(async () => {
      playButton?.click();
    });
    const play = requests.find((request) => request.command === Commands.downloadsPlay);
    expect(play?.payload).toEqual({ downloadID: "dl-ep" });
    expect(requests.some((request) => request.command === Commands.titlePlay)).toBe(false);

    const playOptions = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Play options")}"]`,
    );
    expect(playOptions).not.toBeNull();
    await act(async () => {
      playOptions?.click();
    });
    const items = Array.from(document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]')).map(
      (button) => button.textContent?.trim(),
    );
    expect(items).toContain(t("Play from Server"));
    expect(items).not.toContain(t("Play offline"));
    const online = Array.from(
      document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]'),
    ).find((button) => button.textContent?.trim() === t("Play from Server"));
    await act(async () => {
      online?.click();
    });
    const serverPlay = requests.find((request) => request.command === Commands.titlePlay);
    expect(serverPlay).toBeDefined();
    expect(serverPlay?.payload).toMatchObject({
      itemID: detail.id,
      target: "primary",
      source: "server",
    });
    expect(requests.some((request) => request.command === Commands.downloadsCreate)).toBe(false);
    await act(async () => root.unmount());
  });

  it("shows the downloaded state through the download button on a movie", async () => {
    const detail: TitleDetailPayload = {
      ...seriesDetail(),
      id: "movie:heat",
      kind: "movie",
      title: "Heat",
      year: 1995,
      seasonCount: undefined,
      episodeCount: undefined,
      seriesID: undefined,
      seriesTitle: "",
      isSeries: false,
      isEpisode: false,
      hasParentSeries: false,
      playLabel: "Play",
    };
    const movieRecord: DownloadRecord = {
      ...localEpisodeRecord(),
      downloadID: "dl-movie",
      contentID: "movie:heat",
      seriesID: undefined,
      episodeID: undefined,
      kind: "movie",
      title: "Heat",
      subtitle: undefined,
      seasonNumber: undefined,
      episodeNumber: undefined,
    };
    const { container, root } = await mount(detail, {
      ...emptyLibrary,
      entries: [movieRecord],
      profileBytes: 1000,
    });
    expect(container.querySelector(".astrid-detail__downloaded")).toBeNull();
    const downloadButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Downloaded")}"]`,
    );
    expect(downloadButton?.getAttribute("aria-disabled")).toBe("true");
    expect(downloadButton?.disabled).toBe(false);
    const playButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[data-variant="primary"]`,
    );
    expect(playButton?.textContent).toContain(t("Play Download"));
    await act(async () => root.unmount());
  });

  it("shows the downloaded state through the download button for a fully downloaded show", async () => {
    const detail = seriesDetail({
      playItemID: "episode:spooks-s05e10",
      episodeCount: 2,
    });
    const first = {
      ...localEpisodeRecord(),
      downloadID: "dl-ep-9",
      episodeID: "episode:spooks-s05e9",
      title: "Episode 9",
    };
    const second = {
      ...localEpisodeRecord(),
      downloadID: "dl-ep-10",
      episodeID: "episode:spooks-s05e10",
    };
    const { container, root } = await mount(detail, {
      ...emptyLibrary,
      entries: [first, second],
      profileBytes: 2000,
    });
    expect(container.querySelector(".astrid-detail__downloaded")).toBeNull();
    const downloadButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Downloaded")}"]`,
    );
    expect(downloadButton?.getAttribute("aria-disabled")).toBe("true");
    expect(downloadButton?.getAttribute("data-download-state")).toBe("downloaded");
    const playButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[data-variant="primary"]`,
    );
    expect(playButton?.textContent).toContain(t("Play Download"));
    await act(async () => root.unmount());
  });

  it("offers Change Quality from the title menu and sends the replacement quality", async () => {
    const detail = episodeDetail();
    const local = localEpisodeRecord();
    const options = {
      schema: "downloads.qualityOptions.v1" as const,
      downloadID: "dl-ep",
      currentQuality: { preset: "original" },
      runtimeSeconds: 3600,
      qualityChoices: [
        { preset: "original", available: true },
        { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080, available: true },
      ],
      playbackCeiling: 1080,
      maxSourceHeight: 1080,
      canChange: true,
    };
    const changedLibrary: DownloadsLibraryState = {
      ...emptyLibrary,
      entries: [
        {
          ...local,
          replacement: {
            quality: "10mbps",
            state: "preparing",
            bytesDownloaded: 0,
            totalBytes: 1000,
          },
        },
      ],
      profileBytes: 1000,
    };
    const { container, root, requests } = await mount(
      detail,
      { ...emptyLibrary, entries: [local], profileBytes: 1000 },
      eligibility,
      [],
      libraryTerms(),
      {
        [Commands.downloadsQualityOptions]: options,
        [Commands.downloadsChangeQuality]: changedLibrary,
      },
    );
    const titleOptions = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Title options")}"]`,
    );
    await act(async () => {
      titleOptions?.click();
    });
    const change = Array.from(
      document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]'),
    ).find((button) => button.textContent?.trim() === t("Change Quality…"));
    expect(change).not.toBeUndefined();
    await act(async () => {
      change?.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    expect(document.body.textContent).toContain(t("Change Quality"));
    expect(document.body.textContent).toContain(
      t("Current quality: {quality}", { quality: t("Best quality") }),
    );
    const radios = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    );
    expect(radios.map((input) => input.value)).toEqual(["10mbps"]);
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
      requests.find((request) => request.command === Commands.downloadsChangeQuality)?.payload,
    ).toEqual({ downloadID: "dl-ep", quality: "10mbps" });
    await act(async () => root.unmount());
  });

  it("restores the normal download action when a completed file is missing", async () => {
    const detail = episodeDetail();
    const missingRecord: DownloadRecord = {
      ...localEpisodeRecord(),
      phase: "missing",
      isPlayable: false,
      bytesDownloaded: 0,
      errorMessage:
        "The downloaded file was removed from this Mac. Download it again to watch offline.",
    };
    const { container, root, requests } = await mount(detail, {
      ...emptyLibrary,
      entries: [missingRecord],
      profileBytes: 0,
    });
    expect(container.querySelector(".astrid-detail__downloaded")).toBeNull();
    const playButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[data-variant="primary"]`,
    );
    expect(playButton?.textContent).not.toContain(t("Play Download"));
    const downloadButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Download again")}"]`,
    );
    expect(downloadButton).not.toBeNull();
    expect(downloadButton?.disabled).toBe(false);
    await act(async () => {
      downloadButton?.click();
    });
    expect(document.body.textContent).toContain(t("Download options"));
    await act(async () => root.unmount());
    expect(requests.length).toBeGreaterThan(0);
  });

  it("does not duplicate the download action in the title options menu", async () => {
    const detail = episodeDetail();
    const { container, root } = await mount(detail, emptyLibrary);
    const options = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Title options")}"]`,
    );
    await act(async () => {
      options?.click();
    });
    const items = Array.from(document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]')).map(
      (button) => button.textContent?.trim(),
    );
    expect(items).not.toContain(t("Download…"));
    await act(async () => root.unmount());
  });

  it("puts monitoring choices in an explained nested dropdown with a calendar icon", async () => {
    const detail = seriesDetail();
    const monitorEligibility: DownloadEligibility = {
      ...eligibility,
      itemID: "series:spooks",
      qualities: [{ preset: "original" }],
      qualityChoices: [{ preset: "original", available: true }],
      availableQualities: [{ preset: "original" }],
      monitoringModes: ["all", "future", "latest_season", "specific_seasons"],
    };
    const terminology = libraryTerms([
      { kind: "movies", name: "Films" },
      { kind: "tvShows", name: "TV Shows" },
    ]);
    const { container, root, requests } = await mount(
      detail,
      emptyLibrary,
      monitorEligibility,
      [],
      terminology,
    );
    const options = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Title options")}"]`,
    );
    await act(async () => {
      options?.click();
    });
    const monitor = Array.from(
      document.querySelectorAll<HTMLButtonElement>('[role="menuitem"]'),
    ).find((button) => button.textContent?.trim() === t("Download Automatically"));
    expect(monitor).not.toBeUndefined();
    expect(monitor?.getAttribute("aria-haspopup")).toBe("menu");
    expect(monitor?.querySelector("svg")).not.toBeNull();
    await act(async () => {
      monitor?.click();
    });
    const submenu = document.querySelector(".astrid-context-submenu");
    expect(submenu?.textContent).toContain(t("Future Episodes"));
    expect(submenu?.textContent).toContain(
      t(
        "Choose which episodes of this {library} to download as they arrive. Pause or stop this in Downloads.",
        { library: "TV Show" },
      ),
    );
    expect(submenu?.textContent).toContain(
      t("Download new episodes of this {library} as they are added.", {
        library: "TV Show",
      }),
    );
    const future = Array.from(
      submenu?.querySelectorAll<HTMLButtonElement>('[role="menuitem"]') ?? [],
    ).find((button) =>
      button.textContent?.includes(
        t("Download new episodes of this {library} as they are added.", {
          library: "TV Show",
        }),
      ),
    );
    await act(async () => {
      future?.click();
    });
    const create = requests.find(
      (request) => request.command === Commands.downloadsSubscriptionCreate,
    );
    expect(create?.payload).toMatchObject({
      seriesID: "series:spooks",
      mode: "future",
      deleteWatched: false,
      maxStorageBytes: 0,
    });
    await act(async () => root.unmount());
  });
  it("starts a download immediately when only one quality is offered", async () => {
    const detail = episodeDetail();
    const singleEligibility: DownloadEligibility = {
      ...eligibility,
      qualities: [{ preset: "original" }],
      qualityChoices: [{ preset: "original", available: true }],
      availableQualities: [{ preset: "original" }],
    };
    const { container, root, requests } = await mount(detail, emptyLibrary, singleEligibility);
    const downloadButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Download…")}"]`,
    );
    await act(async () => {
      downloadButton?.click();
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 0));
    });
    expect(document.body.textContent).not.toContain(t("Download options"));
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe(
      "“Spooks · Series 5 Episode 10 · Aftermath” has been added to your downloads.",
    );
    const create = requests.find((request) => request.command === Commands.downloadsCreate);
    expect(create?.payload).toEqual({
      itemID: "episode:spooks-s05e10",
      quality: "original",
    });
    await act(async () => root.unmount());
  });

  it("describes a deferred request without claiming the download started", async () => {
    const { container, root } = await mount(
      episodeDetail(),
      emptyLibrary,
      {
        ...eligibility,
        qualities: [{ preset: "original" }],
        qualityChoices: [{ preset: "original", available: true }],
        availableQualities: [{ preset: "original" }],
      },
      [],
      libraryTerms(),
      { [Commands.downloadsCreate]: { created: 0, skipped: 0, queued: true } },
    );
    const button = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[aria-label="${t("Download…")}"]`,
    );
    expect(button).not.toBeNull();
    await act(async () => button?.click());
    expect(document.querySelector(".astrid-toast__message")?.textContent).toBe(
      "“Spooks · Series 5 Episode 10 · Aftermath” is waiting for the server. You can manage it in Downloads.",
    );
    await act(async () => root.unmount());
  });

  it("plays the downloaded copy from the main Play button when one is available", async () => {
    const detail = episodeDetail();
    const { container, root, requests } = await mount(detail, {
      ...emptyLibrary,
      entries: [localEpisodeRecord()],
      profileBytes: 1000,
    });
    const playButton = container.querySelector<HTMLButtonElement>(
      `.astrid-detail__actions button[data-variant="primary"]`,
    );
    await act(async () => {
      playButton?.click();
    });
    const play = requests.find((request) => request.command === Commands.downloadsPlay);
    expect(play?.payload).toEqual({ downloadID: "dl-ep" });
    expect(requests.some((request) => request.command === Commands.titlePlay)).toBe(false);
    await act(async () => root.unmount());
  });
  it("reflects queued, downloading and downloaded states from native library events without a refresh", async () => {
    const detail = episodeDetail();
    const { container, root, receive } = await mount(detail, emptyLibrary);
    await act(async () => {
      receive({
        event: Events.downloadsLibraryChanged,
        payload: {
          ...emptyLibrary,
          entries: [
            {
              ...localEpisodeRecord(),
              downloadID: "dl-new",
              phase: "waiting",
              serverStatus: "queued",
              isPlayable: false,
              fileSize: 0,
              bytesDownloaded: 0,
            },
          ],
        },
      });
    });
    let button = container.querySelector<HTMLButtonElement>(".astrid-download-action");
    expect(button?.getAttribute("data-download-state")).toBe("queued");
    expect(button?.disabled).toBe(true);

    await act(async () => {
      receive({
        event: Events.downloadsLibraryChanged,
        payload: {
          ...emptyLibrary,
          entries: [
            {
              ...localEpisodeRecord(),
              downloadID: "dl-new",
              phase: "downloading",
              serverStatus: "downloading",
              isPlayable: false,
              fileSize: 1000,
              bytesDownloaded: 400,
              bytesPerSecond: 2048,
              estimatedSecondsRemaining: 30,
            },
          ],
        },
      });
    });
    button = container.querySelector<HTMLButtonElement>(".astrid-download-action");
    expect(button?.getAttribute("data-download-state")).toBe("downloading");
    expect(button?.getAttribute("aria-busy")).toBe("true");
    expect(button?.querySelector(".astrid-circular-progress")).not.toBeNull();

    await act(async () => {
      receive({
        event: Events.downloadsLibraryChanged,
        payload: {
          ...emptyLibrary,
          entries: [localEpisodeRecord()],
        },
      });
    });
    button = container.querySelector<HTMLButtonElement>(".astrid-download-action");
    expect(button?.getAttribute("data-download-state")).toBe("downloaded");
    expect(button?.getAttribute("aria-label")).toBe(t("Downloaded"));
    await act(async () => root.unmount());
  });
});
