import type {
  DownloadQuality,
  DownloadQualityOutcomePayload,
  DownloadQualityUnavailableReason,
} from "../../bridge/types";
import { t } from "../../i18n";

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

/** Toast copy and tone for a native quality replacement outcome. */
export function qualityOutcomeNotice(
  payload: DownloadQualityOutcomePayload,
): { message: string; tone: "success" | "error" | "neutral" } | null {
  const label = qualityLabel({
    preset: payload.quality,
    bitrateKbps: payload.qualityBitrateKbps,
    maxHeight: payload.qualityMaxHeight,
  });
  if (payload.outcome === "completed") {
    return { message: t("Quality changed to {quality}", { quality: label }), tone: "success" };
  }
  if (payload.outcome === "failed") {
    return {
      message:
        payload.errorMessage ??
        t("Quality change failed. Your original download is still available."),
      tone: "error",
    };
  }
  if (payload.outcome === "cancelled") {
    return {
      message: t("Quality change cancelled. Your original download is still available."),
      tone: "neutral",
    };
  }
  return null;
}

export function monitorModeLabel(mode: string): string {
  switch (mode) {
    case "all":
      return t("All episodes");
    case "future":
      return t("Future episodes");
    case "latest_season":
      return t("Latest season");
    case "specific_seasons":
      return t("Selected seasons");
    default:
      return mode;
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
        ? t("This title only has up to {height}p media — Astrid doesn't upscale downloads.", {
            height: String(limits.maxSourceHeight),
          })
        : t("This title doesn't have that resolution — Astrid doesn't upscale downloads.");
    case "batchQuality":
      return t("Whole-season downloads are limited to Best quality on this server.");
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
      return t("Download episodes from the seasons you choose for this {library}.", {
        library: seriesTerm,
      });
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
