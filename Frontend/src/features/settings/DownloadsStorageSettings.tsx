import { useEffect, useMemo, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type { DownloadRecord, DownloadsLibraryState } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";
import { formatBytes } from "../downloads";

interface StorageGroup {
  key: string;
  title: string;
  isShow: boolean;
  entries: DownloadRecord[];
}

function groupStorageEntries(entries: DownloadRecord[]): StorageGroup[] {
  const groups = new Map<string, StorageGroup>();
  for (const entry of entries) {
    const isMovie = entry.kind === "movie" && !entry.episodeID && !entry.seriesID;
    const contentID = isMovie ? entry.contentID : (entry.seriesID ?? entry.contentID);
    const key = `${isMovie ? "movie" : "series"}:${contentID}`;
    let group = groups.get(key);
    if (!group) {
      const seriesTitle = isShowTitle(entry);
      group = {
        key,
        title: isMovie ? entry.title : (seriesTitle ?? entry.title),
        isShow: !isMovie,
        entries: [],
      };
      groups.set(key, group);
    }
    group.entries.push(entry);
  }
  return [...groups.values()].map((group) => ({
    ...group,
    entries: [...group.entries].sort((left, right) => {
      const season = (left.seasonNumber ?? 0) - (right.seasonNumber ?? 0);
      if (season !== 0) return season;
      return (left.episodeNumber ?? 0) - (right.episodeNumber ?? 0);
    }),
  }));
}

function isShowTitle(entry: DownloadRecord): string | undefined {
  const subtitle = entry.subtitle ?? "";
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
  if (entry.episodeID && subtitle.includes(" · ")) return subtitle.split(" · ")[0];
  return undefined;
}

function entryLabel(entry: DownloadRecord): string {
  if (entry.seasonNumber != null && entry.episodeNumber != null) {
    return `S${entry.seasonNumber} E${entry.episodeNumber} · ${entry.title}`;
  }
  return entry.title;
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
  const [removing, setRemoving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const entries = library.data?.entries ?? [];
  const groups = useMemo(() => groupStorageEntries(entries), [entries]);
  const completedCount = entries.filter((entry) => entry.isPlayable).length;
  const activeCount = entries.length - completedCount;
  const totalBytes = library.data?.profileBytes ?? 0;
  const availableBytes = library.data?.availableDiskBytes;
  const lowSpace = availableBytes !== undefined && availableBytes < 1024 * 1024 * 1024;
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    if (library.data) setLoaded(true);
  }, [library.data]);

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
        <span>{t("Loading downloads…")}</span>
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
          <span className="astrid-storage-summary__detail">
            {t("Downloads are saved in Downloads/Astrid on this Mac.")}
          </span>
        </div>
        <div className="astrid-storage-summary__actions">
          <button
            type="button"
            className="astrid-button"
            data-size="sm"
            data-variant="destructive"
            disabled={entries.length === 0 || removing}
            onClick={() => setPendingRemoval({ all: true, ids: [] })}
          >
            <Icon name="trash" size={14} />
            {t("Remove all downloads")}
          </button>
        </div>
      </div>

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
        {groups.length === 0 ? (
          <p className="astrid-storage-list__empty">{t("No downloads to manage yet.")}</p>
        ) : (
          groups.map((group) => {
            const groupSize = group.entries.reduce(
              (sum, entry) => sum + Math.max(entry.fileSize, 0),
              0,
            );
            return (
              <div key={group.key} className="astrid-storage-group">
                <div className="astrid-storage-group__header">
                  <span className="astrid-storage-group__title">{group.title}</span>
                  <span className="astrid-storage-group__size">{formatBytes(groupSize)}</span>
                </div>
                <ul className="astrid-storage-group__entries">
                  {group.entries.map((entry) => (
                    <li key={entry.downloadID} className="astrid-storage-row">
                      <div className="astrid-storage-row__copy">
                        <span className="astrid-storage-row__title">{entryLabel(entry)}</span>
                        <span className="astrid-storage-row__detail">
                          {formatBytes(entry.fileSize)}
                          {!entry.isPlayable
                            ? ` · ${entry.phase === "paused" ? t("Paused") : t("Active")}`
                            : ""}
                        </span>
                      </div>
                      <button
                        type="button"
                        className="astrid-button"
                        data-size="sm"
                        data-icon-only="true"
                        aria-label={t("Delete {title}", { title: entryLabel(entry) })}
                        title={t("Delete local download")}
                        disabled={removing}
                        onClick={() => setPendingRemoval({ all: false, ids: [entry.downloadID] })}
                      >
                        <Icon name="trash" size={14} />
                      </button>
                    </li>
                  ))}
                </ul>
              </div>
            );
          })
        )}
      </div>

      {pendingRemoval ? (
        <ConfirmDialog
          title={pendingRemoval.all ? t("Remove all downloads?") : t("Delete local download?")}
          message={
            pendingRemoval.all
              ? t(
                  "This removes every downloaded file from this Mac and removes their entries from Silo. The titles stay in your library.",
                )
              : t(
                  "This removes the local download or partial files from this Mac and the entry from Silo. The title stays in your library.",
                )
          }
          icon="trash"
          destructive
          cancelLabel={t("Keep")}
          confirmLabel={pendingRemoval.all ? t("Remove all downloads") : t("Delete local download")}
          busy={removing}
          onCancel={() => setPendingRemoval(null)}
          onConfirm={confirmRemoval}
        />
      ) : null}
    </>
  );
}
