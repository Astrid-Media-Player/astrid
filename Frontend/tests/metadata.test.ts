import { describe, expect, it } from "vitest";
import { Commands } from "../src/bridge/types";
import type { MetadataDraftPayload, MetadataItemPayload } from "../src/bridge/types";
import { changedFieldKeys } from "../src/features/metadata/MetadataEditDialog";
import { joinList, metadataTabs, splitList } from "../src/features/metadata/MetadataFields";

function item(overrides: Partial<MetadataItemPayload> = {}): MetadataItemPayload {
  return {
    id: "movie:heat-1995",
    kind: "movie",
    title: "Heat",
    year: 1995,
    lockedFields: [],
    seriesTitle: "",
    fields: [
      "title",
      "sortTitle",
      "originalTitle",
      "overview",
      "tagline",
      "year",
      "releaseDate",
      "runtime",
      "contentRating",
      "genres",
      "studios",
      "networks",
      "countries",
      "ratingImdb",
      "ratingTmdb",
      "ratingRTCritic",
      "ratingRTAudience",
      "imdbID",
      "tmdbID",
      "tvdbID",
    ],
    fieldLocks: { title: 0, sortTitle: 0, originalTitle: 0, overview: 1, tagline: 1, runtime: 7 },
    ...overrides,
  };
}

function draft(overrides: Partial<MetadataDraftPayload> = {}): MetadataDraftPayload {
  return {
    title: "Heat",
    sortTitle: "Heat",
    originalTitle: "",
    overview: "",
    tagline: "",
    year: "1995",
    releaseDate: "",
    firstAirDate: "",
    lastAirDate: "",
    airDate: "",
    airTime: "",
    airTimezone: "",
    runtime: "",
    contentRating: "R",
    genres: "Crime, Thriller",
    studios: "",
    networks: "",
    countries: "",
    ratingImdb: "",
    ratingTmdb: "",
    ratingRTCritic: "",
    ratingRTAudience: "",
    imdbID: "tt0113277",
    tmdbID: "949",
    tvdbID: "",
    seasonNumber: "",
    episodeNumber: "",
    ...overrides,
  };
}

const fieldKeys = (spec: ReturnType<typeof metadataTabs>[number]) =>
  spec.groups.flatMap((group) => group.fields.map((field) => field.key));

describe("metadata editor layout", () => {
  it("names the metadata bridge commands", () => {
    expect(Commands.metadataLoad).toBe("metadata.load");
    expect(Commands.metadataEdit).toBe("metadata.edit");
    expect(Commands.metadataMatchSearch).toBe("metadata.matchSearch");
    expect(Commands.metadataMatchApply).toBe("metadata.matchApply");
  });

  it("offers details, classification, ids, images and refresh (no match tab)", () => {
    const tabs = metadataTabs(item());
    expect(tabs.map((tab) => tab.id)).toEqual([
      "details",
      "classification",
      "ids",
      "images",
      "refresh",
    ]);
    expect(tabs[3]?.groups).toEqual([]);
  });

  it("a movie hides season, episode and air-date fields", () => {
    const tabs = metadataTabs(item());
    const details = fieldKeys(tabs[0]!);
    expect(details).toContain("title");
    expect(details).toContain("sortTitle");
    expect(details).toContain("contentRating");
    expect(details).not.toContain("seasonNumber");
    expect(details).not.toContain("airDate");
    const classification = fieldKeys(tabs[1]!);
    expect(classification).toEqual(
      expect.arrayContaining([
        "genres",
        "studios",
        "networks",
        "countries",
        "ratingImdb",
        "ratingRTAudience",
      ]),
    );
    expect(fieldKeys(tabs[2]!)).toEqual(["imdbID", "tmdbID", "tvdbID"]);
  });

  it("shows only the fields native lists, and no tab without any", () => {
    const season = item({
      kind: "season",
      fields: ["title", "overview", "airDate", "seasonNumber", "imdbID"],
    });
    const tabs = metadataTabs(season);
    expect(tabs.map((tab) => tab.id)).toEqual(["details", "ids", "images", "refresh"]);
    expect(fieldKeys(tabs[0]!)).toEqual(["title", "overview", "seasonNumber", "airDate"]);
  });

  it("splits and joins list fields trimming blanks", () => {
    expect(splitList(" Crime,  Thriller ,, ")).toEqual(["Crime", "Thriller"]);
    expect(joinList(["Crime", "Thriller"])).toBe("Crime, Thriller");
  });

  it("reports only the fields that differ from the saved draft", () => {
    const saved = draft();
    const edited = draft({ title: "Heat Remastered", year: "" });
    expect([...changedFieldKeys(edited, saved)].sort()).toEqual(["title", "year"]);
    expect(changedFieldKeys(saved, saved).size).toBe(0);
  });
});
