import { describe, expect, it } from "vitest";
import { detailProgress } from "../src/features/detail/TitleDetailScreen";

// The title page's poster bar: an episode (or film) with saved progress shows
// the watched fraction along the bottom of its poster, like Continue Watching.
describe("detailProgress", () => {
  it("shows the watched fraction for an episode part-way through", () => {
    const progress = detailProgress({
      isSeries: false,
      isFullyWatched: false,
      rollup: { played: false, positionSeconds: 600, durationSeconds: 2400 },
    });
    expect(progress).toBeCloseTo(0.25);
  });

  it("shows nothing for a finished or unstarted item", () => {
    expect(
      detailProgress({
        isSeries: false,
        isFullyWatched: true,
        rollup: { played: false, positionSeconds: 600, durationSeconds: 2400 },
      }),
    ).toBeUndefined();
    expect(
      detailProgress({
        isSeries: false,
        isFullyWatched: false,
        rollup: { played: true, positionSeconds: 600, durationSeconds: 2400 },
      }),
    ).toBeUndefined();
    expect(detailProgress({ isSeries: false, isFullyWatched: false })).toBeUndefined();
    expect(
      detailProgress({ isSeries: false, isFullyWatched: false, rollup: { played: false } }),
    ).toBeUndefined();
  });

  it("never bars a series or an out-of-range fraction", () => {
    expect(
      detailProgress({
        isSeries: true,
        isFullyWatched: false,
        rollup: { played: false, positionSeconds: 600, durationSeconds: 2400 },
      }),
    ).toBeUndefined();
    expect(
      detailProgress({
        isSeries: false,
        isFullyWatched: false,
        rollup: { played: false, positionSeconds: 2400, durationSeconds: 2400 },
      }),
    ).toBeUndefined();
  });

  it("falls back to the top-level position pair", () => {
    const progress = detailProgress({
      isSeries: false,
      isFullyWatched: false,
      positionSeconds: 1200,
      durationSeconds: 2400,
    });
    expect(progress).toBeCloseTo(0.5);
  });
});
