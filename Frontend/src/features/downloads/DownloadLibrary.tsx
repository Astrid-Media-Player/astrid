import type { Selection } from "../../hooks/useSelection";
import { type LibraryTerms } from "../../libraryTerms";
import { useRef, useEffect, useMemo, useState } from "react";
import type {
  CatalogCardPayload,
  DownloadRecord,
  EpisodeSummaryPayload,
  SeasonSummaryPayload,
} from "../../bridge/types";
import { formatDate, t } from "../../i18n";
import type { ContextMenuItem } from "../../components/menus/ContextMenu";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { PosterCard } from "../../components/media/PosterCard";
import { HorizontalScroller } from "../../components/media/HorizontalScroller";
import { EpisodesPanel, SeasonCard } from "../detail/TitleDetailScreen";
import { formatBytes } from "./downloadFormatting";
import { useDownloadArtwork } from "./downloadArtwork";
import type { DownloadLayout } from "./downloadLayout";
import { isSeasonLabel } from "./downloadMetadata";
import type { DownloadDialogTarget } from "./DownloadDialog";

export interface DownloadGroup {
  key: string;
  contentID: string;
  isShow: boolean;
  title: string;
  entries: DownloadRecord[];
  updatedAt: string;
}

export function groupDownloads(entries: DownloadRecord[]): DownloadGroup[] {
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

export function compareEpisodes(left: DownloadRecord, right: DownloadRecord): number {
  const leftSeason = left.seasonNumber ?? 0;
  const rightSeason = right.seasonNumber ?? 0;
  if (leftSeason !== rightSeason) return leftSeason - rightSeason;
  const leftEpisode = left.episodeNumber ?? 0;
  const rightEpisode = right.episodeNumber ?? 0;
  if (leftEpisode !== rightEpisode) return leftEpisode - rightEpisode;
  return left.title.localeCompare(right.title);
}

export function episodeNumbering(record: DownloadRecord): string | undefined {
  if (record.seasonNumber != null && record.episodeNumber != null) {
    return `S${record.seasonNumber} E${record.episodeNumber}`;
  }
  const match = record.subtitle?.match(/S\d+ E\d+$/);
  return match?.[0];
}

export function seriesTitleFromRecord(record: DownloadRecord): string | undefined {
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

function latestCompletedDate(entries: DownloadRecord[]): string | undefined {
  const stamps = entries
    .map((entry) => entry.completedAt)
    .filter((value): value is string => Boolean(value))
    .sort();
  const stamp = stamps[stamps.length - 1];
  return stamp ? formatDate(stamp.slice(0, 10)) : undefined;
}

export function groupQualitySummary(
  entries: DownloadRecord[],
  qualityText: (preset: string) => string,
): string {
  const labels = [...new Set(entries.map((entry) => qualityText(entry.quality)))];
  return labels.length === 1 ? (labels[0] ?? t("Mixed quality")) : t("Mixed quality");
}

function groupSize(entries: DownloadRecord[]): number {
  return entries.reduce((sum, entry) => sum + Math.max(entry.fileSize, 0), 0);
}

/** Concise metadata shown under a downloaded title, in the media cards'
 * existing subtitle slot: episode count for shows, quality, size and date. */
export function downloadGroupMetadata(
  group: DownloadGroup,
  qualityText: (preset: string) => string,
): string {
  const profileEntries = group.entries.filter((entry) => entry.isPlayable);
  const parts: string[] = [];
  if (group.isShow) {
    parts.push(
      t(profileEntries.length === 1 ? "{count} episode" : "{count} episodes", {
        count: String(profileEntries.length),
      }),
    );
  }
  parts.push(groupQualitySummary(profileEntries, qualityText));
  const size = groupSize(profileEntries);
  if (size > 0) parts.push(formatBytes(size));
  const date = latestCompletedDate(profileEntries);
  if (date) parts.push(t("Downloaded {date}", { date }));
  return parts.filter(Boolean).join(" · ");
}

export function downloadRecordMetadata(
  record: DownloadRecord,
  qualityText: (preset: string) => string,
): string {
  const parts = [qualityText(record.quality)];
  if (record.fileSize > 0) parts.push(formatBytes(record.fileSize));
  const date = latestCompletedDate([record]);
  if (date) parts.push(t("Downloaded {date}", { date }));
  return parts.filter(Boolean).join(" · ");
}

function replacementIsActive(record: DownloadRecord): boolean {
  return record.replacement?.state === "preparing" || record.replacement?.state === "downloading";
}

function replacementProgress(record: DownloadRecord): number | undefined {
  const replacement = record.replacement;
  if (!replacement) return undefined;
  if (typeof replacement.progress === "number") {
    return Math.max(0, Math.min(1, replacement.progress));
  }
  if (replacement.totalBytes > 0) {
    return Math.max(0, Math.min(1, replacement.bytesDownloaded / replacement.totalBytes));
  }
  return undefined;
}

/** Quality change progress or its terminal notice, kept concise enough to sit
 * in the media card's metadata line instead of a permanent action row. */
function replacementMetadata(
  entries: DownloadRecord[],
  qualityText: (preset: string) => string,
): string | undefined {
  const active = entries.filter((entry) => replacementIsActive(entry));
  if (active.length > 0) {
    const first = active[0]?.replacement;
    if (!first) return undefined;
    const waitMessage = active.find((entry) => entry.replacement?.errorMessage)?.replacement
      ?.errorMessage;
    if (waitMessage) return waitMessage;
    const progresses = active
      .map((entry) => replacementProgress(entry))
      .filter((value): value is number => typeof value === "number");
    const average =
      progresses.length > 0
        ? progresses.reduce((sum, value) => sum + value, 0) / progresses.length
        : undefined;
    const title =
      active.length > 1
        ? t("Changing quality for {count} downloads…", { count: String(active.length) })
        : t("Changing quality to {quality}…", { quality: qualityText(first.quality) });
    return average !== undefined
      ? `${title} · ${t("{percent}%", { percent: String(Math.round(average * 100)) })}`
      : title;
  }
  const terminal = entries.find(
    (entry) => entry.replacement?.state === "failed" || entry.replacement?.state === "cancelled",
  );
  if (!terminal?.replacement) return undefined;
  return terminal.replacement.state === "failed"
    ? (terminal.replacement.errorMessage ??
        t("Quality change failed. Your original download is still available."))
    : t("Quality change cancelled. Your original download is still available.");
}

function formatRuntimeSeconds(seconds: number | undefined): string {
  if (!seconds || seconds <= 0) return "";
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return t("{minutes} min", { minutes: String(minutes) });
  const hours = Math.floor(minutes / 60);
  const remaining = minutes % 60;
  return remaining === 0
    ? t("{hours}h", { hours: String(hours) })
    : t("{hours}h {minutes}m", { hours: String(hours), minutes: String(remaining) });
}

function localEpisodePayload(record: DownloadRecord, group: DownloadGroup): EpisodeSummaryPayload {
  const numbering = episodeNumbering(record);
  const rawTitle = record.title.trim();
  const title =
    rawTitle && !isSeasonLabel(rawTitle) && rawTitle !== group.title ? rawTitle : t("Episode");
  return {
    id: record.episodeID ?? record.downloadID,
    seasonNumber: record.seasonNumber ?? 0,
    episodeNumber: record.episodeNumber ?? 0,
    title,
    overview: "",
    runtimeMinutes: record.durationSeconds ? Math.round(record.durationSeconds / 60) : 0,
    airDate: "",
    stillURL: undefined,
    seriesTitle: group.title,
    numbering: numbering ?? t("Episode"),
    runtimeLabel: formatRuntimeSeconds(record.durationSeconds),
    isPlayed: false,
    isFavorite: false,
    inWatchlist: false,
  };
}

type OnChangeQuality = (
  records: DownloadRecord[],
  target: DownloadDialogTarget,
  posterURL?: string,
) => void;

/** One completed download rendered with Astrid's existing media card. The
 * card supplies poster dimensions, typography, hover play overlay and the
 * contextual menu; Downloads only appends its management actions and concise
 * metadata. */
function DownloadMediaCard({
  group,
  qualityText,
  terminology,
  offline,
  openTitle,
  onPlay,
  onReveal,
  onRemove,
  hasQualityAlternatives,
  onChangeQuality,
  onCancelQualityChange,
  onOpenSeries,
  selection,
}: {
  group: DownloadGroup;
  qualityText: (preset: string) => string;
  terminology: LibraryTerms;
  offline: boolean;
  openTitle?: (itemID: string) => void;
  onPlay: (downloadID: string) => void;
  onReveal: (downloadID: string) => void;
  onRemove: (records: DownloadRecord[]) => void;
  hasQualityAlternatives: (record: DownloadRecord) => boolean;
  onChangeQuality: OnChangeQuality;
  onCancelQualityChange: (downloadIDs: string[]) => void;
  onOpenSeries: (groupKey: string) => void;
  selection: Selection<DownloadGroup>;
}) {
  const playable = group.entries.filter((entry) => entry.isPlayable && !entry.pendingDelete);
  const firstPlayable = playable[0];
  const representative = firstPlayable ?? group.entries[0];
  const poster = useDownloadArtwork(
    representative?.downloadID,
    group.isShow ? "series_poster" : "poster",
    "poster",
  );
  const still = useDownloadArtwork(
    group.isShow && group.entries.length === 1 ? firstPlayable?.downloadID : undefined,
    "poster",
  );
  const uniformQuality =
    playable.length > 0 && playable.every((entry) => entry.quality === playable[0]?.quality)
      ? playable[0]?.quality
      : undefined;
  const canChangeGroupQuality =
    !offline &&
    playable.length === group.entries.length &&
    playable.length > 0 &&
    uniformQuality !== undefined &&
    playable[0] !== undefined &&
    hasQualityAlternatives(playable[0]);
  const activeReplacementIDs = group.entries
    .filter((entry) => replacementIsActive(entry))
    .map((entry) => entry.downloadID);
  const subtitle = [
    downloadGroupMetadata(group, qualityText),
    replacementMetadata(group.entries, qualityText),
  ]
    .filter(Boolean)
    .join(" · ");
  const card: CatalogCardPayload = {
    id: group.contentID,
    kind: group.isShow ? "series" : "movie",
    title: group.title,
    headline: group.title,
    overview: "",
    genres: [],
    posterURL: poster,
    isSeries: group.isShow,
    isTelevision: group.isShow,
    isDirectlyPlayable: true,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    subtitle,
  };

  const open = () => {
    if (group.isShow) {
      onOpenSeries(group.key);
    } else if (openTitle) {
      openTitle(group.contentID);
    } else if (firstPlayable) {
      onPlay(firstPlayable.downloadID);
    }
  };

  const menuItems: ContextMenuItem[] = [];
  if (firstPlayable) {
    menuItems.push({
      id: "download-reveal",
      label: t("Show in Finder"),
      icon: "finder",
    });
  }
  if (canChangeGroupQuality) {
    menuItems.push({
      id: "download-change-quality",
      label: t("Change Quality…"),
      icon: "sparkle",
    });
  }
  if (activeReplacementIDs.length > 0 && !offline) {
    menuItems.push({
      id: "download-cancel-quality",
      label: t("Cancel Quality Change"),
      icon: "close",
    });
  }
  if (openTitle) {
    menuItems.push({
      id: "download-open",
      label: t("Go to {library}", {
        library: group.isShow ? terminology.menu.shows.singular : terminology.menu.movies.singular,
      }),
      icon: group.isShow ? "tv" : "movies",
    });
  }
  menuItems.push({
    id: "download-remove",
    label: group.entries.length > 1 ? t("Remove Downloads") : t("Remove Download"),
    icon: "trash",
    destructive: true,
    separatorBefore: true,
  });

  const handleExtraMenu = (id: string) => {
    if (id === "download-reveal" && firstPlayable) onReveal(firstPlayable.downloadID);
    if (id === "download-change-quality" && playable[0]) {
      const single = playable.length === 1 ? playable[0] : undefined;
      onChangeQuality(
        playable,
        {
          itemID: single?.episodeID ?? group.contentID,
          kind: single ? (group.isShow ? "episode" : "movie") : group.isShow ? "season" : "movie",
          episodeID: single?.episodeID,
          title: single?.title ?? group.title,
          subtitle: single?.subtitle ?? subtitle,
          runtimeSeconds: single?.durationSeconds,
        },
        single && still ? still : (poster ?? undefined),
      );
    }
    if (id === "download-cancel-quality" && activeReplacementIDs.length > 0) {
      onCancelQualityChange(activeReplacementIDs);
    }
    if (id === "download-open" && openTitle) openTitle(group.contentID);
    if (id === "download-remove") onRemove(group.entries);
  };

  return (
    <PosterCard
      card={card}
      localPlaybackAvailable={!!firstPlayable}
      onOpen={() => open()}
      onPlay={firstPlayable ? () => onPlay(firstPlayable.downloadID) : undefined}
      quickActions={false}
      inList
      contextMenuOnCard
      extraMenuItems={menuItems}
      onExtraMenuSelect={handleExtraMenu}
      selection={{
        active: selection.active,
        selected: selection.has(group.key),
        onSelect: (range) => selection.toggle(group.key, range),
      }}
    />
  );
}

/** The completed downloads library, laid out with the same poster grid or
 * compact media rows used elsewhere in Astrid. */
export function DownloadMediaLibrary({
  groups,
  layout,
  qualityText,
  terminology,
  offline,
  openTitle,
  onPlay,
  onReveal,
  onRemove,
  hasQualityAlternatives,
  onChangeQuality,
  onCancelQualityChange,
  onOpenSeries,
  selection,
}: {
  groups: DownloadGroup[];
  layout: DownloadLayout;
  qualityText: (preset: string) => string;
  terminology: LibraryTerms;
  offline: boolean;
  openTitle?: (itemID: string) => void;
  onPlay: (downloadID: string) => void;
  onReveal: (downloadID: string) => void;
  onRemove: (records: DownloadRecord[]) => void;
  hasQualityAlternatives: (record: DownloadRecord) => boolean;
  onChangeQuality: OnChangeQuality;
  onCancelQualityChange: (downloadIDs: string[]) => void;
  onOpenSeries: (groupKey: string) => void;
  selection: Selection<DownloadGroup>;
}) {
  const className =
    layout === "grid"
      ? "astrid-grid astrid-download-library astrid-download-library--grid astrid-download-cards astrid-download-cards--grid"
      : "astrid-download-library astrid-download-library--list astrid-download-cards astrid-download-cards--list";
  return (
    <div className={className} data-layout={layout} role="list">
      {groups.map((group) => (
        <DownloadMediaCard
          key={group.key}
          group={group}
          qualityText={qualityText}
          terminology={terminology}
          offline={offline}
          openTitle={openTitle}
          onPlay={onPlay}
          onReveal={onReveal}
          onRemove={onRemove}
          hasQualityAlternatives={hasQualityAlternatives}
          onChangeQuality={onChangeQuality}
          onCancelQualityChange={onCancelQualityChange}
          onOpenSeries={onOpenSeries}
          selection={selection}
        />
      ))}
    </div>
  );
}

/** Dedicated episode view for a downloaded series: local seasons and their
 * downloaded episodes only, reusing the title page's season cards, episode
 * rows and episode search rather than expanding the poster grid. */
export function DownloadedSeriesView({
  group,
  qualityText,
  offline,
  onBack,
  onPlay,
  onPlayServer,
  serverUnavailable = false,
  onReveal,
  onRemove,
  hasQualityAlternatives,
  onChangeQuality,
  onCancelQualityChange,
}: {
  group: DownloadGroup;
  qualityText: (preset: string) => string;
  offline: boolean;
  onBack: () => void;
  onPlay: (downloadID: string) => void;
  /** Explicit server playback from an episode's ellipsis menu. */
  onPlayServer?: (downloadID: string) => void;
  /** Native connection state: disables server playback while unreachable. */
  serverUnavailable?: boolean;
  onReveal: (downloadID: string) => void;
  onRemove: (records: DownloadRecord[]) => void;
  hasQualityAlternatives: (record: DownloadRecord) => boolean;
  onChangeQuality: OnChangeQuality;
  onCancelQualityChange: (downloadIDs: string[]) => void;
}) {
  const playable = useMemo(
    () => group.entries.filter((entry) => entry.isPlayable && !entry.pendingDelete),
    [group.entries],
  );
  const sections = useMemo(() => {
    const map = new Map<number, DownloadRecord[]>();
    for (const entry of playable) {
      const season = entry.seasonNumber ?? 0;
      const list = map.get(season) ?? [];
      list.push(entry);
      map.set(season, list);
    }
    return [...map.entries()]
      .sort(([left], [right]) => left - right)
      .map(([seasonNumber, entries]) => ({
        seasonNumber,
        entries: [...entries].sort(compareEpisodes),
        label:
          seasonNumber === 0
            ? t("Specials")
            : t("Season {number}", { number: String(seasonNumber) }),
      }));
  }, [playable]);
  const [selectedSeason, setSelectedSeason] = useState<number | null>(null);
  const activeSection =
    sections.find((section) => section.seasonNumber === selectedSeason) ?? sections[0];
  const activeRecords = activeSection?.entries ?? [];
  const episodes = useMemo(
    () => activeRecords.map((record) => localEpisodePayload(record, group)),
    [activeRecords, group],
  );
  const offlineRecords = useMemo(() => {
    const map = new Map<string, DownloadRecord>();
    episodes.forEach((episode, index) => {
      const record = activeRecords[index];
      if (record) map.set(episode.id, record);
    });
    return map;
  }, [activeRecords, episodes]);
  const poster = useDownloadArtwork(playable[0]?.downloadID, "series_poster", "poster");
  const seasons: SeasonSummaryPayload[] = sections.map((section) => ({
    id: `downloads:${group.key}:season:${section.seasonNumber}`,
    seasonNumber: section.seasonNumber,
    title: section.label,
    episodeCount: section.entries.length,
    airDate: "",
    overview: "",
    posterURL: poster,
    isSpecials: section.seasonNumber === 0,
    isPlayed: false,
    label: section.label,
    playLabel: section.label,
  }));
  const metadata = downloadGroupMetadata(group, qualityText);
  const activeSeason = seasons.find(
    (season) => season.seasonNumber === activeSection?.seasonNumber,
  );

  // It takes the place of the list, along with the card that was pressed.
  const root = useRef<HTMLDivElement>(null);
  useEffect(() => {
    root.current?.focus({ preventScroll: true });
  }, []);

  return (
    <div
      className="astrid-downloads__series"
      ref={root}
      tabIndex={-1}
      aria-label={group.title}
      role="group"
    >
      <header className="astrid-downloads__series-header">
        <Tooltip label={t("Back to Downloads")}>
          <button
            type="button"
            className="astrid-back-button"
            aria-label={t("Back to Downloads")}
            onClick={onBack}
          >
            <Icon name="chevronLeft" size={18} />
          </button>
        </Tooltip>
        <div className="astrid-downloads__series-heading">
          <h1 className="astrid-page__title">{group.title}</h1>
          <p className="astrid-downloads__hint">{metadata}</p>
        </div>
      </header>
      {sections.length > 0 ? (
        <section className="astrid-downloads__series-seasons" aria-label={t("Seasons")}>
          <h2 className="astrid-detail__section-title">{t("Seasons")}</h2>
          <HorizontalScroller
            className="astrid-seasons"
            trackClassName="astrid-seasons__track"
            itemSelector=".astrid-season-card"
            itemCount={seasons.length}
            ariaLabel={t("Seasons")}
          >
            {seasons.map((season) => (
              <SeasonCard
                key={season.id}
                season={season}
                selected={activeSection?.seasonNumber === season.seasonNumber}
                onSelect={() => setSelectedSeason(season.seasonNumber)}
              />
            ))}
          </HorizontalScroller>
        </section>
      ) : null}
      {activeSection && activeSeason ? (
        <EpisodesPanel
          key={`${group.key}:${activeSection.seasonNumber}`}
          season={activeSeason}
          episodes={episodes}
          isLoading={false}
          onOpenEpisode={(episodeID) => {
            const record = offlineRecords.get(episodeID);
            if (record) onPlay(record.downloadID);
          }}
          onPlayEpisode={(episodeID) => {
            const record = offlineRecords.get(episodeID);
            if (record) onPlay(record.downloadID);
          }}
          offlineRecords={offlineRecords}
          onPlayOffline={onPlay}
          onPlayServer={onPlayServer}
          serverUnavailable={serverUnavailable}
          onRevealDownload={onReveal}
          onRemoveDownload={(downloadID) => {
            const record = activeRecords.find((entry) => entry.downloadID === downloadID);
            if (record) onRemove([record]);
          }}
          offlineMeta={(record) => downloadRecordMetadata(record, qualityText)}
          showDownloadControl={false}
          offlineArtwork
          showClose={false}
          canChangeQuality={(record) =>
            record.isPlayable && !offline && hasQualityAlternatives(record)
          }
          onChangeQuality={(record, posterURL) =>
            onChangeQuality(
              [record],
              {
                itemID: record.episodeID ?? record.contentID,
                kind: "episode",
                episodeID: record.episodeID,
                title: record.title,
                subtitle: record.subtitle,
                runtimeSeconds: record.durationSeconds,
              },
              posterURL ?? poster,
            )
          }
          onCancelQualityChange={(downloadID) => onCancelQualityChange([downloadID])}
          onClose={onBack}
        />
      ) : null}
    </div>
  );
}
