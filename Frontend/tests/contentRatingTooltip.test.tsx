import { describe, expect, it } from "vitest";
import type { Appearance } from "../src/appearance";
import type { ContentRatingDetailPayload, ContentRatingGuidancePayload } from "../src/bridge/types";
import { contentRatingAccessibleLabel } from "../src/components/media/ContentRatingBadge";
import { posterBadgeDescription, posterBadges } from "../src/components/media/PosterAppearance";

const mpaPG13: ContentRatingDetailPayload = {
  system: "mpa",
  authority: "Motion Picture Association (MPA)",
  country: "United States",
  medium: "film",
  classification: "PG-13",
  summary: "Parents strongly cautioned. Some material may be inappropriate for children under 13.",
  enforcement: "advisory",
};

const bbfc15: ContentRatingDetailPayload = {
  system: "bbfc",
  authority: "British Board of Film Classification (BBFC)",
  country: "United Kingdom",
  medium: "film",
  classification: "15",
  summary: "Suitable only for audiences aged 15 and over.",
  minimumAge: 15,
  restriction:
    "No one under 15 may see a 15-rated film in a cinema or rent or buy a 15-rated video.",
  enforcement: "legal",
};

const recognisedPG13: ContentRatingGuidancePayload = {
  original: "PG-13",
  status: "recognised",
  rating: mpaPG13,
  possibilities: [],
};

const ambiguousPG: ContentRatingGuidancePayload = {
  original: "PG",
  status: "ambiguous",
  possibilities: [
    {
      ...mpaPG13,
      classification: "PG",
      summary: "Parental guidance suggested. Some material may not suit young children.",
      guidance: "Parental guidance recommended.",
    },
    {
      ...bbfc15,
      classification: "PG",
      summary: "Parental guidance. Mild content, not recommended for people under 15.",
      guidance: "Parental guidance recommended.",
      minimumAge: undefined,
    },
  ],
};

describe("content rating accessible guidance", () => {
  it("includes authority, country, medium, meaning, restriction and enforcement for recognised labels", () => {
    const label = contentRatingAccessibleLabel("15", {
      original: "15",
      status: "recognised",
      rating: bbfc15,
      possibilities: [],
    });
    expect(label).toContain("15 · United Kingdom");
    expect(label).toContain("British Board of Film Classification (BBFC) · Film");
    expect(label).toContain("Suitable only for audiences aged 15 and over.");
    expect(label).toContain("No one under 15 may see a 15-rated film");
    expect(label).toContain("Legal restriction");
  });

  it("includes every possibility's full guidance for ambiguous labels", () => {
    const label = contentRatingAccessibleLabel("PG", ambiguousPG);
    expect(label).toContain("PG. System not specified.");
    expect(label).toContain("British Board of Film Classification (BBFC) · United Kingdom · Film");
    expect(label).toContain("Motion Picture Association (MPA) · United States · Film");
    expect(label).toContain("Parental guidance suggested. Some material may not suit");
    expect(label).toContain("Parental guidance. Mild content");
    expect(label).toContain("Parental guidance recommended.");
    expect(label).toContain("No one under 15 may see a 15-rated film");
    expect(label).toContain("Advisory only");
    expect(label).toContain("Legal restriction");
  });

  it("explains unrecognised and missing guidance without inventing a country", () => {
    const unknown = contentRatingAccessibleLabel("Unrated", {
      original: "Unrated",
      status: "unrecognised",
      possibilities: [],
    });
    expect(unknown).toContain("Unrecognised rating");
    expect(unknown).not.toContain("United States");
    expect(unknown).not.toContain("Motion Picture Association");

    const missing = contentRatingAccessibleLabel("TV-99");
    expect(missing).toContain("TV-99");
    expect(missing).toContain("No guidance available for this rating.");
    expect(missing).not.toContain("United States");
  });

  it("describes the visible content_rating poster overlay and stays silent when hidden", () => {
    const card = {
      overlaySummary: { content_rating: "PG-13" },
      year: 1995,
      contentRatingGuidance: recognisedPG13,
    };
    const shown: Appearance = {
      "ui.card_overlays_enabled": true,
      defaults: {
        order: ["content_rating"],
        items: { content_rating: { enabled: true, position: "top-left" } },
      },
    };
    const describeBadges = (prefs: Appearance) =>
      posterBadgeDescription(posterBadges(card, prefs), card.contentRatingGuidance);
    const description = describeBadges(shown);
    expect(description).toContain("PG-13 · United States");
    expect(description).toContain("Parents strongly cautioned");
    expect(
      posterBadgeDescription(posterBadges(card, shown), card.contentRatingGuidance, true),
    ).toBe(description);
    expect(description).toContain("Advisory only");

    expect(
      describeBadges({
        ...shown,
        "ui.card_overlays_enabled": false,
      }),
    ).toBeUndefined();
    expect(
      describeBadges({
        "ui.card_overlays_enabled": true,
        defaults: {
          order: ["resolution"],
          items: { resolution: { enabled: true, position: "top-left" } },
        },
      }),
    ).toBeUndefined();
  });
});

it("announces visible formats without repeating the card year", () => {
  const groups = posterBadges(
    { year: 1995, overlaySummary: { resolution: "4K", hdr: "HDR10" } },
    {
      enabled: true,
      defaults: {
        order: ["resolution", "hdr", "year"],
        items: {
          resolution: { enabled: true, position: "top-left" },
          hdr: { enabled: true, position: "top-left" },
          year: { enabled: true, position: "top-left" },
        },
      },
    },
  );
  expect(posterBadgeDescription(groups)).toBe("4K, HDR10");
});
