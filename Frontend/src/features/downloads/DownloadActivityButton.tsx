import { Button } from "../../components/common/Button";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import type { DownloadRecord, PendingDownloadRegistration } from "../../bridge/types";
import { CircularProgress } from "../../components/common/CircularProgress";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { t } from "../../i18n";
import { isSeasonLabel } from "./downloadMetadata";
import {
  downloadIndeterminate,
  downloadProgress,
  isLiveTransfer,
  summarizeDownloadActivity,
} from "./downloadActivity";

const POPOVER_GAP_PX = 6;
const POPOVER_EDGE_INSET_PX = 8;
const POPOVER_WIDTH_PX = 312;
const POPOVER_ESTIMATED_HEIGHT_PX = 360;

function isQueuedDownload(record: DownloadRecord): boolean {
  if (record.retrying) return false;
  return (
    record.phase === "waiting" ||
    (record.phase === "preparing" && record.preparationState === "queued")
  );
}

function isPausedDownload(record: DownloadRecord): boolean {
  if (record.retrying) return false;
  return (
    record.phase === "paused" ||
    (record.phase === "preparing" && record.preparationState === "paused")
  );
}

function countLabel(count: number, singular: string, plural: string): string {
  return count === 1 ? t(singular) : t(plural, { count: String(count) });
}

function statusLabel(record: DownloadRecord): string {
  if (record.retrying) return t("Retrying…");
  if (record.phase === "waiting") {
    if (record.queuePosition === 1) return t("Queued · Next");
    if (record.queuePosition !== undefined && record.queuePosition > 1) {
      return t("Queued · position {position}", {
        position: String(record.queuePosition),
      });
    }
    return t("Queued");
  }
  if (record.phase === "preparing") {
    if (record.preparationState === "queued") {
      if (record.preparationQueuePosition !== undefined && record.preparationQueuePosition > 1) {
        return t("Queued · position {position}", {
          position: String(record.preparationQueuePosition),
        });
      }
      return t("Queued");
    }
    if (record.preparationState === "paused") return t("Paused");
    return t("Preparing");
  }
  if (record.phase === "downloading") return t("Downloading");
  if (record.phase === "paused") return t("Paused");
  return t("Working…");
}

function episodeDetail(record: DownloadRecord): string | undefined {
  const subtitle = record.subtitle?.trim();
  if (subtitle && !isSeasonLabel(subtitle)) return subtitle;
  if (record.seasonNumber !== undefined && record.episodeNumber !== undefined) {
    return t("S{season} E{episode}", {
      season: String(record.seasonNumber),
      episode: String(record.episodeNumber),
    });
  }
  if (record.episodeNumber !== undefined) {
    return t("Episode {number}", { number: String(record.episodeNumber) });
  }
  return undefined;
}

function DownloadActivityRow({ record }: { record: DownloadRecord }) {
  const progress = downloadProgress(record);
  const percent = Math.round(progress * 100);
  const indeterminate = downloadIndeterminate(record);
  const knownPercent =
    record.phase === "preparing"
      ? record.preparationProgress !== undefined
      : record.phase === "downloading" || record.phase === "paused" || record.retrying
        ? record.fileSize > 0
        : false;
  const waitMessage = record.phase === "waiting" ? record.errorMessage : undefined;
  const animatedIndeterminate = indeterminate && record.phase !== "paused" && !waitMessage;
  const detail = episodeDetail(record);
  const rawTitle = record.title.trim();
  const title =
    rawTitle && !isSeasonLabel(rawTitle)
      ? rawTitle
      : record.episodeNumber !== undefined
        ? t("Episode {number}", { number: String(record.episodeNumber) })
        : t("Download");
  const status = statusLabel(record);
  const icon = record.retrying ? "refresh" : isPausedDownload(record) ? "pause" : "download";
  const barWidth = animatedIndeterminate ? 30 : knownPercent ? percent : 0;

  return (
    <li className="astrid-activity-row astrid-download-activity-row">
      <Icon
        name={icon}
        size={13}
        className={[
          "astrid-activity-row__icon",
          record.retrying ? "astrid-activity-row__icon--spin" : "",
        ]
          .filter(Boolean)
          .join(" ")}
      />
      <div className="astrid-activity-row__text">
        <span className="astrid-download-activity-row__heading">
          <span className="astrid-activity-row__title">{title}</span>
          {knownPercent ? (
            <span className="astrid-download-activity-row__percent">{percent}%</span>
          ) : null}
        </span>
        <span className="astrid-download-activity-row__meta">
          {detail ? <span className="astrid-activity-row__detail">{detail}</span> : null}
          <span className="astrid-activity-row__state">{status}</span>
        </span>
        {waitMessage ? <span className="astrid-activity-row__state">{waitMessage}</span> : null}
        <div
          className="astrid-download-card__progress astrid-download-card__progress--small astrid-download-activity-row__progress"
          data-indeterminate={animatedIndeterminate || undefined}
          role="progressbar"
          aria-label={t("Download progress for {title}", { title })}
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={knownPercent ? percent : undefined}
          aria-valuetext={
            knownPercent
              ? t("{percent}% · {status}", { percent: String(percent), status })
              : (waitMessage ?? status)
          }
        >
          <span style={{ width: `${barWidth}%` }} />
        </div>
      </div>
    </li>
  );
}

/**
 * The sidebar Downloads activity indicator. It keeps the same subtle ring as
 * the resting indicator, but clicking it opens a compact monitoring popover
 * instead of navigating away. The queue and progress come straight from the
 * native library records passed by the shell; this component owns no download
 * state and only presents the latest snapshot.
 */
export function DownloadActivityButton({
  entries,
  pendingRegistrations = [],
  activityLabel: activityLabelProp,
  onViewDownloads,
}: {
  entries: readonly DownloadRecord[];
  pendingRegistrations?: readonly PendingDownloadRegistration[];
  activityLabel?: string;
  onViewDownloads: () => void;
}) {
  const [open, setOpen] = useState(false);
  const [anchor, setAnchor] = useState<{ top: number; left: number } | null>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const popoverRef = useRef<HTMLDivElement>(null);
  const liveEntries = entries.filter(isLiveTransfer);
  const summary = summarizeDownloadActivity(entries);
  const activeCount = liveEntries.filter(
    (record) => !isQueuedDownload(record) && !isPausedDownload(record),
  ).length;
  const queuedCount = liveEntries.filter(isQueuedDownload).length + pendingRegistrations.length;
  const pausedCount = liveEntries.filter(isPausedDownload).length;
  const activityLabel =
    activityLabelProp ??
    (summary.activeCount + pendingRegistrations.length === 1
      ? t("1 active download")
      : t("{count} active downloads", {
          count: String(summary.activeCount + pendingRegistrations.length),
        }));
  const counts = [
    countLabel(activeCount, "1 active", "{count} active"),
    countLabel(queuedCount, "1 queued", "{count} queued"),
    ...(pausedCount > 0 ? [countLabel(pausedCount, "1 paused", "{count} paused")] : []),
  ].join(" · ");

  const placePopover = useCallback(() => {
    const trigger = triggerRef.current;
    if (!trigger) return;
    const rect = trigger.getBoundingClientRect();
    const maxLeft = Math.max(
      POPOVER_EDGE_INSET_PX,
      window.innerWidth - POPOVER_WIDTH_PX - POPOVER_EDGE_INSET_PX,
    );
    const left = Math.min(Math.max(rect.right + POPOVER_GAP_PX, POPOVER_EDGE_INSET_PX), maxLeft);
    const maxTop = Math.max(
      POPOVER_EDGE_INSET_PX,
      window.innerHeight - POPOVER_ESTIMATED_HEIGHT_PX,
    );
    const top = Math.min(Math.max(rect.bottom + POPOVER_GAP_PX, POPOVER_EDGE_INSET_PX), maxTop);
    setAnchor({ top, left });
  }, []);

  useLayoutEffect(() => {
    if (!open) return;
    placePopover();
    window.addEventListener("resize", placePopover);
    return () => window.removeEventListener("resize", placePopover);
  }, [open, placePopover]);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (popoverRef.current?.contains(target)) return;
      if (triggerRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") setOpen(false);
    };
    document.addEventListener("mousedown", onPointerDown, true);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onPointerDown, true);
      document.removeEventListener("keydown", onKey);
    };
  }, [open]);

  const hasActivity = liveEntries.length > 0 || pendingRegistrations.length > 0;
  if (!hasActivity && !open) return null;

  return (
    <span className="astrid-download-activity">
      <Tooltip label={activityLabel} disabled={open}>
        <button
          ref={triggerRef}
          type="button"
          className="astrid-download-activity__trigger"
          aria-label={t("Show download activity")}
          aria-haspopup="dialog"
          aria-expanded={open}
          data-open={open || undefined}
          onClick={() => setOpen((value) => !value)}
        >
          <CircularProgress
            value={summary.aggregateProgress}
            indeterminate={summary.indeterminate}
            size={14}
            stroke={2}
          />
        </button>
      </Tooltip>

      {open
        ? createPortal(
            <div
              ref={popoverRef}
              className="astrid-activity-popover astrid-download-activity-popover"
              role="dialog"
              aria-label={t("Downloads")}
              style={{
                position: "fixed",
                top: anchor?.top ?? 52,
                left: anchor?.left ?? 12,
                zIndex: 4000,
              }}
            >
              <header className="astrid-activity-popover__header">
                <h2 className="astrid-activity-popover__title">{t("Downloads")}</h2>
                <span className="astrid-download-activity__counts">{counts}</span>
              </header>

              {!hasActivity ? (
                <div className="astrid-activity-popover__quiet">
                  <Icon name="download" size={20} className="astrid-activity-popover__quiet-icon" />
                  <p className="astrid-activity-popover__empty">{t("No active downloads.")}</p>
                  <p className="astrid-activity-popover__hint">
                    {t("Downloads in progress will appear here.")}
                  </p>
                </div>
              ) : (
                <ul className="astrid-activity-list astrid-activity-popover__body">
                  {liveEntries.map((record) => (
                    <DownloadActivityRow key={record.downloadID} record={record} />
                  ))}
                  {pendingRegistrations.map(({ id, title, message }) => (
                    <li className="astrid-activity-row astrid-download-activity-row" key={id}>
                      <Icon name="download" size={13} className="astrid-activity-row__icon" />
                      <div className="astrid-activity-row__text">
                        <span className="astrid-activity-row__title">{title}</span>
                        <span className="astrid-activity-row__state">{message}</span>
                      </div>
                    </li>
                  ))}
                </ul>
              )}

              <footer className="astrid-activity-popover__footer">
                <Button
                  type="button"
                  size="sm"
                  onClick={() => {
                    setOpen(false);
                    onViewDownloads();
                  }}
                >
                  {t("View Downloads")}
                </Button>
              </footer>
            </div>,
            document.body,
          )
        : null}
    </span>
  );
}
