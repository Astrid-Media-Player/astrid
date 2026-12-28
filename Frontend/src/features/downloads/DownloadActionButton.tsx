import type { DownloadRecord } from "../../bridge/types";
import { CircularProgress } from "../../components/common/CircularProgress";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { t } from "../../i18n";
import {
  downloadIndeterminate,
  downloadProgress,
  isCompletedDownload,
  summarizeDownloadActivity,
} from "./downloadActivity";

export type DownloadControlState =
  | "available"
  | "queued"
  | "preparing"
  | "downloading"
  | "paused"
  | "retrying"
  | "failed"
  | "downloaded"
  | "removing";

export interface DownloadControlModel {
  state: DownloadControlState;
  progress: number;
  indeterminate: boolean;
  /** Short accessible name for the button. */
  label: string;
  /** Tooltip copy, which may add where the download can be managed. */
  tooltip: string;
}

export function availableDownloadControl(tooltip = t("Download…")): DownloadControlModel {
  return {
    state: "available",
    progress: 0,
    indeterminate: false,
    label: t("Download…"),
    tooltip,
  };
}

export function downloadControlForRecord(record: DownloadRecord): DownloadControlModel {
  const progress = downloadProgress(record);
  const indeterminate = downloadIndeterminate(record);
  if (isCompletedDownload(record)) {
    return {
      state: "downloaded",
      progress: 1,
      indeterminate: false,
      label: t("Downloaded"),
      tooltip: t("Downloaded"),
    };
  }
  if (record.pendingDelete || record.phase === "revoked") {
    return {
      state: "removing",
      progress,
      indeterminate: false,
      label: t("Removing download…"),
      tooltip: t("Removing download…"),
    };
  }
  if (record.phase === "missing") {
    return {
      state: "available",
      progress: 0,
      indeterminate: false,
      label: t("Download again"),
      tooltip: t("Download again"),
    };
  }
  if (record.retrying) {
    return {
      state: "retrying",
      progress,
      indeterminate,
      label: t("Interrupted. Retrying…"),
      tooltip: t("Interrupted. Retrying…"),
    };
  }
  switch (record.phase) {
    case "downloading": {
      const percent = Math.round(progress * 100);
      const label =
        record.fileSize > 0
          ? t("Downloading… {percent}%", { percent: String(percent) })
          : t("Downloading…");
      return { state: "downloading", progress, indeterminate, label, tooltip: label };
    }
    case "preparing": {
      const label = t("Preparing…");
      return { state: "preparing", progress, indeterminate, label, tooltip: label };
    }
    case "waiting": {
      if (record.errorMessage) {
        return {
          state: "queued",
          progress,
          indeterminate: false,
          label: record.errorMessage,
          tooltip: record.errorMessage,
        };
      }
      const label =
        record.queuePosition === 1
          ? t("Queued · Next")
          : record.queuePosition !== undefined && record.queuePosition > 1
            ? t("Queued · position {position}", { position: String(record.queuePosition) })
            : t("Waiting to download…");
      return { state: "queued", progress: 0, indeterminate: true, label, tooltip: label };
    }
    case "paused":
      return {
        state: "paused",
        progress,
        indeterminate: false,
        label: t("Download paused"),
        tooltip: t("Download paused. Open Downloads to resume it"),
      };
    case "failed": {
      const label = t("Download failed. Open Downloads to try again");
      return { state: "failed", progress, indeterminate: false, label, tooltip: label };
    }
    default:
      return {
        state: "failed",
        progress,
        indeterminate: false,
        label: t("Download unavailable"),
        tooltip: t("Download unavailable"),
      };
  }
}

/**
 * Aggregate state for a season or series control with several episode rows.
 * Completed rows are left out of the active fraction; when all known rows are
 * ready the control settles on the downloaded check.
 */
export function combinedDownloadControl(
  records: readonly DownloadRecord[],
  canDownload: boolean,
  allDownloaded = false,
): DownloadControlModel | null {
  if (records.length === 0) {
    return canDownload ? availableDownloadControl() : null;
  }
  const completed = records.filter(isCompletedDownload);
  if (allDownloaded || (records.length > 0 && completed.length === records.length)) {
    return {
      state: "downloaded",
      progress: 1,
      indeterminate: false,
      label: t("Downloaded"),
      tooltip: t("Downloaded"),
    };
  }
  const pending = records.filter((record) => !record.isPlayable);
  if (pending.length === 0) {
    return canDownload
      ? availableDownloadControl(t("Download remaining episodes…"))
      : {
          state: "downloaded",
          progress: 1,
          indeterminate: false,
          label: t("Downloaded"),
          tooltip: t("Downloaded"),
        };
  }
  const summary = summarizeDownloadActivity(pending);
  const active = pending.filter(
    (record) =>
      record.retrying ||
      record.phase === "waiting" ||
      record.phase === "preparing" ||
      record.phase === "downloading" ||
      record.phase === "paused" ||
      record.phase === "failed",
  );
  if (active.length === 0) {
    return availableDownloadControl(t("Download remaining episodes…"));
  }
  const failed = active.filter((record) => record.phase === "failed" && !record.retrying);
  const retrying = active.filter((record) => record.retrying);
  const downloading = active.filter((record) => record.phase === "downloading");
  const preparing = active.filter((record) => record.phase === "preparing");
  const paused = active.filter((record) => record.phase === "paused");
  const waiting = active.find((record) => record.phase === "waiting" && record.errorMessage);
  const progress = summary.aggregateProgress;
  if (
    failed.length > 0 &&
    downloading.length === 0 &&
    preparing.length === 0 &&
    retrying.length === 0 &&
    !waiting
  ) {
    return {
      state: "failed",
      progress,
      indeterminate: false,
      label: t("Download failed. Open Downloads to try again"),
      tooltip: t("Download failed. Open Downloads to try again"),
    };
  }
  if (downloading.length > 0) {
    const label = t("Downloading… {percent}%", {
      percent: String(Math.round(progress * 100)),
    });
    return {
      state: "downloading",
      progress,
      indeterminate: summary.indeterminate,
      label,
      tooltip: label,
    };
  }
  if (preparing.length > 0) {
    return {
      state: "preparing",
      progress,
      indeterminate: summary.indeterminate,
      label: t("Preparing…"),
      tooltip: t("Preparing…"),
    };
  }
  if (retrying.length > 0) {
    return {
      state: "retrying",
      progress,
      indeterminate: summary.indeterminate,
      label: t("Interrupted. Retrying…"),
      tooltip: t("Interrupted. Retrying…"),
    };
  }
  if (waiting) return downloadControlForRecord(waiting);
  if (paused.length > 0) {
    return {
      state: "paused",
      progress,
      indeterminate: false,
      label: t("Download paused"),
      tooltip: t("Download paused. Open Downloads to resume it"),
    };
  }
  return {
    state: "queued",
    progress: 0,
    indeterminate: true,
    label: t("Waiting to download…"),
    tooltip: t("Waiting to download…"),
  };
}

/**
 * The shared download control used on movie/series pages, season cards and
 * episode rows. It reflects the native record state and opens the download
 * chooser only when the parent asked for it.
 */
export function DownloadActionButton({
  record,
  control,
  canDownload = false,
  onDownload,
  onManage,
  size = "lg",
  className,
  ariaLabel,
}: {
  record?: DownloadRecord | null;
  control?: DownloadControlModel | null;
  canDownload?: boolean;
  onDownload: () => void;
  /** Opens Downloads while there is a download there to manage. */
  onManage?: () => void;
  size?: "sm" | "md" | "lg";
  className?: string;
  ariaLabel?: string;
}) {
  const resolved =
    control ??
    (record ? downloadControlForRecord(record) : canDownload ? availableDownloadControl() : null);
  if (!resolved) return null;
  const iconSize = size === "sm" ? 16 : size === "lg" ? 20 : 18;
  const downloaded = resolved.state === "downloaded";
  const available = resolved.state === "available" && canDownload;
  const manage = available || downloaded || resolved.state === "removing" ? undefined : onManage;
  const percent = Math.round(resolved.progress * 100);
  return (
    <Tooltip label={resolved.tooltip}>
      <button
        type="button"
        className={["astrid-button", "astrid-download-action", className].filter(Boolean).join(" ")}
        data-icon-only="true"
        data-size={size}
        data-download-state={resolved.state}
        disabled={!available && !downloaded && !manage}
        aria-disabled={(!available && !manage) || undefined}
        aria-label={ariaLabel ?? resolved.label}
        aria-haspopup={available ? "dialog" : undefined}
        aria-busy={
          resolved.state === "downloading" ||
          resolved.state === "preparing" ||
          resolved.state === "queued" ||
          resolved.state === "retrying"
            ? true
            : undefined
        }
        aria-valuetext={
          resolved.state === "downloading" && !resolved.indeterminate ? `${percent}%` : undefined
        }
        onClick={() => {
          if (available) onDownload();
          else manage?.();
        }}
      >
        {resolved.state === "available" ? (
          <Icon name="download" size={iconSize} />
        ) : resolved.state === "downloaded" ? (
          <Icon name="checkCircle" size={iconSize} weight="fill" />
        ) : resolved.state === "failed" ? (
          <Icon name="warning" size={iconSize} />
        ) : resolved.state === "removing" ? (
          <Icon name="trash" size={iconSize} />
        ) : (
          <span className="astrid-download-action__progress">
            <CircularProgress
              value={resolved.progress}
              indeterminate={resolved.indeterminate}
              size={iconSize}
              stroke={size === "sm" ? 2.2 : 2.4}
            />
            {resolved.state === "paused" ? (
              <Icon name="pause" size={size === "sm" ? 9 : 11} weight="fill" />
            ) : resolved.state === "retrying" ? (
              <Icon name="refresh" size={size === "sm" ? 9 : 11} />
            ) : null}
          </span>
        )}
      </button>
    </Tooltip>
  );
}
