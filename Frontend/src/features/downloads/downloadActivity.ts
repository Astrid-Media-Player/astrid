import type { DownloadRecord } from "../../bridge/types";

export type DownloadBucket = "active" | "completed";

/** Completed copies stay on this Mac even if the server row becomes orphaned. */
export function isCompletedDownload(record: DownloadRecord): boolean {
  return record.isPlayable;
}

/** Everything not completed yet: queued/preparing/downloading/paused/failed/removing. */
export function isActiveDownload(record: DownloadRecord): boolean {
  return !record.isPlayable;
}

/** A transfer that is actively moving or waiting for a slot (not failed/paused). */
export function isLiveTransfer(record: DownloadRecord): boolean {
  if (record.isPlayable || record.pendingDelete) return false;
  if (record.retrying) return true;
  return (
    record.phase === "waiting" ||
    record.phase === "preparing" ||
    record.phase === "downloading" ||
    record.phase === "paused"
  );
}

/** Fraction complete, 0..1, from the authoritative native record fields. */
export function downloadProgress(record: DownloadRecord): number {
  if (record.isPlayable) return 1;
  if (record.phase === "preparing" && record.preparationProgress !== undefined) {
    return Math.min(1, Math.max(0, record.preparationProgress));
  }
  if (record.fileSize > 0) {
    return Math.min(1, Math.max(0, record.bytesDownloaded / record.fileSize));
  }
  return 0;
}

export function downloadIndeterminate(record: DownloadRecord): boolean {
  if (record.isPlayable) return false;
  if (record.phase === "waiting") return true;
  if (record.phase === "preparing") return record.preparationProgress === undefined;
  if (record.phase === "downloading") return record.fileSize <= 0;
  if (record.retrying) return record.fileSize <= 0;
  return false;
}

export interface DownloadActivitySummary {
  activeCount: number;
  downloadingCount: number;
  queuedCount: number;
  pausedCount: number;
  failedCount: number;
  missingCount: number;
  retryingCount: number;
  completedCount: number;
  totalBytes: number;
  transferredBytes: number;
  aggregateProgress: number;
  indeterminate: boolean;
  dockLikePercent: number;
}

/**
 * Presentation-only aggregate of the native library records: used by the
 * sidebar ring, header copy and group cards. No progress value is invented;
 * everything comes from record bytes, file sizes and preparation fields.
 */
export function summarizeDownloadActivity(
  entries: readonly DownloadRecord[],
): DownloadActivitySummary {
  const active = entries.filter(isLiveTransfer);
  const completed = entries.filter(isCompletedDownload);
  const totalBytes = active.reduce((sum, record) => sum + Math.max(record.fileSize, 0), 0);
  const transferredBytes = active.reduce(
    (sum, record) => sum + Math.max(record.bytesDownloaded, 0),
    0,
  );
  const aggregateProgress =
    totalBytes > 0
      ? Math.min(1, Math.max(0, transferredBytes / totalBytes))
      : active.length > 0 && active.every((record) => record.phase === "preparing")
        ? active.reduce((sum, record) => sum + (record.preparationProgress ?? 0), 0) / active.length
        : 0;
  const indeterminate =
    active.length > 0 && totalBytes === 0 && active.some((record) => downloadIndeterminate(record));
  const downloadedRecords = active.filter((record) => record.phase === "downloading").length;
  const queuedCount = active.filter(
    (record) => record.phase === "waiting" || record.phase === "preparing",
  ).length;
  const pausedCount = active.filter((record) => record.phase === "paused").length;
  const retryingCount = active.filter((record) => record.retrying).length;
  const failedCount = entries.filter(
    (record) => record.phase === "failed" && !record.retrying && !record.pendingDelete,
  ).length;
  const missingCount = entries.filter(
    (record) => record.phase === "missing" && !record.pendingDelete,
  ).length;
  return {
    activeCount: active.length,
    downloadingCount: downloadedRecords,
    queuedCount,
    pausedCount,
    failedCount,
    missingCount,
    retryingCount,
    completedCount: completed.length,
    totalBytes,
    transferredBytes,
    aggregateProgress,
    indeterminate,
    dockLikePercent: Math.round(aggregateProgress * 100),
  };
}
