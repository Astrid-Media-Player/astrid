import { afterEach, describe, expect, it } from "vitest";
import { formatDate, formatInstant } from "../src/i18n";
import { posterBadges } from "../src/components/media/PosterAppearance";

const card = { overlaySummary: { resolution: "4K", hdr: "HDR", audio: "AAC" } };

describe("profile appearance", () => {
  afterEach(() => {
    delete document.documentElement.dataset.dateFormat;
    delete document.documentElement.dataset.timeFormat;
  });

  it("applies the same date choice to calendar dates and local instants", () => {
    document.documentElement.dataset.dateFormat = "DD/MM/YYYY";
    document.documentElement.dataset.timeFormat = "24h";
    expect(formatDate("2026-02-03")).toBe("03/02/2026");
    expect(formatInstant("2026-02-03T15:09:00")).toBe("03/02/2026 15:09");
    expect(formatDate("2026-02-30")).toBe("");
  });

  it("respects explicit badge visibility over inherited defaults", () => {
    expect(posterBadges(card, { enabled: true, "ui.card_overlays_enabled": false })).toEqual([]);
    expect(posterBadges(card, { enabled: false, "ui.card_overlays_enabled": true })[0]?.badges[0]?.label).toBe("4K");
  });

  it("reserves the status corner and suppresses duplicate technical badges", () => {
    const entry = { enabled: true, position: "top-right" };
    const groups = posterBadges(card, { enabled: true, defaults: {
      items: { resolution: entry, hdr: entry, audio: entry, resolution_hdr_audio: entry },
    } });
    expect(groups).toHaveLength(1);
    expect(groups[0]?.position).toBe("right-edge");
    expect(groups[0]?.badges.map(badge => badge.label)).toEqual(["4K · HDR · AAC"]);
  });
});
