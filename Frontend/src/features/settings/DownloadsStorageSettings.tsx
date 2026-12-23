import { useEffect, useMemo, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type {
  DownloadDirectoryChoice,
  DownloadRecord,
  DownloadsLibraryState,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";
import { formatBytes } from "../downloads";
import { isSeasonLabel } from "../downloads/downloadMetadata";

interface StorageShow {
  key: string;
  title: string;
  entries: DownloadRecord[];
}

type StorageListItem =
  | { kind: "single"; key: string; entry: DownloadRecord; showTitle?: string }
  | { kind: "show"; key: string; show: StorageShow };

function isStandaloneMovie(entry: DownloadRecord): boolean {
  return entry.kind === "movie" && !entry.episodeID && !entry.seriesID;
}

/** A television child entry that can share a show-level parent group. */
function showKey(entry: DownloadRecord): string | undefined {
  if (isStandaloneMovie(entry)) return undefined;
  const isTelevision =
    entry.kind === "episode" ||
    entry.kind === "season" ||
    entry.kind === "series" ||
    entry.episodeID != null ||
    entry.seriesID != null;
  if (!isTelevision) return undefined;
  const series = entry.seriesID ?? entry.contentID;
  return series ? `series:${series}` : undefined;
}

function showTitleFromEntry(entry: DownloadRecord): string | undefined {
  const subtitle = entry.subtitle?.trim() ?? "";
  const numbering =
    entry.seasonNumber != null && entry.episodeNumber != null
      ? `S${entry.seasonNumber} E${entry.episodeNumber}`
      : undefined;
  if (numbering && subtitle.endsWith(numbering)) {
    const prefix = subtitle
      .slice(0, -numbering.length)
      .replace(/\s*·\s*$/, "")
      .trim();
    if (prefix) return prefix;
  }
  if (entry.episodeID && subtitle.includes(" · ")) {
    const prefix = subtitle.split(" · ")[0]?.trim();
    if (prefix) return prefix;
  }
  if (entry.episodeID && subtitle && !/^S\d+\s*E\d+$/i.test(subtitle) && !isSeasonLabel(subtitle)) {
    return subtitle;
  }
  return undefined;
}

function showTitleForEntries(entries: DownloadRecord[]): string {
  for (const entry of entries) {
    const title = showTitleFromEntry(entry);
    if (title) return title;
  }
  const titles = entries.map((entry) => entry.title.trim()).filter(Boolean);
  const first = titles[0];
  if (first && titles.every((title) => title === first)) return first;
  return first ?? entries[0]?.seriesID ?? entries[0]?.contentID ?? t("Show");
}

/**
 * Only multi-episode television downloads get a parent group: movies and lone
 * episodes are complete rows on their own, so adding a show header would just
 * repeat information and add indentation without organising anything. Shows
 * with several episodes group their children by season/episode and share the
 * show title and combined size once.
 */
function groupStorageEntries(entries: DownloadRecord[]): StorageListItem[] {
  const showCounts = new Map<string, number>();
  for (const entry of entries) {
    const key = showKey(entry);
    if (key) showCounts.set(key, (showCounts.get(key) ?? 0) + 1);
  }

  const items: StorageListItem[] = [];
  const shows = new Map<string, StorageShow>();
  for (const entry of entries) {
    const key = showKey(entry);
    if (!key || (showCounts.get(key) ?? 0) < 2) {
      const showTitle = key ? showTitleFromEntry(entry) : undefined;
      items.push({ kind: "single", key: `single:${entry.downloadID}`, entry, showTitle });
      continue;
    }
    let show = shows.get(key);
    if (!show) {
      show = { key, title: "", entries: [] };
      shows.set(key, show);
      items.push({ kind: "show", key, show });
    }
    show.entries.push(entry);
  }
  for (const item of items) {
    if (item.kind !== "show") continue;
    item.show.title = showTitleForEntries(item.show.entries);
    item.show.entries = [...item.show.entries].sort((left, right) => {
      const season = (left.seasonNumber ?? 0) - (right.seasonNumber ?? 0);
      if (season !== 0) return season;
      const episode = (left.episodeNumber ?? 0) - (right.episodeNumber ?? 0);
      if (episode !== 0) return episode;
      return left.title.localeCompare(right.title);
    });
  }
  return items;
}

function episodeNumbering(entry: DownloadRecord): string | undefined {
  if (entry.seasonNumber == null || entry.episodeNumber == null) return undefined;
  return `S${entry.seasonNumber} E${entry.episodeNumber}`;
}

function sameText(left: string | undefined, right: string | undefined): boolean {
  if (!left || !right) return false;
  return left.trim().toLocaleLowerCase() === right.trim().toLocaleLowerCase();
}

function episodeLabel(entry: DownloadRecord, showTitle?: string): string {
  const numbering = episodeNumbering(entry);
  const title = entry.title.trim();
  const usableTitle =
    title && !sameText(title, showTitle) && !sameText(title, numbering) && !isSeasonLabel(title)
      ? title
      : undefined;
  const parts = [numbering, usableTitle].filter((part): part is string => Boolean(part));
  if (parts.length > 0) return parts.join(" · ");
  const subtitle = entry.subtitle?.trim();
  if (subtitle && !sameText(subtitle, showTitle) && !isSeasonLabel(subtitle)) return subtitle;
  return numbering || usableTitle || t("Episode");
}

function singleEntryLabel(entry: DownloadRecord, showTitle?: string): string {
  if (isStandaloneMovie(entry) || !showKey(entry)) return entry.title;
  const title = entry.title.trim();
  const numbering = episodeNumbering(entry);
  const resolvedShowTitle = showTitle ?? showTitleFromEntry(entry);
  const subtitle = entry.subtitle?.trim();
  const usableTitle =
    title && !sameText(title, resolvedShowTitle) && !isSeasonLabel(title) ? title : undefined;
  const parts = [resolvedShowTitle, numbering, usableTitle].filter((part): part is string =>
    Boolean(part),
  );
  const base = parts.join(" · ");
  const usableSubtitle =
    subtitle && !sameText(subtitle, resolvedShowTitle) && !isSeasonLabel(subtitle)
      ? subtitle
      : undefined;
  if (
    !numbering &&
    usableSubtitle &&
    !sameText(usableSubtitle, title) &&
    !base.includes(usableSubtitle)
  ) {
    return base ? `${base} · ${usableSubtitle}` : usableSubtitle;
  }
  return base || usableSubtitle || usableTitle || t("Episode");
}

function downloadStatusLabel(entry: DownloadRecord): string | undefined {
  if (entry.isPlayable) return undefined;
  if (entry.phase === "missing") return t("File missing");
  return entry.phase === "paused" ? t("Paused") : t("Active");
}

function StorageDownloadRow({
  entry,
  label,
  busy,
  onRemove,
}: {
  entry: DownloadRecord;
  label: string;
  busy: boolean;
  onRemove: () => void;
}) {
  const status = downloadStatusLabel(entry);
  return (
    <div className="astrid-storage-row">
      <span className="astrid-storage-row__title" title={label}>
        {label}
      </span>
      <span className="astrid-storage-row__size">{formatBytes(entry.fileSize)}</span>
      {status ? <span className="astrid-storage-row__status">{status}</span> : null}
      <button
        type="button"
        className="astrid-button"
        data-size="sm"
        data-icon-only="true"
        aria-label={t("Remove {title} download", { title: label })}
        title={t("Remove download")}
        disabled={busy}
        onClick={onRemove}
      >
        <Icon name="trash" size={14} />
      </button>
    </div>
  );
}

interface StorageRemoval {
  all: boolean;
  ids: string[];
}

/**
 * Storage overview and cleanup in Settings. Reads the same native library as
 * the Downloads page so sizes and availability never diverge.
 */
export function DownloadsStorageSettings() {
  const bridge = useBridge();
  const library = useCommandState<DownloadsLibraryState>(Commands.downloadsLibrary, {
    refresh: false,
  });
  useBridgeEvent<DownloadsLibraryState>(Events.downloadsLibraryChanged, library.replace);
  const [pendingRemoval, setPendingRemoval] = useState<StorageRemoval | null>(null);
  const [pendingDirectory, setPendingDirectory] = useState<DownloadDirectoryChoice | null>(null);
  const [removing, setRemoving] = useState(false);
  const [movingDirectory, setMovingDirectory] = useState(false);
  const [changingDirectory, setChangingDirectory] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const entries = library.data?.entries ?? [];
  const items = useMemo(() => groupStorageEntries(entries), [entries]);
  const completedCount = entries.filter((entry) => entry.isPlayable).length;
  const missingCount = entries.filter((entry) => entry.phase === "missing").length;
  const activeCount = entries.filter(
    (entry) => !entry.isPlayable && entry.phase !== "missing",
  ).length;
  const totalBytes = library.data?.profileBytes ?? 0;
  const availableBytes = library.data?.availableDiskBytes;
  const lowSpace = availableBytes !== undefined && availableBytes < 1024 * 1024 * 1024;
  const migration = library.data?.migration;
  const migrationRunning = migration?.state === "running" || movingDirectory;
  const downloadDirectory =
    library.data?.downloadDirectory ?? t("Application Support/Astrid/Downloads");
  const isDefaultDirectory = library.data?.downloadDirectoryIsDefault !== false;
  const storageUnavailable = library.data?.storageAvailable === false;
  const storageIssue = library.data?.storageIssue;
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    if (library.data) setLoaded(true);
  }, [library.data]);

  const chooseDirectory = () => {
    if (changingDirectory || migrationRunning) return;
    setChangingDirectory(true);
    setError(null);
    void (async () => {
      try {
        const choice = await bridge.send<DownloadDirectoryChoice>(
          Commands.downloadsChooseDirectory,
          {},
        );
        if (choice.cancelled || !choice.path) return;
        if (choice.existingDownloadCount > 0) {
          setPendingDirectory(choice);
          return;
        }
        const state = await bridge.send<DownloadsLibraryState>(Commands.downloadsSetDirectory, {
          migrate: false,
        });
        library.replace(state);
      } catch (failure: unknown) {
        setError(
          failure instanceof Error
            ? failure.message
            : t("The download folder could not be changed."),
        );
      } finally {
        setChangingDirectory(false);
      }
    })();
  };

  const cancelDirectoryChoice = () => {
    setPendingDirectory(null);
    void bridge
      .send<DownloadsLibraryState>(Commands.downloadsCancelDirectoryChoice, {})
      .then((state) => library.replace(state))
      .catch(() => {});
  };

  const revealDirectory = () => {
    setError(null);
    void bridge.send(Commands.downloadsRevealDirectory, {}).catch((failure: unknown) => {
      setError(
        failure instanceof Error ? failure.message : t("The download folder could not be shown."),
      );
    });
  };

  const resetDirectory = () => {
    if (changingDirectory || migrationRunning) return;
    setChangingDirectory(true);
    setError(null);
    void (async () => {
      try {
        const choice = await bridge.send<DownloadDirectoryChoice>(
          Commands.downloadsResetDirectory,
          {},
        );
        if (choice.cancelled || !choice.path) return;
        if (choice.existingDownloadCount > 0) {
          setPendingDirectory(choice);
          return;
        }
        const state = await bridge.send<DownloadsLibraryState>(Commands.downloadsSetDirectory, {
          migrate: false,
        });
        library.replace(state);
      } catch (failure: unknown) {
        setError(
          failure instanceof Error ? failure.message : t("The download folder could not be reset."),
        );
      } finally {
        setChangingDirectory(false);
      }
    })();
  };

  const confirmDirectoryMove = () => {
    if (!pendingDirectory || movingDirectory) return;
    setPendingDirectory(null);
    setMovingDirectory(true);
    setError(null);
    void (async () => {
      try {
        const state = await bridge.send<DownloadsLibraryState>(Commands.downloadsSetDirectory, {
          migrate: true,
        });
        library.replace(state);
      } catch (failure: unknown) {
        setError(
          failure instanceof Error ? failure.message : t("The downloads could not be moved."),
        );
      } finally {
        setMovingDirectory(false);
      }
    })();
  };

  const confirmRemoval = () => {
    if (!pendingRemoval || removing) return;
    setRemoving(true);
    setError(null);
    const request = pendingRemoval;
    void (async () => {
      try {
        if (request.all) {
          const result = await bridge.send<DownloadsLibraryState>(Commands.downloadsDeleteAll, {});
          library.replace(result);
        } else {
          let last: DownloadsLibraryState | undefined;
          for (const downloadID of request.ids) {
            last = await bridge.send<DownloadsLibraryState>(Commands.downloadsDelete, {
              downloadID,
            });
          }
          if (last) library.replace(last);
          else await library.reload();
        }
        setPendingRemoval(null);
      } catch (failure: unknown) {
        setError(failure instanceof Error ? failure.message : t("The download action failed."));
        setPendingRemoval(null);
      } finally {
        setRemoving(false);
      }
    })();
  };

  if (!library.data && !loaded && library.loading) {
    return (
      <div className="astrid-settings-card">
        <p className="astrid-settings-card__note">{t("Loading downloads…")}</p>
      </div>
    );
  }

  return (
    <>
      <div className="astrid-settings-card astrid-storage-summary">
        <div className="astrid-storage-summary__metric">
          <span className="astrid-storage-summary__label">{t("Downloads storage")}</span>
          <span className="astrid-storage-summary__value">{formatBytes(totalBytes)}</span>
          <span className="astrid-storage-summary__detail">
            {[
              completedCount === 1
                ? t("1 downloaded item")
                : t("{count} downloaded items", { count: String(completedCount) }),
              activeCount > 0 ? t("{count} active", { count: String(activeCount) }) : undefined,
              missingCount > 0
                ? missingCount === 1
                  ? t("1 file missing")
                  : t("{count} files missing", { count: String(missingCount) })
                : undefined,
            ]
              .filter(Boolean)
              .join(" · ")}
          </span>
        </div>
        <div className="astrid-storage-summary__metric">
          <span className="astrid-storage-summary__label">{t("Available disk space")}</span>
          <span className="astrid-storage-summary__value">
            {availableBytes !== undefined ? formatBytes(availableBytes) : t("Unknown")}
          </span>
        </div>
        <div className="astrid-storage-location">
          <div className="astrid-storage-location__copy">
            <span className="astrid-storage-summary__label">{t("Download location")}</span>
            <span className="astrid-storage-location__path" title={downloadDirectory}>
              {downloadDirectory}
            </span>
          </div>
          <div className="astrid-storage-location__actions">
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              disabled={migrationRunning || storageUnavailable}
              title={storageUnavailable ? storageIssue : t("Show in Finder")}
              onClick={revealDirectory}
            >
              <Icon name="finder" size={14} />
              {t("Show in Finder")}
            </button>
            <button
              type="button"
              className="astrid-button"
              data-size="sm"
              disabled={changingDirectory || migrationRunning}
              onClick={chooseDirectory}
            >
              <Icon name="folder" size={14} />
              {t("Change Folder…")}
            </button>
            {!isDefaultDirectory ? (
              <button
                type="button"
                className="astrid-button"
                data-size="sm"
                disabled={changingDirectory || migrationRunning}
                onClick={resetDirectory}
              >
                {t("Reset to Default")}
              </button>
            ) : null}
          </div>
        </div>
        <div className="astrid-storage-summary__actions">
          <button
            type="button"
            className="astrid-button"
            data-size="sm"
            data-variant="destructive"
            disabled={entries.length === 0 || removing || migrationRunning}
            onClick={() => setPendingRemoval({ all: true, ids: [] })}
          >
            <Icon name="trash" size={14} />
            {t("Remove all downloads")}
          </button>
        </div>
      </div>

      {storageUnavailable ? (
        <div className="astrid-settings__banner" data-tone="error" role="alert">
          <Icon name="warningCircle" size={15} />
          <span>
            {storageIssue ??
              t(
                "The download folder isn't available. Reconnect the drive or choose another folder.",
              )}
          </span>
        </div>
      ) : null}
      {migration?.state === "running" ? (
        <div className="astrid-storage-migration" role="status">
          <span>
            {t("Moving downloads… {percent}%", {
              percent: String(Math.round(migration.progress * 100)),
            })}
          </span>
          <div
            className="astrid-download-card__progress"
            role="progressbar"
            aria-label={t("Moving downloads")}
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={Math.round(migration.progress * 100)}
          >
            <span style={{ width: `${Math.round(migration.progress * 100)}%` }} />
          </div>
        </div>
      ) : null}
      {migration?.state === "failed" && migration.error ? (
        <div className="astrid-settings__banner" data-tone="error" role="alert">
          <Icon name="warningCircle" size={15} />
          <span>{migration.error}</span>
        </div>
      ) : null}
      {migration?.state === "completed" ? (
        <div className="astrid-settings__banner" data-tone="success" role="status">
          <Icon name="checkCircle" size={15} />
          <span>{t("Downloads moved to the new folder.")}</span>
        </div>
      ) : null}

      {lowSpace ? (
        <div className="astrid-settings__banner" data-tone="error" role="status">
          <Icon name="warningCircle" size={15} />
          <span>{t("Low disk space. Free up space before starting new downloads.")}</span>
        </div>
      ) : null}
      {error || library.data?.error ? (
        <div className="astrid-settings__banner" data-tone="error" role="alert">
          <Icon name="warningCircle" size={15} />
          <span>{error ?? library.data?.error}</span>
        </div>
      ) : null}

      <div className="astrid-settings-card astrid-storage-list">
        {items.length === 0 ? (
          <p className="astrid-storage-list__empty">{t("No downloads to manage yet.")}</p>
        ) : (
          <ul className="astrid-storage-list__items">
            {items.map((item) => {
              if (item.kind === "single") {
                return (
                  <li key={item.key} className="astrid-storage-item">
                    <StorageDownloadRow
                      entry={item.entry}
                      label={singleEntryLabel(item.entry, item.showTitle)}
                      busy={removing || migrationRunning}
                      onRemove={() =>
                        setPendingRemoval({ all: false, ids: [item.entry.downloadID] })
                      }
                    />
                  </li>
                );
              }
              const groupSize = item.show.entries.reduce(
                (sum, entry) => sum + Math.max(entry.fileSize, 0),
                0,
              );
              return (
                <li key={item.key} className="astrid-storage-group">
                  <div className="astrid-storage-group__header">
                    <h4 className="astrid-storage-group__title">{item.show.title}</h4>
                    <span className="astrid-storage-group__size">{formatBytes(groupSize)}</span>
                  </div>
                  <ul className="astrid-storage-group__entries">
                    {item.show.entries.map((entry) => (
                      <li key={entry.downloadID}>
                        <StorageDownloadRow
                          entry={entry}
                          label={episodeLabel(entry, item.show.title)}
                          busy={removing || migrationRunning}
                          onRemove={() =>
                            setPendingRemoval({ all: false, ids: [entry.downloadID] })
                          }
                        />
                      </li>
                    ))}
                  </ul>
                </li>
              );
            })}
          </ul>
        )}
      </div>

      {pendingRemoval ? (
        <ConfirmDialog
          title={pendingRemoval.all ? t("Remove all downloads?") : t("Remove download?")}
          message={
            pendingRemoval.all
              ? t("Remove all downloads from this Mac? You can download them again later.")
              : t("Remove this download from your Mac? You can download it again later.")
          }
          icon="trash"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={pendingRemoval.all ? t("Remove All") : t("Remove Download")}
          busy={removing}
          onCancel={() => setPendingRemoval(null)}
          onConfirm={confirmRemoval}
        />
      ) : null}

      {pendingDirectory ? (
        <ConfirmDialog
          title={
            pendingDirectory.isDefault
              ? t("Move existing downloads to the default folder?")
              : t("Move existing downloads to the new folder?")
          }
          message={t(
            "Move {count} existing downloads to {path}? If moving fails, they stay in the current folder.",
            {
              count: String(pendingDirectory.existingDownloadCount),
              path: pendingDirectory.path ?? "",
            },
          )}
          icon="folder"
          confirmLabel={t("Move Downloads")}
          cancelLabel={t("Cancel")}
          busy={movingDirectory}
          onCancel={cancelDirectoryChoice}
          onConfirm={confirmDirectoryMove}
        />
      ) : null}
    </>
  );
}
