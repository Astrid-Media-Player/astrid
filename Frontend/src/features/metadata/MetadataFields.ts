// Field layout for the metadata editor dialog: which fields each tab shows,
// and how the draft maps onto them. Pure data + helpers, so the tab layout is
// testable without rendering.
import type { MetadataDraftPayload, MetadataItemPayload } from "../../bridge/types";

export type MetadataFieldKey = keyof MetadataDraftPayload;

export type MetadataTabID = "details" | "classification" | "ids" | "images";

export interface MetadataFieldSpec {
  key: MetadataFieldKey;
  label: string;
  placeholder?: string;
  multiline?: boolean;
  rows?: number;
  numeric?: boolean;
  /** Comma-separated list: shown as the joined values. */
  list?: boolean;
  /** Rendered as a numeric input with decimals. */
  decimal?: boolean;
}

export interface MetadataTabSpec {
  id: MetadataTabID;
  label: string;
  description: string;
  icon: "info" | "list" | "shield" | "image" | "refresh";
  /** Field groups for the form tabs; empty for the images tab. */
  groups: { title: string; fields: MetadataFieldSpec[] }[];
}

/** Every field the editor can write, with its English label. */
const DETAILS: MetadataFieldSpec[] = [
  { key: "title", label: "Title" },
  { key: "sortTitle", label: "Sort title" },
  { key: "originalTitle", label: "Original title" },
  { key: "tagline", label: "Tagline" },
  { key: "overview", label: "Overview", multiline: true, rows: 4 },
  { key: "year", label: "Year", numeric: true },
  { key: "releaseDate", label: "Release date", placeholder: "YYYY-MM-DD" },
  { key: "runtime", label: "Runtime (minutes)", numeric: true },
  { key: "contentRating", label: "Content rating" },
  { key: "status", label: "Match status" },
  { key: "seasonNumber", label: "Season number", numeric: true },
  { key: "episodeNumber", label: "Episode number", numeric: true },
  { key: "firstAirDate", label: "First air date", placeholder: "YYYY-MM-DD" },
  { key: "lastAirDate", label: "Last air date", placeholder: "YYYY-MM-DD" },
  { key: "airDate", label: "Air date", placeholder: "YYYY-MM-DD" },
  { key: "airTime", label: "Air time", placeholder: "HH:MM" },
  { key: "airTimezone", label: "Air time zone", placeholder: "e.g. America/New_York" },
];

const CLASSIFICATION: MetadataFieldSpec[] = [
  { key: "genres", label: "Genres (comma separated)", list: true, multiline: true, rows: 2 },
  { key: "studios", label: "Studios (comma separated)", list: true, multiline: true, rows: 2 },
  { key: "networks", label: "Networks (comma separated)", list: true, multiline: true, rows: 2 },
  { key: "countries", label: "Countries (comma separated)", list: true, multiline: true, rows: 2 },
  { key: "ratingImdb", label: "IMDb rating", decimal: true, placeholder: "0–10" },
  { key: "ratingTmdb", label: "TMDB rating", decimal: true, placeholder: "0–10" },
  {
    key: "ratingRTCritic",
    label: "Rotten Tomatoes critic score",
    numeric: true,
    placeholder: "0–100",
  },
  {
    key: "ratingRTAudience",
    label: "Rotten Tomatoes audience score",
    numeric: true,
    placeholder: "0–100",
  },
];

const IDS: MetadataFieldSpec[] = [
  { key: "imdbID", label: "IMDb ID", placeholder: "tt0000000" },
  { key: "tmdbID", label: "TMDB ID", placeholder: "e.g. 949" },
  { key: "tvdbID", label: "TheTVDB ID", placeholder: "e.g. 12345" },
];

/** Whether a field applies to the item's kind (season/episode restrictions). */
function applies(field: MetadataFieldSpec, item: MetadataItemPayload): boolean {
  switch (field.key) {
    case "sortTitle":
      return item.supportsSortTitle;
    case "contentRating":
      return item.supportsContentRating;
    case "seasonNumber":
    case "episodeNumber":
      return item.supportsNumbering;
    case "firstAirDate":
    case "lastAirDate":
    case "airDate":
    case "airTime":
    case "airTimezone":
      return item.supportsAirDates;
    default:
      return true;
  }
}

/** The dialog's tabs for this item, with only the fields it supports. */
export function metadataTabs(item: MetadataItemPayload): MetadataTabSpec[] {
  const keep = (fields: MetadataFieldSpec[]) => fields.filter((field) => applies(field, item));
  const details = keep(DETAILS);
  const releaseFields: MetadataFieldKey[] = [
    "year",
    "releaseDate",
    "runtime",
    "seasonNumber",
    "episodeNumber",
    "firstAirDate",
    "lastAirDate",
    "airDate",
    "airTime",
    "airTimezone",
  ];
  const detailGroups: MetadataTabSpec["groups"] = [
    {
      title: "Identity",
      fields: details.filter((f) =>
        ["title", "sortTitle", "originalTitle", "tagline"].includes(f.key),
      ),
    },
    { title: "Description", fields: details.filter((f) => f.key === "overview") },
    { title: "Release & air dates", fields: details.filter((f) => releaseFields.includes(f.key)) },
    {
      title: "Rating & match",
      fields: details.filter((f) => f.key === "contentRating" || f.key === "status"),
    },
  ].filter((group) => group.fields.length > 0);
  const classification = keep(CLASSIFICATION);
  const texts = classification.filter((f) => f.list);
  const ratings = classification.filter((f) => !f.list);
  const classificationGroups: MetadataTabSpec["groups"] = [
    { title: "Tags & credits", fields: texts },
    { title: "Scores", fields: ratings },
  ].filter((group) => group.fields.length > 0);
  const ids = keep(IDS);
  return [
    {
      id: "details",
      label: "Details",
      description: "These details are shown on the title page inside your library.",
      icon: "info",
      groups: detailGroups,
    },
    {
      id: "classification",
      label: "Classification",
      description:
        "Genres, credits and scores are used to organise titles in your library and help filter them.",
      icon: "list",
      groups: classificationGroups,
    },
    {
      id: "ids",
      label: "IDs",
      description: "The IDs of this title from providers databases such as IMDB, TMDB and TheTVDB.",
      icon: "shield",
      groups: [{ title: "Provider IDs", fields: ids }],
    },
    {
      id: "images",
      label: "Images",
      description: "Choose the poster, backdrop and logo shown in your library.",
      icon: "image",
      groups: [],
    },
  ];
}

/** Splits a comma-separated draft value into trimmed, non-empty entries. */
export function splitList(value: string): string[] {
  return value
    .split(",")
    .map((entry) => entry.trim())
    .filter((entry) => entry.length > 0);
}

/** Re-joins list entries into the draft's comma-separated form. */
export function joinList(values: string[]): string {
  return values.join(", ");
}
