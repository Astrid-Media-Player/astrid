import { afterEach, describe, expect, it } from "vitest";
import { formatCount, formatDate, getLocale, registerLocale, setLocale, t } from "../src/i18n";

describe("i18n", () => {
  afterEach(() => setLocale("en"));

  it("interpolates placeholders", () => {
    expect(t("“{title}” has been added to your watchlist.", { title: "Heat" })).toBe(
      "“Heat” has been added to your watchlist.",
    );
    expect(t("S{season} E{episode}", { season: 1, episode: 2 })).toBe("S1 E2");
  });

  it("supports partial source-text catalogs and regional matching", () => {
    registerLocale("da", { Home: "Forside" });
    setLocale("da-DK");
    expect(t("Home")).toBe("Forside");
    expect(t("Watchlist")).toBe("Watchlist");
    expect(getLocale()).toBe("da-DK");
  });

  it("groups count digits for the active locale", () => {
    setLocale("en-US");
    expect(formatCount(1240)).toBe("1,240");
    expect(formatCount(1)).toBe("1");
    expect(formatCount(Number.NaN)).toBe("");
    // A count in a sentence is formatted, not raw digits.
    expect(t("{count} titles", { count: formatCount(1240) })).toBe("1,240 titles");
    expect(t("1 title")).toBe("1 title");
  });

  it("formats YYYY-MM-DD dates in the active locale and rejects non-dates", () => {
    setLocale("en-GB");
    expect(formatDate("2026-03-27")).toBe("27 Mar 2026");
    expect(formatDate("not-a-date")).toBe("");
    expect(formatDate("2026-02-30")).toBe("");
  });
});
