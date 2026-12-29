import type { ReactNode } from "react";
import type { LibraryFiltersState, LoadFailurePayload } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import {
  FilterToolbar,
  SortSelect,
  type FilterField,
} from "../../components/filters/FilterToolbar";
import { t } from "../../i18n";
import {
  LIBRARY_SORT_OPTIONS,
  filterValueLabel,
  libraryFilterLabel,
  librarySortFromID,
  librarySortID,
  withFilterValue,
  type LibraryFilter,
  type LibrarySort,
} from "./filters";

/**
 * A library's filters, order and Shuffle above its title grid. It is pure UI
 * over the route-owned filter and sort state: choosing, removing or clearing
 * emit the next state through the callbacks.
 */
export function LibraryFilterBar({
  filters,
  genres,
  facets,
  audiobooks = false,
  genresLoading = false,
  genresFailure,
  onRetryGenres,
  onShuffle,
  sort,
  onSortChange,
  onChange,
  selectButton,
}: {
  audiobooks?: boolean;
  filters?: LibraryFilter[];
  genres: string[];
  /** The other values this library can be narrowed by. */
  facets?: LibraryFiltersState;
  genresLoading?: boolean;
  genresFailure?: LoadFailurePayload;
  onRetryGenres?: () => void;
  /** Plays the library in random order, when the server can. */
  onShuffle?: () => void;
  sort: LibrarySort;
  onSortChange: (sort: LibrarySort) => void;
  onChange: (filters: LibraryFilter[] | undefined) => void;
  /** Turns on selection of the titles below. */
  selectButton?: ReactNode;
}) {
  const active = filters ?? [];
  const field = (
    kind: LibraryFilter["kind"],
    label: string,
    values: readonly string[] = [],
  ): FilterField => {
    const applied = active.find((filter) => filter.kind === kind);
    // Keep an applied value listed while the server's list loads or lags.
    const listed = new Set(applied ? [...values, applied.value] : values);
    listed.delete("");
    return {
      id: kind,
      label,
      value: applied?.value,
      options: [...listed].map((value) => ({ value, label: filterValueLabel({ kind, value }) })),
      anyLabel: t("Any"),
      chip: applied && libraryFilterLabel(applied),
      onChange: (value) => onChange(withFilterValue(active, kind, value ?? "")),
    };
  };
  const genre: FilterField = {
    ...field("genre", t("Genre"), genres),
    anyLabel: t("All Genres"),
    loading: genresLoading,
    searchPlaceholder: t("Search genres…"),
    searchLabel: t("Search genres"),
    clearSearchLabel: t("Clear genre search"),
    emptyLabel: t("No genres match"),
  };
  // Each is worth showing only when there is a choice to make.
  const more = [
    // Silo lists no years to choose from, so this shows only the year that a
    // title's link applied.
    field("year", t("Year")),
    field("content_rating", t("Rating"), facets?.contentRatings),
    field("author", t("Author")),
    field("narrator", t("Narrator")),
    field("series", t("Series")),
    field("resolution", t("Resolution"), facets?.resolutions),
    field("audio_language", t("Audio"), facets?.audioLanguages),
    field("subtitle_language", t("Subtitles"), facets?.subtitleLanguages),
  ].filter(
    (item) =>
      item.value ||
      (item.options.length > 1 &&
        (!audiobooks || !["resolution", "subtitle_language"].includes(item.id))),
  );

  return (
    <>
      <FilterToolbar
        label={t("Library filters")}
        filters={[genre]}
        moreFilters={more}
        onClear={() => onChange(undefined)}
        onResetMore={() => onChange(active.filter((filter) => filter.kind === "genre"))}
      >
        <SortSelect
          value={librarySortID(sort)}
          onChange={(event) => onSortChange(librarySortFromID(event.target.value))}
        >
          {LIBRARY_SORT_OPTIONS.filter(({ sort }) =>
            audiobooks
              ? !["resolution", "bitrate", "rating_imdb"].includes(sort.field)
              : !["author", "narrator", "series"].includes(sort.field),
          ).map((option) => (
            <option key={option.id} value={option.id}>
              {t(option.label)}
            </option>
          ))}
        </SortSelect>
        {onShuffle ? (
          <Button type="button" size="sm" icon="shuffle" onClick={onShuffle}>
            {t("Shuffle")}
          </Button>
        ) : null}
        {selectButton}
      </FilterToolbar>
      {genresFailure ? (
        <div className="astrid-library__filter-error" role="status">
          <span>{genresFailure.title}</span>
          {onRetryGenres && genresFailure.canRetry ? (
            <button type="button" className="astrid-library__filter-retry" onClick={onRetryGenres}>
              {t("Try again")}
            </button>
          ) : null}
        </div>
      ) : null}
    </>
  );
}
