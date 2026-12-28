import type {
  DownloadCreateResult,
  DownloadQuality,
  DownloadQualityOutcomePayload,
  DownloadQualityUnavailableReason,
} from "../../bridge/types";
import { withReason } from "../../components/common/toastMessages";
import type { ToastOptions } from "../../components/common/toasts";
import { formatCount, t } from "../../i18n";

export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return t("0 MB");
  const units = ["B", "KB", "MB", "GB", "TB"];
  let value = bytes;
  let index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index += 1;
  }
  const digits = value >= 10 || index === 0 ? 0 : 1;
  return `${value.toFixed(digits)} ${units[index]}`;
}

/**
 * A friendly name for a quality preset. The server describes presets with a
 * bitrate and a height cap; people think in terms of "Best quality", "Full
 * HD" or "Data saver", never "1 Mbps · up to 480p".
 */
export function qualityLabel({ preset, maxHeight, bitrateKbps }: DownloadQuality): string {
  if (preset === "original") return t("Best quality");
  if (maxHeight != null && maxHeight > 0) {
    if (maxHeight >= 2160) return t("4K Ultra HD");
    if (maxHeight >= 1080) return t("Full HD");
    if (maxHeight >= 720) return t("HD");
    return t("Data saver");
  }
  const presetBitrate = /^(\d+)mbps$/.exec(preset);
  const resolvedBitrate =
    bitrateKbps ?? (presetBitrate ? Number(presetBitrate[1]) * 1000 : undefined);
  if (resolvedBitrate != null && resolvedBitrate > 0) {
    if (resolvedBitrate >= 15000) return t("4K Ultra HD");
    if (resolvedBitrate >= 8000) return t("Full HD");
    if (resolvedBitrate >= 4000) return t("HD");
    return t("Data saver");
  }
  return preset;
}

/**
 * An estimated download size when the server gave a bitrate and the runtime is
 * known. Original files are not estimated: their byte count is only known once
 * Silo prepares the artifact.
 */
export function estimatedDownloadSize(
  quality: DownloadQuality,
  runtimeSeconds?: number,
): number | undefined {
  if (
    quality.preset === "original" ||
    quality.bitrateKbps == null ||
    quality.bitrateKbps <= 0 ||
    !runtimeSeconds ||
    runtimeSeconds <= 0
  ) {
    return undefined;
  }
  return ((quality.bitrateKbps * 1000) / 8) * runtimeSeconds;
}

/** The supporting line under a quality choice in the download dialog. */
export function qualityDetail(
  quality: DownloadQuality,
  all: DownloadQuality[],
  runtimeSeconds?: number,
): string {
  if (quality.preset === "original") return t("Original file · largest download");
  const parts: string[] = [];
  if (quality.maxHeight != null && quality.maxHeight > 0) {
    parts.push(`${quality.maxHeight}p`);
  }
  const estimated = estimatedDownloadSize(quality, runtimeSeconds);
  if (estimated !== undefined) {
    parts.push(t("About {size}", { size: formatBytes(estimated) }));
  }
  const sameHeight = all.filter(
    (other) =>
      other.preset !== "original" &&
      quality.maxHeight != null &&
      other.maxHeight === quality.maxHeight,
  );
  if (sameHeight.length > 1) {
    const position = sameHeight.findIndex((other) => other.preset === quality.preset);
    parts.push(position === 0 ? t("Better picture") : t("Smaller file"));
  }
  if (parts.length === 0) parts.push(t("Smaller download"));
  return parts.join(" · ");
}

/** The toast for a native quality replacement outcome. */
export function qualityOutcomeToast(payload: DownloadQualityOutcomePayload): ToastOptions | null {
  const title = payload.title || t("this download");
  const operation = `quality:${payload.downloadID}`;
  switch (payload.outcome) {
    case "completed": {
      const quality = qualityLabel({
        preset: payload.quality,
        bitrateKbps: payload.qualityBitrateKbps,
        maxHeight: payload.qualityMaxHeight,
      });
      return {
        message: t("The download quality of “{title}” has been changed to {quality}.", {
          title,
          quality,
        }),
        tone: "success",
        operation,
      };
    }
    case "failed":
      return {
        message: withReason(
          t("Could not change the download quality of “{title}”.", { title }),
          payload.errorMessage ?? t("Your original download is still available."),
        ),
        tone: "error",
        operation,
      };
    case "cancelled":
      return {
        message: withReason(
          t("The quality change for “{title}” has been cancelled.", { title }),
          t("Your original download is still available."),
        ),
        tone: "neutral",
        operation,
      };
    default:
      return null;
  }
}

/** The toast once the server has answered a download request. `isBatch` is a
 * show or a season, whose episodes are counted. */
export function downloadRequestedToast(
  title: string,
  result: DownloadCreateResult,
  isBatch: boolean,
): ToastOptions {
  const skipped =
    result.skipped === 0
      ? undefined
      : result.skipped === 1
        ? t("1 episode could not be added.")
        : t("{count} episodes could not be added.", { count: formatCount(result.skipped) });
  if (result.queued) {
    return {
      message: withReason(
        t("“{title}” is waiting for the server. You can manage it in Downloads.", { title }),
        skipped,
      ),
      tone: skipped ? "warning" : "neutral",
    };
  }
  if (result.created === 0) {
    return {
      message: withReason(
        isBatch
          ? t("No episodes of “{title}” were added to your downloads.", { title })
          : t("“{title}” was not added to your downloads.", { title }),
        skipped,
      ),
      tone: "warning",
    };
  }
  const added = !isBatch
    ? t("“{title}” has been added to your downloads.", { title })
    : result.created === 1
      ? t("1 episode of “{title}” has been added to your downloads.", { title })
      : t("{count} episodes of “{title}” have been added to your downloads.", {
          count: formatCount(result.created),
          title,
        });
  return { message: withReason(added, skipped), tone: skipped ? "warning" : "success" };
}

export function monitorModeLabel(mode: string, context: "summary" | "menu" = "summary"): string {
  switch (mode) {
    case "all":
      return context === "menu" ? t("All Episodes") : t("All episodes");
    case "future":
      return context === "menu" ? t("Future Episodes") : t("Future episodes");
    case "latest_season":
      return context === "menu" ? t("Latest Season") : t("Latest season");
    case "specific_seasons":
      return context === "menu" ? t("Seasons Available Now") : t("Selected seasons");
    default:
      return context === "menu" ? t("New Episodes") : t("New episodes");
  }
}

/** Helper text under a disabled quality choice. */
export function qualityUnavailableDetail(
  choice: { reason?: DownloadQualityUnavailableReason },
  limits?: { maxSourceHeight?: number; playbackCeiling?: number },
): string {
  switch (choice.reason) {
    case "playbackCeiling":
      return limits?.playbackCeiling
        ? t("Above this profile's playback quality limit ({height}p).", {
            height: String(limits.playbackCeiling),
          })
        : t("Above this profile's playback quality limit.");
    case "sourceResolution":
      return limits?.maxSourceHeight
        ? t("This title is only available up to {height}p.", {
            height: String(limits.maxSourceHeight),
          })
        : t("This title isn't available at that resolution.");
    case "batchQuality":
      return t("This server only downloads whole seasons at Best quality.");
    default:
      return "";
  }
}

/** What each series monitoring mode does, for the nested menu. */
export function monitorModeDetail(mode: string, seriesTerm = t("series")): string {
  switch (mode) {
    case "all":
      return t("Download every episode of this {library}, including episodes already released.", {
        library: seriesTerm,
      });
    case "future":
      return t("Download new episodes of this {library} as they are added.", {
        library: seriesTerm,
      });
    case "latest_season":
      return t("Keep the latest season of this {library} downloaded.", { library: seriesTerm });
    case "specific_seasons":
      return t(
        "Download every episode in this {library}'s current seasons, but not in later ones.",
        {
          library: seriesTerm,
        },
      );
    default:
      return seriesTerm;
  }
}

/** A transfer rate such as "4.2 MB/s". */
export function formatSpeed(bytesPerSecond?: number): string {
  if (bytesPerSecond === undefined || !Number.isFinite(bytesPerSecond) || bytesPerSecond <= 0) {
    return "";
  }
  return t("{size}/s", { size: formatBytes(bytesPerSecond) });
}

/** A short, honest remaining-time estimate. */
export function formatRemainingTime(seconds?: number): string {
  if (seconds === undefined || !Number.isFinite(seconds) || seconds <= 0) return "";
  if (seconds < 60) return t("Less than a minute left");
  const minutes = Math.ceil(seconds / 60);
  if (minutes < 60) return t("{minutes} min left", { minutes: String(minutes) });
  const hours = Math.floor(minutes / 60);
  const remainder = minutes % 60;
  return remainder > 0
    ? t("{hours}h {minutes}m left", { hours: String(hours), minutes: String(remainder) })
    : t("{hours}h left", { hours: String(hours) });
}
