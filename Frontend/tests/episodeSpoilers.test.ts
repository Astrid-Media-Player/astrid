import { describe, expect, it } from "vitest";
import {
  cardEpisodeWatchState,
  hidesEpisodeImage,
  hidesEpisodeOverview,
  isEpisodeStill,
  isEpisodeUnwatched,
} from "../src/episodeSpoilers";

describe("episode spoilers", () => {
  it("treats an episode as unwatched until played or started", () => {
    expect(isEpisodeUnwatched(undefined)).toBe(true);
    expect(isEpisodeUnwatched({})).toBe(true);
    expect(isEpisodeUnwatched({ played: false, positionSeconds: 0 })).toBe(true);
    expect(isEpisodeUnwatched({ played: true })).toBe(false);
    expect(isEpisodeUnwatched({ isInProgress: true })).toBe(false);
    expect(isEpisodeUnwatched({ positionSeconds: 30 })).toBe(false);
  });

  it("protects unknown provenance and leaves series artwork visible", () => {
    expect(isEpisodeStill(undefined)).toBe(true);
    expect(isEpisodeStill(true)).toBe(true);
    expect(isEpisodeStill(false)).toBe(false);
  });

  it("hides a still only for an unwatched episode's still", () => {
    const prefs = { hideImages: true, hideOverviews: true };
    expect(hidesEpisodeImage(prefs, cardEpisodeWatchState({ isWatched: false }), true)).toBe(true);
    expect(hidesEpisodeImage(prefs, cardEpisodeWatchState({ isWatched: false }), false)).toBe(
      false,
    );
    expect(hidesEpisodeImage(prefs, cardEpisodeWatchState({ isWatched: true }), true)).toBe(false);
    expect(
      hidesEpisodeImage(
        prefs,
        cardEpisodeWatchState({ isWatched: false, positionSeconds: 60 }),
        true,
      ),
    ).toBe(false);
    expect(hidesEpisodeOverview(prefs, cardEpisodeWatchState({ isWatched: false }))).toBe(true);
    expect(hidesEpisodeOverview(prefs, cardEpisodeWatchState({ isWatched: true }))).toBe(false);
    expect(
      hidesEpisodeOverview({ hideImages: true, hideOverviews: false }, { played: false }),
    ).toBe(false);
  });
});
