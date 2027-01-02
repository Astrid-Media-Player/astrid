import type { CatalogCardPayload } from "../../bridge/types";
import { isBridgeError } from "../../bridge/client";
import { t } from "../../i18n";

/** Bridge refusals written for developers. They say nothing to a viewer. */
const INTERNAL_CODES = new Set([
  "invalid_message",
  "invalid_payload",
  "unknown_command",
  "not_implemented",
  "invalid_url",
]);
const INTERNAL_MESSAGES = new Set(["unexpected error", "not on the home screen"]);

/** Starts with a capital and ends with punctuation. */
export function sentence(text: string): string {
  const trimmed = text.trim();
  if (!trimmed) return "";
  const capitalised = trimmed.charAt(0).toUpperCase() + trimmed.slice(1);
  return /[.!?…][”"')\]]*$/.test(capitalised) ? capitalised : `${capitalised}.`;
}

/** What happened, then the reason or detail native reported, if any. */
export function withReason(summary: string, reason?: string): string {
  const detail = sentence(reason ?? "");
  return detail && detail !== summary ? `${summary} ${detail}` : summary;
}

/** The reason a failed command gave, or nothing when it is not for viewers. */
export function reasonFrom(error: unknown): string | undefined {
  if (!isBridgeError(error)) return undefined;
  if (INTERNAL_CODES.has(error.code) || INTERNAL_MESSAGES.has(error.message)) return undefined;
  return error.message;
}

/**
 * The name toasts use for the item a card action changed. An episode card
 * shows its show's name as the headline (and its episode line as the
 * subtitle); the action changed the episode, so the toast names the episode
 * rather than the show. Without a known show the headline is already the
 * episode's title, and the subtitle only its number.
 */
export function cardActionName(card: CatalogCardPayload): string {
  if (card.kind === "episode" && card.seriesTitle) {
    if (card.subtitle) return card.subtitle;
    if (card.title) return card.title;
  }
  return card.headline;
}

export type PersonalList = "favorite" | "watchlist";

export function listChanged(list: PersonalList, title: string, added: boolean): string {
  if (list === "favorite") {
    return added
      ? t("Added “{title}” to your favourites.", { title })
      : t("Removed “{title}” from your favourites.", { title });
  }
  return added
    ? t("Added “{title}” to your watchlist.", { title })
    : t("Removed “{title}” from your watchlist.", { title });
}

export function listUnchanged(
  list: PersonalList,
  title: string,
  adding: boolean,
  reason?: string,
): string {
  const summary =
    list === "favorite"
      ? adding
        ? t("Could not add “{title}” to your favourites.", { title })
        : t("Could not remove “{title}” from your favourites.", { title })
      : adding
        ? t("Could not add “{title}” to your watchlist.", { title })
        : t("Could not remove “{title}” from your watchlist.", { title });
  return withReason(summary, reason);
}
