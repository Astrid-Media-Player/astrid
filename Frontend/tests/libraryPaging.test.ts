import { pageAdvanced } from "../src/components/common/PageContinuation";
import { describe, expect, it } from "vitest";
import type { CatalogGridState } from "../src/bridge/types";
import { canContinueLibrary, libraryCountLabel } from "../src/features/home/libraryPaging";

function grid(shown: number, overrides: Partial<CatalogGridState> = {}): CatalogGridState {
  return {
    schema: "catalog.grid.v1",
    loading: "loaded",
    items: Array(shown),
    total: 3,
    totalExact: true,
    hasMore: true,
    isLoadingMore: false,
    ...overrides,
  };
}

describe("library paging", () => {
  it("shows the full count before all titles arrive and stops at an exact total", () => {
    expect(libraryCountLabel(grid(2))).toBe("3 titles");
    expect(canContinueLibrary(grid(2))).toBe(true);
    expect(canContinueLibrary(grid(3))).toBe(false);
    expect(canContinueLibrary(grid(2, { isLoadingMore: true }))).toBe(false);
  });

  it("treats estimates as unknown until the final page", () => {
    const partial = grid(3, { totalExact: false });
    expect(libraryCountLabel(partial)).toBe("3+ titles");
    expect(canContinueLibrary(partial)).toBe(true);
    const final = grid(4, { totalExact: false, hasMore: false });
    expect(libraryCountLabel(final)).toBe("4 titles");
    expect(canContinueLibrary(final)).toBe(false);
  });

  it("distinguishes loading, empty and single-title libraries", () => {
    expect(libraryCountLabel(grid(0, { loading: "loading" }))).toBeUndefined();
    expect(libraryCountLabel(grid(0, { total: 0, hasMore: false }))).toBe("0 titles");
    expect(libraryCountLabel(grid(1, { total: 1, hasMore: false }))).toBe("1 title");
  });

  it("pauses on a failed or unchanged continuation", () => {
    expect(pageAdvanced(2, undefined)).toBe(false);
    expect(pageAdvanced(2, grid(2))).toBe(false);
    expect(pageAdvanced(2, grid(3))).toBe(true);
  });
});
