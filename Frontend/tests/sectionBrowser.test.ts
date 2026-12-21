import { describe, expect, it } from "vitest";
import { Commands } from "../src/bridge/types";
import { formatCount, t } from "../src/i18n";

// The "See all" row list: its count is formatted with the locale's grouping
// and a pluralized noun ("1,240 titles", "1 title"), and scrolling requests
// the next page through its own command rather than re-running the first page.
describe("section browser", () => {
  it("names the section.more command", () => {
    expect(Commands.sectionItems).toBe("section.items");
    expect(Commands.sectionMore).toBe("section.more");
  });

  it("formats the count below the title", () => {
    expect(t("{count} titles", { count: formatCount(1240) })).toBe("1,240 titles");
    expect(t("1 title")).toBe("1 title");
  });

  it("labels an automatic continuation", () => {
    expect(t("Loading more…")).toBe("Loading more…");
  });
});
