import { t } from "../../i18n";
import type { PreferenceItemPayload } from "../../bridge/types";

/** The localized label for a preference item. */
export function preferenceTitle(item: Pick<PreferenceItemPayload, "key" | "title">): string {
  if (item.key === "astrid.smoothScrolling") return t("Smooth scrolling");
  if (item.key === "astrid.posterGlow") return t("Poster glow");
  if (item.key === "astrid.seasonalDecorations") return t("Seasonal decorations");
  if (item.key === "astrid.defaultLibraryTab") return t("Default library tab");
  return t(item.title);
}

/** The localized description for a preference item. */
export function preferenceDetail(item: Pick<PreferenceItemPayload, "key" | "detail">): string {
  if (item.key === "astrid.smoothScrolling")
    return t("Ease vertical scrolling on this Mac. Has no effect while Reduce Motion is on.");
  if (item.key === "astrid.posterGlow")
    return t("Match the background glow to the poster artwork.");
  if (item.key === "astrid.seasonalDecorations")
    return t("Snow at Christmas, sparkles at New Year and bats at Halloween.");
  if (item.key === "astrid.defaultLibraryTab")
    return t("Choose which tab opens when entering a library.");
  return item.detail ? t(item.detail) : item.detail;
}

/** The localized label for the unset choice ("Match device", "Original
 * language", …), when the item has one. */
export function preferenceUnsetLabel(
  item: Pick<PreferenceItemPayload, "key" | "unsetLabel">,
  fallback: string,
): string {
  const label = item.unsetLabel;
  if (!label) return fallback;
  if (label === "Match device") return t("Match Device");
  if (label === "Original language") return t("Original Language");
  if (label === "Library default") return t("Library Default");
  if (label === "Server default") return t("Server Default");
  return t(label);
}

/** The localized label for one option of an enum or language-tag item. */
export function preferenceOptionLabel(
  _item: Pick<PreferenceItemPayload, "key">,
  option: { value: string; label?: string },
  fallback: string,
): string {
  return t(option.label || fallback);
}

// Keep unknown preferences visible. Only opt in controls for fine-tuning
// network behaviour, timing and device-specific playback.
const advancedKeys = new Set([
  "playback.buffering_quality_mode",
  "playback.cellular_max_bitrate_kbps",
  "playback.cellular_preferred_quality",
  "playback.connection_path",
  "playback.max_bitrate_kbps",
  "playback.next_up_prompt_seconds",
  "player.audio_sync_ms",
  "player.dv_profile7_hdr10_fallback",
  "player.match_frame_rate",
  "player.seek_cache_enabled",
]);

export function isAdvancedPreference(item: Pick<PreferenceItemPayload, "key">): boolean {
  return advancedKeys.has(item.key);
}
