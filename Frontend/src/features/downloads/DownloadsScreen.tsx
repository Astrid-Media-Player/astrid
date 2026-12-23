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
import { StateView } from "../home/HomeScreen";
import { t } from "../../i18n";
import { formatBytes, monitorModeLabel, qualityLabel } from "./downloadFormatting";
import {
  capitalizeTerm,
  downloadTerminology,
  type DownloadTerminology,
} from "./libraryTerminology";
import { useDownloadArtwork } from "./downloadArtwork";

/**
 * The Downloads page.
 *
 * Movies stay single cards; episodes are grouped by show so a 30-episode
 * download is one calm card instead of thirty rows, with the episode list and
 * multi-select available when expanded. Everything drawn here is the native
 * library state; React only names commands.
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
  const groups = useMemo(() => groupDownloads(entries), [entries]);
  const spinning = useDelayedFlag(library.data?.isSyncing === true, 280);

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

  const retry = (downloadID: string) => {
    setActionError(null);
    void bridge
      .send<DownloadsLibraryState>(Commands.downloadsRetry, { downloadID })
      .then((result) => library.replace(result))
      .catch((error: unknown) => {
        setActionError(error instanceof Error ? error.message : t("The download action failed."));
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

  if (capability.error && entries.length === 0) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader entries={entries.length} state={library.data} spinning={false} />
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
    (capability.loading && !state) ||
    (library.loading && !library.data) ||
    state?.reason === "unknown"
  ) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader entries={entries.length} state={library.data} spinning={false} />
        <DownloadsSkeleton />
      </div>
    );
  }

  const serverAvailable = state?.availability === "available";
  if (entries.length === 0 && subscriptions.length === 0 && !serverAvailable) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader entries={entries.length} state={library.data} spinning={false} />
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

  const notice =
    actionError ??
    library.data?.error ??
    (!serverAvailable && state ? unavailableDetail(state.reason) : undefined);
  const removal = removalCopy(pendingRemoval, terminology);

  return (
    <div className="astrid-page--scroll astrid-downloads">
      <DownloadsHeader entries={entries.length} state={library.data} spinning={spinning} />
      {notice ? (
        <p className="astrid-downloads__notice" role="status">
          {notice}
        </p>
      ) : null}

      {groups.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-library">
          <div className="astrid-downloads__section-heading">
            <h3 className="astrid-downloads__heading" id="astrid-downloads-library">
              {t("On this Mac")}
            </h3>
            <span className="astrid-downloads__folder">{t("Saved in Downloads/Astrid")}</span>
          </div>
          <ul className="astrid-download-cards">
            {groups.map((group) => (
              <DownloadGroupCard
                key={group.key}
                group={group}
                qualityText={qualityText}
                terminology={terminology}
                openTitle={openTitle}
                onPlay={play}
                onRetry={retry}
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
                openTitle={openTitle}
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

      {entries.length === 0 && serverAvailable && state ? (
        <>
          <StateView
            icon="download"
            title={t("Nothing downloaded yet")}
            detail={t(
              "Open a {movie}, episode or {show} and choose Download to keep it available offline on this Mac.",
              {
                movie: terminology.movies.singular,
                show: terminology.shows.singular,
              },
            )}
          />
          <DownloadsAvailable state={state} terminology={terminology} />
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
  if (count > 1) {
    return request.active
      ? {
          title: t("Cancel selected downloads?"),
          message: t("This stops the selected downloads and removes their local files."),
          confirm: t("Cancel downloads"),
        }
      : {
          title: t("Delete selected downloads?"),
          message: t("This removes the selected downloads from this Mac and Silo."),
          confirm: t("Delete downloads"),
        };
  }
  return request.active
    ? {
        title: t("Cancel download?"),
        message: t("This stops the download and removes its local files."),
        confirm: t("Cancel download"),
      }
    : {
        title: t("Delete download?"),
        message: t("This removes the downloaded copy from this Mac and Silo."),
        confirm: t("Delete download"),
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
    .sort((left, right) => {
      const leftActive = left.entries.some(isActiveRecord) ? 1 : 0;
      const rightActive = right.entries.some(isActiveRecord) ? 1 : 0;
      if (leftActive !== rightActive) return rightActive - leftActive;
      return right.updatedAt.localeCompare(left.updatedAt);
    });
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

function isActiveRecord(record: DownloadRecord): boolean {
  return (
    record.retrying ||
    record.phase === "waiting" ||
    record.phase === "preparing" ||
    record.phase === "downloading"
  );
}

function DownloadsHeader({
  entries,
  state,
  spinning,
}: {
  entries: number;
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
          {entries === 1
            ? t("{count} item · {size} on this Mac", {
                count: String(entries),
                size: formatBytes(state.profileBytes),
              })
            : t("{count} items · {size} on this Mac", {
                count: String(entries),
                size: formatBytes(state.profileBytes),
              })}
        </p>
      ) : null}
    </header>
  );
}

function DownloadGroupCard({
  group,
  qualityText,
  terminology,
  openTitle,
  onPlay,
  onRetry,
  onReveal,
  onRequestRemoval,
}: {
  group: DownloadGroup;
  qualityText: (preset: string) => string;
  terminology: DownloadTerminology;
  openTitle?: (itemID: string) => void;
  onPlay: (downloadID: string) => void;
  onRetry: (downloadID: string) => void;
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
    return t(entries.length === 1 ? "{count} episode" : "{count} episodes", {
      count: String(entries.length),
    });
  })();

  const menuItems = [
    ...(firstPlayable
      ? [
          { id: "play", label: t("Play"), icon: "play" as const },
          { id: "reveal", label: t("Open in Finder"), icon: "folder" as const },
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
      label: summary.active ? t("Cancel download") : t("Delete download"),
      icon: "trash" as const,
      destructive: true,
      separatorBefore: true,
    },
  ];

  const onMenuSelect = (id: string) => {
    if (id === "play" && firstPlayable) onPlay(firstPlayable.downloadID);
    if (id === "reveal" && firstPlayable) onReveal(firstPlayable.downloadID);
    if (id === "open" && openTitle) openTitle(group.contentID);
    if (id === "remove") {
      onRequestRemoval({
        kind: "downloads",
        ids: entries.map((entry) => entry.downloadID),
        active: summary.active,
      });
    }
  };

  return (
    <li className="astrid-download-card" data-phase={summary.phase}>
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

          <DownloadStatusSummary summary={summary} entries={entries} />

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
            {entries.length === 1 && single?.phase === "failed" ? (
              <button
                type="button"
                className="astrid-button"
                data-size="sm"
                onClick={() => onRetry(single.downloadID)}
              >
                <Icon name="refresh" size={15} />
                {t("Retry")}
              </button>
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
              data-variant={selectedEntries.some(isActiveRecord) ? "destructive" : "default"}
              disabled={selectedEntries.length === 0}
              onClick={() =>
                onRequestRemoval({
                  kind: "downloads",
                  ids: selectedEntries.map((entry) => entry.downloadID),
                  active: selectedEntries.some(isActiveRecord),
                })
              }
            >
              <Icon name="trash" size={14} />
              {selectedEntries.some(isActiveRecord) ? t("Cancel selected") : t("Delete selected")}
            </button>
          </div>
          <ul className="astrid-download-episodes__list">
            {entries.map((entry) => (
              <DownloadEpisodeRow
                key={entry.downloadID}
                record={entry}
                checked={selected.has(entry.downloadID)}
                onToggle={() => toggleSelected(entry.downloadID)}
                onPlay={() => onPlay(entry.downloadID)}
                onRetry={() => onRetry(entry.downloadID)}
                onReveal={() => onReveal(entry.downloadID)}
                openTitle={openTitle}
              />
            ))}
          </ul>
        </div>
      ) : null}
    </li>
  );
}

interface GroupSummary {
  phase: string;
  active: boolean;
  retrying: boolean;
  percent: number;
  totalBytes: number;
  totalSize: number;
  readyCount: number;
  activeCount: number;
  failedCount: number;
  locationLabel: string;
  error?: string;
}

function summariseGroup(entries: DownloadRecord[]): GroupSummary {
  const totalSize = entries.reduce((sum, entry) => sum + Math.max(entry.fileSize, 0), 0);
  const totalBytes = entries.reduce((sum, entry) => sum + Math.max(entry.bytesDownloaded, 0), 0);
  const percent =
    totalSize > 0 ? Math.min(100, Math.max(0, Math.round((totalBytes / totalSize) * 100))) : 0;
  const readyCount = entries.filter((entry) => entry.isPlayable).length;
  const activeEntries = entries.filter((entry) => isActiveRecord(entry));
  const retrying = entries.some((entry) => entry.retrying);
  const failedEntries = entries.filter((entry) => entry.phase === "failed" && !entry.retrying);
  const active = activeEntries.some(
    (entry) =>
      entry.phase === "waiting" || entry.phase === "preparing" || entry.phase === "downloading",
  );
  let phase: string;
  if (retrying) phase = "retrying";
  else if (entries.some((entry) => entry.phase === "downloading")) phase = "downloading";
  else if (entries.some((entry) => entry.phase === "preparing")) phase = "preparing";
  else if (entries.some((entry) => entry.phase === "waiting")) phase = "waiting";
  else if (failedEntries.length > 0) phase = "failed";
  else if (entries.every((entry) => entry.pendingDelete || entry.phase === "revoked"))
    phase = "revoked";
  else if (readyCount > 0) phase = "ready";
  else phase = "waiting";
  const allReady = readyCount === entries.length;
  const locationLabel = allReady
    ? entries.some((entry) => entry.phase === "orphaned")
      ? t("On this Mac · no longer listed on the server")
      : t("On this Mac")
    : active
      ? t("Silo server · saving to this Mac")
      : t("From Silo server");
  return {
    phase,
    active: active || retrying,
    retrying,
    percent,
    totalBytes,
    totalSize,
    readyCount,
    activeCount: activeEntries.length,
    failedCount: failedEntries.length,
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
        <span className="astrid-spinner astrid-spinner--small" aria-hidden="true" />
        <span>{t("Connection issue — retrying automatically…")}</span>
      </div>
    );
  }
  if (summary.phase === "failed") {
    return (
      <div className="astrid-download-card__status" data-tone="error">
        <Icon name="warning" size={15} />
        <span>
          {single?.errorMessage ??
            (entries.length > 1
              ? t("{count} downloads failed", { count: String(summary.failedCount) })
              : t("The download failed."))}
        </span>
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
        ? t("Preparing episodes on Silo…")
        : summary.phase === "downloading"
          ? t("Downloading to this Mac…")
          : t("Waiting to download…");
    return (
      <div className="astrid-download-card__status">
        <span>{label}</span>
        {(summary.phase === "downloading" || summary.totalSize > 0) && (
          <div
            className="astrid-download-card__progress"
            role="progressbar"
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={summary.percent}
          >
            <span style={{ width: `${summary.percent}%` }} />
          </div>
        )}
        <span className="astrid-download-card__detail">
          {preparingRecord
            ? preparationDetail(preparingRecord)
            : `${formatBytes(summary.totalBytes)} / ${formatBytes(summary.totalSize)}`}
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
      return preparationDetail(record) || t("Preparing on Silo…");
    case "downloading":
      return t("Downloading… {percent}%", { percent: String(percent) });
    case "waiting":
      return t("Waiting to download…");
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

function DownloadEpisodeRow({
  record,
  checked,
  onToggle,
  onPlay,
  onRetry,
  onReveal,
  openTitle,
}: {
  record: DownloadRecord;
  checked: boolean;
  onToggle: () => void;
  onPlay: () => void;
  onRetry: () => void;
  onReveal: () => void;
  openTitle?: (itemID: string) => void;
}) {
  const still = useDownloadArtwork(record.downloadID, "poster");
  const numbering = episodeNumbering(record);
  const percent =
    record.fileSize > 0
      ? Math.min(100, Math.max(0, Math.round((record.bytesDownloaded / record.fileSize) * 100)))
      : 0;
  const open = () => {
    if (openTitle && record.episodeID) openTitle(record.episodeID);
  };
  return (
    <li className="astrid-download-episode" data-phase={record.phase}>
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
        <span className="astrid-download-episode__status">
          {record.retrying
            ? t("Retrying automatically…")
            : record.phase === "failed"
              ? (record.errorMessage ?? t("Download failed."))
              : record.phase === "ready" || record.phase === "orphaned"
                ? `${formatBytes(record.fileSize)} · ${
                    record.phase === "orphaned" ? t("No longer on the server") : t("On this Mac")
                  }`
                : recordStatusLabel(record, percent)}
        </span>
        {record.phase === "downloading" || record.phase === "preparing" ? (
          <div
            className="astrid-download-card__progress astrid-download-card__progress--small"
            role="progressbar"
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={record.phase === "downloading" ? percent : 0}
          >
            <span style={{ width: `${record.phase === "downloading" ? percent : 100}%` }} />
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
        {record.phase === "failed" && !record.retrying ? (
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
        {record.isPlayable ? (
          <Tooltip label={t("Open in Finder")}>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              data-icon-only="true"
              aria-label={t("Open in Finder")}
              onClick={onReveal}
            >
              <Icon name="folder" size={14} />
            </button>
          </Tooltip>
        ) : null}
      </div>
    </li>
  );
}

function SubscriptionRow({
  subscription,
  openTitle,
  onToggle,
  onDelete,
}: {
  subscription: DownloadSubscriptionPayload;
  openTitle?: (itemID: string) => void;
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
            <button type="button" className="astrid-button" data-size="sm" onClick={onToggle}>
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
