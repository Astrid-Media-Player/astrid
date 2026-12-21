import { describe, expect, it } from "vitest";
import { rowScrollEdges } from "../src/components/media/PosterCard";

function track(geometry: { scrollWidth: number; clientWidth: number; scrollLeft: number }): HTMLDivElement {
  return geometry as unknown as HTMLDivElement;
}

// The row's arrows follow the scroll geometry, mirroring the native
// HorizontalStrip rules: an arrow is shown only while it would move the row.
describe("rowScrollEdges", () => {
  it("shows neither arrow for a row that fits", () => {
    expect(rowScrollEdges(track({ scrollWidth: 400, clientWidth: 500, scrollLeft: 0 }))).toEqual({
      left: false,
      right: false,
    });
  });

  it("shows only the right arrow at the start of a long row", () => {
    expect(rowScrollEdges(track({ scrollWidth: 2000, clientWidth: 500, scrollLeft: 0 }))).toEqual({
      left: false,
      right: true,
    });
  });

  it("shows only the left arrow at the end", () => {
    expect(rowScrollEdges(track({ scrollWidth: 2000, clientWidth: 500, scrollLeft: 1500 }))).toEqual({
      left: true,
      right: false,
    });
  });

  it("shows both arrows mid-row", () => {
    expect(rowScrollEdges(track({ scrollWidth: 2000, clientWidth: 500, scrollLeft: 600 }))).toEqual({
      left: true,
      right: true,
    });
  });

  it("treats a sub-pixel sliver at the end as no more content", () => {
    expect(rowScrollEdges(track({ scrollWidth: 2000, clientWidth: 500, scrollLeft: 1499.5 }))).toEqual({
      left: true,
      right: false,
    });
    expect(rowScrollEdges(track({ scrollWidth: 2000, clientWidth: 500, scrollLeft: 1498 }))).toEqual({
      left: true,
      right: true,
    });
  });

  it("uses the absolute offset in right-to-left rows", () => {
    expect(rowScrollEdges(track({ scrollWidth: 2000, clientWidth: 500, scrollLeft: -1500 }))).toEqual({
      left: true,
      right: false,
    });
  });
});
