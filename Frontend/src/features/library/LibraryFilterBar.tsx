import type { LibraryFiltersState, LoadFailurePayload } from "../../bridge/types";
import { Tooltip } from "../../components/common/Tooltip";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { Select } from "../../components/forms/Input";
import {
  SearchableSelect,
  type SearchableSelectOption,
} from "../../components/forms/SearchableSelect";
import { t } from "../../i18n";
import {
  LIBRARY_SORT_OPTIONS,
  libraryFilterID,
  libraryFilterLabel,
  librarySortFromID,
  librarySortID,
  removeLibraryFilter,
  filterValueLabel,
  withFilterValue,
  type LibraryFilter,
  type LibrarySort,
} from "./filters";

/**
 * The compact controls above a library's title grid: the genre picker, the
 * sort picker and the currently applied criteria as removable chips. It is
 * pure UI over the route-owned filter and sort state; choosing, removing or
 * clearing emit the next state through the callbacks.
 */
export function LibraryFilterBar({
  filters,
  genres,
  facets,
  genresLoading = false,
  genresFailure,
  onRetryGenres,
  onShuffle,
  sort,
  onSortChange,
  onChange,
}: {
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
}) {
  const active = filters ?? [];
  const selectedGenre = active.find((filter) => filter.kind === "genre")?.value ?? "";
  const options: SearchableSelectOption[] = [{ value: "", label: t("All genres") }];
  const seen = new Set<string>([""]);
  for (const genre of genres) {
    if (!genre || seen.has(genre)) continue;
    seen.add(genre);
    options.push({ value: genre, label: genre });
  }
  // Keep the applied genre listed even while the option list is loading, or
  // when the server's list lags behind the title it came from.
  if (selectedGenre && !seen.has(selectedGenre)) {
    options.push({ value: selectedGenre, label: selectedGenre });
  }

  return (
    <div className="astrid-library__filter-bar" role="group" aria-label={t("Library filters")}>
      <div className="astrid-library__filter-picker">
        <span className="astrid-library__filter-label" aria-hidden="true">
          {t("Genre")}
        </span>
        <div className="astrid-library__filter-select-wrap">
          <SearchableSelect
            aria-label={t("Genre")}
            className="astrid-library__filter-select"
            value={selectedGenre}
            options={options}
            onChange={(value) => onChange(withFilterValue(active, "genre", value))}
            placeholder={t("All genres")}
            searchPlaceholder={t("Search genres…")}
            searchLabel={t("Search genres")}
            clearSearchLabel={t("Clear genre search")}
            emptyLabel={t("No genres match")}
          />
        </div>
        {genresLoading ? (
          <span
            className="astrid-library__filter-loading"
            role="status"
            aria-label={t("Loading genres…")}
          >
            <Icon name="spinner" size={14} className="astrid-spin" />
          </span>
        ) : null}
      </div>

      <FacetPicker
        kind="content_rating"
        label={t("Rating")}
        values={facets?.contentRatings}
        active={active}
        onChange={onChange}
      />
      <FacetPicker
        kind="resolution"
        label={t("Resolution")}
        values={facets?.resolutions}
        active={active}
        onChange={onChange}
      />
      <FacetPicker
        kind="audio_language"
        label={t("Audio")}
        values={facets?.audioLanguages}
        active={active}
        onChange={onChange}
      />
      <FacetPicker
        kind="subtitle_language"
        label={t("Subtitles")}
        values={facets?.subtitleLanguages}
        active={active}
        onChange={onChange}
      />

      <div className="astrid-library__sort-picker">
        <span className="astrid-library__filter-label" aria-hidden="true">
          {t("Sort")}
        </span>
        <div className="astrid-library__sort-select-wrap">
          <Select
            aria-label={t("Sort")}
            value={librarySortID(sort)}
            onChange={(event) => onSortChange(librarySortFromID(event.target.value))}
          >
            {LIBRARY_SORT_OPTIONS.map((option) => (
              <option key={option.id} value={option.id}>
                {t(option.label)}
              </option>
            ))}
          </Select>
        </div>
      </div>

      {onShuffle ? (
        <Button type="button" size="sm" icon="shuffle" onClick={onShuffle}>
          {t("Shuffle")}
        </Button>
      ) : null}

      {active.length > 0 ? (
        <div
          className="astrid-library__active-filters"
          role="group"
          aria-label={t("Active filters")}
        >
          {active.map((filter) => {
            const label = libraryFilterLabel(filter);
            const removeLabel = t("Remove {filter}", { filter: label });
            return (
              <span key={libraryFilterID(filter)} className="astrid-filter-chip">
                <span>{label}</span>
                <Tooltip label={removeLabel}>
                  <button
                    type="button"
                    className="astrid-filter-chip__remove"
                    aria-label={removeLabel}
                    onClick={() => onChange(removeLibraryFilter(active, filter))}
                  >
                    <Icon name="close" size={11} />
                  </button>
                </Tooltip>
              </span>
            );
          })}
          <button
            type="button"
            className="astrid-library__clear-filters"
            onClick={() => onChange(undefined)}
          >
            {t("Clear all")}
          </button>
        </div>
      ) : null}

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
    </div>
  );
}

/** One more way to narrow the grid, shown when there is a choice to make. */
function FacetPicker({
  kind,
  label,
  values = [],
  active,
  onChange,
}: {
  kind: LibraryFilter["kind"];
  label: string;
  values?: string[];
  active: LibraryFilter[];
  onChange: (filters: LibraryFilter[] | undefined) => void;
}) {
  const selected = active.find((filter) => filter.kind === kind)?.value ?? "";
  if (values.length < 2 && !selected) return null;
  const listed = selected && !values.includes(selected) ? [...values, selected] : values;
  return (
    <div className="astrid-library__filter-picker">
      <span className="astrid-library__filter-label" aria-hidden="true">
        {label}
      </span>
      <div className="astrid-library__filter-select-wrap">
        <SearchableSelect
          aria-label={label}
          className="astrid-library__filter-select"
          value={selected}
          options={[
            { value: "", label: t("Any") },
            ...listed.map((value) => ({ value, label: filterValueLabel({ kind, value }) })),
          ]}
          onChange={(value) => onChange(withFilterValue(active, kind, value))}
        />
      </div>
    </div>
  );
}
