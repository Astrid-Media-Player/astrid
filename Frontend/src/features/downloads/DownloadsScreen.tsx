import { useEffect, useMemo, useState, type ReactNode } from "react";
import { Skeleton } from "../../components/common/Skeleton";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Commands, Events } from "../../bridge/types";
import { isBridgeError } from "../../bridge/client";
import type {
  CommandName,
  DownloadRecord,
  DownloadRefusal,
  DownloadReplacement,
  DownloadsCapabilityState,
  DownloadQualityOptionsPayload,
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
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { CardSkeleton } from "../../components/media/CardSkeleton";
import { PosterFallback } from "../../components/media/PosterCard";
import { StateView } from "../home/HomeScreen";
import { formatDate, t } from "../../i18n";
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
import { readDownloadsLayout, writeDownloadsLayout, type DownloadLayout } from "./downloadLayout";
import { isSeasonLabel } from "./downloadMetadata";
import { DownloadDialog } from "./DownloadDialog";
import type { DownloadDialogChoice, DownloadDialogTarget } from "./DownloadDialog";
import {
  DownloadedSeriesView,
  DownloadMediaLibrary,
  episodeNumbering,
  groupDownloads,
  type DownloadGroup,
} from "./DownloadLibrary";
import { useServerUnavailable } from "../../hooks/useServerUnavailable";
import { downloadPlayRequest } from "../player/playbackSource";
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
 * Active transfers stay in a dedicated monitoring section. Completed local
 * titles use Astrid's shared media cards in a poster grid or compact list;
 * downloaded series open a dedicated episode view built from the existing
 * season and episode presentation. All progress, speeds, estimates and states
 * come from the native download library; React only formats them and sends
 * identifiers.
 */
export function DownloadsScreen({
  openTitle,
  terminology: terminologyProp,
  serverUnavailable: serverUnavailableProp = false,
}: {
  openTitle?: (itemID: string) => void;
  terminology?: DownloadTerminology;
  /** Native connection-interruption snapshot: server playback is disabled. */
  serverUnavailable?: boolean;
}) {
  const terminology = terminologyProp ?? downloadTerminology();
  const serverUnavailable = useServerUnavailable(serverUnavailableProp);
  const bridge = useBridge();
  const capability = useCommandState<DownloadsCapabilityState>(Commands.downloadsCapability);
  const library = useCommandState<DownloadsLibraryState>(Commands.downloadsLibrary);
  const [actionError, setActionError] = useState<string | null>(null);
  const [completedFilter, setCompletedFilter] = useState<"all" | "movie" | "show">("all");
  const [pendingRemoval, setPendingRemoval] = useState<RemovalRequest | null>(null);
  const [removing, setRemoving] = useState(false);
  const [qualityDialog, setQualityDialog] = useState<QualityChangeDialogState | null>(null);
  const [layout, setLayout] = useState<DownloadLayout>(() => readDownloadsLayout());
  const [selectedSeriesKey, setSelectedSeriesKey] = useState<string | null>(null);
  const state = capability.data;
  const entries = library.data?.entries ?? [];
  const subscriptions = library.data?.subscriptions ?? [];
  const pendingRegistrations = library.data?.pendingRegistrations ?? [];
  const noDownloads =
    entries.length === 0 && subscriptions.length === 0 && pendingRegistrations.length === 0;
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
  const filteredCompletedEntries = useMemo(
    () =>
      completedEntries.filter((entry) => {
        if (completedFilter === "all") return true;
        const isMovie = entry.kind === "movie" && !entry.episodeID && !entry.seriesID;
        return completedFilter === "movie" ? isMovie : !isMovie;
      }),
    [completedEntries, completedFilter],
  );
  const completedGroups = useMemo(
    () => groupDownloads(filteredCompletedEntries),
    [filteredCompletedEntries],
  );
  const selectedSeriesGroup = selectedSeriesKey
    ? completedGroups.find((group) => group.key === selectedSeriesKey && group.isShow)
    : undefined;
  useEffect(() => {
    if (selectedSeriesKey && !selectedSeriesGroup) setSelectedSeriesKey(null);
  }, [selectedSeriesKey, selectedSeriesGroup]);
  const activity = useMemo(() => summarizeDownloadActivity(entries), [entries]);
  const spinning = useDelayedFlag(library.data?.isSyncing === true, 280);
  const offline =
    (capability.error !== undefined || state?.reason === "error" || state?.reason === "unknown") &&
    !noDownloads;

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

  const hasQualityAlternatives = (record: DownloadRecord): boolean => {
    if (!record.isPlayable || record.pendingDelete || record.phase === "revoked" || offline) {
      return false;
    }
    if (record.replacement && replacementIsActive(record.replacement)) return false;
    return (state?.qualities ?? []).some((quality) => quality.preset !== record.quality);
  };

  const openQualityChange = (
    records: DownloadRecord[],
    target: DownloadDialogTarget,
    posterURL?: string,
  ) => {
    const first = records.find((record) => record.isPlayable);
    if (!first || records.length === 0) return;
    setActionError(null);
    void bridge
      .send<DownloadQualityOptionsPayload>(Commands.downloadsQualityOptions, {
        downloadID: first.downloadID,
      })
      .then((options) => {
        const alternatives = options.qualityChoices.filter(
          (choice) => choice.available && choice.preset !== options.currentQuality.preset,
        );
        if (!options.canChange || alternatives.length === 0) {
          setActionError(t("No other download quality is available for this item."));
          return;
        }
        setQualityDialog({
          downloadIDs: records.map((record) => record.downloadID),
          options,
          target: {
            ...target,
            runtimeSeconds: target.runtimeSeconds ?? options.runtimeSeconds,
            posterURL: posterURL ?? target.posterURL,
          },
        });
      })
      .catch((failure: unknown) => {
        setActionError(
          isBridgeError(failure)
            ? failure.message
            : t(
                "Couldn't check the available qualities right now. Try again when the server is reachable.",
              ),
        );
      });
  };

  const confirmQualityChange = async (choice: DownloadDialogChoice) => {
    if (!qualityDialog) return;
    const started: string[] = [];
    try {
      let latest: DownloadsLibraryState | undefined;
      for (const downloadID of qualityDialog.downloadIDs) {
        latest = await bridge.send<DownloadsLibraryState>(Commands.downloadsChangeQuality, {
          downloadID,
          quality: choice.quality,
        });
        started.push(downloadID);
      }
      if (latest) library.replace(latest);
      setQualityDialog(null);
    } catch (failure: unknown) {
      for (const downloadID of started) {
        await bridge
          .send(Commands.downloadsCancelQualityChange, { downloadID })
          .catch(() => undefined);
      }
      await library.reload();
      throw failure;
    }
  };

  const cancelQualityChange = (downloadIDs: string[]) => {
    void (async () => {
      let latest: DownloadsLibraryState | undefined;
      try {
        for (const downloadID of downloadIDs) {
          latest = await bridge.send<DownloadsLibraryState>(Commands.downloadsCancelQualityChange, {
            downloadID,
          });
        }
        if (latest) library.replace(latest);
        else await library.reload();
      } catch (failure: unknown) {
        setActionError(
          isBridgeError(failure)
            ? failure.message
            : t("The quality change could not be cancelled."),
        );
      }
    })();
  };

  const changeLayout = (next: DownloadLayout) => {
    if (next === layout) return;
    setLayout(next);
    writeDownloadsLayout(next);
  };

  const playDownload = (downloadID: string, source: "local" | "server" = "local") => {
    setActionError(null);
    void bridge
      .send(Commands.downloadsPlay, downloadPlayRequest(downloadID, source))
      .catch((error: unknown) => {
        setActionError(
          isBridgeError(error)
            ? error.message
            : source === "server"
              ? t("The episode could not be played from the server.")
              : t("The download could not be played."),
        );
      });
  };
  const play = (downloadID: string) => playDownload(downloadID, "local");
  const playFromServer = (downloadID: string) => playDownload(downloadID, "server");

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

  const requestRemoveDownloads = (records: DownloadRecord[]) => {
    if (records.length === 0) return;
    setPendingRemoval({
      kind: "downloads",
      ids: records.map((record) => record.downloadID),
      active: records.some((record) => !record.isPlayable),
      failed: records.every(
        (record) =>
          !record.isPlayable &&
          (record.phase === "failed" || record.retrying || record.pendingDelete),
      ),
      missing: records.every(
        (record) => !record.isPlayable && (record.phase === "missing" || record.pendingDelete),
      ),
    });
  };

  const viewToggle =
    entries.length > 0 ? (
      <SegmentedControl
        value={layout}
        onChange={(next) => changeLayout(next as DownloadLayout)}
        ariaLabel={t("Download layout")}
        className="astrid-downloads__view-toggle"
        options={[
          {
            value: "list",
            label: <Icon name="list" size={15} />,
            ariaLabel: t("List view"),
            tooltip: t("List view"),
          },
          {
            value: "grid",
            label: <Icon name="grid" size={15} />,
            ariaLabel: t("Grid view"),
            tooltip: t("Grid view"),
          },
        ]}
      />
    ) : null;
  const completedFilters =
    completedEntries.length > 0 ? (
      <div className="astrid-downloads__filters" role="group" aria-label={t("Filter downloads")}>
        {(
          [
            ["all", t("All")],
            ["movie", capitalizeTerm(terminology.movies.plural)],
            ["show", capitalizeTerm(terminology.shows.plural)],
          ] as const
        ).map(([value, label]) => (
          <button
            key={value}
            type="button"
            className="astrid-downloads__filter"
            aria-pressed={completedFilter === value}
            onClick={() => setCompletedFilter(value)}
          >
            {label}
          </button>
        ))}
      </div>
    ) : null;
  const headerControls =
    viewToggle || completedFilters ? (
      <>
        {completedFilters}
        {viewToggle}
      </>
    ) : null;

  // The initial skeleton is driven by whether the two authoritative reads
  // have data yet, not by transient pending flags during later refreshes.
  // A settled empty result is the only thing that may draw the empty state.
  const initialLoading =
    noDownloads &&
    ((library.data === undefined && library.error === undefined) ||
      (state === undefined && capability.error === undefined && !capability.settled) ||
      (state?.reason === "unknown" && capability.error === undefined));

  if (library.error && noDownloads) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader
          activity={activity}
          state={library.data}
          spinning={false}
          hasEntries={false}
          controls={headerControls}
        />
        <StateView
          icon="warningCircle"
          title={t("Unable to load downloads")}
          detail={library.error.message}
          retry={library.reload}
        />
      </div>
    );
  }
  if (capability.error && noDownloads && !initialLoading) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader
          activity={activity}
          state={library.data}
          spinning={false}
          hasEntries={false}
          controls={headerControls}
        />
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
  if (initialLoading) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader
          activity={activity}
          state={library.data}
          spinning={false}
          hasEntries={false}
          controls={headerControls}
        />
        <DownloadsSkeleton layout={layout} />
      </div>
    );
  }

  const serverAvailable = state?.availability === "available";
  if (noDownloads && !serverAvailable && !offline) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader
          activity={activity}
          state={library.data}
          spinning={false}
          hasEntries={!noDownloads}
          controls={headerControls}
        />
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

  const storageIssue =
    library.data?.storageAvailable === false
      ? (library.data?.storageIssue ??
        t(
          "The download folder isn't available. Reconnect the drive or choose another folder in Settings.",
        ))
      : undefined;
  const notice =
    storageIssue ??
    (offline
      ? undefined
      : (actionError ??
        library.data?.error ??
        (!serverAvailable && state ? unavailableDetail(state.reason) : undefined)));
  const removal = removalCopy(pendingRemoval, terminology);
  const detailOpenTitle = offline ? undefined : openTitle;

  return (
    <div className="astrid-page--scroll astrid-downloads">
      {selectedSeriesGroup ? null : (
        <DownloadsHeader
          activity={activity}
          state={library.data}
          spinning={spinning}
          hasEntries={!noDownloads}
          controls={headerControls}
        />
      )}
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

      {selectedSeriesGroup ? (
        <DownloadedSeriesView
          key={selectedSeriesGroup.key}
          group={selectedSeriesGroup}
          qualityText={qualityText}
          offline={offline}
          onBack={() => setSelectedSeriesKey(null)}
          onPlay={play}
          onPlayServer={playFromServer}
          serverUnavailable={serverUnavailable || offline}
          onReveal={reveal}
          onRemove={requestRemoveDownloads}
          hasQualityAlternatives={hasQualityAlternatives}
          onChangeQuality={openQualityChange}
          onCancelQualityChange={cancelQualityChange}
        />
      ) : (
        <>
          {pendingRegistrations.length > 0 ? (
            <section
              className="astrid-downloads__section"
              aria-labelledby="astrid-downloads-waiting"
            >
              <h3 className="astrid-downloads__heading" id="astrid-downloads-waiting">
                {t("Waiting for the server")}
              </h3>
              <ul className="astrid-download-cards">
                {pendingRegistrations.map(({ id, title, message }) => (
                  <li className="astrid-downloads__notice astrid-downloads__registration" key={id}>
                    <div>
                      <span className="astrid-download-card__title">{title}</span>
                      <span>{message}</span>
                    </div>
                    <button
                      type="button"
                      className="astrid-button"
                      data-size="sm"
                      aria-label={t("Cancel request for {title}", { title })}
                      onClick={() =>
                        runLibraryCommand(Commands.downloadsDelete, { downloadID: id })
                      }
                    >
                      {t("Cancel")}
                    </button>
                  </li>
                ))}
              </ul>
            </section>
          ) : null}

          {activeGroups.length > 0 ? (
            <section
              className="astrid-downloads__section"
              aria-labelledby="astrid-downloads-active"
            >
              <div className="astrid-downloads__section-heading">
                <h3 className="astrid-downloads__heading" id="astrid-downloads-active">
                  {t("Active downloads")}
                </h3>
                <span className="astrid-downloads__section-meta">
                  {activeSectionSummary(activity, activeEntries, activeGroups.length)}
                </span>
                {activeGroups.length > 1 &&
                (pausableActive.length > 0 || resumableActive.length > 0) ? (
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
                          {t("Pause all downloads")}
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
                          {t("Resume all downloads")}
                        </button>
                      </Tooltip>
                    ) : null}
                  </div>
                ) : null}
              </div>
              {activeGroups.length > 1 && activity.activeCount > 1 ? (
                <div className="astrid-downloads__aggregate">
                  <div
                    className="astrid-download-card__progress"
                    role="progressbar"
                    aria-label={t("Overall download progress")}
                    aria-valuemin={0}
                    aria-valuemax={100}
                    aria-valuenow={
                      activity.indeterminate
                        ? undefined
                        : Math.round(activity.aggregateProgress * 100)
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
              <ul className="astrid-download-cards astrid-download-cards--list" data-layout="list">
                {activeGroups.map((group) => (
                  <DownloadGroupCard
                    key={group.key}
                    group={group}
                    layout="list"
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
                    hasQualityAlternatives={hasQualityAlternatives}
                    onChangeQuality={openQualityChange}
                    onCancelQualityChange={cancelQualityChange}
                  />
                ))}
              </ul>
            </section>
          ) : null}

          {completedEntries.length > 0 ? (
            <section
              className="astrid-downloads__section astrid-downloads__library-section"
              aria-label={activeGroups.length > 0 ? t("Completed") : t("Downloaded titles")}
            >
              {activeGroups.length > 0 ? (
                <div className="astrid-downloads__section-heading">
                  <h3 className="astrid-downloads__heading" id="astrid-downloads-completed">
                    {t("Completed")}
                  </h3>
                </div>
              ) : null}
              {completedGroups.length === 0 ? (
                <p className="astrid-downloads__filter-empty">
                  {t("No downloads match this filter.")}
                </p>
              ) : null}
              {completedGroups.length > 0 ? (
                <DownloadMediaLibrary
                  groups={completedGroups}
                  layout={layout}
                  qualityText={qualityText}
                  terminology={terminology}
                  offline={offline}
                  openTitle={detailOpenTitle}
                  onPlay={play}
                  onReveal={reveal}
                  onRemove={requestRemoveDownloads}
                  hasQualityAlternatives={hasQualityAlternatives}
                  onChangeQuality={openQualityChange}
                  onCancelQualityChange={cancelQualityChange}
                  onOpenSeries={setSelectedSeriesKey}
                />
              ) : null}
              {library.data && library.data.pendingProgressCount > 0 ? (
                <p className="astrid-downloads__hint">
                  {t("Offline watch progress will sync when the server is reachable.")}
                </p>
              ) : null}
            </section>
          ) : null}

          {subscriptions.length > 0 ? (
            <section
              className="astrid-downloads__section"
              aria-labelledby="astrid-downloads-monitors"
            >
              <div className="astrid-downloads__section-heading">
                <h3 className="astrid-downloads__heading" id="astrid-downloads-monitors">
                  {t("{library} monitors", {
                    library: capitalizeTerm(terminology.shows.plural),
                  })}
                </h3>
              </div>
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

          {noDownloads && (serverAvailable || offline) ? (
            <div className="astrid-downloads__empty">
              <StateView
                icon="download"
                title={t("No downloads yet")}
                detail={t("Downloads you save will appear here for offline viewing.")}
              />
            </div>
          ) : null}
        </>
      )}

      {qualityDialog ? (
        <DownloadDialog
          mode="changeQuality"
          target={qualityDialog.target}
          qualityChoices={qualityDialog.options.qualityChoices}
          currentQualityPreset={qualityDialog.options.currentQuality.preset}
          currentQualityLabel={qualityLabel(qualityDialog.options.currentQuality)}
          playbackCeiling={qualityDialog.options.playbackCeiling}
          maxSourceHeight={qualityDialog.options.maxSourceHeight}
          terminology={terminology}
          onClose={() => setQualityDialog(null)}
          onConfirm={confirmQualityChange}
        />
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
  missing?: boolean;
  subscriptionID?: string;
}

function removalCopy(
  request: RemovalRequest | null,
  terminology: DownloadTerminology,
): { title: string; message: string; confirm: string } | null {
  if (!request) return null;
  if (request.kind === "monitor") {
    return {
      title: t("Remove {library} monitor?", { library: terminology.shows.singular }),
      message: t(
        "Stop automatically downloading new episodes for this {library}? Existing downloads stay on this Mac.",
        { library: terminology.shows.singular },
      ),
      confirm: t("Remove Monitor"),
    };
  }
  const count = request.ids.length;
  if (request.missing || request.failed) {
    return count > 1
      ? {
          title: t("Remove selected downloads?"),
          message: t("Remove these downloads from your Mac? You can download them again later."),
          confirm: t("Remove Downloads"),
        }
      : {
          title: t("Remove download?"),
          message: t("Remove this download from your Mac? You can download it again later."),
          confirm: t("Remove Download"),
        };
  }
  if (request.active) {
    return count > 1
      ? {
          title: t("Cancel selected downloads?"),
          message: t("This cancels the selected downloads and removes them from your Mac."),
          confirm: t("Cancel Downloads"),
        }
      : {
          title: t("Cancel download?"),
          message: t("This cancels the download and removes it from your Mac."),
          confirm: t("Cancel Download"),
        };
  }
  return count > 1
    ? {
        title: t("Remove selected downloads?"),
        message: t("Remove these downloads from your Mac? You can download them again later."),
        confirm: t("Remove Downloads"),
      }
    : {
        title: t("Remove download?"),
        message: t("Remove this download from your Mac? You can download it again later."),
        confirm: t("Remove Download"),
      };
}

function activeSectionSummary(
  activity: DownloadActivitySummary,
  entries: DownloadRecord[],
  activeGroupCount: number,
): string {
  const missingCount = entries.filter((entry) => entry.phase === "missing").length;
  if (activity.activeCount === 0 && missingCount > 0) {
    return missingCount === 1
      ? t("1 file missing")
      : t("{count} files missing", { count: String(missingCount) });
  }
  const queuedCount = entries.filter(
    (entry) =>
      !entry.isPlayable &&
      (entry.phase === "waiting" ||
        (entry.phase === "preparing" && entry.preparationState === "queued")),
  ).length;
  const pausedCount = entries.filter(
    (entry) =>
      !entry.isPlayable &&
      (entry.phase === "paused" ||
        (entry.phase === "preparing" && entry.preparationState === "paused")),
  ).length;
  const activeCount = Math.max(0, activity.activeCount - queuedCount - pausedCount);
  const parts: string[] = [];
  if (activeCount > 0) {
    parts.push(
      activeCount === 1 ? t("1 active") : t("{count} active", { count: String(activeCount) }),
    );
  }
  if (queuedCount > 0) {
    parts.push(
      queuedCount === 1 ? t("1 queued") : t("{count} queued", { count: String(queuedCount) }),
    );
  }
  if (pausedCount > 0) {
    parts.push(
      pausedCount === 1 ? t("1 paused") : t("{count} paused", { count: String(pausedCount) }),
    );
  }
  if (missingCount > 0) {
    parts.push(
      missingCount === 1
        ? t("1 file missing")
        : t("{count} files missing", { count: String(missingCount) }),
    );
  }
  if (parts.length === 0 && activity.failedCount > 0) {
    parts.push(
      activity.failedCount === 1
        ? t("1 failed")
        : t("{count} failed", { count: String(activity.failedCount) }),
    );
  }
  const progress =
    activeGroupCount > 1 && activity.activeCount > 1 && !activity.indeterminate
      ? ` · ${Math.round(activity.aggregateProgress * 100)}%`
      : "";
  return `${parts.join(" · ")}${progress}`;
}

function DownloadsHeader({
  activity,
  state,
  spinning,
  hasEntries,
  controls,
}: {
  activity: DownloadActivitySummary;
  state?: DownloadsLibraryState;
  spinning: boolean;
  hasEntries: boolean;
  controls?: ReactNode;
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
        {controls ? <div className="astrid-downloads__header-actions">{controls}</div> : null}
      </div>
      {state && hasEntries ? (
        <p className="astrid-downloads__hint">
          {[
            t("{count} downloaded", { count: String(activity.completedCount) }),
            `${formatBytes(state.profileBytes)} ${t("used")}`,
          ]
            .filter(Boolean)
            .join(" · ")}
        </p>
      ) : null}
    </header>
  );
}

interface QualityChangeDialogState {
  downloadIDs: string[];
  options: DownloadQualityOptionsPayload;
  target: DownloadDialogTarget;
}

function replacementIsActive(replacement: DownloadReplacement | undefined): boolean {
  return replacement?.state === "preparing" || replacement?.state === "downloading";
}

function replacementProgress(replacement: DownloadReplacement): number | undefined {
  if (typeof replacement.progress === "number")
    return Math.max(0, Math.min(1, replacement.progress));
  if (replacement.totalBytes > 0) {
    return Math.max(0, Math.min(1, replacement.bytesDownloaded / replacement.totalBytes));
  }
  return undefined;
}

function DownloadReplacementStatus({
  entries,
  qualityText,
}: {
  entries: DownloadRecord[];
  qualityText: (preset: string) => string;
}) {
  const withReplacement = entries.filter((entry) => entry.replacement);
  const active = withReplacement.filter((entry) => replacementIsActive(entry.replacement));
  const failed = withReplacement.find((entry) => entry.replacement?.state === "failed");
  const cancelled = withReplacement.find((entry) => entry.replacement?.state === "cancelled");
  if (active.length > 0) {
    const first = active[0]?.replacement;
    if (!first) return null;
    const waitMessage = active.find((entry) => entry.replacement?.errorMessage)?.replacement
      ?.errorMessage;
    const progressValues = active
      .map((entry) => entry.replacement && replacementProgress(entry.replacement))
      .filter((value): value is number => typeof value === "number");
    const average =
      progressValues.length > 0
        ? progressValues.reduce((sum, value) => sum + value, 0) / progressValues.length
        : undefined;
    const percent = average !== undefined ? Math.round(average * 100) : undefined;
    const title =
      active.length > 1
        ? t("Changing quality for {count} downloads…", { count: String(active.length) })
        : t("Changing quality to {quality}…", { quality: qualityText(first.quality) });
    return (
      <div className="astrid-download-replacement" role="status">
        <span className="astrid-download-card__status-line">
          <Icon name="download" size={15} />
          <span>{title}</span>
          {percent !== undefined ? (
            <span className="astrid-download-card__detail">
              {t("{percent}%", { percent: String(percent) })}
            </span>
          ) : null}
        </span>
        {waitMessage ? <span>{waitMessage}</span> : null}
        <div
          className="astrid-download-card__progress astrid-download-card__progress--small"
          role="progressbar"
          aria-label={t("Quality change progress")}
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={percent}
        >
          <span
            style={{
              width: average === undefined ? "30%" : `${percent}%`,
            }}
          />
        </div>
      </div>
    );
  }
  const terminal = failed ?? cancelled;
  if (!terminal?.replacement) return null;
  const message =
    terminal.replacement.state === "failed"
      ? (terminal.replacement.errorMessage ??
        t("Quality change failed. Your original download is still available."))
      : t("Quality change cancelled. Your original download is still available.");
  return (
    <div
      className="astrid-download-replacement"
      data-tone={terminal.replacement.state === "failed" ? "error" : "neutral"}
      role="status"
    >
      <span className="astrid-download-card__status-line">
        <Icon name={terminal.replacement.state === "failed" ? "warning" : "info"} size={15} />
        <span>{message}</span>
      </span>
    </div>
  );
}

function DownloadGroupCard({
  group,
  layout,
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
  hasQualityAlternatives,
  onChangeQuality,
  onCancelQualityChange,
}: {
  group: DownloadGroup;
  layout: DownloadLayout;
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
  hasQualityAlternatives: (record: DownloadRecord) => boolean;
  onChangeQuality: (
    records: DownloadRecord[],
    target: DownloadDialogTarget,
    posterURL?: string,
  ) => void;
  onCancelQualityChange: (downloadIDs: string[]) => void;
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
  const downloadedDate = (() => {
    if (section !== "completed") return undefined;
    const stamps = entries
      .map((entry) => entry.completedAt)
      .filter((value): value is string => Boolean(value))
      .sort();
    const stamp = stamps[stamps.length - 1];
    return stamp ? formatDate(stamp.slice(0, 10)) : undefined;
  })();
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
  const missingIds = activeEntries
    .filter((entry) => entry.phase === "missing")
    .map((entry) => entry.downloadID);
  const prioritizableEntries = activeEntries.filter(
    (entry) =>
      entry.phase === "waiting" &&
      !entry.pendingDelete &&
      !entry.errorMessage &&
      (entry.queuePosition === undefined || entry.queuePosition > 1),
  );
  const prioritizableIds = prioritizableEntries.map((entry) => entry.downloadID);
  const allFailed =
    activeEntries.length > 0 &&
    activeEntries.every(
      (entry) => entry.phase === "failed" || entry.retrying || entry.pendingDelete,
    );
  const allMissing =
    activeEntries.length > 0 &&
    activeEntries.every((entry) => entry.phase === "missing" || entry.pendingDelete);
  const completedEntries = entries.filter((entry) => entry.isPlayable && !entry.pendingDelete);
  const uniformQuality =
    completedEntries.length > 0 &&
    completedEntries.every((entry) => entry.quality === completedEntries[0]?.quality)
      ? completedEntries[0]?.quality
      : undefined;
  const canChangeGroupQuality =
    section === "completed" &&
    !offline &&
    completedEntries.length === entries.length &&
    uniformQuality !== undefined &&
    completedEntries[0] !== undefined &&
    hasQualityAlternatives(completedEntries[0]);
  const activeReplacementIDs = entries
    .filter((entry) => replacementIsActive(entry.replacement))
    .map((entry) => entry.downloadID);
  const hasReplacement = entries.some((entry) => entry.replacement);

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
      const singleTitle = single.title.trim();
      const usableTitle =
        singleTitle && singleTitle !== group.title && !isSeasonLabel(singleTitle)
          ? singleTitle
          : undefined;
      return [episodeNumbering(single), usableTitle].filter(Boolean).join(" · ") || undefined;
    }
    const seasons = new Set(entries.map((entry) => entry.seasonNumber ?? 0)).size;
    const countLabel = t(entries.length === 1 ? "{count} episode" : "{count} episodes", {
      count: String(entries.length),
    });
    return seasons > 1
      ? `${t("{count} seasons", { count: String(seasons) })} · ${countLabel}`
      : countLabel;
  })();

  const metadataLine = [
    qualitySummary,
    summary.totalSize > 0 ? formatBytes(summary.totalSize) : undefined,
    section === "completed" && downloadedDate
      ? t("Downloaded {date}", { date: downloadedDate })
      : undefined,
  ]
    .filter(Boolean)
    .join(" · ");

  const menuItems = [
    ...(section === "completed" && firstPlayable
      ? [{ id: "reveal", label: t("Show in Finder"), icon: "finder" as const }]
      : []),
    ...(canChangeGroupQuality
      ? [{ id: "changeQuality", label: t("Change Quality"), icon: "sparkle" as const }]
      : []),
    ...(activeReplacementIDs.length > 0 && !offline
      ? [
          {
            id: "cancelQualityChange",
            label: t("Cancel Quality Change"),
            icon: "close" as const,
          },
        ]
      : []),
    ...(section === "active" && entries.length > 1 && prioritizableIds.length > 0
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
            ? t("Remove downloads")
            : t("Remove download")
          : allMissing
            ? entries.length > 1
              ? t("Remove downloads")
              : t("Remove download")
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
      missing:
        targets.length > 0 &&
        targets.every(
          (entry) => !entry.isPlayable && (entry.phase === "missing" || entry.pendingDelete),
        ),
    });
  };

  const onMenuSelect = (id: string) => {
    if (id === "reveal" && firstPlayable) onReveal(firstPlayable.downloadID);
    if (id === "changeQuality" && completedEntries.length > 0) {
      const singleEntry = completedEntries.length === 1 ? completedEntries[0] : undefined;
      onChangeQuality(
        completedEntries,
        {
          itemID: singleEntry?.episodeID ?? group.contentID,
          kind: singleEntry
            ? group.isShow
              ? "episode"
              : "movie"
            : group.isShow
              ? "season"
              : "movie",
          episodeID: singleEntry?.episodeID,
          title: singleEntry?.title ?? group.title,
          subtitle: singleEntry?.subtitle ?? subtitleLine,
          runtimeSeconds: singleEntry?.durationSeconds,
        },
        singleEntry && still ? still : (poster ?? undefined),
      );
    }
    if (id === "cancelQualityChange") onCancelQualityChange(activeReplacementIDs);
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
    <li
      className="astrid-download-card"
      data-layout={layout}
      data-phase={summary.phase}
      data-section={section}
      data-expanded={(entries.length > 1 && expanded) || undefined}
    >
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
          ) : layout === "grid" ? (
            <PosterFallback title={group.title} />
          ) : (
            <span className="astrid-download-card__poster-fallback" aria-hidden="true">
              <Icon name={group.isShow ? "tv" : "movies"} size={26} />
            </span>
          )}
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
          </div>

          {section === "active" ? (
            <DownloadStatusSummary summary={summary} entries={entries} />
          ) : null}
          {hasReplacement ? (
            <DownloadReplacementStatus entries={entries} qualityText={qualityText} />
          ) : null}

          <p className="astrid-download-card__meta">{metadataLine}</p>
        </div>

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
              {t("Play Download")}
            </button>
          ) : null}
          {section === "completed" && activeReplacementIDs.length > 0 ? (
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              disabled={offline}
              onClick={() => onCancelQualityChange(activeReplacementIDs)}
            >
              <Icon name="close" size={14} />
              {t("Cancel Quality Change")}
            </button>
          ) : null}
          {section === "completed" && single ? (
            <Tooltip label={t("Remove download")}>
              <button
                type="button"
                className="astrid-button"
                data-size="sm"
                data-icon-only="true"
                aria-label={t("Remove download")}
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
                  aria-label={t("Pause all episodes")}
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
                  aria-label={t("Resume all episodes")}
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
                  aria-label={t("Retry failed episodes")}
                  onClick={() => onRetryMany(failedIds)}
                >
                  <Icon name="refresh" size={14} />
                  {t("Retry failed")}
                </button>
              ) : null}
              {missingIds.length > 0 ? (
                <button
                  type="button"
                  className="astrid-button"
                  data-size="sm"
                  disabled={offline}
                  aria-label={t("Download missing episodes")}
                  onClick={() => onRetryMany(missingIds)}
                >
                  <Icon name="download" size={14} />
                  {t("Download again")}
                </button>
              ) : null}
              <button
                type="button"
                className="astrid-button"
                data-size="sm"
                data-variant="destructive"
                aria-label={
                  allFailed || allMissing ? t("Remove all episodes") : t("Cancel all episodes")
                }
                onClick={() => requestRemoveEntries(activeEntries)}
              >
                <Icon name="trash" size={14} />
                {allFailed || allMissing ? t("Remove all") : t("Cancel all")}
              </button>
            </>
          ) : null}
          {entries.length > 1 ? (
            <button
              type="button"
              className="astrid-button astrid-download-card__disclosure"
              data-size="sm"
              aria-expanded={expanded}
              onClick={() => setExpanded((value) => !value)}
            >
              <Icon name="chevronRight" size={14} />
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
                : t("Remove selected")}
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
                      canChangeQuality={
                        entry.isPlayable && !offline && hasQualityAlternatives(entry)
                      }
                      onChangeQuality={(posterURL) =>
                        onChangeQuality(
                          [entry],
                          {
                            itemID: entry.episodeID ?? entry.contentID,
                            kind: "episode",
                            episodeID: entry.episodeID,
                            title: entry.title,
                            subtitle: entry.subtitle,
                            runtimeSeconds: entry.durationSeconds,
                          },
                          posterURL,
                        )
                      }
                      onCancelQualityChange={() => onCancelQualityChange([entry.downloadID])}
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
                  canChangeQuality={entry.isPlayable && !offline && hasQualityAlternatives(entry)}
                  onChangeQuality={(posterURL) =>
                    onChangeQuality(
                      [entry],
                      {
                        itemID: entry.episodeID ?? entry.contentID,
                        kind: "episode",
                        episodeID: entry.episodeID,
                        title: entry.title,
                        subtitle: entry.subtitle,
                        runtimeSeconds: entry.durationSeconds,
                      },
                      posterURL,
                    )
                  }
                  onCancelQualityChange={() => onCancelQualityChange([entry.downloadID])}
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
  if (record.phase === "missing") {
    return (
      <>
        <button
          type="button"
          className="astrid-button"
          data-size="sm"
          disabled={offline}
          onClick={onRetry}
        >
          <Icon name="download" size={14} />
          {t("Download again")}
        </button>
        <button
          type="button"
          className="astrid-button"
          data-size="sm"
          data-variant="destructive"
          onClick={onCancel}
        >
          <Icon name="trash" size={14} />
          {t("Remove")}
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
      !record.errorMessage &&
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
  missing: boolean;
  percent: number;
  totalBytes: number;
  totalSize: number;
  speed: number;
  eta?: number;
  readyCount: number;
  activeCount: number;
  failedCount: number;
  missingCount: number;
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
  const missingEntries = entries.filter(
    (entry) => entry.phase === "missing" && !entry.pendingDelete,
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
  else if (missingEntries.length > 0) phase = "missing";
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
      ? t("On this Mac · no longer available from the server")
      : t("On this Mac")
    : phase === "downloading"
      ? t("Saving to this Mac")
      : phase === "paused"
        ? t("Paused")
        : phase === "missing"
          ? t("File missing")
          : phase === "revoked"
            ? t("Removing…")
            : "";
  return {
    phase,
    active: active || retrying,
    retrying,
    paused,
    failed: failedEntries.length > 0,
    missing: missingEntries.length > 0,
    percent,
    totalBytes,
    totalSize,
    speed,
    eta,
    readyCount,
    activeCount: activeEntries.length,
    failedCount: failedEntries.length,
    missingCount: missingEntries.length,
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
          <span>{t("Interrupted — retrying automatically…")}</span>
        </span>
        {summary.error ? (
          <span className="astrid-download-card__detail">{summary.error}</span>
        ) : null}
      </div>
    );
  }
  if (summary.phase === "missing") {
    return (
      <div className="astrid-download-card__status" data-tone="missing">
        <span className="astrid-download-card__status-line">
          <Icon name="download" size={15} />
          <span>
            {single?.errorMessage ??
              (entries.length > 1
                ? t("{count} downloaded files were removed from this Mac.", {
                    count: String(summary.missingCount),
                  })
                : t("The downloaded file was removed from this Mac."))}
          </span>
        </span>
        {entries.length > 1 ? (
          <span className="astrid-download-card__detail">
            {t("Download them again to watch offline.")}
          </span>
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
    const waitMessage = entries.find(
      (entry) => entry.phase === "waiting" && entry.errorMessage,
    )?.errorMessage;
    const label = single
      ? recordStatusLabel(single, summary.percent)
      : summary.phase === "preparing"
        ? t("Preparing {count} episodes…", {
            count: String(
              entries.filter((entry) => entry.phase === "preparing").length || summary.activeCount,
            ),
          })
        : summary.phase === "downloading"
          ? t("Downloading {count} episodes… {percent}%", {
              count: String(summary.downloadingCount || summary.activeCount),
              percent: String(summary.percent),
            })
          : (waitMessage ?? t("Queued — waiting to download…"));
    const detailParts = [
      waitMessage !== label ? waitMessage : undefined,
      summary.totalSize > 0
        ? `${formatBytes(summary.totalBytes)} / ${formatBytes(summary.totalSize)}`
        : undefined,
      summary.speed > 0 ? formatSpeed(summary.speed) : undefined,
      summary.eta !== undefined ? formatRemainingTime(summary.eta) : undefined,
    ].filter(Boolean);
    // The single-record status label already carries the preparation
    // percentage; repeating it as the supporting detail would show the same
    // progress twice in one row.
    const detailText =
      preparingRecord && summary.phase === "preparing"
        ? preparationDetail(preparingRecord, !single)
        : detailParts.join(" · ");
    return (
      <div className="astrid-download-card__status">
        <span className="astrid-download-card__status-line">
          <span>{label}</span>
        </span>
        {(summary.totalSize > 0 ||
          summary.phase === "downloading" ||
          (summary.phase === "preparing" && summary.percent > 0)) && (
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
                width: `${summary.phase === "waiting" && !waitMessage ? 30 : summary.percent}%`,
              }}
            />
          </div>
        )}
        {detailText ? <span className="astrid-download-card__detail">{detailText}</span> : null}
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
        : t("Preparing…");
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

function preparationDetail(record: DownloadRecord, includeProgress = true): string {
  if (record.preparationState === "queued" && record.preparationQueuePosition) {
    return t("Waiting in the preparation queue (position {position})", {
      position: String(record.preparationQueuePosition),
    });
  }
  if (record.preparationState === "running" && typeof record.preparationProgress === "number") {
    if (!includeProgress) return "";
    return t("Preparing… {percent}%", {
      percent: String(Math.round(record.preparationProgress * 100)),
    });
  }
  if (record.preparationState === "paused") return t("Preparation paused on the server");
  if (record.preparationState === "retrying") return t("Retrying preparation…");
  return includeProgress ? t("Preparing…") : "";
}

function queuedStatusLabel(record: DownloadRecord): string {
  if (record.errorMessage) return record.errorMessage;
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
    const downloaded = record.completedAt
      ? ` · ${t("Downloaded {date}", { date: formatDate(record.completedAt.slice(0, 10)) })}`
      : "";
    return record.phase === "orphaned"
      ? `${formatBytes(record.fileSize)} · ${t("No longer available from the server")}${downloaded}`
      : `${formatBytes(record.fileSize)}${downloaded}`;
  }
  if (record.pendingDelete || record.phase === "revoked") return t("Removing…");
  if (record.phase === "missing") {
    return record.errorMessage ?? t("The downloaded file was removed from this Mac.");
  }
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
  if (record.isPlayable || record.phase === "missing") return "";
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
  canChangeQuality,
  onChangeQuality,
  onCancelQualityChange,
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
  canChangeQuality?: boolean;
  onChangeQuality?: (posterURL?: string) => void;
  onCancelQualityChange?: () => void;
}) {
  const still = useDownloadArtwork(record.downloadID, "poster");
  const numbering = episodeNumbering(record);
  const rawTitle = record.title.trim();
  const episodeTitle =
    [numbering, rawTitle && !isSeasonLabel(rawTitle) ? rawTitle : undefined]
      .filter(Boolean)
      .join(" · ") || t("Episode");
  const progress = downloadProgress(record);
  const percent = Math.round(progress * 100);
  const indeterminate = downloadIndeterminate(record);
  const status = episodeStatusText(record);
  const detail = episodeStatusDetail(record);
  const open = () => {
    if (openTitle && record.episodeID) openTitle(record.episodeID);
  };
  const replacementActive = replacementIsActive(record.replacement);
  const menuItems = [
    ...(record.isPlayable
      ? [{ id: "reveal", label: t("Show in Finder"), icon: "finder" as const }]
      : []),
    ...(canChangeQuality && onChangeQuality
      ? [{ id: "changeQuality", label: t("Change Quality"), icon: "sparkle" as const }]
      : []),
    ...(replacementActive && !offline && onCancelQualityChange
      ? [
          {
            id: "cancelQualityChange",
            label: t("Cancel Quality Change"),
            icon: "close" as const,
          },
        ]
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
      label:
        record.isPlayable || record.phase === "missing"
          ? t("Remove download")
          : record.phase === "failed" || record.retrying
            ? t("Remove failed download")
            : t("Cancel download"),
      icon: "trash" as const,
      destructive: true,
      separatorBefore: true,
    },
  ];
  const onMenuSelect = (id: string) => {
    if (id === "reveal") onReveal();
    if (id === "changeQuality") onChangeQuality?.(still ?? undefined);
    if (id === "cancelQualityChange") onCancelQualityChange?.();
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
          aria-label={t("Select {title}", { title: episodeTitle })}
          onChange={onToggle}
        />
      </label>
      <button
        type="button"
        className="astrid-download-episode__still"
        onClick={open}
        disabled={!openTitle || !record.episodeID}
        aria-label={episodeTitle}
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
          {episodeTitle}
        </button>
        <span
          className="astrid-download-episode__status"
          data-tone={
            record.phase === "failed" ? "error" : record.phase === "missing" ? "missing" : undefined
          }
        >
          {status}
        </span>
        {detail ? (
          <span className="astrid-download-episode__status astrid-download-episode__status--detail">
            {detail}
          </span>
        ) : null}
        {!record.isPlayable &&
        !record.pendingDelete &&
        record.phase !== "revoked" &&
        record.phase !== "missing" ? (
          <div className="astrid-download-episode__progress-row">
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
        {record.replacement ? (
          <DownloadReplacementStatus entries={[record]} qualityText={(preset) => preset} />
        ) : null}
      </div>
      <div className="astrid-download-episode__actions">
        {record.isPlayable ? (
          <Tooltip label={t("Play Download")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Play Download")}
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
        !record.errorMessage &&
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
        {replacementActive && !offline && onCancelQualityChange ? (
          <Tooltip label={t("Cancel Quality Change")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Cancel Quality Change")}
              onClick={onCancelQualityChange}
            >
              <Icon name="close" size={14} />
            </button>
          </Tooltip>
        ) : null}
        {record.phase === "missing" && !offline ? (
          <Tooltip label={t("Download again")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Download again")}
              onClick={onRetry}
            >
              <Icon name="download" size={14} />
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
        </div>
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

function DownloadSkeletonCard({ layout, index }: { layout: DownloadLayout; index: number }) {
  const titleWidths = layout === "grid" ? ["72%", "90%", "60%"] : ["44%", "56%", "36%"];
  const subtitleWidths = layout === "grid" ? ["42%", "56%", "42%"] : ["28%", "22%", "34%"];
  if (layout === "grid") {
    return (
      <div className="astrid-download-card--skeleton astrid-download-library-skeleton__card">
        <CardSkeleton index={index} />
      </div>
    );
  }
  return (
    <div className="astrid-download-card--skeleton astrid-download-library-skeleton__row">
      <div className="astrid-download-library-skeleton__poster">
        <Skeleton width="100%" height="100%" radius={0} />
      </div>
      <div className="astrid-download-library-skeleton__text">
        <Skeleton width={titleWidths[index % titleWidths.length] ?? "60%"} height={15} radius={4} />
        <Skeleton
          width={subtitleWidths[index % subtitleWidths.length] ?? "32%"}
          height={11}
          radius={4}
        />
      </div>
    </div>
  );
}

function DownloadsSkeleton({ layout }: { layout: DownloadLayout }) {
  const count = layout === "grid" ? 6 : 3;
  const libraryClass =
    layout === "grid"
      ? "astrid-grid astrid-download-library astrid-download-library--grid astrid-download-cards astrid-download-cards--grid"
      : "astrid-download-library astrid-download-library--list astrid-download-cards astrid-download-cards--list";
  return (
    <div
      className="astrid-downloads__skeleton"
      data-layout={layout}
      role="status"
      aria-busy="true"
      aria-label={t("Loading downloads…")}
    >
      <div
        className="astrid-downloads__section astrid-downloads__library-section astrid-downloads__skeleton-section"
        aria-hidden="true"
      >
        <div className={libraryClass} data-layout={layout}>
          {Array.from({ length: count }, (_, index) => (
            <DownloadSkeletonCard key={index} layout={layout} index={index} />
          ))}
        </div>
      </div>
    </div>
  );
}
