import { describe, expect, it } from "vitest";
import { seriesWatchedMessage } from "../src/features/detail/TitleDetailScreen";

describe("seriesWatchedMessage", () => {
  it("uses the show total even when only some seasons are available", () => {
    expect(seriesWatchedMessage(true, 176, [{ episodeCount: 8 }])).toBe(
      "This will mark all 176 episodes as watched.",
    );
  });

  it("adds season counts when the show total is missing", () => {
    expect(seriesWatchedMessage(false, undefined, [{ episodeCount: 6 }, { episodeCount: 8 }])).toBe(
      "This will mark all 14 episodes as unwatched.",
    );
  });

  it("handles a single episode and missing counts", () => {
    expect(seriesWatchedMessage(true, 1, [])).toBe("This will mark 1 episode as watched.");
    expect(seriesWatchedMessage(false, undefined, [])).toBe(
      "This will mark all episodes as unwatched.",
    );
  });
});
