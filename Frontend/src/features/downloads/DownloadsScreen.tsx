import { useEffect, useMemo, useState } from "react";
import { Skeleton } from "../../components/common/Skeleton";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Commands, Events } from "../../bridge/types";
import type {
  CommandName,
  DownloadRecord,
  DownloadRefusal,
  DownloadsCapabilityState,
  DownloadSubscriptionPayload,
  DownloadsLibraryState,
  DownloadSubscriptionUpdateRequest,
} from "../../bridge/types";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { useBridge } from "../../app/BridgeContext";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { Tooltip } from "../../components/common/Tooltip";
import { Icon } from "../../components/common/Icon";
import { CircularProgress } from "../../components/common/CircularProgress";
import { StateView } from "../home/HomeScreen";
import { t } from "../../i18n";
import {
  formatBytes,
  formatRemainingTime,
  formatSpeed,
  monitorModeLabel,
  qualityLabel,
} from "./downloadFormatting";
import {
  capitalizeTerm,
  downloadTerminology,
  type DownloadTerminology,
} from "./libraryTerminology";
import { useDownloadArtwork } from "./downloadArtwork";
import {
  downloadIndeterminate,
  downloadProgress,
  isCompletedDownload,
  summarizeDownloadActivity,
} from "./downloadActivity";
import type { DownloadActivitySummary } from "./downloadActivity";

/**
 * The Downloads page.
 *
 * Active transfers and completed local copies are separate sections. Episodes
 * are grouped by their series and then by season, so a 30-episode batch is one
 * calm card with an expandable list and multi-select. All progress, speeds,
 * estimates and states come from the native download library; React only
 * formats them and sends identifiers.
 */
export function DownloadsScreen({
  openTitle,
  terminology: terminologyProp,
}: {
  openTitle?: (itemID: string) => void;
  terminology?: DownloadTerminology;
}) {
  const terminology = terminologyProp ?? downloadTerminology();
  const bridge = useBridge();
  const capability = useCommandState<DownloadsCapabilityState>(Commands.downloadsCapability);
  const library = useCommandState<DownloadsLibraryState>(Commands.downloadsLibrary);
  const [actionError, setActionError] = useState<string | null>(null);
  const [pendingRemoval, setPendingRemoval] = useState<RemovalRequest | null>(null);
  const [removing, setRemoving] = useState(false);
  const state = capability.data;
  const entries = library.data?.entries ?? [];
  const subscriptions = library.data?.subscriptions ?? [];
  useBridgeEvent<DownloadsCapabilityState>(Events.downloadsCapabilityChanged, capability.replace);
  useBridgeEvent<DownloadsLibraryState>(Events.downloadsLibraryChanged, library.replace);

  const qualityOptions = useMemo(
    () => new Map((state?.qualities ?? []).map((quality) => [quality.preset, quality])),
    [state?.qualities],
  );
  const qualityText = (preset: string) => qualityLabel(qualityOptions.get(preset) ?? { preset });
  const activeEntries = useMemo(
    () => entries.filter((entry) => !isCompletedDownload(entry)),
    [entries],
  );
  const completedEntries = useMemo(
    () => entries.filter((entry) => isCompletedDownload(entry)),
    [entries],
  );
  const activeGroups = useMemo(() => groupDownloads(activeEntries), [activeEntries]);
  const completedGroups = useMemo(() => groupDownloads(completedEntries), [completedEntries]);
  const activity = useMemo(() => summarizeDownloadActivity(entries), [entries]);
  const spinning = useDelayedFlag(library.data?.isSyncing === true, 280);
  const offline =
    (capability.error !== undefined || state?.reason === "error" || state?.reason === "unknown") &&
    (entries.length > 0 || subscriptions.length > 0);

  const runLibraryCommand = (command: CommandName, payload: unknown) => {
    setActionError(null);
    void bridge
      .send<DownloadsLibraryState | void>(command, payload)
      .then((result) => {
        if (result && typeof result === "object") library.replace(result);
      })
      .catch((error: unknown) => {
        setActionError(error instanceof Error ? error.message : t("The download action failed."));
      });
  };

  const runForEach = (command: CommandName, ids: string[]) => {
    if (ids.length === 0) return;
    setActionError(null);
    void (async () => {
      try {
        let last: DownloadsLibraryState | undefined;
        for (const downloadID of ids) {
          last = await bridge.send<DownloadsLibraryState>(command, { downloadID });
        }
        if (last) library.replace(last);
      } catch (error: unknown) {
        setActionError(error instanceof Error ? error.message : t("The download action failed."));
      }
    })();
  };

  const prioritize = (downloadID: string) => {
    runLibraryCommand(Commands.downloadsPrioritize, { downloadID });
  };

  const pausableActive = activeEntries.filter(
    (entry) =>
      !entry.isPlayable &&
      !entry.pendingDelete &&
      entry.phase !== "revoked" &&
      (entry.retrying ||
        entry.phase === "waiting" ||
        entry.phase === "preparing" ||
        entry.phase === "downloading"),
  );
  const resumableActive = activeEntries.filter(
    (entry) => entry.phase === "paused" && !entry.pendingDelete,
  );

  const reveal = (downloadID: string) => {
    setActionError(null);
    void bridge.send(Commands.downloadsReveal, { downloadID }).catch((error: unknown) => {
      setActionError(
        error instanceof Error ? error.message : t("The download could not be revealed."),
      );
    });
  };

  const play = (downloadID: string) => {
    setActionError(null);
    void bridge.send(Commands.downloadsPlay, { downloadID }).catch((error: unknown) => {
      setActionError(
        error instanceof Error ? error.message : t("The download could not be played."),
      );
    });
  };

  const confirmRemoval = () => {
    if (!pendingRemoval || removing) return;
    setRemoving(true);
    setActionError(null);
    const request = pendingRemoval;
    void (async () => {
      try {
        if (request.kind === "monitor" && request.subscriptionID) {
          const result = await bridge.send<DownloadsLibraryState>(
            Commands.downloadsSubscriptionDelete,
            { subscriptionID: request.subscriptionID },
          );
          library.replace(result);
        } else {
          let last: DownloadsLibraryState | undefined;
          for (const downloadID of request.ids) {
            last = await bridge.send<DownloadsLibraryState>(Commands.downloadsDelete, {
              downloadID,
            });
          }
          if (last) {
            library.replace(last);
          } else {
            await library.reload();
          }
        }
        setPendingRemoval(null);
      } catch (error: unknown) {
        setActionError(error instanceof Error ? error.message : t("The download action failed."));
        setPendingRemoval(null);
      } finally {
        setRemoving(false);
      }
    })();
  };

  if (capability.error && entries.length === 0 && subscriptions.length === 0) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader activity={activity} state={library.data} spinning={false} />
        <StateView
          icon="download"
          title={t("Downloads aren't available right now")}
          detail={t(
            "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
          )}
          retry={capability.reload}
        />
      </div>
    );
  }
  if (
    (capability.loading && !state && entries.length === 0) ||
    (library.loading && !library.data && entries.length === 0) ||
    state?.reason === "unknown"
  ) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader activity={activity} state={library.data} spinning={false} />
        <DownloadsSkeleton />
      </div>
    );
  }

  const serverAvailable = state?.availability === "available";
  if (entries.length === 0 && subscriptions.length === 0 && !serverAvailable && !offline) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader activity={activity} state={library.data} spinning={false} />
        <StateView
          icon="download"
          title={t("Downloads aren't available right now")}
          detail={unavailableDetail(state?.reason)}
          retry={state?.availability === "unavailable" ? capability.reload : undefined}
        />
        {library.data?.error ? (
          <p className="astrid-downloads__notice">{library.data.error}</p>
        ) : null}
      </div>
    );
  }

  const notice = offline
    ? undefined
    : (actionError ??
      library.data?.error ??
      (!serverAvailable && state ? unavailableDetail(state.reason) : undefined));
  const removal = removalCopy(pendingRemoval, terminology);
  const detailOpenTitle = offline ? undefined : openTitle;

  return (
    <div className="astrid-page--scroll astrid-downloads">
      <DownloadsHeader activity={activity} state={library.data} spinning={spinning} />
      {offline ? (
        <p className="astrid-downloads__offline-notice" role="status">
          <Icon name="wifiSlash" size={15} />
          <span>{t("Offline — showing downloads saved on this Mac.")}</span>
        </p>
      ) : null}
      {notice ? (
        <p className="astrid-downloads__notice" role="status">
          {notice}
        </p>
      ) : null}

      {activeGroups.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-active">
          <div className="astrid-downloads__section-heading">
            <h3 className="astrid-downloads__heading" id="astrid-downloads-active">
              {t("Active downloads")}
            </h3>
            <span className="astrid-downloads__section-meta">{activeSectionSummary(activity)}</span>
            {pausableActive.length > 0 || resumableActive.length > 0 ? (
              <div className="astrid-downloads__queue-actions">
                {pausableActive.length > 0 ? (
                  <Tooltip label={t("Pause all downloads")}>
                    <button
                      type="button"
                      className="astrid-button"
                      data-size="sm"
                      aria-label={t("Pause all downloads")}
                      onClick={() => runLibraryCommand(Commands.downloadsPauseAll, {})}
                    >
                      <Icon name="pause" size={14} />
                      {t("Pause all")}
                    </button>
                  </Tooltip>
                ) : null}
                {resumableActive.length > 0 ? (
                  <Tooltip label={t("Resume all downloads")}>
                    <button
                      type="button"
                      className="astrid-button"
                      data-size="sm"
                      disabled={offline}
                      aria-label={t("Resume all downloads")}
                      onClick={() => runLibraryCommand(Commands.downloadsResumeAll, {})}
                    >
                      <Icon name="play" size={14} />
                      {t("Resume all")}
                    </button>
                  </Tooltip>
                ) : null}
              </div>
            ) : null}
          </div>
          {activeGroups.length > 0 ? (
            <div className="astrid-downloads__aggregate">
              <CircularProgress
                value={activity.aggregateProgress}
                indeterminate={activity.indeterminate}
                size={18}
                stroke={2.4}
                label={activeSectionSummary(activity)}
              />
              <div
                className="astrid-download-card__progress"
                role="progressbar"
                aria-label={t("Overall download progress")}
                aria-valuemin={0}
                aria-valuemax={100}
                aria-valuenow={
                  activity.indeterminate ? undefined : Math.round(activity.aggregateProgress * 100)
                }
              >
                <span
                  style={{
                    width: activity.indeterminate
                      ? "30%"
                      : `${Math.round(activity.aggregateProgress * 100)}%`,
                  }}
                />
              </div>
            </div>
          ) : null}
          <ul className="astrid-download-cards">
            {activeGroups.map((group) => (
              <DownloadGroupCard
                key={group.key}
                group={group}
                section="active"
                qualityText={qualityText}
                terminology={terminology}
                openTitle={detailOpenTitle}
                offline={offline}
                onPlay={play}
                onPause={(id) => runForEach(Commands.downloadsPause, [id])}
                onResume={(id) => runForEach(Commands.downloadsResume, [id])}
                onRetry={(id) => runForEach(Commands.downloadsRetry, [id])}
                onPauseMany={(ids) => runForEach(Commands.downloadsPause, ids)}
                onResumeMany={(ids) => runForEach(Commands.downloadsResume, ids)}
                onRetryMany={(ids) => runForEach(Commands.downloadsRetry, ids)}
                onPrioritize={prioritize}
                onPrioritizeMany={(ids) => runForEach(Commands.downloadsPrioritize, ids)}
                onReveal={reveal}
                onRequestRemoval={setPendingRemoval}
              />
            ))}
          </ul>
        </section>
      ) : null}

      {completedGroups.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-completed">
          <div className="astrid-downloads__section-heading">
            <h3 className="astrid-downloads__heading" id="astrid-downloads-completed">
              {t("Completed")}
            </h3>
            <span className="astrid-downloads__folder">{t("Saved in Downloads/Astrid")}</span>
          </div>
          <ul className="astrid-download-cards">
            {completedGroups.map((group) => (
              <DownloadGroupCard
                key={group.key}
                group={group}
                section="completed"
                qualityText={qualityText}
                terminology={terminology}
                openTitle={detailOpenTitle}
                offline={offline}
                onPlay={play}
                onPause={(id) => runForEach(Commands.downloadsPause, [id])}
                onResume={(id) => runForEach(Commands.downloadsResume, [id])}
                onRetry={(id) => runForEach(Commands.downloadsRetry, [id])}
                onPauseMany={(ids) => runForEach(Commands.downloadsPause, ids)}
                onResumeMany={(ids) => runForEach(Commands.downloadsResume, ids)}
                onRetryMany={(ids) => runForEach(Commands.downloadsRetry, ids)}
                onPrioritize={prioritize}
                onPrioritizeMany={(ids) => runForEach(Commands.downloadsPrioritize, ids)}
                onReveal={reveal}
                onRequestRemoval={setPendingRemoval}
              />
            ))}
          </ul>
          {library.data && library.data.pendingProgressCount > 0 ? (
            <p className="astrid-downloads__hint">
              {t("Offline watch progress will sync when the server is reachable.")}
            </p>
          ) : null}
        </section>
      ) : null}

      {subscriptions.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-monitors">
          <h3 className="astrid-downloads__heading" id="astrid-downloads-monitors">
            {t("{library} monitors", { library: capitalizeTerm(terminology.shows.plural) })}
          </h3>
          <ul className="astrid-download-cards">
            {subscriptions.map((subscription) => (
              <SubscriptionRow
                key={subscription.subscriptionID}
                subscription={subscription}
                openTitle={detailOpenTitle}
                offline={offline}
                onToggle={() => {
                  const payload: DownloadSubscriptionUpdateRequest = {
                    subscriptionID: subscription.subscriptionID,
                    active: !subscription.active,
                  };
                  runLibraryCommand(Commands.downloadsSubscriptionUpdate, payload);
                }}
                onDelete={() =>
                  setPendingRemoval({
                    kind: "monitor",
                    ids: [],
                    active: false,
                    subscriptionID: subscription.subscriptionID,
                  })
                }
              />
            ))}
          </ul>
        </section>
      ) : null}

      {entries.length === 0 && subscriptions.length === 0 && (serverAvailable || offline) ? (
        <>
          <StateView
            icon="download"
            title={t("No downloads yet")}
            detail={t(
              "Choose Download on a {movie}, episode or {show} to keep it on this Mac for offline viewing.",
              {
                movie: terminology.movies.singular,
                show: terminology.shows.singular,
              },
            )}
          />
          <p className="astrid-downloads__empty-hint">
            {t("Downloaded files are saved in Downloads/Astrid on this Mac.")}
          </p>
          {state && serverAvailable ? (
            <DownloadsAvailable state={state} terminology={terminology} />
          ) : null}
        </>
      ) : null}

      {removal ? (
        <ConfirmDialog
          title={removal.title}
          message={removal.message}
          icon={pendingRemoval?.active ? "download" : "trash"}
          destructive
          cancelLabel={t("Keep")}
          confirmLabel={removal.confirm}
          busy={removing}
          onCancel={() => setPendingRemoval(null)}
          onConfirm={confirmRemoval}
        />
      ) : null}
    </div>
  );
}

interface RemovalRequest {
  kind: "downloads" | "monitor";
  ids: string[];
  active: boolean;
  failed?: boolean;
  subscriptionID?: string;
}

function removalCopy(
  request: RemovalRequest | null,
  terminology: DownloadTerminology,
): { title: string; message: string; confirm: string } | null {
  if (!request) return null;
  if (request.kind === "monitor") {
    return {
      title: t("Delete {library} monitor?", { library: terminology.shows.singular }),
      message: t(
        "Silo will stop downloading new episodes for this {library}. Existing downloads stay on this Mac.",
        { library: terminology.shows.singular },
      ),
      confirm: t("Delete monitor"),
    };
  }
  const count = request.ids.length;
  if (request.failed) {
    return count > 1
      ? {
          title: t("Remove failed downloads?"),
          message: t(
            "This removes the failed downloads, their partial files, and their entries from Silo. The titles stay in your library.",
          ),
          confirm: t("Remove downloads"),
        }
      : {
          title: t("Remove failed download?"),
          message: t(
            "This removes the failed download, its partial files, and its entry from Silo. The title stays in your library.",
          ),
          confirm: t("Remove download"),
        };
  }
  if (request.active) {
    return count > 1
      ? {
          title: t("Cancel selected downloads?"),
          message: t(
            "This stops the selected transfers, removes their partial or local files, and removes their download entries from Silo. The titles stay in your library.",
          ),
          confirm: t("Cancel downloads"),
        }
      : {
          title: t("Cancel download?"),
          message: t(
            "This stops the transfer, removes its partial or local files, and removes its download entry from Silo. The title stays in your library.",
          ),
          confirm: t("Cancel download"),
        };
  }
  return count > 1
    ? {
        title: t("Delete selected local downloads?"),
        message: t(
          "This removes the selected downloaded files from this Mac and their entries from Silo. The titles stay in your library.",
        ),
        confirm: t("Delete local downloads"),
      }
    : {
        title: t("Delete local download?"),
        message: t(
          "This removes the downloaded file from this Mac and its entry from Silo. The title stays in your library.",
        ),
        confirm: t("Delete local download"),
      };
}

interface DownloadGroup {
  key: string;
  contentID: string;
  isShow: boolean;
  title: string;
  entries: DownloadRecord[];
  updatedAt: string;
}

function groupDownloads(entries: DownloadRecord[]): DownloadGroup[] {
  const groups = new Map<string, DownloadGroup>();
  for (const record of entries) {
    const isMovie = record.kind === "movie" && !record.episodeID && !record.seriesID;
    const contentID = isMovie ? record.contentID : (record.seriesID ?? record.contentID);
    const key = `${isMovie ? "movie" : "series"}:${contentID}`;
    let group = groups.get(key);
    if (!group) {
      const parsedTitle = isMovie ? undefined : seriesTitleFromRecord(record);
      group = {
        key,
        contentID,
        isShow: !isMovie,
        title: isMovie ? record.title : (parsedTitle ?? record.title),
        entries: [],
        updatedAt: record.updatedAt,
      };
      groups.set(key, group);
    }
    group.entries.push(record);
    if (record.updatedAt > group.updatedAt) group.updatedAt = record.updatedAt;
  }
  return [...groups.values()]
    .map((group) => ({
      ...group,
      entries: [...group.entries].sort(compareEpisodes),
    }))
    .sort((left, right) => right.updatedAt.localeCompare(left.updatedAt));
}

function compareEpisodes(left: DownloadRecord, right: DownloadRecord): number {
  const leftSeason = left.seasonNumber ?? 0;
  const rightSeason = right.seasonNumber ?? 0;
  if (leftSeason !== rightSeason) return leftSeason - rightSeason;
  const leftEpisode = left.episodeNumber ?? 0;
  const rightEpisode = right.episodeNumber ?? 0;
  if (leftEpisode !== rightEpisode) return leftEpisode - rightEpisode;
  return left.title.localeCompare(right.title);
}

function episodeNumbering(record: DownloadRecord): string | undefined {
  if (record.seasonNumber != null && record.episodeNumber != null) {
    return `S${record.seasonNumber} E${record.episodeNumber}`;
  }
  const match = record.subtitle?.match(/S\d+ E\d+$/);
  return match?.[0];
}

function seriesTitleFromRecord(record: DownloadRecord): string | undefined {
  const numbering = episodeNumbering(record);
  if (record.subtitle && numbering && record.subtitle.endsWith(numbering)) {
    const prefix = record.subtitle
      .slice(0, -numbering.length)
      .replace(/\s*·\s*$/, "")
      .trim();
    if (prefix) return prefix;
  }
  if (record.subtitle && record.episodeID && record.subtitle.includes(" · ")) {
    return record.subtitle.split(" · ")[0];
  }
  return undefined;
}

function activeSectionSummary(activity: DownloadActivitySummary): string {
  const count = activity.activeCount;
  const countLabel =
    count === 1 ? t("1 active download") : t("{count} active downloads", { count: String(count) });
  if (activity.indeterminate) return countLabel;
  return `${countLabel} · ${Math.round(activity.aggregateProgress * 100)}%`;
}

function DownloadsHeader({
  activity,
  state,
  spinning,
}: {
  activity: DownloadActivitySummary;
  state?: DownloadsLibraryState;
  spinning: boolean;
}) {
  return (
    <header className="astrid-downloads__header">
      <div className="astrid-downloads__title-row">
        <h2 className="astrid-page__title">{t("Downloads")}</h2>
        {spinning ? (
          <span
            className="astrid-spinner astrid-downloads__spinner"
            role="status"
            aria-label={t("Updating…")}
          />
        ) : null}
      </div>
      {state ? (
        <p className="astrid-downloads__hint">
          {[
            t("{count} downloaded", { count: String(activity.completedCount) }),
            `${formatBytes(state.profileBytes)} ${t("used")}`,
            state.availableDiskBytes !== undefined
              ? t("{size} available", { size: formatBytes(state.availableDiskBytes) })
              : undefined,
            activity.activeCount > 0
              ? t("{count} active", { count: String(activity.activeCount) })
              : undefined,
          ]
            .filter(Boolean)
            .join(" · ")}
        </p>
      ) : null}
      <p className="astrid-downloads__hint">
        {t("Downloaded files are saved in Downloads/Astrid on this Mac.")}
      </p>
    </header>
  );
}

function DownloadGroupCard({
  group,
  section,
  qualityText,
  terminology,
  openTitle,
  offline,
  onPlay,
  onPause,
  onResume,
  onRetry,
  onPauseMany,
  onResumeMany,
  onRetryMany,
  onPrioritize,
  onPrioritizeMany,
  onReveal,
  onRequestRemoval,
}: {
  group: DownloadGroup;
  section: "active" | "completed";
  qualityText: (preset: string) => string;
  terminology: DownloadTerminology;
  openTitle?: (itemID: string) => void;
  offline: boolean;
  onPlay: (downloadID: string) => void;
  onPause: (downloadID: string) => void;
  onResume: (downloadID: string) => void;
  onRetry: (downloadID: string) => void;
  onPauseMany: (ids: string[]) => void;
  onResumeMany: (ids: string[]) => void;
  onRetryMany: (ids: string[]) => void;
  onPrioritize: (downloadID: string) => void;
  onPrioritizeMany: (ids: string[]) => void;
  onReveal: (downloadID: string) => void;
  onRequestRemoval: (request: RemovalRequest) => void;
}) {
  const [expanded, setExpanded] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const entries = group.entries;
  const playable = entries.filter((entry) => entry.isPlayable);
  const firstPlayable = playable[0];
  const representative =
    firstPlayable ??
    entries.find((entry) => entry.phase === "downloading" || entry.phase === "ready") ??
    entries[0];
  const poster = useDownloadArtwork(
    representative?.downloadID,
    group.isShow ? "series_poster" : "poster",
    "poster",
  );
  const single = entries.length === 1 ? entries[0] : undefined;
  const still = useDownloadArtwork(
    group.isShow && single?.isPlayable ? single.downloadID : undefined,
    "poster",
  );
  const summary = summariseGroup(entries);
  const qualityLabels = [...new Set(entries.map((entry) => qualityText(entry.quality)))];
  const qualitySummary = qualityLabels.length === 1 ? qualityLabels[0] : t("Mixed quality");
  const selectedEntries = entries.filter((entry) => selected.has(entry.downloadID));
  const allSelected = entries.length > 0 && selectedEntries.length === entries.length;
  const activeEntries = entries.filter((entry) => !entry.isPlayable);
  const downloadingIds = activeEntries
    .filter((entry) => entry.phase === "downloading")
    .map((entry) => entry.downloadID);
  const pausedIds = activeEntries
    .filter((entry) => entry.phase === "paused")
    .map((entry) => entry.downloadID);
  const failedIds = activeEntries
    .filter((entry) => entry.phase === "failed" || entry.retrying)
    .map((entry) => entry.downloadID);
  const prioritizableEntries = activeEntries.filter(
    (entry) =>
      entry.phase === "waiting" &&
      !entry.pendingDelete &&
      (entry.queuePosition === undefined || entry.queuePosition > 1),
  );
  const prioritizableIds = prioritizableEntries.map((entry) => entry.downloadID);
  const allFailed =
    activeEntries.length > 0 &&
    activeEntries.every(
      (entry) => entry.phase === "failed" || entry.retrying || entry.pendingDelete,
    );

  const toggleSelected = (downloadID: string) => {
    setSelected((current) => {
      const next = new Set(current);
      if (next.has(downloadID)) next.delete(downloadID);
      else next.add(downloadID);
      return next;
    });
  };

  const toggleAll = () => {
    setSelected(allSelected ? new Set() : new Set(entries.map((entry) => entry.downloadID)));
  };

  const subtitleLine = (() => {
    if (!group.isShow) return undefined;
    if (single) {
      return [episodeNumbering(single), single.title].filter(Boolean).join(" · ");
    }
    const seasons = new Set(entries.map((entry) => entry.seasonNumber ?? 0)).size;
    const countLabel = t(entries.length === 1 ? "{count} episode" : "{count} episodes", {
      count: String(entries.length),
    });
    return seasons > 1
      ? `${t("{count} seasons", { count: String(seasons) })} · ${countLabel}`
      : countLabel;
  })();

  const menuItems = [
    ...(section === "completed" && firstPlayable
      ? [
          { id: "play", label: t("Play"), icon: "play" as const },
          { id: "reveal", label: t("Open in Finder"), icon: "folder" as const },
        ]
      : []),
    ...(section === "active" && downloadingIds.length > 0
      ? [
          {
            id: "pause",
            label: downloadingIds.length > 1 ? t("Pause all") : t("Pause"),
            icon: "pause" as const,
          },
        ]
      : []),
    ...(section === "active" && pausedIds.length > 0 && !offline
      ? [
          {
            id: "resume",
            label: pausedIds.length > 1 ? t("Resume all") : t("Resume"),
            icon: "play" as const,
          },
        ]
      : []),
    ...(section === "active" && failedIds.length > 0 && !offline
      ? [
          {
            id: "retry",
            label: failedIds.length > 1 ? t("Retry failed") : t("Retry"),
            icon: "refresh" as const,
          },
        ]
      : []),
    ...(section === "active" && prioritizableIds.length > 0
      ? [
          {
            id: "prioritize",
            label: t("Download next"),
            icon: "arrowUp" as const,
          },
        ]
      : []),
    ...(openTitle
      ? [
          {
            id: "open",
            label: group.isShow
              ? t("Go to {library}", { library: terminology.shows.singular })
              : t("Go to {library}", { library: terminology.movies.singular }),
            icon: "play" as const,
          },
        ]
      : []),
    {
      id: "remove",
      label:
        section === "completed"
          ? entries.length > 1
            ? t("Delete local downloads")
            : t("Delete local download")
          : allFailed
            ? entries.length > 1
              ? t("Remove failed downloads")
              : t("Remove failed download")
            : entries.length > 1
              ? t("Cancel all downloads")
              : t("Cancel download"),
      icon: "trash" as const,
      destructive: true,
      separatorBefore: true,
    },
  ];

  const requestRemoveEntries = (targets: DownloadRecord[]) => {
    onRequestRemoval({
      kind: "downloads",
      ids: targets.map((entry) => entry.downloadID),
      active: targets.some((entry) => !entry.isPlayable),
      failed:
        targets.length > 0 &&
        targets.every(
          (entry) =>
            !entry.isPlayable &&
            (entry.phase === "failed" || entry.retrying || entry.pendingDelete),
        ),
    });
  };

  const onMenuSelect = (id: string) => {
    if (id === "play" && firstPlayable) onPlay(firstPlayable.downloadID);
    if (id === "reveal" && firstPlayable) onReveal(firstPlayable.downloadID);
    if (id === "pause") onPauseMany(downloadingIds);
    if (id === "resume") onResumeMany(pausedIds);
    if (id === "retry") onRetryMany(failedIds);
    if (id === "prioritize") onPrioritizeMany([...prioritizableIds].reverse());
    if (id === "open" && openTitle) openTitle(group.contentID);
    if (id === "remove") requestRemoveEntries(entries);
  };

  const seasonSections = (() => {
    if (!group.isShow) return [];
    const map = new Map<number, DownloadRecord[]>();
    for (const entry of entries) {
      const season = entry.seasonNumber ?? 0;
      const list = map.get(season) ?? [];
      list.push(entry);
      map.set(season, list);
    }
    return [...map.entries()]
      .sort(([left], [right]) => left - right)
      .map(([season, seasonEntries]) => ({
        season,
        label: season === 0 ? t("Specials") : t("Season {number}", { number: String(season) }),
        entries: seasonEntries,
      }));
  })();

  return (
    <li className="astrid-download-card" data-phase={summary.phase} data-section={section}>
      <div className="astrid-download-card__body">
        <button
          type="button"
          className="astrid-download-card__poster"
          disabled={!openTitle}
          aria-label={group.title}
          onClick={() => openTitle?.(group.contentID)}
        >
          {poster ? (
            <img src={poster} alt="" draggable={false} />
          ) : (
            <span className="astrid-download-card__poster-fallback" aria-hidden="true">
              <Icon name={group.isShow ? "tv" : "movies"} size={26} />
            </span>
          )}
          {group.isShow && entries.length > 1 ? (
            <span className="astrid-download-card__count">
              {t(entries.length === 1 ? "{count} episode" : "{count} episodes", {
                count: String(entries.length),
              })}
            </span>
          ) : null}
        </button>

        <div className="astrid-download-card__main">
          <div className="astrid-download-card__heading">
            <div className="astrid-download-card__titles">
              <button
                type="button"
                className="astrid-download-card__title"
                disabled={!openTitle}
                onClick={() => openTitle?.(single?.episodeID ?? group.contentID)}
              >
                {group.title}
              </button>
              {subtitleLine ? (
                <button
                  type="button"
                  className="astrid-download-card__subtitle"
                  disabled={!openTitle || !single?.episodeID}
                  onClick={() => single?.episodeID && openTitle?.(single.episodeID)}
                >
                  {subtitleLine}
                </button>
              ) : null}
            </div>
            {group.isShow && single && still ? (
              <img className="astrid-download-card__still" src={still} alt="" draggable={false} />
            ) : null}
          </div>

          {section === "active" ? (
            <DownloadStatusSummary summary={summary} entries={entries} />
          ) : null}

          <p className="astrid-download-card__meta">
            {[qualitySummary, formatBytes(summary.totalSize), summary.locationLabel]
              .filter(Boolean)
              .join(" · ")}
          </p>

          <div className="astrid-download-card__actions">
            {firstPlayable ? (
              <button
                type="button"
                className="astrid-button"
                data-variant="primary"
                data-size="sm"
                onClick={() => onPlay(firstPlayable.downloadID)}
              >
                <Icon name="play" size={15} weight="fill" />
                {t("Play")}
              </button>
            ) : null}
            {section === "completed" && single ? (
              <Tooltip label={t("Delete local download")}>
                <button
                  type="button"
                  className="astrid-button"
                  data-size="sm"
                  data-icon-only="true"
                  aria-label={t("Delete local download")}
                  onClick={() => requestRemoveEntries(entries)}
                >
                  <Icon name="trash" size={15} />
                </button>
              </Tooltip>
            ) : null}
            {section === "active" && single ? (
              <ActiveSingleActions
                record={single}
                offline={offline}
                onPause={() => onPause(single.downloadID)}
                onResume={() => onResume(single.downloadID)}
                onRetry={() => onRetry(single.downloadID)}
                onPrioritize={() => onPrioritize(single.downloadID)}
                onCancel={() => requestRemoveEntries(entries)}
              />
            ) : null}
            {section === "active" && !single ? (
              <>
                {downloadingIds.length > 0 ? (
                  <button
                    type="button"
                    className="astrid-button"
                    data-size="sm"
                    onClick={() => onPauseMany(downloadingIds)}
                  >
                    <Icon name="pause" size={14} />
                    {t("Pause all")}
                  </button>
                ) : null}
                {pausedIds.length > 0 ? (
                  <button
                    type="button"
                    className="astrid-button"
                    data-size="sm"
                    disabled={offline}
                    onClick={() => onResumeMany(pausedIds)}
                  >
                    <Icon name="play" size={14} />
                    {t("Resume all")}
                  </button>
                ) : null}
                {failedIds.length > 0 ? (
                  <button
                    type="button"
                    className="astrid-button"
                    data-size="sm"
                    disabled={offline}
                    onClick={() => onRetryMany(failedIds)}
                  >
                    <Icon name="refresh" size={14} />
                    {t("Retry failed")}
                  </button>
                ) : null}
                <button
                  type="button"
                  className="astrid-button"
                  data-size="sm"
                  data-variant="destructive"
                  onClick={() => requestRemoveEntries(activeEntries)}
                >
                  <Icon name="trash" size={14} />
                  {allFailed ? t("Remove all") : t("Cancel all")}
                </button>
              </>
            ) : null}
            {entries.length > 1 ? (
              <button
                type="button"
                className="astrid-button"
                data-size="sm"
                aria-expanded={expanded}
                onClick={() => setExpanded((value) => !value)}
              >
                {expanded ? t("Hide episodes") : t("Show episodes")}
              </button>
            ) : null}
            <ContextMenu trigger="trigger" items={menuItems} onSelect={onMenuSelect}>
              <Tooltip label={t("Download options")}>
                <button
                  type="button"
                  className="astrid-button"
                  data-size="sm"
                  data-icon-only="true"
                  aria-haspopup="menu"
                  aria-label={t("Download options")}
                >
                  <Icon name="moreVertical" size={16} />
                </button>
              </Tooltip>
            </ContextMenu>
          </div>
        </div>
      </div>

      {entries.length > 1 && expanded ? (
        <div className="astrid-download-episodes">
          <div className="astrid-download-episodes__toolbar">
            <label className="astrid-download-episodes__select-all">
              <input
                type="checkbox"
                checked={allSelected}
                ref={(node) => {
                  if (node) node.indeterminate = selectedEntries.length > 0 && !allSelected;
                }}
                onChange={toggleAll}
              />
              <span>{t("Select all")}</span>
            </label>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-variant={
                selectedEntries.some((entry) => !entry.isPlayable) ? "destructive" : "default"
              }
              disabled={selectedEntries.length === 0}
              onClick={() => requestRemoveEntries(selectedEntries)}
            >
              <Icon name="trash" size={14} />
              {selectedEntries.some((entry) => !entry.isPlayable)
                ? selectedEntries.every((entry) => entry.phase === "failed" || entry.retrying)
                  ? t("Remove selected")
                  : t("Cancel selected")
                : t("Delete selected")}
            </button>
          </div>
          {group.isShow ? (
            seasonSections.map((seasonSection) => (
              <div key={seasonSection.season} className="astrid-download-episodes__season">
                <h4 className="astrid-download-episodes__season-title">{seasonSection.label}</h4>
                <ul className="astrid-download-episodes__list">
                  {seasonSection.entries.map((entry) => (
                    <DownloadEpisodeRow
                      key={entry.downloadID}
                      record={entry}
                      checked={selected.has(entry.downloadID)}
                      offline={offline}
                      onToggle={() => toggleSelected(entry.downloadID)}
                      onPlay={() => onPlay(entry.downloadID)}
                      onPause={() => onPause(entry.downloadID)}
                      onResume={() => onResume(entry.downloadID)}
                      onRetry={() => onRetry(entry.downloadID)}
                      onPrioritize={() => onPrioritize(entry.downloadID)}
                      onReveal={() => onReveal(entry.downloadID)}
                      onRemove={() => requestRemoveEntries([entry])}
                      openTitle={openTitle}
                    />
                  ))}
                </ul>
              </div>
            ))
          ) : (
            <ul className="astrid-download-episodes__list">
              {entries.map((entry) => (
                <DownloadEpisodeRow
                  key={entry.downloadID}
                  record={entry}
                  checked={selected.has(entry.downloadID)}
                  offline={offline}
                  onToggle={() => toggleSelected(entry.downloadID)}
                  onPlay={() => onPlay(entry.downloadID)}
                  onPause={() => onPause(entry.downloadID)}
                  onResume={() => onResume(entry.downloadID)}
                  onRetry={() => onRetry(entry.downloadID)}
                  onPrioritize={() => onPrioritize(entry.downloadID)}
                  onReveal={() => onReveal(entry.downloadID)}
                  onRemove={() => requestRemoveEntries([entry])}
                  openTitle={openTitle}
                />
              ))}
            </ul>
          )}
        </div>
      ) : null}
    </li>
  );
}

function ActiveSingleActions({
  record,
  offline,
  onPause,
  onResume,
  onRetry,
  onPrioritize,
  onCancel,
}: {
  record: DownloadRecord;
  offline: boolean;
  onPause: () => void;
  onResume: () => void;
  onRetry: () => void;
  onPrioritize: () => void;
  onCancel: () => void;
}) {
  if (record.pendingDelete || record.phase === "revoked") return null;
  if (record.phase === "downloading") {
    return (
      <>
        <button type="button" className="astrid-button" data-size="sm" onClick={onPause}>
          <Icon name="pause" size={14} />
          {t("Pause")}
        </button>
        <button
          type="button"
          className="astrid-button"
          data-size="sm"
          data-variant="destructive"
          onClick={onCancel}
        >
          <Icon name="close" size={14} />
          {t("Cancel")}
        </button>
      </>
    );
  }
  if (record.phase === "paused") {
    return (
      <>
        <button
          type="button"
          className="astrid-button"
          data-size="sm"
          disabled={offline}
          onClick={onResume}
        >
          <Icon name="play" size={14} />
          {t("Resume")}
        </button>
        <button
          type="button"
          className="astrid-button"
          data-size="sm"
          data-variant="destructive"
          onClick={onCancel}
        >
          <Icon name="close" size={14} />
          {t("Cancel")}
        </button>
      </>
    );
  }
  if (record.phase === "failed" || record.retrying) {
    return (
      <>
        <button
          type="button"
          className="astrid-button"
          data-size="sm"
          disabled={offline}
          onClick={onRetry}
        >
          <Icon name="refresh" size={14} />
          {record.retrying ? t("Retry now") : t("Retry")}
        </button>
        <button
          type="button"
          className="astrid-button"
          data-size="sm"
          data-variant="destructive"
          onClick={onCancel}
        >
          <Icon name="trash" size={14} />
          {record.retrying ? t("Cancel") : t("Remove")}
        </button>
      </>
    );
  }
  return (
    <>
      {record.phase === "waiting" &&
      (record.queuePosition === undefined || record.queuePosition > 1) ? (
        <button type="button" className="astrid-button" data-size="sm" onClick={onPrioritize}>
          <Icon name="arrowUp" size={14} />
          {t("Download next")}
        </button>
      ) : null}
      <button
        type="button"
        className="astrid-button"
        data-size="sm"
        data-variant="destructive"
        onClick={onCancel}
      >
        <Icon name="close" size={14} />
        {t("Cancel")}
      </button>
    </>
  );
}

interface GroupSummary {
  phase: string;
  active: boolean;
  retrying: boolean;
  paused: boolean;
  failed: boolean;
  percent: number;
  totalBytes: number;
  totalSize: number;
  speed: number;
  eta?: number;
  readyCount: number;
  activeCount: number;
  failedCount: number;
  downloadingCount: number;
  locationLabel: string;
  error?: string;
}

function summariseGroup(entries: DownloadRecord[]): GroupSummary {
  const totalSize = entries.reduce((sum, entry) => sum + Math.max(entry.fileSize, 0), 0);
  const totalBytes = entries.reduce((sum, entry) => sum + Math.max(entry.bytesDownloaded, 0), 0);
  const preparationProgresses = entries
    .filter((entry) => entry.phase === "preparing" && entry.preparationProgress !== undefined)
    .map((entry) => entry.preparationProgress ?? 0);
  const rawPercent =
    totalSize > 0
      ? (totalBytes / totalSize) * 100
      : preparationProgresses.length > 0
        ? (preparationProgresses.reduce((sum, value) => sum + value, 0) /
            preparationProgresses.length) *
          100
        : 0;
  const percent = Math.min(100, Math.max(0, Math.round(rawPercent)));
  const readyCount = entries.filter((entry) => entry.isPlayable).length;
  const activeEntries = entries.filter(
    (entry) => !entry.isPlayable && !entry.pendingDelete && entry.phase !== "revoked",
  );
  const downloading = entries.filter((entry) => entry.phase === "downloading");
  const retrying = activeEntries.some((entry) => entry.retrying);
  const paused = activeEntries.some((entry) => entry.phase === "paused");
  const failedEntries = entries.filter(
    (entry) => entry.phase === "failed" && !entry.retrying && !entry.pendingDelete,
  );
  const removing = entries.some((entry) => entry.pendingDelete || entry.phase === "revoked");
  const active =
    downloading.length > 0 ||
    entries.some((entry) => entry.phase === "preparing" || entry.phase === "waiting") ||
    retrying;
  let phase: string;
  if (readyCount === entries.length) phase = "ready";
  else if (downloading.length > 0) phase = "downloading";
  else if (entries.some((entry) => entry.phase === "preparing")) phase = "preparing";
  else if (retrying) phase = "retrying";
  else if (paused) phase = "paused";
  else if (entries.some((entry) => entry.phase === "waiting")) phase = "waiting";
  else if (failedEntries.length > 0) phase = "failed";
  else if (removing) phase = "revoked";
  else phase = "waiting";
  const allReady = readyCount === entries.length;
  const speed = downloading.reduce((sum, entry) => sum + Math.max(entry.bytesPerSecond ?? 0, 0), 0);
  const remainingBytes = Math.max(0, totalSize - totalBytes);
  const eta =
    entries.length === 1
      ? (entries[0]?.estimatedSecondsRemaining ??
        (remainingBytes > 0 && speed > 0 ? Math.ceil(remainingBytes / speed) : undefined))
      : remainingBytes > 0 && speed > 0
        ? Math.ceil(remainingBytes / speed)
        : undefined;
  const locationLabel = allReady
    ? entries.some((entry) => entry.phase === "orphaned")
      ? t("On this Mac · no longer listed on the server")
      : t("On this Mac")
    : phase === "downloading"
      ? t("Silo server · saving to this Mac")
      : phase === "paused"
        ? t("Paused · partial file on this Mac")
        : phase === "revoked"
          ? t("Removing from this Mac")
          : t("From Silo server");
  return {
    phase,
    active: active || retrying,
    retrying,
    paused,
    failed: failedEntries.length > 0,
    percent,
    totalBytes,
    totalSize,
    speed,
    eta,
    readyCount,
    activeCount: activeEntries.length,
    failedCount: failedEntries.length,
    downloadingCount: downloading.length,
    locationLabel,
    error: failedEntries[0]?.errorMessage,
  };
}

function DownloadStatusSummary({
  summary,
  entries,
}: {
  summary: GroupSummary;
  entries: DownloadRecord[];
}) {
  const single = entries.length === 1 ? entries[0] : undefined;
  if (summary.retrying) {
    return (
      <div className="astrid-download-card__status" data-tone="retrying">
        <span className="astrid-download-card__status-line">
          <CircularProgress
            value={summary.percent / 100}
            indeterminate
            size={16}
            label={t("Interrupted — retrying automatically…")}
          />
          <span>{t("Interrupted — retrying automatically…")}</span>
        </span>
        {summary.error ? (
          <span className="astrid-download-card__detail">{summary.error}</span>
        ) : null}
      </div>
    );
  }
  if (summary.phase === "failed") {
    return (
      <div className="astrid-download-card__status" data-tone="error">
        <span className="astrid-download-card__status-line">
          <Icon name="warning" size={15} />
          <span>
            {summary.error ??
              (entries.length > 1
                ? t("{count} downloads failed", { count: String(summary.failedCount) })
                : t("The download failed."))}
          </span>
        </span>
      </div>
    );
  }
  if (summary.phase === "paused") {
    return (
      <div className="astrid-download-card__status" data-tone="paused">
        <span className="astrid-download-card__status-line">
          <Icon name="pause" size={15} weight="fill" />
          <span>{t("Paused")}</span>
        </span>
        {summary.totalSize > 0 ? (
          <>
            <div
              className="astrid-download-card__progress"
              role="progressbar"
              aria-label={t("Download progress")}
              aria-valuemin={0}
              aria-valuemax={100}
              aria-valuenow={summary.percent}
            >
              <span style={{ width: `${summary.percent}%` }} />
            </div>
            <span className="astrid-download-card__detail">
              {`${formatBytes(summary.totalBytes)} / ${formatBytes(summary.totalSize)} · ${t("{percent}%", { percent: String(summary.percent) })}`}
            </span>
          </>
        ) : (
          <span className="astrid-download-card__detail">{t("Resume to continue.")}</span>
        )}
      </div>
    );
  }
  if (
    summary.phase === "preparing" ||
    summary.phase === "waiting" ||
    summary.phase === "downloading"
  ) {
    const preparingRecord = entries.find((entry) => entry.phase === "preparing");
    const label = single
      ? recordStatusLabel(single, summary.percent)
      : summary.phase === "preparing"
        ? t("Preparing {count} episodes on Silo…", {
            count: String(
              entries.filter((entry) => entry.phase === "preparing").length || summary.activeCount,
            ),
          })
        : summary.phase === "downloading"
          ? t("Downloading {count} episodes… {percent}%", {
              count: String(summary.downloadingCount || summary.activeCount),
              percent: String(summary.percent),
            })
          : t("Queued — waiting to download…");
    const detailParts = [
      summary.totalSize > 0
        ? `${formatBytes(summary.totalBytes)} / ${formatBytes(summary.totalSize)}`
        : undefined,
      summary.speed > 0 ? formatSpeed(summary.speed) : undefined,
      summary.eta !== undefined ? formatRemainingTime(summary.eta) : undefined,
    ].filter(Boolean);
    return (
      <div className="astrid-download-card__status">
        <span className="astrid-download-card__status-line">
          <CircularProgress
            value={summary.percent / 100}
            indeterminate={
              summary.phase === "waiting" ||
              (summary.phase === "preparing" &&
                summary.percent === 0 &&
                !preparingRecord?.preparationProgress)
            }
            size={16}
            label={label}
          />
          <span>{label}</span>
        </span>
        {(summary.totalSize > 0 || summary.phase === "downloading") && (
          <div
            className="astrid-download-card__progress"
            role="progressbar"
            aria-label={t("Download progress")}
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={
              summary.totalSize > 0 || summary.phase !== "waiting" ? summary.percent : undefined
            }
          >
            <span
              style={{
                width: `${summary.phase === "waiting" ? 30 : summary.percent}%`,
              }}
            />
          </div>
        )}
        <span className="astrid-download-card__detail">
          {preparingRecord && summary.phase === "preparing"
            ? preparationDetail(preparingRecord)
            : detailParts.join(" · ")}
        </span>
      </div>
    );
  }
  if (summary.phase === "revoked") {
    return <p className="astrid-download-card__detail">{t("Removing…")}</p>;
  }
  return null;
}

function recordStatusLabel(record: DownloadRecord, percent: number): string {
  switch (record.phase) {
    case "preparing":
      return record.preparationProgress !== undefined
        ? t("Preparing… {percent}%", {
            percent: String(Math.round(record.preparationProgress * 100)),
          })
        : t("Preparing on Silo…");
    case "downloading":
      return record.fileSize > 0
        ? t("Downloading… {percent}%", { percent: String(percent) })
        : t("Downloading…");
    case "waiting":
      return queuedStatusLabel(record);
    case "paused":
      return t("Paused");
    case "failed":
      return t("Download failed");
    default:
      return t("Working…");
  }
}

function preparationDetail(record: DownloadRecord): string {
  if (record.preparationState === "queued" && record.preparationQueuePosition) {
    return t("Waiting in the preparation queue (position {position})", {
      position: String(record.preparationQueuePosition),
    });
  }
  if (record.preparationState === "running" && typeof record.preparationProgress === "number") {
    return t("Preparing… {percent}%", {
      percent: String(Math.round(record.preparationProgress * 100)),
    });
  }
  if (record.preparationState === "paused") return t("Preparation paused on the server");
  if (record.preparationState === "retrying") return t("Silo is retrying preparation");
  return t("Preparing on Silo…");
}

function queuedStatusLabel(record: DownloadRecord): string {
  if (record.queuePosition === 1) return t("Queued · Next");
  if (record.queuePosition !== undefined && record.queuePosition > 1) {
    return t("Queued · position {position}", {
      position: String(record.queuePosition),
    });
  }
  return t("Queued — waiting to download…");
}

function episodeStatusText(record: DownloadRecord): string {
  const progress = downloadProgress(record);
  const percent = Math.round(progress * 100);
  if (record.isPlayable) {
    return record.phase === "orphaned"
      ? `${formatBytes(record.fileSize)} · ${t("No longer on the server")}`
      : `${formatBytes(record.fileSize)} · ${t("On this Mac")}`;
  }
  if (record.pendingDelete || record.phase === "revoked") return t("Removing…");
  if (record.retrying) return t("Interrupted — retrying automatically…");
  if (record.phase === "failed") return record.errorMessage ?? t("Download failed.");
  if (record.phase === "paused") {
    return record.fileSize > 0
      ? `${t("Paused")} · ${t("{percent}%", { percent: String(percent) })}`
      : t("Paused");
  }
  if (record.phase === "preparing") {
    return record.preparationProgress !== undefined
      ? t("Preparing… {percent}%", {
          percent: String(Math.round(record.preparationProgress * 100)),
        })
      : preparationDetail(record);
  }
  if (record.phase === "waiting") return queuedStatusLabel(record);
  if (record.phase === "downloading") {
    return record.fileSize > 0
      ? t("Downloading… {percent}%", { percent: String(percent) })
      : t("Downloading…");
  }
  return t("Download unavailable");
}

function episodeStatusDetail(record: DownloadRecord): string {
  if (record.isPlayable) return "";
  const parts: string[] = [];
  if (record.fileSize > 0) {
    parts.push(`${formatBytes(record.bytesDownloaded)} / ${formatBytes(record.fileSize)}`);
  }
  if (record.bytesPerSecond !== undefined && record.bytesPerSecond > 0) {
    parts.push(formatSpeed(record.bytesPerSecond));
  }
  if (record.estimatedSecondsRemaining !== undefined) {
    const remaining = formatRemainingTime(record.estimatedSecondsRemaining);
    if (remaining) parts.push(remaining);
  }
  return parts.join(" · ");
}

function DownloadEpisodeRow({
  record,
  checked,
  offline,
  onToggle,
  onPlay,
  onPause,
  onResume,
  onRetry,
  onPrioritize,
  onReveal,
  onRemove,
  openTitle,
}: {
  record: DownloadRecord;
  checked: boolean;
  offline: boolean;
  onToggle: () => void;
  onPlay: () => void;
  onPause: () => void;
  onResume: () => void;
  onRetry: () => void;
  onPrioritize: () => void;
  onReveal: () => void;
  onRemove: () => void;
  openTitle?: (itemID: string) => void;
}) {
  const still = useDownloadArtwork(record.downloadID, "poster");
  const numbering = episodeNumbering(record);
  const progress = downloadProgress(record);
  const percent = Math.round(progress * 100);
  const indeterminate = downloadIndeterminate(record);
  const status = episodeStatusText(record);
  const detail = episodeStatusDetail(record);
  const open = () => {
    if (openTitle && record.episodeID) openTitle(record.episodeID);
  };
  const menuItems = [
    ...(record.isPlayable
      ? [
          { id: "play", label: t("Play"), icon: "play" as const },
          { id: "reveal", label: t("Open in Finder"), icon: "folder" as const },
        ]
      : []),
    ...(record.phase === "downloading"
      ? [{ id: "pause", label: t("Pause"), icon: "pause" as const }]
      : []),
    ...(record.phase === "paused" && !offline
      ? [{ id: "resume", label: t("Resume"), icon: "play" as const }]
      : []),
    ...((record.phase === "failed" || record.retrying) && !offline
      ? [{ id: "retry", label: t("Retry"), icon: "refresh" as const }]
      : []),
    ...(record.phase === "waiting" &&
    !record.pendingDelete &&
    (record.queuePosition === undefined || record.queuePosition > 1)
      ? [{ id: "prioritize", label: t("Download next"), icon: "arrowUp" as const }]
      : []),
    ...(openTitle
      ? [
          {
            id: "open",
            label: t("Go to episode"),
            icon: "play" as const,
          },
        ]
      : []),
    {
      id: "remove",
      label: record.isPlayable
        ? t("Delete local download")
        : record.phase === "failed" || record.retrying
          ? t("Remove failed download")
          : t("Cancel download"),
      icon: "trash" as const,
      destructive: true,
      separatorBefore: true,
    },
  ];
  const onMenuSelect = (id: string) => {
    if (id === "play") onPlay();
    if (id === "reveal") onReveal();
    if (id === "pause") onPause();
    if (id === "resume") onResume();
    if (id === "retry") onRetry();
    if (id === "prioritize") onPrioritize();
    if (id === "open" && record.episodeID) openTitle?.(record.episodeID);
    if (id === "remove") onRemove();
  };
  return (
    <li
      className="astrid-download-episode"
      data-phase={record.phase}
      data-retrying={record.retrying || undefined}
    >
      <label className="astrid-download-episode__check">
        <input
          type="checkbox"
          checked={checked}
          aria-label={t("Select {title}", { title: record.title })}
          onChange={onToggle}
        />
      </label>
      <button
        type="button"
        className="astrid-download-episode__still"
        onClick={open}
        disabled={!openTitle || !record.episodeID}
        aria-label={record.title}
      >
        {still ? (
          <img src={still} alt="" draggable={false} />
        ) : (
          <span aria-hidden="true">
            <Icon name="download" size={16} />
          </span>
        )}
      </button>
      <div className="astrid-download-episode__main">
        <button
          type="button"
          className="astrid-download-episode__title"
          onClick={open}
          disabled={!openTitle || !record.episodeID}
        >
          {numbering ? `${numbering} · ` : ""}
          {record.title}
        </button>
        <span
          className="astrid-download-episode__status"
          data-tone={record.phase === "failed" ? "error" : undefined}
        >
          {status}
        </span>
        {detail ? (
          <span className="astrid-download-episode__status astrid-download-episode__status--detail">
            {detail}
          </span>
        ) : null}
        {!record.isPlayable && !record.pendingDelete && record.phase !== "revoked" ? (
          <div className="astrid-download-episode__progress-row">
            <CircularProgress
              value={progress}
              indeterminate={indeterminate}
              size={14}
              stroke={2}
              label={status}
            />
            <div
              className="astrid-download-card__progress astrid-download-card__progress--small"
              role="progressbar"
              aria-label={t("Download progress")}
              aria-valuetext={status}
              aria-valuemin={0}
              aria-valuemax={100}
              aria-valuenow={indeterminate ? undefined : percent}
            >
              <span
                style={{
                  width: indeterminate ? "30%" : `${percent}%`,
                }}
              />
            </div>
          </div>
        ) : null}
      </div>
      <div className="astrid-download-episode__actions">
        {record.isPlayable ? (
          <Tooltip label={t("Play")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Play")}
              onClick={onPlay}
            >
              <Icon name="play" size={14} weight="fill" />
            </button>
          </Tooltip>
        ) : null}
        {record.phase === "downloading" ? (
          <Tooltip label={t("Pause")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Pause")}
              onClick={onPause}
            >
              <Icon name="pause" size={14} />
            </button>
          </Tooltip>
        ) : null}
        {record.phase === "paused" && !offline ? (
          <Tooltip label={t("Resume")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Resume")}
              onClick={onResume}
            >
              <Icon name="play" size={14} />
            </button>
          </Tooltip>
        ) : null}
        {record.phase === "waiting" &&
        !record.pendingDelete &&
        (record.queuePosition === undefined || record.queuePosition > 1) ? (
          <Tooltip label={t("Download next")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Download next")}
              onClick={onPrioritize}
            >
              <Icon name="arrowUp" size={14} />
            </button>
          </Tooltip>
        ) : null}
        {(record.phase === "failed" || record.retrying) && !offline ? (
          <Tooltip label={t("Retry")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Retry")}
              onClick={onRetry}
            >
              <Icon name="refresh" size={14} />
            </button>
          </Tooltip>
        ) : null}
        <ContextMenu trigger="trigger" items={menuItems} onSelect={onMenuSelect}>
          <Tooltip label={t("Episode options")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-haspopup="menu"
              aria-label={t("Episode options")}
            >
              <Icon name="moreVertical" size={14} />
            </button>
          </Tooltip>
        </ContextMenu>
      </div>
    </li>
  );
}

function SubscriptionRow({
  subscription,
  openTitle,
  offline,
  onToggle,
  onDelete,
}: {
  subscription: DownloadSubscriptionPayload;
  openTitle?: (itemID: string) => void;
  offline: boolean;
  onToggle: () => void;
  onDelete: () => void;
}) {
  const title = subscription.seriesTitle || subscription.seriesID;
  return (
    <li className="astrid-download-card astrid-download-card--monitor">
      <div className="astrid-download-card__body">
        <span className="astrid-download-card__monitor-icon" aria-hidden="true">
          <Icon name="tv" size={22} />
        </span>
        <div className="astrid-download-card__main">
          <button
            type="button"
            className="astrid-download-card__title"
            disabled={!openTitle}
            onClick={() => openTitle?.(subscription.seriesID)}
          >
            {title}
          </button>
          <p className="astrid-download-card__meta">
            {[
              monitorModeLabel(subscription.mode),
              subscription.active ? t("Monitoring new episodes") : t("Paused"),
              subscription.quality !== "original"
                ? qualityLabel({ preset: subscription.quality })
                : t("Best quality"),
            ].join(" · ")}
          </p>
          <div className="astrid-download-card__actions">
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              disabled={offline}
              onClick={onToggle}
            >
              {subscription.active ? t("Pause") : t("Resume")}
            </button>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Delete monitor")}
              title={t("Delete monitor")}
              onClick={onDelete}
            >
              <Icon name="trash" size={14} />
            </button>
          </div>
        </div>
      </div>
    </li>
  );
}

/** A delayed flag so a fast sync does not flash a spinner. */
function useDelayedFlag(active: boolean, delay: number): boolean {
  const [shown, setShown] = useState(false);
  useEffect(() => {
    if (!active) {
      setShown(false);
      return;
    }
    const timer = window.setTimeout(() => setShown(true), delay);
    return () => window.clearTimeout(timer);
  }, [active, delay]);
  return shown;
}

/** The friendly explanation for a reason the server gave. */
export function unavailableDetail(reason: DownloadRefusal | undefined): string {
  switch (reason) {
    case "serverDisabled":
      return t(
        "Downloads are turned off on this server. If you'd expect to download, ask your server admin to enable this for you.",
      );
    case "accountNotAllowed":
      return t(
        "Downloads are turned on for this server, but this profile isn't allowed to download.",
      );
    case "unsupported":
      return t(
        "This server doesn't offer downloads. Update your server to download titles for offline viewing.",
      );
    case "operationUnavailable":
      return t("This server cannot create that kind of download right now.");
    case "mediaNotSupported":
      return t("This kind of item cannot be downloaded.");
    case "noFile":
      return t("This item has no file this profile can open.");
    case "unknown":
      return t("Downloads for this item aren't known yet.");
    case "qualityUnavailable":
      return t("No download quality fits this profile's limits and this title's resolution.");
    default:
      return t(
        "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
      );
  }
}

function DownloadsAvailable({
  state,
  terminology,
}: {
  state: DownloadsCapabilityState;
  terminology: DownloadTerminology;
}) {
  const features: { label: string; enabled: boolean }[] = [
    { label: t("Download whole seasons"), enabled: state.canDownloadSeasons },
    {
      label: t("Keep {library} downloaded automatically", {
        library: terminology.shows.singular,
      }),
      enabled: state.canMonitorSeries,
    },
    {
      label: t("Download {library} and episodes", { library: terminology.movies.plural }),
      enabled: state.canDownload,
    },
  ];
  const offered = features.filter((feature) => feature.enabled);
  return (
    <>
      <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-quality">
        <h3 className="astrid-downloads__heading" id="astrid-downloads-quality">
          {t("Available quality")}
        </h3>
        <ul className="astrid-downloads__list">
          {state.qualities.map((quality) => (
            <li key={quality.preset} className="astrid-downloads__item">
              <Icon name="download" size={15} />
              <span>{qualityLabel(quality)}</span>
            </li>
          ))}
        </ul>
      </section>
      {offered.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-features">
          <h3 className="astrid-downloads__heading" id="astrid-downloads-features">
            {t("What this server supports")}
          </h3>
          <ul className="astrid-downloads__list">
            {offered.map((feature) => (
              <li key={feature.label} className="astrid-downloads__item">
                <Icon name="checkCircle" size={15} />
                <span>{feature.label}</span>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </>
  );
}

function DownloadsSkeleton() {
  return (
    <div
      className="astrid-downloads__skeleton"
      role="status"
      aria-busy="true"
      aria-label={t("Loading…")}
    >
      <Skeleton width="30%" height={18} />
      <Skeleton width="55%" height={14} />
      <Skeleton width="45%" height={14} />
    </div>
  );
}
