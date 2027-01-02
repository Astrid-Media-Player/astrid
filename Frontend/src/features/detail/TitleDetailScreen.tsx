import { createTitleActionQueue } from "./titleActionQueue";
import { useOptimisticFlags } from "../../hooks/useOptimisticFlags";
import { AudiobookDetailView } from "./AudiobookDetailView";
import { errorMessage } from "../../bridge/client";
import { useLibraryTerms } from "../../libraryTerms";
import { SearchInput } from "../../components/forms/SearchInput";
import { DialogPresence } from "../../components/common/DialogPresence";
import { measureBackdropHeight } from "./measureBackdropHeight";
import { UpcomingEpisodes } from "./UpcomingEpisodes";
import { ExpandableText } from "../../components/common/ExpandableText";
import { EpisodeNavigator } from "./EpisodeNavigator";
import { personalMenuItems } from "./personalMenuItems";
import { TitleBoxSet } from "./TitleBoxSet";
import { TitleClips } from "./TitleClips";
import { TitleTrackRows, TitleTrackSkeleton } from "./TitleTrackRows";
import type { TitleTrackChoice } from "../../bridge/types";
import { Tooltip } from "../../components/common/Tooltip";
import { Button } from "../../components/common/Button";
import { useAppearance } from "../../appearance";
import type { ReactNode } from "react";
import { useEffect, useMemo, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type {
  CastMemberPayload,
  CatalogCardPayload,
  DownloadCreateResult,
  DownloadEligibility,
  DownloadPlaybackSource,
  PersonalSupport,
  DownloadQualityChoice,
  DownloadQualityOptionsPayload,
  DownloadRecord,
  DownloadsLibraryState,
  PlaybackStateSnapshot,
  SeasonSummaryPayload,
  TitleDetailPayload,
  TitleDetailState,
  TitleThemeMusicPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { useCatalogChangeRefresh } from "../../hooks/useCatalogItemEvents";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { useItemRefreshBusy } from "../metadata/useItemMetadataRefresh";
import { PosterRow } from "../../components/media/PosterCard";
import { ContentRatingBadge } from "../../components/media/ContentRatingBadge";
import { GenreList } from "../../components/media/GenreList";
import { YearLink } from "../../components/media/YearLink";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { PlayDisc } from "../../components/media/PlayDisc";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { HorizontalScroller } from "../../components/media/HorizontalScroller";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Icon, type IconName } from "../../components/common/Icon";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { StateView } from "../../components/common/StateView";
import { Skeleton } from "../../components/common/Skeleton";
import { reasonFrom, sentence } from "../../components/common/toastMessages";
import { showToast } from "../../components/common/toasts";
import { formatCount, formatDate, formatPercent, t } from "../../i18n";
import { TitleCollectionsRow } from "../collections";
import type { CollectionOpenTarget } from "../collections";
import { artworkSource } from "../../utils/artworkSource";
import type { CalendarTarget } from "../home/calendar";
import {
  SPOILER_IMAGE_CLASS,
  episodeSpoilerPrefs,
  episodeSummaryWatchState,
  hidesEpisodeImage,
  hidesEpisodeOverview,
  isEpisodeUnwatched,
  titleDetailWatchState,
} from "../../episodeSpoilers";
import { advisoryAgePresentation, showsAdvisoryAge } from "../../advisoryAge";
import {
  DownloadActionButton,
  availableDownloadControl,
  downloadRequestedToast,
  combinedDownloadControl,
  downloadControlForRecord,
  isLiveTransfer,
  monitorModeDetail,
  monitorModeLabel,
  qualityLabel,
  unavailableDetail,
} from "../downloads";
import type { DownloadControlModel } from "../downloads";
import { DownloadDialog } from "../downloads/DownloadDialog";
import { useDownloadArtwork } from "../downloads/downloadArtwork";
import { useServerUnavailable } from "../../hooks/useServerUnavailable";
import {
  downloadPlayRequest,
  PLAY_FROM_SERVER_MENU_ID,
  playFromServerMenuItem,
} from "../player/playbackSource";
import type { DownloadDialogChoice, DownloadDialogTarget } from "../downloads/DownloadDialog";

export function TitleDetailScreen({
  itemID,
  expectedKind,
  openPerson,
  openTitle,
  onTitleLoaded,
  onBackdrop,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onWatchlistChanged,
  onFavoriteChanged,
  onEditMetadata,
  onMatch,
  onEditItemMetadata,
  onMatchItem,
  onRefreshMetadata,
  onRefreshItemMetadata,
  openCollection,
  openCalendar,
  onSelectGenre,
  onOpenDownloads,
  serverUnavailable,
}: {
  itemID: string;
  /** What the card that opened this said it was, for the loading page. */
  expectedKind?: CatalogCardPayload["kind"];
  openPerson: (personID: string, name: string) => void;
  openTitle: (itemID: string) => void;
  /** Opens the title's originating library filtered by one of its genres. */
  onSelectGenre?: (genre: string, kind: string) => void;
  /** Opens a collection from the "Also in" row. */
  openCollection?: (target: CollectionOpenTarget) => void;
  /** Opens the release calendar on an upcoming episode's day and entry. */
  openCalendar?: (target: CalendarTarget) => void;
  onTitleLoaded?: (title: Pick<CatalogCardPayload, "id" | "kind">) => void;
  /** Hands the title's backdrop and header height to the shell, which paints
   * it as a header wash behind the toolbar and header/cast block. */
  onBackdrop?: (
    itemID: string,
    url: string | undefined,
    headerHeight: number | undefined,
    posterURL?: string,
  ) => void;
  playCard?: (card: CatalogCardPayload) => void;
  playFromBeginning?: (card: CatalogCardPayload) => void;
  toggleFavorite?: (card: CatalogCardPayload) => void;
  toggleWatchlist?: (card: CatalogCardPayload) => void;
  /** A watchlist write for one item was confirmed by the server: the shell
   * updates the shared card flags so every poster card showing that item
   * (its context menu's Add / Remove to Watchlist) follows along at once. */
  onWatchlistChanged?: (itemID: string, inWatchlist: boolean) => void;
  /** A favourites write for one item was confirmed by the server: the shell
   * updates the shared card flags (and drops stale listings) so every card
   * showing that item follows along at once. */
  onFavoriteChanged?: (itemID: string, isFavorite: boolean) => void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  /** Right-click "Match…" when the account may curate metadata. */
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
  /** Curator actions for the title itself ("Refresh Metadata" / "Edit Metadata…" / "Match…"). */
  onEditItemMetadata?: (itemID: string) => void;
  onMatchItem?: (itemID: string) => void;
  /** Per-item "Refresh Metadata" for the title, a season or an episode. */
  onRefreshItemMetadata?: (itemID: string, title: string) => void;
  /** Opens Downloads, where a waiting, paused or failed download is managed. */
  onOpenDownloads?: () => void;
  /** Native connection-interruption snapshot: server playback is disabled. */
  serverUnavailable?: boolean;
}) {
  const bridge = useBridge();
  const isServerUnavailable = useServerUnavailable(serverUnavailable);
  const title = useCommandState<TitleDetailState>(
    Commands.titleDetail,
    { itemID, force: true },
    itemID,
  );
  const activeItemIDRef = useRef(itemID);
  activeItemIDRef.current = itemID;
  const titleDataRef = useRef<TitleDetailState | undefined>(title.data);
  titleDataRef.current = title.data;
  const latestWatchedRevisionRef = useRef<number | undefined>(undefined);
  const terminology = useLibraryTerms();
  const [downloadEligibility, setDownloadEligibility] = useState<DownloadEligibility>();
  const [downloadRevision, setDownloadRevision] = useState(0);
  const [downloadDialog, setDownloadDialog] = useState<DownloadDialogTarget | null>(null);
  const [dialogEligibility, setDialogEligibility] = useState<DownloadEligibility>();
  const [qualityDialog, setQualityDialog] = useState<{
    downloadID: string;
    options: DownloadQualityOptionsPayload;
    target: DownloadDialogTarget;
  } | null>(null);
  const dialogRequest = useRef(0);
  const createInFlight = useRef<Set<string>>(new Set());
  const downloadsLibrary = useCommandState<DownloadsLibraryState>(Commands.downloadsLibrary, {
    refresh: false,
  });
  useBridgeEvent(Events.downloadsCapabilityChanged, () =>
    setDownloadRevision((revision) => revision + 1),
  );
  useBridgeEvent<DownloadsLibraryState>(Events.downloadsLibraryChanged, downloadsLibrary.replace);
  useEffect(() => {
    dialogRequest.current += 1;
    setDownloadDialog(null);
    setDialogEligibility(undefined);
    setQualityDialog(null);
  }, [itemID]);
  const [pendingWatched, setPendingWatched] = useState<boolean>();
  const { flags, setFlag } = useOptimisticFlags();
  const [enqueueAction] = useState(createTitleActionQueue);
  useEffect(() => setPendingWatched(undefined), [itemID]);
  const [pendingWatchedEpisodes, setPendingWatchedEpisodes] = useState<Set<string>>(new Set());
  const episodeWatchedInFlight = useRef<Map<string, symbol>>(new Map());
  useEffect(() => {
    episodeWatchedInFlight.current.clear();
    setPendingWatchedEpisodes(new Set());
    latestWatchedRevisionRef.current = undefined;
  }, [itemID]);
  useEffect(() => {
    if (title.data?.itemID !== itemID) return;
    const revision = title.data.watchedRevision;
    if (revision === undefined) return;
    if (
      latestWatchedRevisionRef.current === undefined ||
      revision > latestWatchedRevisionRef.current
    ) {
      latestWatchedRevisionRef.current = revision;
    }
  }, [itemID, title.data?.itemID, title.data?.watchedRevision]);
  const [openSeason, setOpenSeason] = useState<number | null>(null);
  const [revealedOverviewID, setRevealedOverviewID] = useState<string | null>(null);
  useEffect(() => setRevealedOverviewID(null), [itemID]);

  const detail = title.data?.detail;
  const downloadItemID = title.data?.itemID === itemID ? detail?.id : undefined;
  useEffect(() => {
    if (!downloadItemID) {
      setDownloadEligibility(undefined);
      return;
    }
    let cancelled = false;
    bridge
      .send<DownloadEligibility>(Commands.downloadsEligibility, { itemID })
      .then((result) => {
        if (!cancelled) setDownloadEligibility(result);
      })
      .catch(() => {
        if (!cancelled) setDownloadEligibility(undefined);
      });
    return () => {
      cancelled = true;
    };
  }, [bridge, downloadItemID, downloadRevision, itemID]);
  const [tracks, setTracks] = useState<TitleTrackChoice>();
  const personalSupport = useCommandState<PersonalSupport>(Commands.personalSupport, {});
  useEffect(() => setTracks(undefined), [itemID, detail?.playItemID]);
  const detailKind = title.data?.itemID === itemID ? detail?.kind : undefined;
  useEffect(() => {
    if (detailKind) onTitleLoaded?.({ id: itemID, kind: detailKind });
  }, [itemID, detailKind, onTitleLoaded]);
  const overview = detail?.overview?.trim() ?? "";
  const detailRefreshing = useItemRefreshBusy(detail?.id);
  // A confirmed artwork change for this item swaps its poster, backdrop (the
  // header wash), season cards and episode stills in place, without re-reading
  // the page. Hooks are called before any early return below.
  const appearance = useAppearance();
  const spoilerPrefs = episodeSpoilerPrefs(appearance);
  const detailWatchState = detail ? titleDetailWatchState(detail) : undefined;
  const hideEpisodePoster =
    detail?.isEpisode === true &&
    detailWatchState !== undefined &&
    hidesEpisodeImage(spoilerPrefs, detailWatchState, detail.posterIsEpisodeStill);
  const hideEpisodeBackdrop =
    detail?.isEpisode === true &&
    detailWatchState !== undefined &&
    hidesEpisodeImage(spoilerPrefs, detailWatchState, detail.backdropIsEpisodeStill);
  const [failedLogo, setFailedLogo] = useState<string>();
  // By title, so that a renewed address does not fade the same logo in again.
  const [shownLogo, setShownLogo] = useState<string>();
  const detailPosterImage = useArtworkImage(itemID, "poster", detail?.posterURL);
  const detailBackdropImage = useArtworkImage(itemID, "backdrop", detail?.backdropURL);

  useBridgeEvent(Events.seriesInvalidated, () => {
    if (detailKind === "series" || !detailKind) void title.refresh({ itemID });
  });

  // The server's catalog changed. Native re-reads this title only when the
  // change named it, or could have touched any title.
  useCatalogChangeRefresh(() => title.sync({ itemID }));

  // When playback ends or stops, re-read the page quietly so the Play label,
  // watched flags and episode progress follow the server — without replacing
  // the page with a skeleton or resetting its scroll position.
  useBridgeEvent<PlaybackStateSnapshot>(Events.playbackState, (state) => {
    if (state.mode === "hidden") {
      void title.refresh({ itemID, force: true });
    }
  });
  // Another client's playback stop landed (realtime `user_state`), or this
  // session's stop settled: the page's playback state may have moved.
  usePlaybackChangeRefresh(() => title.refresh({ itemID, force: true }));

  // A match or metadata save changed this (or another) title on the server:
  // re-read the page so its facts, artwork and cast follow the server. `force`
  // asks native to refresh the already-loaded model quietly instead of
  // answering from the pre-edit cached page.
  useTitleChangeRefresh(() => title.refresh({ itemID, force: true }));

  // Hand the backdrop to the shell, which paints it as a header wash behind the
  // toolbar and the title's header/cast block; clear it when this title is
  // left. Size the wash to the header with the season panel closed.
  const headerRef = useRef<HTMLDivElement>(null);
  const [headerHeight, setHeaderHeight] = useState<number | undefined>(undefined);
  const backdropURL = detailBackdropImage.src;
  const posterURL = detailPosterImage.src;
  useEffect(() => {
    // Wait for the page to settle before reporting: while a newly opened
    // title is still loading, the shell keeps painting the previous backdrop
    // so navigation between episodes crossfades instead of blanking.
    if (!detail && !title.error) return;
    onBackdrop?.(
      itemID,
      detail && !hideEpisodeBackdrop ? backdropURL : undefined,
      detail ? headerHeight : undefined,
      detail && !hideEpisodePoster ? posterURL : undefined,
    );
  }, [
    detail,
    title.error,
    itemID,
    backdropURL,
    headerHeight,
    posterURL,
    hideEpisodeBackdrop,
    hideEpisodePoster,
    onBackdrop,
  ]);
  useEffect(() => {
    const header = headerRef.current;
    if (!header) return;
    const measure = () => {
      const height = measureBackdropHeight(header);
      if (height !== undefined) setHeaderHeight(height);
    };
    measure();
    if (typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(measure);
    observer.observe(header);
    return () => observer.disconnect();
  }, [detail?.id]);

  // Theme music: report what this screen shows so native plays the profile's
  // theme music when its settings allow it. A settled title hands over its
  // theme set; a loading or failed page suspends the same page's theme (its
  // position is kept) — or stops it when this page is a different one; leaving
  // the screen stops it. Hooks stay above the early returns.
  const failed = Boolean(title.error);
  const themeReport = useMemo<TitleThemeMusicPayload>(() => {
    if (failed) return { itemID };
    if (!detail) return { itemID, loading: true };
    const themes =
      detail.themes && detail.themes.ownerID
        ? { ownerID: detail.themes.ownerID, items: detail.themes.items }
        : null;
    return { itemID, loading: false, themes };
  }, [failed, detail, itemID]);
  // The report key covers what native acts on (the settled item and its
  // theme, or the loading/failed state), not unrelated re-renders.
  const themeReportKey = JSON.stringify([
    itemID,
    themeReport.loading ?? false,
    themeReport.themes ?? null,
  ]);
  const lastThemeReportKey = useRef<string | null>(null);
  useEffect(() => {
    if (lastThemeReportKey.current === themeReportKey) return;
    lastThemeReportKey.current = themeReportKey;
    void bridge.send(Commands.titleThemeMusic, themeReport).catch(() => {});
    // The report key covers what native acts on (the item, its loading state
    // and its theme set), not unrelated re-renders of the screen.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bridge, themeReportKey]);
  // Leaving the title screen stops its theme music.
  useEffect(() => {
    return () => {
      lastThemeReportKey.current = null;
      void bridge.send(Commands.titleThemeMusic, {}).catch(() => {});
    };
  }, [bridge]);

  if (title.error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load this title")}
        detail={title.error.message}
        retry={title.reload}
      />
    );
  }
  if (!detail) {
    return title.loading ? <TitleDetailSkeleton kind={expectedKind} /> : null;
  }

  const localRecords = (downloadsLibrary.data?.entries ?? []).filter(
    (record) => !record.pendingDelete,
  );
  const seriesIDForRecords = detail.isSeries
    ? detail.id
    : detail.kind === "season" || detail.isEpisode
      ? detail.seriesID
      : undefined;
  const seriesRecords = seriesIDForRecords
    ? localRecords.filter(
        (record) =>
          record.contentID === seriesIDForRecords || record.seriesID === seriesIDForRecords,
      )
    : [];
  const offlineEpisodeRecords = new Map<string, DownloadRecord>();
  for (const record of localRecords) {
    if (record.episodeID) offlineEpisodeRecords.set(record.episodeID, record);
  }
  const primaryRecord = detail.isEpisode
    ? localRecords.find((record) => record.episodeID === detail.id)
    : detail.kind === "movie"
      ? localRecords.find((record) => record.contentID === detail.id && !record.episodeID)
      : undefined;
  const primaryOffline = primaryRecord?.isPlayable === true;
  const primaryChangeRecord =
    (detail.kind === "movie" || detail.isEpisode) &&
    primaryRecord?.isPlayable &&
    !replacementRunning(primaryRecord)
      ? primaryRecord
      : undefined;
  const primaryChangeRecordActive =
    (detail.kind === "movie" || detail.isEpisode) &&
    primaryRecord &&
    replacementRunning(primaryRecord)
      ? primaryRecord
      : undefined;
  const seasons = title.data?.seasons ?? [];
  const expectedSeriesEpisodes =
    detail.episodeCount ?? seasons.reduce((sum, season) => sum + season.episodeCount, 0);
  const canDownloadEpisodes =
    downloadEligibility?.canDownload === true &&
    (downloadEligibility.availableQualities?.length ?? 0) > 0;
  const canDownloadSeasons =
    downloadEligibility?.canDownloadSeasons === true &&
    (downloadEligibility.availableQualities?.length ?? 0) > 0;
  const canPrimaryDownload =
    downloadEligibility?.eligible === true && (downloadEligibility.qualities?.length ?? 0) > 0;
  const playableSeriesPlayEpisode =
    detail.isSeries && detail.playItemID
      ? seriesRecords.find((record) => record.episodeID === detail.playItemID && record.isPlayable)
      : undefined;
  const primaryOfflineDownloadID =
    (detail.isEpisode || detail.kind === "movie") && primaryOffline
      ? primaryRecord?.downloadID
      : detail.isSeries
        ? playableSeriesPlayEpisode?.downloadID
        : undefined;
  const seriesResume = detail.seriesResume;
  // Downloads resume from a locally saved position that the library payload does not expose.
  const resume =
    seriesResume && detail.playItemID && (detail.playLabel || primaryOfflineDownloadID)
      ? {
          ...seriesResume,
          episodeID: detail.playItemID,
          fraction: primaryOfflineDownloadID ? undefined : seriesResume.fraction,
          remainingMinutes: primaryOfflineDownloadID ? undefined : seriesResume.remainingMinutes,
        }
      : undefined;
  const seasonsForDialog = seasons.map((season) => ({
    seasonNumber: season.seasonNumber,
    label: season.label,
    episodeCount: season.episodeCount,
  }));
  const seriesEpisodeRecords = seriesRecords.filter((record) => record.episodeID !== undefined);
  const seriesDownloadedCount = seriesEpisodeRecords.filter((record) => record.isPlayable).length;
  const seriesAllDownloaded =
    expectedSeriesEpisodes > 0 && seriesDownloadedCount >= expectedSeriesEpisodes;
  let primaryDownloadControl: DownloadControlModel | null = null;
  if (detail.kind === "movie" || detail.isEpisode) {
    primaryDownloadControl = primaryRecord
      ? downloadControlForRecord(primaryRecord)
      : canPrimaryDownload
        ? availableDownloadControl()
        : null;
  } else if (detail.isSeries) {
    primaryDownloadControl = combinedDownloadControl(
      seriesEpisodeRecords,
      canPrimaryDownload,
      seriesAllDownloaded,
    );
  } else if (detail.kind === "season") {
    const seasonRecords = seriesRecords.filter(
      (record) => record.seasonNumber === detail.seasonNumber,
    );
    const expectedSeasonEpisodes =
      detail.episodeCount ??
      seasons.find((season) => season.seasonNumber === detail.seasonNumber)?.episodeCount ??
      0;
    const seasonDownloadedCount = seasonRecords.filter((record) => record.isPlayable).length;
    primaryDownloadControl = combinedDownloadControl(
      seasonRecords,
      canPrimaryDownload,
      expectedSeasonEpisodes > 0 && seasonDownloadedCount >= expectedSeasonEpisodes,
    );
  }
  const currentMonitor = detail.isSeries
    ? downloadsLibrary.data?.subscriptions.find(
        (subscription) => subscription.seriesID === detail.id,
      )
    : undefined;
  const monitoringModes =
    detail.isSeries && downloadEligibility?.canMonitorSeries
      ? (downloadEligibility.monitoringModes ?? [])
      : [];
  const titleMenuDetail: Record<string, string> = {};
  if (currentMonitor) {
    titleMenuDetail.monitorSeries = t("Currently {mode}", {
      mode: monitorModeLabel(currentMonitor.mode),
    });
  }
  for (const mode of monitoringModes) {
    const description = monitorModeDetail(mode, terminology.shows.singular);
    titleMenuDetail[`monitor:${mode}`] =
      currentMonitor?.mode === mode ? `${description} (${t("Current setting")})` : description;
  }
  const runtimeSeconds = detail.runtimeMinutes ? detail.runtimeMinutes * 60 : undefined;
  const closeDownloadDialog = () => {
    dialogRequest.current += 1;
    setDownloadDialog(null);
    setDialogEligibility(undefined);
  };
  const showFailure = (summary: string, reason?: string) =>
    showToast({ message: summary, detail: sentence(reason ?? ""), tone: "error" });
  const downloadName = (downloadID: string) =>
    downloadsLibrary.data?.entries.find((entry) => entry.downloadID === downloadID)?.title ??
    detail.title;
  const performCreate = async (
    target: DownloadDialogTarget,
    choice: DownloadDialogChoice,
    operation?: string,
  ) => {
    const payload: Record<string, unknown> = {
      itemID: target.itemID,
      quality: choice.quality,
    };
    if (choice.seasonNumber !== undefined) payload.seasonNumber = choice.seasonNumber;
    if (choice.episodeID !== undefined) payload.episodeID = choice.episodeID;
    const result = await bridge.send<DownloadCreateResult>(Commands.downloadsCreate, payload);
    setDownloadRevision((revision) => revision + 1);
    void downloadsLibrary.refresh({ refresh: false });
    const isBatch =
      choice.episodeID === undefined && (target.kind === "series" || target.kind === "season");
    showToast({
      ...downloadRequestedToast(downloadTargetName(target, choice), result, isBatch),
      operation,
    });
  };
  const showDownloadFailure = (
    target: DownloadDialogTarget,
    choice: Partial<DownloadDialogChoice>,
    reason?: string,
  ) =>
    showFailure(
      t("Could not download “{title}”.", { title: downloadTargetName(target, choice) }),
      reason,
    );
  const startDirectDownload = (target: DownloadDialogTarget, choice: DownloadDialogChoice) => {
    const key = `${target.itemID}:${target.episodeID ?? ""}:${target.seasonNumber ?? ""}`;
    if (createInFlight.current.has(key)) return;
    createInFlight.current.add(key);
    dialogRequest.current += 1;
    void performCreate(target, choice, `download:${key}`)
      .catch((error: unknown) => {
        showToast({
          message: t("Could not download “{title}”.", {
            title: downloadTargetName(target, choice),
          }),
          detail: sentence(reasonFrom(error) ?? ""),
          tone: "error",
          operation: `download:${key}`,
          action: { label: t("Try again"), onSelect: () => startDirectDownload(target, choice) },
        });
      })
      .finally(() => {
        createInFlight.current.delete(key);
      });
  };
  const singleAvailableChoice = (
    target: DownloadDialogTarget,
    eligibility: DownloadEligibility,
  ): DownloadDialogChoice | undefined => {
    if (target.seasons && target.seasons.length > 0) return undefined;
    const choices = qualityChoicesForEligibility(eligibility);
    if (choices.length !== 1 || !choices[0]?.available) return undefined;
    return { quality: choices[0].preset };
  };
  const showPrimaryDownloadDialog = (target: DownloadDialogTarget) => {
    dialogRequest.current += 1;
    setDialogEligibility(downloadEligibility);
    setDownloadDialog(target);
  };
  const primaryDialogTarget = (): DownloadDialogTarget | null => {
    if (detail.isEpisode) {
      return {
        itemID,
        kind: "episode",
        title: detail.title,
        subtitle: [detail.seriesTitle, detail.episodeLabel].filter(Boolean).join(" · "),
        runtimeSeconds,
        posterURL: detailPosterImage.src,
      };
    }
    if (detail.kind === "movie") {
      return {
        itemID,
        kind: "movie",
        title: detail.title,
        subtitle: detail.year ? String(detail.year) : undefined,
        runtimeSeconds,
        posterURL: detailPosterImage.src,
      };
    }
    if (detail.isSeries) {
      return {
        itemID,
        kind: "series",
        title: detail.title,
        subtitle: detail.year ? String(detail.year) : undefined,
        seasons: seasonsForDialog,
        posterURL: detailPosterImage.src,
      };
    }
    if (detail.kind === "season") {
      return {
        itemID,
        kind: "season",
        title: [detail.seriesTitle, detail.title].filter(Boolean).join(" · "),
        posterURL: detailPosterImage.src,
      };
    }
    return null;
  };
  const openPrimaryDownloadDialog = () => {
    if (!canPrimaryDownload || !downloadEligibility) return;
    const target = primaryDialogTarget();
    if (!target) return;
    const direct = singleAvailableChoice(target, downloadEligibility);
    if (direct) {
      startDirectDownload(target, direct);
      return;
    }
    showPrimaryDownloadDialog(target);
  };
  const openTargetedDownloadDialog = (
    request: { episodeID?: string; seasonNumber?: number },
    target: DownloadDialogTarget,
  ) => {
    const requestID = ++dialogRequest.current;
    void bridge
      .send<DownloadEligibility>(Commands.downloadsEligibility, { itemID, ...request })
      .then((result) => {
        if (requestID !== dialogRequest.current) return;
        if (!result.eligible || !result.qualities?.length) {
          showDownloadFailure(target, {}, unavailableDetail(result.reason));
          return;
        }
        const direct = singleAvailableChoice(target, result);
        if (direct) {
          const choice: DownloadDialogChoice = { ...direct };
          if (target.episodeID) choice.episodeID = target.episodeID;
          if (target.seasonNumber !== undefined) choice.seasonNumber = target.seasonNumber;
          startDirectDownload(target, choice);
          return;
        }
        setDialogEligibility(result);
        setDownloadDialog(target);
      })
      .catch((error: unknown) => {
        if (requestID !== dialogRequest.current) return;
        showDownloadFailure(target, {}, reasonFrom(error));
      });
  };
  const openEpisodeDownloadDialog = (
    episode: TitleDetailState["episodesBySeason"][string][number],
  ) => {
    if (!canDownloadEpisodes) return;
    openTargetedDownloadDialog(
      { episodeID: episode.id },
      {
        itemID,
        kind: "episode",
        episodeID: episode.id,
        title: episode.title,
        subtitle: [detail.title, episode.numbering].filter(Boolean).join(" · "),
        runtimeSeconds: episode.runtimeMinutes * 60,
        posterURL: episode.stillURL?.toString(),
      },
    );
  };
  const openSeasonDownloadDialog = (season: SeasonSummaryPayload) => {
    if (!canDownloadSeasons) return;
    openTargetedDownloadDialog(
      { seasonNumber: season.seasonNumber },
      {
        itemID,
        kind: "series",
        seasonNumber: season.seasonNumber,
        title: detail.title,
        subtitle: season.label,
        seasons: seasonsForDialog,
        posterURL: detailPosterImage.src,
      },
    );
  };
  const confirmDownload = async (choice: DownloadDialogChoice) => {
    if (!downloadDialog) return;
    await performCreate(downloadDialog, choice);
  };
  const canChangeQuality = (record?: DownloadRecord): boolean => {
    if (
      !record?.isPlayable ||
      record.pendingDelete ||
      replacementRunning(record) ||
      !downloadEligibility
    ) {
      return false;
    }
    return (downloadEligibility.qualityChoices ?? []).some(
      (choice) => choice.available && choice.preset !== record.quality,
    );
  };

  const openQualityChange = (record: DownloadRecord, posterURL?: string) => {
    void bridge
      .send<DownloadQualityOptionsPayload>(Commands.downloadsQualityOptions, {
        downloadID: record.downloadID,
      })
      .then((options) => {
        const alternatives = options.qualityChoices.filter(
          (choice) => choice.available && choice.preset !== options.currentQuality.preset,
        );
        if (!options.canChange || alternatives.length === 0) {
          showToast({
            message: t("No other download quality is available for “{title}”.", {
              title: record.title,
            }),
            tone: "neutral",
          });
          return;
        }
        setQualityDialog({
          downloadID: record.downloadID,
          options,
          target: {
            itemID: record.episodeID ?? record.contentID,
            kind: record.episodeID ? "episode" : "movie",
            episodeID: record.episodeID,
            title: record.title,
            subtitle: record.subtitle,
            runtimeSeconds: record.durationSeconds ?? options.runtimeSeconds,
            posterURL,
          },
        });
      })
      .catch((failure: unknown) => {
        showFailure(
          t("Could not check the download qualities for “{title}”.", { title: record.title }),
          reasonFrom(failure),
        );
      });
  };

  const cancelQualityChange = (downloadID: string) => {
    void bridge
      .send<DownloadsLibraryState>(Commands.downloadsCancelQualityChange, { downloadID })
      .then((result) => downloadsLibrary.replace(result))
      .catch((failure: unknown) => {
        showFailure(
          t("Could not cancel the quality change for “{title}”.", {
            title: downloadName(downloadID),
          }),
          reasonFrom(failure),
        );
      });
  };

  const confirmQualityChange = async (choice: DownloadDialogChoice) => {
    if (!qualityDialog) return;
    const result = await bridge.send<DownloadsLibraryState>(Commands.downloadsChangeQuality, {
      downloadID: qualityDialog.downloadID,
      quality: choice.quality,
    });
    downloadsLibrary.replace(result);
    setQualityDialog(null);
  };

  const playDownload = (downloadID: string, source: "local" | "server" = "local") => {
    void bridge
      .send(Commands.downloadsPlay, downloadPlayRequest(downloadID, source))
      .catch((error: unknown) => {
        const title = downloadName(downloadID);
        showFailure(
          source === "server"
            ? t("Could not play “{title}” from the server.", { title })
            : t("Could not play “{title}”.", { title }),
          reasonFrom(error),
        );
      });
  };
  const playOffline = (downloadID: string) => playDownload(downloadID, "local");
  const playFromServer = (downloadID: string) => playDownload(downloadID, "server");
  const revealDownload = (downloadID: string) => {
    void bridge.send(Commands.downloadsReveal, { downloadID }).catch((error: unknown) => {
      showFailure(
        t("Could not show “{title}” in Finder.", { title: downloadName(downloadID) }),
        reasonFrom(error),
      );
    });
  };
  const retryDownload = (downloadID: string) => {
    void bridge
      .send<DownloadsLibraryState>(Commands.downloadsRetry, { downloadID })
      .then((result) => downloadsLibrary.replace(result))
      .catch((error: unknown) => {
        showFailure(
          t("Could not retry the download of “{title}”.", { title: downloadName(downloadID) }),
          reasonFrom(error),
        );
      });
  };

  // A title action answers the refreshed page state; applying it straight
  // away keeps the check / heart / watchlist controls in sync without a
  // reload flicker. The server's answer is final: a refused write leaves the
  // state as it was, so the callback below only fires when the page actually
  // reports the flag that was asked for.
  const applyTitleActionState = (next: TitleDetailState, episodeID?: string) => {
    if (next.itemID !== itemID) return;
    if (episodeID === undefined) {
      title.replace(next);
      titleDataRef.current = next;
      return;
    }
    const revision = next.watchedRevision;
    const latest = latestWatchedRevisionRef.current;
    if (revision !== undefined && latest !== undefined && revision < latest) return;
    if (revision !== undefined) latestWatchedRevisionRef.current = revision;
    let incoming = next;
    // Older hosts (and test fixtures) omit watchedRevision. Merge the targeted
    // episode and preserve the other rows rather than letting an older
    // full-state reply overwrite a newer episode change.
    if (revision === undefined) {
      const current = titleDataRef.current;
      if (current && current.itemID === next.itemID) {
        const episodesBySeason: TitleDetailState["episodesBySeason"] = {};
        const keys = new Set([
          ...Object.keys(next.episodesBySeason),
          ...Object.keys(current.episodesBySeason),
        ]);
        for (const key of keys) {
          const nextList = next.episodesBySeason[key] ?? [];
          const currentList = current.episodesBySeason[key] ?? [];
          const currentByID = new Map(currentList.map((entry) => [entry.id, entry]));
          const nextIDs = new Set(nextList.map((entry) => entry.id));
          episodesBySeason[key] = [
            ...nextList.map((entry) =>
              entry.id === episodeID ? entry : (currentByID.get(entry.id) ?? entry),
            ),
            ...currentList.filter((entry) => !nextIDs.has(entry.id)),
          ];
        }
        incoming = { ...next, episodesBySeason };
      }
    }
    title.replace(incoming);
    titleDataRef.current = incoming;
  };
  const runAction = (
    payload: Record<string, unknown>,
    options?: { episodeID?: string; onError?: (error: unknown) => void },
  ) => {
    const actionItemID = itemID;
    // Undoing a change replaces its toast, on whatever part of the title.
    const operation = [payload.type, payload.episodeID ?? payload.seasonID ?? itemID].join(":");
    return enqueueAction(
      itemID,
      payload.type === "episodeWatched" ? "episodeWatched" : "title",
      () => bridge.send<TitleDetailState>(Commands.titleActions, { itemID, ...payload }),
    )
      .then((next) => {
        if (activeItemIDRef.current !== actionItemID) return undefined;
        applyTitleActionState(next, options?.episodeID);
        if (next.toast) {
          showToast({
            message: next.toast.message,
            detail: next.toast.detail,
            tone: next.toast.kind === "failed" ? "error" : "success",
            operation,
          });
        }
        return next;
      })
      .catch((error) => {
        if (activeItemIDRef.current === actionItemID) {
          if (options?.onError) return options.onError(error);
          showToast({
            tone: "error",
            operation,
            message: errorMessage(error, t("Couldn't save that change.")),
          });
        }
        return undefined;
      });
  };
  // The buttons follow a press at once. The page's own state stays the server's.
  const isFavorite = flags[`favorite:${itemID}`] ?? detail.viewerState.isFavorite;
  const isInWatchlist = flags[`watchlist:${itemID}`] ?? detail.viewerState.inWatchlist;
  const isWatched = flags[`watched:${itemID}`] ?? detail.isFullyWatched;
  const setWatched = (value: boolean) =>
    void setFlag(`watched:${itemID}`, value, async (sent) => {
      const next = await runAction({ type: "watched", value: sent });
      return next?.detail?.isFullyWatched;
    });
  const setFavorite = (value: boolean) =>
    void setFlag(`favorite:${itemID}`, value, async (sent) => {
      const next = await runAction({ type: "favorite", value: sent });
      const confirmed = next?.detail?.viewerState.isFavorite;
      if (next?.detail && confirmed === sent) onFavoriteChanged?.(next.detail.id, confirmed);
      return confirmed;
    });
  // The title page's own watchlist toggle: targets whatever this page is (a
  // film, a series or an individual episode), never a parent series or season.
  const setWatchlist = (value: boolean) =>
    void setFlag(`watchlist:${itemID}`, value, async (sent) => {
      const next = await runAction({ type: "watchlist", value: sent });
      const confirmed = next?.detail?.viewerState.inWatchlist;
      if (next?.detail && confirmed === sent) onWatchlistChanged?.(next.detail.id, confirmed);
      return confirmed;
    });
  // One watched write per episode at a time: a rapid repeat double-click
  // joins the request already in flight instead of sending a conflicting
  // write, and the row stays marked pending until the authoritative answer
  // (success or failure) lands.
  const setEpisodeWatched = (episodeID: string, value: boolean): Promise<void> => {
    if (episodeWatchedInFlight.current.has(episodeID)) return Promise.resolve();
    const token = Symbol(episodeID);
    episodeWatchedInFlight.current.set(episodeID, token);
    setPendingWatchedEpisodes((current) => new Set(current).add(episodeID));
    return runAction(
      { type: "episodeWatched", episodeID, value },
      {
        episodeID,
        onError: (error) => {
          const row = Object.values(titleDataRef.current?.episodesBySeason ?? {})
            .flat()
            .find((episode) => episode.id === episodeID);
          const title = row ? [row.numbering, row.title].filter(Boolean).join(" · ") : detail.title;
          showFailure(
            value
              ? t("Could not mark “{title}” as watched.", { title })
              : t("Could not mark “{title}” as unwatched.", { title }),
            reasonFrom(error),
          );
        },
      },
    )
      .then(() => undefined)
      .finally(() => {
        if (episodeWatchedInFlight.current.get(episodeID) !== token) return;
        episodeWatchedInFlight.current.delete(episodeID);
        setPendingWatchedEpisodes((current) => {
          if (!current.has(episodeID)) return current;
          const next = new Set(current);
          next.delete(episodeID);
          return next;
        });
      });
  };
  const setSeasonWatched = (seasonID: string, value: boolean) =>
    void runAction({ type: "seasonWatched", seasonID, value });
  const setEpisodeFavorite = (episodeID: string, value: boolean) => {
    void runAction({ type: "episodeFavorite", episodeID, value }).then((next) => {
      const episodes = next ? Object.values(next.episodesBySeason).flat() : [];
      const confirmed = episodes.find((episode) => episode.id === episodeID)?.isFavorite;
      if (confirmed === value) onFavoriteChanged?.(episodeID, confirmed);
    });
  };
  const setEpisodeWatchlist = (episodeID: string, value: boolean) => {
    void runAction({ type: "episodeWatchlist", episodeID, value }).then((next) => {
      const episodes = next ? Object.values(next.episodesBySeason).flat() : [];
      const confirmed = episodes.find((episode) => episode.id === episodeID)?.inWatchlist;
      if (confirmed === value) onWatchlistChanged?.(episodeID, confirmed);
    });
  };
  const play = (
    target: "primary" | "season" | "episode",
    seasonNumber?: number,
    episodeID?: string,
    source?: DownloadPlaybackSource,
  ) => {
    const payload: {
      itemID: string;
      target: string;
      seasonNumber?: number;
      episodeID?: string;
      source?: DownloadPlaybackSource;
    } = {
      itemID,
      target,
    };
    if (seasonNumber !== undefined) payload.seasonNumber = seasonNumber;
    if (episodeID !== undefined) payload.episodeID = episodeID;
    if (source !== undefined) payload.source = source;
    void bridge
      .send(Commands.titlePlay, target === "primary" ? { ...payload, ...tracks } : payload)
      .catch(() => {});
  };

  const startMonitor = (mode: string) => {
    if (!detail.isSeries) return;
    const payload: Record<string, unknown> = {
      seriesID: detail.id,
      mode,
      deleteWatched: false,
      maxStorageBytes: 0,
    };
    if (mode === "specific_seasons") {
      payload.seasonNumbers = seasons.map((season) => season.seasonNumber);
    }
    bridge
      .send(Commands.downloadsSubscriptionCreate, payload)
      .then(() => {
        showToast({
          message: t("The download monitor for “{title}” has been saved.", { title: detail.title }),
          tone: "success",
        });
      })
      .catch((error: unknown) => {
        showFailure(
          t("Could not save the download monitor for “{title}”.", { title: detail.title }),
          reasonFrom(error),
        );
      });
  };

  const episodesBySeason = title.data?.episodesBySeason ?? {};
  const seasonDownloads = new Map<
    number,
    {
      all: boolean;
      some: boolean;
      playable: number;
      expected: number;
      hasManageableTransfer: boolean;
    }
  >();
  for (const season of seasons) {
    const list = episodesBySeason[String(season.seasonNumber)] ?? [];
    const listedRecords = list
      .map((episode) => offlineEpisodeRecords.get(episode.id))
      .filter((record): record is DownloadRecord => record !== undefined);
    const seasonRecords = seriesEpisodeRecords.filter(
      (record) => record.seasonNumber === season.seasonNumber,
    );
    const records = list.length > 0 ? listedRecords : seasonRecords;
    const expected =
      list.length > 0 ? list.length : Math.max(season.episodeCount, seasonRecords.length);
    const playable = records.filter((record) => record.isPlayable).length;
    seasonDownloads.set(season.seasonNumber, {
      all: expected > 0 && playable >= expected,
      some: playable > 0,
      playable,
      expected,
      hasManageableTransfer: records.some(
        (record) =>
          isLiveTransfer(record) ||
          (record.phase === "failed" && !record.isPlayable && !record.pendingDelete),
      ),
    });
  }
  const advisoryAge = detail.isEpisode ? undefined : detail.advisoryAge;
  const showAdvisoryAge = showsAdvisoryAge(appearance, advisoryAge, detail.isEpisode);
  const hideEpisodeOverview =
    detail.isEpisode &&
    detailWatchState !== undefined &&
    hidesEpisodeOverview(spoilerPrefs, detailWatchState) &&
    revealedOverviewID !== detail.id;
  const seasonEpisodes =
    detail.seasonNumber !== undefined ? (episodesBySeason[String(detail.seasonNumber)] ?? []) : [];

  if (detail.audiobook) {
    return (
      <AudiobookDetailView
        detail={detail}
        book={detail.audiobook}
        openTitle={openTitle}
        setFavorite={setFavorite}
        setWatched={setWatched}
        offline={isServerUnavailable}
      />
    );
  }
  const primaryPlayButton =
    detail.playLabel || detail.isSeries || primaryOfflineDownloadID ? (
      <Button
        variant="primary"
        size="lg"
        icon="play"
        disabled={!detail.playLabel && !primaryOfflineDownloadID}
        aria-label={
          resume?.title && !primaryOfflineDownloadID
            ? t("Resume {title}", { title: resume.title })
            : undefined
        }
        onClick={() => {
          if (primaryOfflineDownloadID) playOffline(primaryOfflineDownloadID);
          else play("primary");
        }}
        menu={
          primaryOfflineDownloadID && detail.playLabel
            ? {
                label: t("Play options"),
                items: [playFromServerMenuItem({ disabled: isServerUnavailable })],
                onSelect: (id) => {
                  if (id === "online") play("primary", undefined, undefined, "server");
                },
              }
            : undefined
        }
      >
        {primaryOfflineDownloadID ? t("Play Download") : detail.playLabel || t("Play")}
      </Button>
    ) : null;
  return (
    <div className="astrid-detail">
      {detail.isEpisode ? (
        <EpisodeNavigator
          episodes={seasonEpisodes}
          currentEpisodeID={detail.id}
          onOpenEpisode={openTitle}
        />
      ) : null}
      {/* The episode list expands inside this block without enlarging the backdrop. */}
      <div className="astrid-detail__header" ref={headerRef}>
        <div className="astrid-detail__body">
          {detailPosterImage.src ? (
            <div className="astrid-detail__poster">
              <ArtworkImage
                src={detailPosterImage.src}
                imageKey={detailPosterImage.key}
                kind="poster"
                mediaID={detail.id}
                className={hideEpisodePoster ? SPOILER_IMAGE_CLASS : undefined}
                alt=""
              />
              {(() => {
                const progress = detailProgress(detail);
                if (progress === undefined) return null;
                const percent = Math.round(progress * 100);
                return (
                  <div
                    className="astrid-detail__poster-progress"
                    role="progressbar"
                    aria-label={t("Watched {percent} percent", { percent })}
                    aria-valuemin={0}
                    aria-valuemax={100}
                    aria-valuenow={percent}
                  >
                    <span style={{ width: `${percent}%` }} />
                  </div>
                );
              })()}
            </div>
          ) : null}

          <div className="astrid-detail__meta">
            {/* An episode's page leads with its series, which links to the
                series' own page; the episode's own title and numbering sit
                beneath it. */}
            {detail.isEpisode ? (
              <div className="astrid-detail__episode-heading">
                <h1 className="astrid-detail__title">
                  {detail.hasParentSeries && detail.seriesID ? (
                    <button
                      type="button"
                      className="astrid-detail__series-link"
                      onClick={() => openTitle(detail.seriesID!)}
                    >
                      {detail.seriesTitle}
                    </button>
                  ) : (
                    detail.title
                  )}
                </h1>
                {detail.hasParentSeries && detail.seriesID ? (
                  <h2 className="astrid-detail__episode-title">{detail.title}</h2>
                ) : null}
                {detail.episodeLabel ? (
                  <p className="astrid-detail__episode-number">{detail.episodeLabel}</p>
                ) : null}
              </div>
            ) : (
              <h1 className="astrid-detail__title">
                {appearance["ui.title_art"] !== false &&
                detail.logoURL &&
                failedLogo !== detail.logoURL ? (
                  <img
                    className="astrid-title-logo"
                    src={artworkSource(detail.logoURL, "logo", detail.id)}
                    alt={detail.title}
                    data-shown={shownLogo === detail.id || undefined}
                    onLoad={() => setShownLogo(detail.id)}
                    onError={() => setFailedLogo(detail.logoURL)}
                  />
                ) : (
                  detail.title
                )}
              </h1>
            )}
            <div className="astrid-detail__facts">
              {detail.contentRating ? (
                <ContentRatingBadge
                  rating={detail.contentRating}
                  guidance={detail.contentRatingGuidance}
                  className="astrid-detail__rating"
                />
              ) : null}
              {showAdvisoryAge && advisoryAge !== undefined ? (
                <AdvisoryAgeBadge age={advisoryAge} source={detail.advisorySource} />
              ) : null}
              {detail.isEpisode ? (
                <>
                  {airDateLabel(detail.airDate) ? (
                    <span>{airDateLabel(detail.airDate)}</span>
                  ) : null}
                  {detail.runtimeMinutes ? (
                    <span>{runtimeLabel(detail.runtimeMinutes)}</span>
                  ) : null}
                </>
              ) : (
                <>
                  {detail.year ? (
                    <span>
                      <YearLink year={detail.year} kind={detail.kind} />
                    </span>
                  ) : null}
                  {detail.runtimeMinutes ? (
                    <span>{runtimeLabel(detail.runtimeMinutes)}</span>
                  ) : null}
                  <GenreList
                    key={itemID}
                    genres={detail.genres ?? []}
                    onSelect={
                      onSelectGenre ? (genre) => onSelectGenre(genre, detail.kind) : undefined
                    }
                  />
                </>
              )}
            </div>

            {resume ? (
              <SeriesResume
                resume={resume}
                onOpen={() => openTitle(resume.episodeID)}
                playbackAction={primaryPlayButton}
              />
            ) : null}
            <div className="astrid-detail__actions">
              {resume ? null : primaryPlayButton}
              {detail.playUnavailableReason && !primaryOfflineDownloadID ? (
                <span className="astrid-note">{detail.playUnavailableReason}</span>
              ) : null}
              <Button
                type="button"
                size="lg"
                icon="watchlist"
                iconWeight={isInWatchlist ? "fill" : "regular"}
                onClick={() => setWatchlist(!isInWatchlist)}
                aria-label={isInWatchlist ? t("Remove from Watchlist") : t("Add to Watchlist")}
              />
              <Button
                type="button"
                size="lg"
                icon={isWatched ? "watched" : "check"}
                onClick={() => {
                  const value = !isWatched;
                  if (detail.isSeries) setPendingWatched(value);
                  else setWatched(value);
                }}
                aria-label={isWatched ? t("Mark as unwatched") : t("Mark as watched")}
              />
              <DownloadActionButton
                record={detail.kind === "movie" || detail.isEpisode ? primaryRecord : undefined}
                control={primaryDownloadControl}
                canDownload={canPrimaryDownload}
                onDownload={openPrimaryDownloadDialog}
                onManage={onOpenDownloads}
                size="lg"
              />
              {onEditItemMetadata ? (
                <Button
                  type="button"
                  size="lg"
                  icon="pencil"
                  onClick={() => onEditItemMetadata(detail.id)}
                  aria-label={t("Edit Metadata…")}
                />
              ) : null}
              <ContextMenu
                trigger="trigger"
                items={[
                  {
                    id: "favorite",
                    label: isFavorite ? t("Remove from Favourites") : t("Add to Favourites"),
                    icon: "heart",
                    iconFilled: isFavorite,
                  },
                  ...personalMenuItems(detail, personalSupport.data),
                  ...(primaryOfflineDownloadID
                    ? [
                        {
                          id: "revealDownload",
                          label: t("Show in Finder"),
                          icon: "finder" as const,
                        },
                      ]
                    : []),
                  ...(primaryChangeRecord && canChangeQuality(primaryChangeRecord)
                    ? [
                        {
                          id: "changeQuality",
                          label: t("Change Quality…"),
                          icon: "player" as const,
                        },
                      ]
                    : []),
                  ...(primaryChangeRecordActive
                    ? [
                        {
                          id: "cancelQualityChange",
                          label: t("Cancel Quality Change"),
                          icon: "close" as const,
                        },
                      ]
                    : []),
                  ...(onRefreshItemMetadata
                    ? [
                        {
                          id: "refreshMetadata",
                          label: detailRefreshing
                            ? t("Refreshing Metadata…")
                            : t("Refresh Metadata"),
                          icon: "refreshMetadata" as const,
                          disabled: detailRefreshing,
                        },
                      ]
                    : []),
                  ...(onMatchItem
                    ? [{ id: "matchItem", label: t("Fix Match…"), icon: "search" as const }]
                    : []),
                  ...(monitoringModes.length > 0
                    ? [
                        {
                          id: "monitorSeries",
                          label: t("Download Automatically"),
                          icon: "download" as const,
                          separatorBefore: true,
                          submenu: {
                            description: t(
                              "Choose which episodes of this {library} to download as they arrive. Pause or stop this in Downloads.",
                              { library: terminology.shows.singular },
                            ),
                            items: monitoringModes.map((mode) => ({
                              id: `monitor:${mode}`,
                              // The menu cannot pick seasons, so it takes the ones there are.
                              label: monitorModeLabel(mode, "menu"),
                              icon:
                                currentMonitor?.mode === mode
                                  ? ("checkCircle" as const)
                                  : monitorModeIcon(mode),
                              iconFilled: currentMonitor?.mode === mode,
                            })),
                          },
                        },
                      ]
                    : []),
                ]}
                itemDetail={titleMenuDetail}
                onSelect={(id) => {
                  if (id === "favorite") {
                    setFavorite(!isFavorite);
                  }
                  if (id === "notInterested") {
                    void runAction({
                      type: "notInterested",
                      value: !detail.viewerState.isNotInterested,
                    });
                  }
                  if (id === "shuffle") {
                    void bridge
                      .send(Commands.personalShuffle, { kind: "series", id: detail.id })
                      .catch((error) =>
                        showToast({
                          tone: "error",
                          message: errorMessage(error, t("Couldn't shuffle the episodes.")),
                        }),
                      );
                  }
                  if (id.startsWith("rate:")) {
                    void runAction({ type: "rating", value: Number(id.slice(5)) || null });
                  }

                  if (id === "revealDownload" && primaryOfflineDownloadID) {
                    revealDownload(primaryOfflineDownloadID);
                  }
                  if (id === "changeQuality" && primaryChangeRecord) {
                    openQualityChange(primaryChangeRecord, posterURL);
                  }
                  if (id === "cancelQualityChange" && primaryChangeRecordActive) {
                    cancelQualityChange(primaryChangeRecordActive.downloadID);
                  }
                  if (id === "refreshMetadata") onRefreshItemMetadata?.(detail.id, detail.title);
                  if (id === "matchItem") onMatchItem?.(detail.id);
                  if (id.startsWith("monitor:")) startMonitor(id.slice("monitor:".length));
                }}
              >
                <Button
                  type="button"
                  size="lg"
                  icon="moreVertical"
                  aria-haspopup="menu"
                  aria-label={t("Title options")}
                />
              </ContextMenu>
            </div>

            {detail.isSeries && title.data?.itemID === itemID && (
              <UpcomingEpisodes
                key={`upcoming-${detail.id}`}
                seriesID={detail.id}
                onOpenCalendar={openCalendar}
              />
            )}
            {overview &&
              (hideEpisodeOverview ? (
                <button
                  type="button"
                  className="astrid-detail__overview-reveal"
                  onClick={() => setRevealedOverviewID(detail.id)}
                >
                  <Icon name="eyeSlash" size={14} />
                  {t("Description hidden until you watch. Show it")}
                </button>
              ) : (
                <ExpandableText
                  key={`overview-${itemID}`}
                  className="astrid-detail__overview"
                  text={overview}
                />
              ))}
            {detail.playItemID && title.data?.itemID === itemID ? (
              <TitleTrackRows
                key={JSON.stringify([itemID, detail.playItemID])}
                itemID={itemID}
                choice={tracks}
                onChange={setTracks}
              />
            ) : null}
          </div>
        </div>

        {seasons.length > 0 ? (
          <section style={{ display: "flex", flexDirection: "column" }}>
            <h2 className="astrid-detail__section-title">{t("Episodes")}</h2>
            <HorizontalScroller
              className="astrid-seasons"
              trackClassName="astrid-seasons__track"
              itemSelector=".astrid-season-card"
              itemCount={seasons.length}
              ariaLabel={t("Episodes")}
            >
              {seasons.map((season) => (
                <SeasonCard
                  key={season.id}
                  season={season}
                  selected={openSeason === season.seasonNumber}
                  onSelect={() =>
                    setOpenSeason((current) =>
                      current === season.seasonNumber ? null : season.seasonNumber,
                    )
                  }
                  onToggleWatched={() => setSeasonWatched(season.id, !season.isPlayed)}
                  offlineState={
                    seasonDownloads.get(season.seasonNumber)?.all
                      ? "all"
                      : seasonDownloads.get(season.seasonNumber)?.some
                        ? "some"
                        : "none"
                  }
                  offlineDownloaded={seasonDownloads.get(season.seasonNumber)?.playable}
                  offlineTotal={seasonDownloads.get(season.seasonNumber)?.expected}
                  onDownload={
                    canDownloadSeasons && !seasonDownloads.get(season.seasonNumber)?.all
                      ? () => openSeasonDownloadDialog(season)
                      : undefined
                  }
                  onOpenDownloads={
                    seasonDownloads.get(season.seasonNumber)?.hasManageableTransfer
                      ? onOpenDownloads
                      : undefined
                  }
                  onEditMetadata={
                    onEditItemMetadata ? () => onEditItemMetadata(season.id) : undefined
                  }
                  onMatch={onMatchItem ? () => onMatchItem(season.id) : undefined}
                  onRefreshMetadata={
                    onRefreshItemMetadata
                      ? () => onRefreshItemMetadata(season.id, season.label)
                      : undefined
                  }
                />
              ))}
            </HorizontalScroller>
            {(() => {
              const selected = seasons.find((season) => season.seasonNumber === openSeason);
              if (!selected) return null;
              const episodes = episodesBySeason[String(selected.seasonNumber)] ?? [];
              return (
                <EpisodesPanel
                  key={selected.id}
                  season={selected}
                  episodes={episodes}
                  isLoading={title.data?.isLoadingEpisodes ?? false}
                  pendingWatchedEpisodeIDs={pendingWatchedEpisodes}
                  onOpenEpisode={openTitle}
                  onPlayEpisode={(episodeID) => play("episode", selected.seasonNumber, episodeID)}
                  offlineRecords={offlineEpisodeRecords}
                  onManageDownloads={onOpenDownloads}
                  onDownloadEpisode={canDownloadEpisodes ? openEpisodeDownloadDialog : undefined}
                  onPlayOffline={playOffline}
                  onPlayServer={playFromServer}
                  serverUnavailable={isServerUnavailable}
                  onRevealDownload={revealDownload}
                  onRetryDownload={retryDownload}
                  canChangeQuality={canChangeQuality}
                  onChangeQuality={(record, still) => openQualityChange(record, still ?? posterURL)}
                  onCancelQualityChange={cancelQualityChange}
                  onToggleWatched={setEpisodeWatched}
                  onToggleFavorite={(episodeID, value) => setEpisodeFavorite(episodeID, value)}
                  onToggleWatchlist={(episodeID, value) => setEpisodeWatchlist(episodeID, value)}
                  onRefreshMetadata={onRefreshItemMetadata}
                  onClose={() => {
                    setOpenSeason(null);
                    // The close button leaves with the panel.
                    headerRef.current
                      ?.querySelector<HTMLElement>(".astrid-season-card[data-selected] button")
                      ?.focus({ preventScroll: true });
                  }}
                />
              );
            })()}
          </section>
        ) : title.data?.isLoadingSeasons ? (
          <SeasonsSkeleton />
        ) : null}

        {/* The title page always reserves a spot for the cast row: the real
            tiles when the cast is known, otherwise the skeleton standing in
            its place, so the header never jumps as the credits settle. */}
        {detail.cast?.length ? (
          <section>
            <h2 className="astrid-detail__section-title">{t("Cast")}</h2>
            <HorizontalScroller
              className="astrid-cast"
              trackClassName="astrid-cast__track"
              itemSelector=".astrid-cast__member"
              itemCount={detail.cast.length}
              ariaLabel={t("Cast")}
            >
              {detail.cast.map((member) => (
                <CastTile key={castKey(member)} member={member} openPerson={openPerson} />
              ))}
            </HorizontalScroller>
          </section>
        ) : title.data?.isLoadingCast ? (
          <CastSkeleton />
        ) : null}
      </div>

      {openCollection ? (
        <TitleCollectionsRow
          itemID={itemID}
          openCollection={openCollection}
          openTitle={openTitle}
        />
      ) : null}

      <TitleClips extras={detail.extras} trailers={detail.trailers} />
      {detail.kind === "movie" ? (
        <TitleBoxSet key={detail.id} itemID={detail.id} openTitle={openTitle} playCard={playCard} />
      ) : null}

      {title.data?.similar?.length ? (
        <PosterRow
          title={t("More like this")}
          items={title.data.similar}
          onOpen={openTitle}
          onPlay={playCard}
          onPlayFromBeginningCard={playFromBeginning}
          onToggleFavoriteCard={toggleFavorite}
          onToggleWatchlistCard={toggleWatchlist}
          onEditMetadataCard={onEditMetadata}
          onMatchCard={onMatch}
          onRefreshMetadataCard={onRefreshMetadata}
        />
      ) : null}

      {detail.isSeries && pendingWatched !== undefined ? (
        <ConfirmDialog
          title={
            pendingWatched
              ? t("Mark entire {library} as watched?", { library: terminology.shows.singular })
              : t("Mark entire {library} as unwatched?", { library: terminology.shows.singular })
          }
          message={seriesWatchedMessage(pendingWatched, detail.episodeCount, seasons)}
          confirmLabel={pendingWatched ? t("Mark as watched") : t("Mark as unwatched")}
          onCancel={() => setPendingWatched(undefined)}
          onConfirm={() => {
            setPendingWatched(undefined);
            setWatched(pendingWatched);
          }}
        />
      ) : null}

      <DialogPresence>
        {downloadDialog && dialogEligibility ? (
          <DownloadDialog
            target={downloadDialog}
            qualityChoices={qualityChoicesForEligibility(dialogEligibility)}
            playbackCeiling={dialogEligibility.playbackCeiling}
            maxSourceHeight={dialogEligibility.maxSourceHeight}
            onClose={closeDownloadDialog}
            onConfirm={confirmDownload}
          />
        ) : null}
      </DialogPresence>

      <DialogPresence>
        {qualityDialog ? (
          <DownloadDialog
            mode="changeQuality"
            target={qualityDialog.target}
            qualityChoices={qualityDialog.options.qualityChoices}
            currentQualityPreset={qualityDialog.options.currentQuality.preset}
            currentQualityLabel={qualityLabel(qualityDialog.options.currentQuality)}
            playbackCeiling={qualityDialog.options.playbackCeiling}
            maxSourceHeight={qualityDialog.options.maxSourceHeight}
            onClose={() => setQualityDialog(null)}
            onConfirm={confirmQualityChange}
          />
        ) : null}
      </DialogPresence>
    </div>
  );
}

/** Names a download in a toast: the episode with its show, or the season. */
function downloadTargetName(
  target: DownloadDialogTarget,
  choice: Partial<DownloadDialogChoice>,
): string {
  if (target.kind === "episode") {
    return [target.subtitle, target.title].filter(Boolean).join(" · ");
  }
  const seasonNumber = choice.seasonNumber ?? target.seasonNumber;
  const season = target.seasons?.find((option) => option.seasonNumber === seasonNumber);
  return season ? `${target.title} · ${season.label}` : target.title;
}

export function TitleDetailSkeleton({ kind }: { kind?: CatalogCardPayload["kind"] }) {
  const titleArt = useAppearance()["ui.title_art"] !== false;
  return (
    <div
      className="astrid-detail astrid-detail-skeleton"
      role="status"
      aria-busy="true"
      aria-label={t("Loading title")}
    >
      <div className="astrid-detail__header">
        <div className="astrid-detail__body">
          <div className="astrid-skeleton astrid-detail-skeleton__poster" />
          <div className="astrid-detail__meta">
            {titleArt ? (
              <div className="astrid-detail-skeleton__logo">
                <Skeleton width={280} height={64} radius={8} />
              </div>
            ) : (
              <Skeleton width={280} height={47} radius={8} />
            )}
            <div className="astrid-detail__facts">
              <Skeleton width={60} height={14} radius={4} />
              <Skeleton width={54} height={14} radius={4} />
              <Skeleton width={72} height={14} radius={4} />
            </div>
            <div className="astrid-detail__actions">
              <Skeleton width={116} height={44} />
              <Skeleton width={44} height={44} />
              <Skeleton width={44} height={44} />
              <Skeleton width={44} height={44} />
            </div>
            <div className="astrid-detail-skeleton__overview">
              <Skeleton width="92%" height={14} radius={4} />
              <Skeleton width="96%" height={14} radius={4} />
              <Skeleton width="64%" height={14} radius={4} />
            </div>
            <TitleTrackSkeleton />
          </div>
        </div>
        {/* Unknown until the details arrive when something other than a card led here. */}
        {!kind || kind === "series" ? <SeasonsSkeleton /> : null}
        <CastSkeleton />
      </div>
    </div>
  );
}

/** The optional suggested-viewer-age badge on a movie or series page. */
function AdvisoryAgeBadge({ age, source }: { age: number; source?: string }) {
  const { label, title } = advisoryAgePresentation(age, source);
  return (
    <Tooltip label={title}>
      <span
        className="astrid-detail__rating astrid-detail__advisory"
        role="img"
        tabIndex={0}
        aria-label={title}
      >
        {label}
      </span>
    </Tooltip>
  );
}

function SeasonsSkeleton() {
  return (
    <div className="astrid-detail-skeleton__seasons astrid-seasons" aria-busy="true">
      <Skeleton width={130} height={24} radius={6} />
      <div className="astrid-strip__track astrid-skeleton-track">
        {Array.from({ length: 20 }, (_, index) => (
          <div key={index} className="astrid-season-card astrid-detail-skeleton__season">
            <div className="astrid-skeleton astrid-grid-skeleton__poster" />
            <Skeleton width="70%" height={13} radius={4} />
            <Skeleton width="50%" height={11} radius={4} />
          </div>
        ))}
      </div>
    </div>
  );
}

/** The cast row's placeholder, drawn in the real `CastTile`'s slot: round
 * portrait discs above a name and a character line, the same 96px geometry and
 * caption rhythm, so the row does not jump when the credits land. Each disc
 * carries a faint head-and-shoulders silhouette (the generic cast photo
 * stand-in), and the name and character bars vary in length and sometimes
 * wrap to two lines, the way real billing does, so it reads as a row of
 * people rather than a grid of blocks. */
const CAST_SKELETON_TILES: Array<{ name: [number, number]; character: number }> = [
  { name: [88, 0], character: 74 },
  { name: [62, 56], character: 58 },
  { name: [78, 0], character: 66 },
  { name: [56, 0], character: 52 },
  { name: [84, 0], character: 70 },
  { name: [66, 48], character: 60 },
  { name: [80, 0], character: 72 },
  { name: [60, 0], character: 54 },
];

const castPlaceholders = Array.from({ length: 4 }, () => CAST_SKELETON_TILES).flat();

export function CastSkeleton() {
  return (
    <section
      className="astrid-cast-skeleton"
      role="status"
      aria-busy="true"
      aria-label={t("Loading cast")}
    >
      <h2 className="astrid-detail__section-title">{t("Cast")}</h2>
      <div
        className="astrid-cast-skeleton__row astrid-strip__track astrid-skeleton-track"
        aria-hidden="true"
      >
        {castPlaceholders.map((tile, index) => (
          <div key={index} className="astrid-cast-skeleton__member">
            <span className="astrid-cast-skeleton__photo">
              <svg
                className="astrid-cast-skeleton__portrait"
                viewBox="0 0 96 96"
                aria-hidden="true"
              >
                <circle cx="48" cy="38" r="15" />
                <path d="M18 96c0-19 13.4-32 30-32s30 13 30 32z" />
              </svg>
            </span>
            <span className="astrid-cast-skeleton__text">
              {tile.name.filter(Boolean).map((width, line) => (
                <Skeleton key={line} width={width} height={12} radius={4} />
              ))}
              <Skeleton width={tile.character} height={10} radius={4} />
            </span>
          </div>
        ))}
      </div>
    </section>
  );
}

function CastTile({
  member,
  openPerson,
}: {
  member: CastMemberPayload;
  openPerson: (id: string, name: string) => void;
}) {
  const clickable = member.personID != null;
  const initials = member.name
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((part) => part.charAt(0).toUpperCase())
    .join("");
  return (
    <button
      className="astrid-cast__member"
      style={{
        background: "none",
        border: "none",
        padding: 0,
        cursor: clickable ? "pointer" : "default",
        color: "inherit",
      }}
      onClick={() => clickable && member.personID && openPerson(member.personID, member.name)}
      disabled={!clickable}
    >
      <span className="astrid-cast__photo">
        {member.photoURL ? (
          <ArtworkImage
            src={member.photoURL}
            kind="photo"
            mediaID={member.personID}
            alt=""
            loading="lazy"
            draggable={false}
          />
        ) : (
          <span className="astrid-cast__photo-placeholder" aria-hidden="true">
            {initials || "?"}
          </span>
        )}
      </span>
      <span className="astrid-cast__text">
        <span className="astrid-cast__name">{member.name}</span>
        {member.character ? (
          <Tooltip label={member.character}>
            <span className="astrid-cast__character">{member.character}</span>
          </Tooltip>
        ) : null}
      </span>
    </button>
  );
}

/** One season as a Plex-style clickable card: poster artwork, the season
 * label, its episode count and (when the server sent one) its air year. */
export function SeasonCard({
  season,
  selected,
  onSelect,
  onToggleWatched,
  onDownload,
  onOpenDownloads,
  offlineState = "none",
  offlineDownloaded,
  offlineTotal,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: {
  season: SeasonSummaryPayload;
  selected: boolean;
  onSelect: () => void;
  /** Right-click "Mark season watched / unwatched". */
  onToggleWatched?: () => void;
  /** Right-click "Download season". */
  onDownload?: () => void;
  /** Right-click "Open Downloads" when the season has a transfer to manage. */
  onOpenDownloads?: () => void;
  /** Whether some or all episodes of the season are available offline. */
  offlineState?: "none" | "some" | "all";
  /** How many episodes of this season are ready offline. */
  offlineDownloaded?: number;
  /** How many episodes this season is expected to contain. */
  offlineTotal?: number;
  /** Right-click "Refresh Metadata" for the season (curators). */
  onRefreshMetadata?: () => void;
  /** Right-click "Edit Metadata…" for the season (curators). */
  onEditMetadata?: () => void;
  /** Right-click "Match…" for the season (curators). */
  onMatch?: () => void;
}) {
  const watchedLabel = season.isPlayed ? t("Mark as Unwatched") : t("Mark as Watched");
  const posterImage = useArtworkImage(season.id, "poster", season.posterURL);
  const refreshing = useItemRefreshBusy(season.id);
  const partialLabel =
    offlineState === "some" &&
    offlineDownloaded !== undefined &&
    offlineTotal !== undefined &&
    offlineTotal > 0 &&
    offlineDownloaded < offlineTotal
      ? t("{downloaded} of {total} downloaded", {
          downloaded: String(offlineDownloaded),
          total: String(offlineTotal),
        })
      : undefined;
  const menuItems = [
    ...(onToggleWatched
      ? [
          {
            id: "watched",
            label: watchedLabel,
            icon: season.isPlayed ? ("watched" as const) : ("checkCircle" as const),
          },
        ]
      : []),
    ...(onDownload && offlineState !== "all"
      ? [
          {
            id: "download",
            label:
              offlineState === "some" ? t("Download Remaining Episodes…") : t("Download Episodes…"),
            icon: "download" as const,
          },
        ]
      : []),
    ...(onOpenDownloads
      ? [{ id: "openDownloads", label: t("Open Downloads"), icon: "download" as const }]
      : []),
    ...(onRefreshMetadata
      ? [
          {
            id: "refreshMetadata",
            label: refreshing ? t("Refreshing Metadata…") : t("Refresh Metadata"),
            icon: "refreshMetadata" as const,
            disabled: refreshing,
            separatorBefore: true,
          },
        ]
      : []),
    ...(onEditMetadata
      ? [
          {
            id: "editMetadata",
            label: t("Edit Metadata…"),
            icon: "pencil" as const,
            separatorBefore: !onRefreshMetadata,
          },
        ]
      : []),
    ...(onMatch ? [{ id: "matchItem", label: t("Fix Match…"), icon: "search" as const }] : []),
  ];
  const seasonButton = (
    <button
      type="button"
      className="astrid-season-card__open"
      onClick={onSelect}
      aria-pressed={selected}
      aria-label={[
        season.label,
        t(season.episodeCount === 1 ? "{count} episode" : "{count} episodes", {
          count: season.episodeCount,
        }),
        season.isPlayed && t("Watched"),
        partialLabel,
      ]
        .filter(Boolean)
        .join(", ")}
    >
      <div className="astrid-season-card__poster">
        {posterImage.src ? (
          <ArtworkImage
            src={posterImage.src}
            imageKey={posterImage.key}
            kind="poster"
            mediaID={season.id}
            alt=""
            loading="lazy"
            draggable={false}
          />
        ) : (
          <span className="astrid-season-card__fallback" aria-hidden="true">
            {season.isSpecials ? "S" : season.seasonNumber}
          </span>
        )}
        {season.isPlayed ? (
          <Tooltip label={t("Watched")}>
            <span className="astrid-watched-badge" role="img" aria-label={t("Watched")}>
              <Icon name="watched" size={18} />
            </span>
          </Tooltip>
        ) : null}
      </div>
      <span className="astrid-season-card__label">{season.label}</span>
      <span className="astrid-season-card__count">
        {offlineState === "some" &&
        offlineDownloaded !== undefined &&
        offlineTotal !== undefined &&
        offlineTotal > 0 &&
        offlineDownloaded < offlineTotal
          ? t("{downloaded} of {total} downloaded", {
              downloaded: String(offlineDownloaded),
              total: String(offlineTotal),
            })
          : t(season.episodeCount === 1 ? "{count} episode" : "{count} episodes", {
              count: season.episodeCount,
            })}
      </span>
    </button>
  );
  const openButton = (
    <Tooltip clippedText={(trigger) => trigger.querySelector(".astrid-season-card__label")}>
      {seasonButton}
    </Tooltip>
  );
  return (
    <div
      className="astrid-season-card"
      data-selected={selected || undefined}
      data-watched={season.isPlayed || undefined}
    >
      {menuItems.length > 0 ? (
        <ContextMenu
          items={menuItems}
          onSelect={(id) => {
            if (id === "watched") onToggleWatched?.();
            if (id === "download") onDownload?.();
            if (id === "openDownloads") onOpenDownloads?.();
            if (id === "refreshMetadata") onRefreshMetadata?.();
            if (id === "editMetadata") onEditMetadata?.();
            if (id === "matchItem") onMatch?.();
          }}
        >
          {openButton}
        </ContextMenu>
      ) : (
        openButton
      )}
    </div>
  );
}

/** Whether an episode matches a season search. Every whitespace-separated
 * term must appear somewhere in the episode's numbering (`S1 E2`), its title
 * or (unless the description is hidden) its description, so "2", "e2" and
 * "s1e2" all find the second episode and a few words of a title find the
 * rest. */
export function episodeMatchesQuery(
  episode: TitleDetailState["episodesBySeason"][string][number],
  query: string,
  hideOverview = false,
): boolean {
  const terms = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (terms.length === 0) return true;
  const number = String(episode.episodeNumber);
  const haystack = [
    episode.numbering,
    `s${episode.seasonNumber}e${number}`,
    `e${number}`,
    episode.title,
    hideOverview ? "" : episode.overview,
  ]
    .join(" ")
    .toLowerCase();
  return terms.every((term) => haystack.includes(term));
}

/** The selected season's episodes: numbered rows with still, description,
 * formatted air date and runtime. The still plays the episode and the
 * title opens its detail page. A green check marks watched episodes.
 *
 * The panel's header carries a search field that filters the rows as you
 * type (numbering, title or description); clearing it brings the whole season
 * back. */
export function EpisodesPanel({
  season,
  episodes,
  isLoading,
  pendingWatchedEpisodeIDs,
  onOpenEpisode,
  onPlayEpisode,
  offlineRecords,
  onDownloadEpisode,
  onManageDownloads,
  onPlayOffline,
  onPlayServer,
  serverUnavailable = false,
  onRevealDownload,
  onRetryDownload,
  canChangeQuality,
  onChangeQuality,
  onCancelQualityChange,
  onToggleWatched,
  onToggleFavorite,
  onToggleWatchlist,
  onRefreshMetadata,
  onRemoveDownload,
  offlineMeta,
  showDownloadControl = true,
  offlineArtwork = false,
  showClose = true,
  onClose,
}: {
  season: SeasonSummaryPayload;
  episodes: TitleDetailState["episodesBySeason"][string];
  isLoading: boolean;
  /** Episodes whose watched write is currently in flight. */
  pendingWatchedEpisodeIDs?: ReadonlySet<string>;
  /** Opens the episode's own detail page. */
  onOpenEpisode: (episodeID: string) => void;
  /** Plays the selected episode. */
  onPlayEpisode: (episodeID: string) => void;
  /** Downloads one episode when downloads are offered for this page. */
  onDownloadEpisode?: (episode: TitleDetailState["episodesBySeason"][string][number]) => void;
  /** Opens Downloads for an episode that is waiting, paused or failed. */
  onManageDownloads?: () => void;
  /** The acting profile's local rows, keyed by episode id. */
  offlineRecords?: ReadonlyMap<string, DownloadRecord>;
  onPlayOffline?: (downloadID: string) => void;
  /** Explicit server playback for a downloaded episode's ellipsis menu. */
  onPlayServer?: (downloadID: string) => void;
  /** Native connection state: disables server playback while unreachable. */
  serverUnavailable?: boolean;
  onRevealDownload?: (downloadID: string) => void;
  onRetryDownload?: (downloadID: string) => void;
  onRemoveDownload?: (downloadID: string) => void;
  canChangeQuality?: (record: DownloadRecord) => boolean;
  onChangeQuality?: (record: DownloadRecord, posterURL?: string) => void;
  onCancelQualityChange?: (downloadID: string) => void;
  /** Omit in a downloads-only view: no server watched state is available. */
  onToggleWatched?: (episodeID: string, value: boolean) => void | Promise<void>;
  onToggleFavorite?: (episodeID: string, value: boolean) => void;
  onToggleWatchlist?: (episodeID: string, value: boolean) => void;
  /** Per-item "Refresh Metadata" for an episode (curators). */
  onRefreshMetadata?: (itemID: string, title: string) => void;
  /** Download metadata shown in place of the air date/runtime line. */
  offlineMeta?: (record: DownloadRecord) => string;
  /** Hide the inline server download control in a downloads-only view. */
  showDownloadControl?: boolean;
  /** Prefer the downloaded copy's local artwork for episode stills. */
  offlineArtwork?: boolean;
  /** The downloads series page keeps its own back navigation, not a close X. */
  showClose?: boolean;
  onClose: () => void;
}) {
  const [query, setQuery] = useState("");
  const searchRef = useRef<HTMLInputElement>(null);
  const appearance = useAppearance();
  const hideOverviews = appearance["catalog.hide_unwatched_episode_overviews"] === true;
  const trimmed = query.trim();
  const filtering = trimmed.length > 0;
  const visible = useMemo(
    () =>
      filtering
        ? episodes.filter((episode) =>
            episodeMatchesQuery(
              episode,
              trimmed,
              hideOverviews && isEpisodeUnwatched(episodeSummaryWatchState(episode)),
            ),
          )
        : episodes,
    [episodes, trimmed, filtering, hideOverviews],
  );

  return (
    <div
      className="astrid-episodes-panel"
      aria-busy={(isLoading && episodes.length === 0) || undefined}
    >
      <div className="astrid-episodes-panel__header">
        <div className="astrid-episodes-panel__heading">
          <h3 className="astrid-episodes-panel__title">{season.label}</h3>
          <div className="astrid-episodes-panel__tools">
            <SearchInput
              size="sm"
              className="astrid-episodes-panel__search"
              inputRef={searchRef}
              label={t("Search episodes")}
              clearLabel={t("Clear episode search")}
              value={query}
              onChange={setQuery}
              clearsOnEscape
            />
            {showClose ? (
              <button
                type="button"
                className="astrid-episodes-panel__close"
                aria-label={t("Close")}
                onClick={onClose}
              >
                <Icon name="close" size={14} />
              </button>
            ) : null}
          </div>
        </div>
        {season.overview ? (
          <p className="astrid-episodes-panel__overview">{season.overview}</p>
        ) : null}
      </div>
      {filtering && episodes.length > 0 ? (
        <div className="astrid-episodes-panel__status" role="status" aria-live="polite">
          {t("{shown} of {total} episodes", { shown: visible.length, total: episodes.length })}
        </div>
      ) : null}
      {episodes.length === 0 ? (
        isLoading ? (
          Array.from({ length: 8 }, (_, row) => (
            <div key={row} className="astrid-episode astrid-episode--loading">
              <Skeleton width={176} height={99} radius={6} />
              <div
                className="astrid-episode__body"
                style={{ display: "flex", flexDirection: "column", gap: 8 }}
              >
                <Skeleton width={60} height={12} radius={4} />
                <Skeleton width={180} height={14} radius={4} />
                <Skeleton width="80%" height={12} radius={4} />
              </div>
            </div>
          ))
        ) : (
          <div className="astrid-episode__empty">{t("No episodes yet.")}</div>
        )
      ) : visible.length === 0 ? (
        <div className="astrid-episode__empty">
          {t("No episodes match “{query}”.", { query: trimmed })}
        </div>
      ) : (
        visible.map((episode) => {
          const offlineRecord = offlineRecords?.get(episode.id);
          const downloadID = offlineRecord?.downloadID;
          return (
            <EpisodeRow
              key={episode.id}
              episode={episode}
              watchedPending={pendingWatchedEpisodeIDs?.has(episode.id) ?? false}
              onOpen={() => onOpenEpisode(episode.id)}
              onPlay={() => onPlayEpisode(episode.id)}
              onPlayPreferred={
                downloadID && offlineRecord?.isPlayable && onPlayOffline
                  ? () => onPlayOffline(downloadID)
                  : undefined
              }
              offlineRecord={offlineRecord}
              onDownload={onDownloadEpisode ? () => onDownloadEpisode(episode) : undefined}
              onManageDownloads={onManageDownloads}
              onPlayOffline={
                downloadID && onPlayOffline ? () => onPlayOffline(downloadID) : undefined
              }
              onPlayServer={downloadID && onPlayServer ? () => onPlayServer(downloadID) : undefined}
              serverUnavailable={serverUnavailable}
              onRevealDownload={
                downloadID && onRevealDownload ? () => onRevealDownload(downloadID) : undefined
              }
              onRetryDownload={
                downloadID && onRetryDownload ? () => onRetryDownload(downloadID) : undefined
              }
              canChangeQuality={
                offlineRecord !== undefined && (canChangeQuality?.(offlineRecord) ?? false)
              }
              onChangeQuality={
                offlineRecord && onChangeQuality
                  ? (still) => onChangeQuality(offlineRecord, still)
                  : undefined
              }
              onCancelQualityChange={
                downloadID && onCancelQualityChange
                  ? () => onCancelQualityChange(downloadID)
                  : undefined
              }
              onToggleWatched={
                onToggleWatched ? () => onToggleWatched(episode.id, !episode.isPlayed) : undefined
              }
              onToggleFavorite={
                onToggleFavorite
                  ? () => onToggleFavorite(episode.id, !episode.isFavorite)
                  : undefined
              }
              onToggleWatchlist={
                onToggleWatchlist
                  ? () => onToggleWatchlist(episode.id, !episode.inWatchlist)
                  : undefined
              }
              onRefreshMetadata={
                onRefreshMetadata
                  ? () =>
                      onRefreshMetadata(
                        episode.id,
                        episode.numbering
                          ? `${episode.numbering} · ${episode.title}`
                          : episode.title,
                      )
                  : undefined
              }
              meta={offlineRecord && offlineMeta ? offlineMeta(offlineRecord) : undefined}
              showDownloadControl={showDownloadControl}
              offlineArtwork={offlineArtwork}
              onRemoveDownload={
                downloadID && onRemoveDownload ? () => onRemoveDownload(downloadID) : undefined
              }
            />
          );
        })
      )}
    </div>
  );
}

/** The thumbnail plays this episode and shows partial progress.
 * The title opens the episode's detail page. */
export function EpisodeRow({
  episode,
  watchedPending: watchedPendingProp = false,
  onOpen,
  onPlay,
  onPlayPreferred,
  offlineRecord,
  onDownload,
  onManageDownloads,
  onPlayServer,
  serverUnavailable = false,
  onRevealDownload,
  onRetryDownload,
  canChangeQuality,
  onChangeQuality,
  onCancelQualityChange,
  onToggleWatched,
  onToggleFavorite,
  onToggleWatchlist,
  onRefreshMetadata,
  meta,
  showDownloadControl = true,
  offlineArtwork = false,
  onRemoveDownload,
}: {
  episode: TitleDetailState["episodesBySeason"][string][number];
  /** The episode's watched write is in flight, so further toggles wait. */
  watchedPending?: boolean;
  /** Opens the episode's own detail page. */
  onOpen: () => void;
  /** Plays the episode from its thumbnail or menu. */
  onPlay: () => void;
  /** Plays the local copy from the thumbnail when one is available. */
  onPlayPreferred?: () => void;
  /** Downloads this episode when downloads are offered for this page. */
  onDownload?: () => void;
  /** Opens Downloads for an episode that is waiting, paused or failed. */
  onManageDownloads?: () => void;
  /** The local row for this episode, when one exists. */
  offlineRecord?: DownloadRecord;
  onPlayOffline?: () => void;
  /** Plays this episode from Silo, overriding the downloaded local copy. */
  onPlayServer?: () => void;
  /** Native connection state: disables server playback while unreachable. */
  serverUnavailable?: boolean;
  onRevealDownload?: () => void;
  onRetryDownload?: () => void;
  canChangeQuality?: boolean;
  onChangeQuality?: (posterURL?: string) => void;
  onCancelQualityChange?: () => void;
  /** Omit in a downloads-only list: no server watched state is available. */
  onToggleWatched?: () => void | Promise<void>;
  onToggleFavorite?: () => void;
  onToggleWatchlist?: () => void;
  /** Per-item "Refresh Metadata" for this episode (curators). */
  onRefreshMetadata?: () => void;
  /** Replaces the air date/runtime line with download metadata when set. */
  meta?: string;
  /** Hide the inline server download control in a downloads-only list. */
  showDownloadControl?: boolean;
  /** Prefer the downloaded copy's local artwork for the still. */
  offlineArtwork?: boolean;
  /** Right-click "Remove Download" in a downloads-only list. */
  onRemoveDownload?: () => void;
}) {
  const canPlay = episode.hasReadableFile !== false || !!onPlayPreferred;
  const playLabel = !canPlay
    ? t("This episode is not available")
    : `${t("Play episode")} · ${episode.numbering} · ${episode.title}`;
  const viewLabel = t("View {numbering}: {title}", {
    numbering: episode.numbering,
    title: episode.title,
  });
  const watchedLabel = episode.isPlayed
    ? t("Mark Episode as Unwatched")
    : t("Mark Episode as Watched");
  const serverUnavailableNow = useServerUnavailable(serverUnavailable);
  const progress = episode.progress?.fraction;
  const isStarted = progress !== undefined && progress > 0 && progress < 1 && !episode.isPlayed;
  const localStill = useDownloadArtwork(
    offlineArtwork ? offlineRecord?.downloadID : undefined,
    "poster",
  );
  const stillImage = useArtworkImage(episode.id, "still", localStill ?? episode.stillURL);
  const appearance = useAppearance();
  const spoilerPrefs = episodeSpoilerPrefs(appearance);
  const watchState = episodeSummaryWatchState(episode);
  const hideStill = hidesEpisodeImage(spoilerPrefs, watchState, episode.stillIsEpisodeStill);
  const hideOverview = hidesEpisodeOverview(spoilerPrefs, watchState);
  const refreshing = useItemRefreshBusy(episode.id);
  const [localWatchedPending, setLocalWatchedPending] = useState(false);
  const watchedPendingRef = useRef(false);
  const watchedReleaseTimer = useRef<number | undefined>(undefined);
  const mountedRef = useRef(true);
  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      if (watchedReleaseTimer.current !== undefined) {
        window.clearTimeout(watchedReleaseTimer.current);
        watchedReleaseTimer.current = undefined;
      }
    };
  }, []);
  useEffect(() => {
    watchedPendingRef.current = false;
    if (watchedReleaseTimer.current !== undefined) {
      window.clearTimeout(watchedReleaseTimer.current);
      watchedReleaseTimer.current = undefined;
    }
    setLocalWatchedPending(false);
  }, [episode.isPlayed]);
  const watchedPending = watchedPendingProp || localWatchedPending;
  const finishWatchedInteraction = () => {
    watchedPendingRef.current = false;
    if (mountedRef.current) setLocalWatchedPending(false);
  };
  const toggleWatchedFromDoubleClick = () => {
    if (!onToggleWatched || watchedPendingRef.current || watchedPendingProp) return;
    watchedPendingRef.current = true;
    setLocalWatchedPending(true);
    let result: void | Promise<void>;
    try {
      result = onToggleWatched();
    } catch (error) {
      finishWatchedInteraction();
      throw error;
    }
    if (result && typeof (result as PromiseLike<unknown>).then === "function") {
      void Promise.resolve(result).then(
        () => finishWatchedInteraction(),
        () => finishWatchedInteraction(),
      );
      return;
    }
    // Synchronous callers have no promise to await: collapse a rapid burst of
    // double-clicks before accepting the next toggle.
    watchedReleaseTimer.current = window.setTimeout(() => {
      watchedReleaseTimer.current = undefined;
      finishWatchedInteraction();
    }, 300);
  };
  const watchedCheckRef = useRef<HTMLSpanElement>(null);
  const toggleWatchedRef = useRef(toggleWatchedFromDoubleClick);
  toggleWatchedRef.current = toggleWatchedFromDoubleClick;
  useEffect(() => {
    const check = watchedCheckRef.current;
    if (!check) return;
    const stop = (event: Event) => event.stopPropagation();
    const onDoubleClick = (event: MouseEvent) => {
      event.preventDefault();
      event.stopPropagation();
      toggleWatchedRef.current();
    };
    // Native listeners on the target itself stop the click/double-click before
    // it reaches the card, whether the parent handles it through React or a
    // DOM listener.
    check.addEventListener("mousedown", stop);
    check.addEventListener("pointerdown", stop);
    check.addEventListener("click", stop);
    check.addEventListener("dblclick", onDoubleClick);
    return () => {
      check.removeEventListener("mousedown", stop);
      check.removeEventListener("pointerdown", stop);
      check.removeEventListener("click", stop);
      check.removeEventListener("dblclick", onDoubleClick);
    };
  }, []);
  return (
    <div className="astrid-episode" data-watched={episode.isPlayed || undefined}>
      <Tooltip label={onPlayPreferred ? t("Play Download") : playLabel}>
        <button
          type="button"
          className={
            canPlay ? "astrid-episode__still astrid-episode__still--play" : "astrid-episode__still"
          }
          disabled={!canPlay}
          onClick={onPlayPreferred ?? onPlay}
          aria-label={
            onPlayPreferred
              ? `${t("Play Download")} · ${episode.numbering} · ${episode.title}`
              : playLabel
          }
          aria-description={
            isStarted ? t("{percent} watched", { percent: formatPercent(progress) }) : undefined
          }
        >
          {stillImage.src ? (
            <ArtworkImage
              src={stillImage.src}
              imageKey={stillImage.key}
              kind="still"
              mediaID={episode.id}
              className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
              alt=""
              loading="lazy"
              draggable={false}
            />
          ) : (
            <span className="astrid-episode__still-fallback" aria-hidden="true">
              <Icon name="tv" size={20} />
            </span>
          )}
          {canPlay ? <PlayDisc /> : null}
          {isStarted ? (
            <span className="astrid-episode__still-progress" aria-hidden="true">
              <span style={{ width: `${Math.round(Math.min(Math.max(progress, 0), 1) * 100)}%` }} />
            </span>
          ) : null}
        </button>
      </Tooltip>
      <div className="astrid-episode__body">
        <div className="astrid-episode__heading">
          {onToggleWatched ? (
            <Tooltip
              label={
                episode.isPlayed
                  ? t("Watched. Double-click to mark as unwatched")
                  : t("Double-click to mark as watched")
              }
            >
              <span
                ref={watchedCheckRef}
                className="astrid-episode__check"
                data-watched={episode.isPlayed ? "true" : "false"}
                data-pending={watchedPending || undefined}
                aria-busy={watchedPending || undefined}
                role="checkbox"
                aria-checked={episode.isPlayed}
                aria-label={`${t("Watched")}, ${episode.numbering}`}
                aria-description={t("Double-click to toggle watched status")}
                tabIndex={0}
                onKeyDown={(event) => {
                  if (event.key !== " " && event.key !== "Enter") return;
                  event.preventDefault();
                  toggleWatchedFromDoubleClick();
                }}
              >
                <Icon name={episode.isPlayed ? "watched" : "checkCircle"} size={16} />
              </span>
            </Tooltip>
          ) : null}
          <span className="astrid-episode__number">{episode.numbering}</span>
          <Tooltip label={viewLabel}>
            <button
              type="button"
              className="astrid-episode__title astrid-episode__title--play"
              onClick={onOpen}
              aria-label={viewLabel}
            >
              {episode.title}
            </button>
          </Tooltip>
        </div>
        <div className="astrid-episode__meta">
          {meta ??
            [airDateLabel(episode.airDate), episode.runtimeLabel].filter(Boolean).join(" · ")}
        </div>
        {episode.overview && !hideOverview ? (
          <p className="astrid-episode__overview">{episode.overview}</p>
        ) : null}
      </div>
      <div className="astrid-episode__actions">
        {showDownloadControl ? (
          <DownloadActionButton
            record={offlineRecord}
            canDownload={onDownload !== undefined}
            onDownload={() => onDownload?.()}
            onManage={onManageDownloads}
            size="sm"
            className="astrid-episode__download"
          />
        ) : null}
        <ContextMenu
          trigger="trigger"
          items={[
            ...(offlineRecord?.isPlayable && episode.hasReadableFile !== false
              ? [playFromServerMenuItem({ disabled: serverUnavailableNow })]
              : []),
            ...(offlineRecord?.isPlayable
              ? [
                  {
                    id: "revealDownload",
                    label: t("Show in Finder"),
                    icon: "finder" as const,
                  },
                ]
              : []),
            ...(offlineRecord?.isPlayable && canChangeQuality && onChangeQuality
              ? [
                  {
                    id: "changeQuality",
                    label: t("Change Quality…"),
                    icon: "player" as const,
                  },
                ]
              : []),
            ...(offlineRecord?.replacement &&
            (offlineRecord.replacement.state === "preparing" ||
              offlineRecord.replacement.state === "downloading") &&
            onCancelQualityChange
              ? [
                  {
                    id: "cancelQualityChange",
                    label: t("Cancel Quality Change"),
                    icon: "close" as const,
                  },
                ]
              : []),
            ...(offlineRecord && !offlineRecord.isPlayable && offlineRecord.phase === "failed"
              ? [
                  {
                    id: "retryDownload",
                    label: t("Retry Download"),
                    icon: "refresh" as const,
                  },
                ]
              : []),
            ...(offlineRecord?.phase === "missing"
              ? [
                  {
                    id: "downloadAgain",
                    label: t("Download Again"),
                    icon: "download" as const,
                  },
                ]
              : []),
            ...(!offlineRecord && onDownload
              ? [
                  {
                    id: "download",
                    label: t("Download Episode…"),
                    icon: "download" as const,
                  },
                ]
              : []),
            ...(onToggleWatched
              ? [
                  {
                    id: "watched",
                    label: watchedLabel,
                    icon: episode.isPlayed ? ("watched" as const) : ("checkCircle" as const),
                    disabled: watchedPending,
                    separatorBefore: true,
                  },
                ]
              : []),
            ...(onToggleWatchlist
              ? [
                  {
                    id: "watchlist",
                    label: episode.inWatchlist ? t("Remove from Watchlist") : t("Add to Watchlist"),
                    icon: "watchlist" as const,
                    iconFilled: episode.inWatchlist,
                  },
                ]
              : []),
            ...(onToggleFavorite
              ? [
                  {
                    id: "favorite",
                    label: episode.isFavorite
                      ? t("Remove from Favourites")
                      : t("Add to Favourites"),
                    icon: "heart" as const,
                    iconFilled: episode.isFavorite,
                  },
                ]
              : []),
            ...(onRefreshMetadata
              ? [
                  {
                    id: "refreshMetadata",
                    label: refreshing ? t("Refreshing Metadata…") : t("Refresh Metadata"),
                    icon: "refreshMetadata" as const,
                    disabled: refreshing,
                    separatorBefore: true,
                  },
                ]
              : []),
            ...(onRemoveDownload
              ? [
                  {
                    id: "removeDownload",
                    label: t("Remove Download"),
                    icon: "trash" as const,
                    destructive: true,
                    separatorBefore: true,
                  },
                ]
              : []),
          ]}
          onSelect={(id) => {
            if (id === "play") onPlay();
            if (id === PLAY_FROM_SERVER_MENU_ID && !serverUnavailableNow) onPlayServer?.();
            if (id === "revealDownload") onRevealDownload?.();
            if (id === "changeQuality") onChangeQuality?.();
            if (id === "cancelQualityChange") onCancelQualityChange?.();
            if (id === "retryDownload") onRetryDownload?.();
            if (id === "downloadAgain") onRetryDownload?.();
            if (id === "download") onDownload?.();
            if (id === "watched" && !watchedPending) void onToggleWatched?.();
            if (id === "watchlist") onToggleWatchlist?.();
            if (id === "favorite") onToggleFavorite?.();
            if (id === "refreshMetadata") onRefreshMetadata?.();
            if (id === "removeDownload") onRemoveDownload?.();
          }}
        >
          <Button
            type="button"
            size="sm"
            icon="moreVertical"
            title={t("Episode options")}
            className="astrid-episode__more"
            aria-haspopup="menu"
            aria-label={t("Options for {numbering}: {title}", {
              numbering: episode.numbering,
              title: episode.title,
            })}
          />
        </ContextMenu>
      </div>
    </div>
  );
}

function monitorModeIcon(mode: string): IconName {
  switch (mode) {
    case "all":
      return "collection";
    case "future":
      return "calendar";
    case "latest_season":
      return "download";
    case "specific_seasons":
      return "list";
    default:
      return "calendar";
  }
}

function replacementRunning(record?: DownloadRecord): boolean {
  return record?.replacement?.state === "preparing" || record?.replacement?.state === "downloading";
}

function qualityChoicesForEligibility(eligibility: DownloadEligibility): DownloadQualityChoice[] {
  if (eligibility.qualityChoices?.length) return eligibility.qualityChoices;
  const available = new Set((eligibility.qualities ?? []).map((quality) => quality.preset));
  return (eligibility.availableQualities ?? eligibility.qualities ?? []).map((quality) => ({
    ...quality,
    available: available.has(quality.preset),
  }));
}

export function seriesWatchedMessage(
  watched: boolean,
  episodeCount: number | undefined,
  seasons: Pick<SeasonSummaryPayload, "episodeCount">[],
): string {
  const total = episodeCount ?? seasons.reduce((sum, season) => sum + season.episodeCount, 0);
  if (total <= 0) {
    return watched
      ? t("This will mark all episodes as watched.")
      : t("This will mark all episodes as unwatched.");
  }
  if (total === 1) {
    return watched
      ? t("This will mark 1 episode as watched.")
      : t("This will mark 1 episode as unwatched.");
  }
  const count = formatCount(total);
  return watched
    ? t("This will mark all {count} episodes as watched.", { count })
    : t("This will mark all {count} episodes as unwatched.", { count });
}

/** Fraction watched (0–1) for the title's poster bar, from the server's
 * rollup: an episode (or film) part-way through, not finished. Undefined when
 * there is no partial progress to show. */
export function detailProgress(detail: {
  isSeries: boolean;
  isFullyWatched: boolean;
  rollup?: { played: boolean; positionSeconds?: number; durationSeconds?: number };
  positionSeconds?: number;
  durationSeconds?: number;
}): number | undefined {
  if (detail.isSeries || detail.isFullyWatched) return undefined;
  const rollup = detail.rollup;
  if (rollup?.played) return undefined;
  // The rollup's saved position is the item's own (`user_data`); a started
  // item card also carries the pair at the top level, used as a fallback.
  const positionSeconds = rollup?.positionSeconds ?? detail.positionSeconds;
  const durationSeconds = rollup?.durationSeconds ?? detail.durationSeconds;
  if (positionSeconds === undefined || durationSeconds === undefined || durationSeconds <= 0)
    return undefined;
  const fraction = positionSeconds / durationSeconds;
  if (fraction <= 0 || fraction >= 1) return undefined;
  return fraction;
}

function castKey(member: CastMemberPayload) {
  return `${member.order}-${member.name}-${member.character}`;
}

function SeriesResume({
  resume,
  onOpen,
  playbackAction,
}: {
  resume: NonNullable<TitleDetailPayload["seriesResume"]>;
  onOpen: () => void;
  playbackAction: ReactNode;
}) {
  const { title, fraction, remainingMinutes, episodeLabel } = resume;
  return (
    <div className="astrid-detail__resume">
      <div className="astrid-detail__resume-episode">
        {episodeLabel ? (
          <span className="astrid-detail__resume-numbering">{episodeLabel}</span>
        ) : null}
        <h2 className="astrid-detail__resume-title">
          <button type="button" onClick={onOpen}>
            {title || t("Episode details")}
          </button>
        </h2>
        {fraction !== undefined || remainingMinutes !== undefined ? (
          <div className="astrid-detail__resume-time">
            {fraction !== undefined && (
              <div
                className="astrid-detail__resume-progress"
                role="progressbar"
                aria-label={t("Episode progress")}
                aria-valuenow={fraction * 100}
                aria-valuetext={t("{percent} watched", { percent: formatPercent(fraction) })}
              >
                <span style={{ width: `${fraction * 100}%` }} />
              </div>
            )}
            {remainingMinutes !== undefined &&
              t("{runtime} left", { runtime: runtimeLabel(remainingMinutes) })}
          </div>
        ) : null}
      </div>
      {playbackAction}
    </div>
  );
}

function runtimeLabel(minutes: number) {
  if (minutes < 60) return t("{minutes} min", { minutes: formatCount(minutes) });
  const hours = formatCount(Math.floor(minutes / 60));
  const remaining = minutes % 60;
  return remaining === 0
    ? t("{hours}h", { hours })
    : t("{hours}h {minutes}m", { hours, minutes: formatCount(remaining) });
}

/** Formats the server's `YYYY-MM-DD` air date in the active locale, or empty
 * when the server sent no valid calendar date (parsed at local noon). */
function airDateLabel(raw: string | undefined): string {
  return formatDate(raw);
}
