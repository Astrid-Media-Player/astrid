// Episode spoiler protection for the acting profile: an episode counts as
// unwatched while it is neither played nor in progress, and the profile's
// `catalog.hide_unwatched_episode_images` / `_overviews` settings decide what
// is withheld. The server never changes catalog payloads, so every surface
// applies the same rule here.

import type { Appearance } from "./appearance";
import type { CatalogCardPayload, EpisodeSummaryPayload, TitleDetailPayload } from "./bridge/types";

export interface EpisodeWatchState {
  played?: boolean;
  isInProgress?: boolean;
  positionSeconds?: number;
}

/** An episode is unwatched while it is neither played nor in progress.
 * Missing watch state counts as unwatched, so a payload without it never
 * reveals a spoiler. */
export function isEpisodeUnwatched(state?: EpisodeWatchState | null): boolean {
  if (!state) return true;
  if (state.played || state.isInProgress) return false;
  return (state.positionSeconds ?? 0) <= 0;
}

/** Older payloads leave provenance unknown; protect them conservatively.
 * Only `false` (series or season artwork) stays visible. */
export function isEpisodeStill(provenance?: boolean): boolean {
  return provenance !== false;
}

export interface EpisodeSpoilerPrefs {
  hideImages: boolean;
  hideOverviews: boolean;
}

export function episodeSpoilerPrefs(appearance: Appearance): EpisodeSpoilerPrefs {
  return {
    hideImages: appearance["catalog.hide_unwatched_episode_images"] === true,
    hideOverviews: appearance["catalog.hide_unwatched_episode_overviews"] === true,
  };
}

export function cardEpisodeWatchState(
  card: Pick<CatalogCardPayload, "userState" | "isWatched" | "positionSeconds" | "isInProgress">,
): EpisodeWatchState {
  return {
    played: card.userState?.played ?? card.isWatched,
    isInProgress: card.isInProgress,
    positionSeconds: card.positionSeconds,
  };
}

export function episodeSummaryWatchState(episode: EpisodeSummaryPayload): EpisodeWatchState {
  return {
    played: episode.progress?.played ?? episode.isPlayed,
    isInProgress: episode.progress?.isInProgress,
    positionSeconds: episode.progress?.positionSeconds,
  };
}

export function titleDetailWatchState(detail: TitleDetailPayload): EpisodeWatchState {
  return {
    played: detail.viewerState.played || detail.rollup?.played === true,
    isInProgress: detail.rollup?.isInProgress === true,
    positionSeconds: detail.rollup?.positionSeconds,
  };
}

export function hidesEpisodeImage(
  prefs: EpisodeSpoilerPrefs,
  watchState: EpisodeWatchState,
  provenance?: boolean,
): boolean {
  return prefs.hideImages && isEpisodeUnwatched(watchState) && isEpisodeStill(provenance);
}

export function hidesEpisodeOverview(
  prefs: EpisodeSpoilerPrefs,
  watchState: EpisodeWatchState,
): boolean {
  return prefs.hideOverviews && isEpisodeUnwatched(watchState);
}

/** Makes a hidden episode still unrecognisable without changing its box. */
export const SPOILER_IMAGE_CLASS = "astrid-spoiler-image";
