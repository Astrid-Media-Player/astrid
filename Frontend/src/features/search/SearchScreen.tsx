import { useLibraryTerms } from "../../libraryTerms";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { FilterToolbar, type FilterField } from "../../components/filters/FilterToolbar";
import { PageContinuation } from "../../components/common/PageContinuation";
import { GridSkeleton } from "../../components/media/CardSkeleton";
import { ArtworkImage } from "../../components/media/ArtworkImage";
// The page keeps the submitted query while the toolbar previews edits.
//
// The empty field shows the server's first batch (top titles and people) as
// suggestions; a query shows grouped results, with automatic paging.
// Native owns the requests, the query and the scope; React renders the
// state the bridge returns.
import { useEffect, useRef, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type {
  CatalogCardPayload,
  SearchFacets,
  SearchLetters,
  SearchPersonPayload,
  SearchScope,
  SearchState,
  SearchSuggestions,
} from "../../bridge/types";
import { useTitleSelection } from "../selection/useTitleSelection";
import { useCommandState } from "../../hooks/useCommandState";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { PosterCard, cardSelection } from "../../components/media/PosterCard";
import { useSeriesCounts } from "../../components/media/SeriesCounts";
import { Icon } from "../../components/common/Icon";
import { Skeleton } from "../../components/common/Skeleton";
import { StateView } from "../../components/common/StateView";
import { Tooltip } from "../../components/common/Tooltip";
import { t } from "../../i18n";
import { ALPHABET_LETTERS } from "../library/alphabet";
import { type LiveTVMatches, LiveTVSearchGroup, searchesLiveTV } from "../liveTV";
import {
  SEARCH_HINT_DELAY_MS,
  SearchProgress,
  useSearchChannels,
  useSearchPresentation,
} from "./SearchPresentation";

export function SearchScreen({
  query,
  scope,
  onScopeChange,
  onClearSearch,
  openTitle,
  openPerson,
  playCard,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
  genre: genreProp,
  onGenreChange,
  letter,
  onLetterChange,
  onClearFilters,
  hasLiveTV = false,
}: {
  query: string;
  scope?: SearchScope;
  onScopeChange: (scope: SearchScope) => void;
  /** "Clear search" on the no-results state: empties the query in place, so
   * the viewer stays on the search page (the suggestions view). */
  onClearSearch?: () => void;
  openTitle: (itemID: string) => void;
  openPerson: (personID: string, name: string) => void;
  playCard: (card: CatalogCardPayload) => void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
  /** The active genre facet, owned by the shell's route so it is restored
   * when the viewer comes back to these results (undefined falls back to
   * local state). */
  genre?: string;
  /** Reports a genre change to the route owner (undefined keeps local state). */
  onGenreChange?: (genre: string | undefined) => void;
  /** The initial the titles are narrowed to, owned by the route like `genre`. */
  letter?: string;
  onLetterChange?: (letter: string | undefined) => void;
  /** Turns the genre and letter off in one change of route. */
  onClearFilters?: () => void;
  /** The profile has channels to watch, so a search looks among them too. */
  hasLiveTV?: boolean;
}) {
  const trimmed = query.trim();
  const hasQuery = trimmed.length > 0;
  const [localGenre, setLocalGenre] = useState<string | undefined>(undefined);
  const genre = genreProp ?? localGenre;
  const setGenre = (next: string | undefined) => {
    if (onGenreChange) onGenreChange(next);
    else setLocalGenre(next);
  };
  const clearFilters =
    onClearFilters ??
    (() => {
      setGenre(undefined);
      onLetterChange?.(undefined);
    });

  const search = useCommandState<SearchState>(
    Commands.searchQuery,
    { query: trimmed, scope, genre: genre ?? "", letter: letter ?? "" },
    undefined,
    { loadingHint: false },
  );
  const { channelReader, matches } = useSearchChannels(
    trimmed,
    hasQuery && hasLiveTV && !letter && searchesLiveTV(scope, genre),
    CHANNEL_RESULTS,
  );
  const shown = useSearchPresentation(
    search,
    matches,
    JSON.stringify([trimmed, scope, genre, letter]),
    SEARCH_HINT_DELAY_MS,
    hasQuery,
    trimmed,
  );
  // All search scopes come from the same capability response. Only Explore
  // needs a new suggestion batch when its scope changes.
  const suggestionScope = hasQuery ? undefined : scope;
  const suggestions = useCommandState<SearchSuggestions>(
    Commands.searchSuggestions,
    { scope: suggestionScope },
    suggestionScope,
  );
  const facets = useCommandState<SearchFacets>(Commands.searchFacets, {
    scope,
    query: "",
  });
  // A curation write (metadata saved, match applied) re-reads the search
  // results quietly so the cards show the fresh facts.
  useTitleChangeRefresh(() => {
    if (trimmed) void (search.settled ? search.refresh() : search.reload());
    else void suggestions.refresh();
  });
  // A playback stop's writes landed: re-read the results quietly (cards
  // follow the fresh watch state without losing the query or scroll).
  usePlaybackChangeRefresh(() => {
    if (trimmed) void (search.settled ? search.refresh() : search.reload());
    else void suggestions.refresh();
  });

  const loaded = shown.answer?.data;

  // The server is known to narrow a search by initial only once it has done
  // so, which native can ask when there are results to narrow.
  const bridge = useBridge();
  const [offersLetters, setOffersLetters] = useState(false);
  const askAboutLetters = Boolean(
    onLetterChange && !offersLetters && shown.isCurrent && loaded?.items.length,
  );
  useEffect(() => {
    if (!askAboutLetters) return;
    let active = true;
    bridge
      .send<SearchLetters>(Commands.searchLetters, {})
      .then((answer) => {
        if (active && answer?.available) setOffersLetters(true);
      })
      // Without an answer the filter stays hidden and the next search asks again.
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [askAboutLetters, bridge]);

  // Clear the genre filter when the scope changes; it belongs to the scope's
  // facet list. A restored route's genre is kept on mount (the first effect
  // run is not a scope change).
  const previousScope = useRef(scope);
  useEffect(() => {
    if (previousScope.current === scope) return;
    previousScope.current = scope;
    if (genre !== undefined) setGenre(undefined);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [scope]);

  // An empty search says so itself.
  const found =
    shown.isCurrent && loaded?.loading === "loaded"
      ? (loaded.total ?? loaded.items.length + loaded.people.length)
      : 0;
  const loadMore = () => search.continuePage(Commands.searchMore, {}, appendState);

  const activeScope = shown.isCurrent
    ? ((loaded?.scope as SearchScope | undefined) ?? scope)
    : scope;
  const scopePayloads = suggestions.data?.scopes ?? [];
  const facetPayloads = facets.data?.values ?? [];
  const scopes =
    suggestions.data?.scopesAvailable && scopePayloads.length > 0 ? (
      <SegmentedControl
        ariaLabel={t("Search scope")}
        value={activeScope ?? ""}
        options={scopePayloads.map((item) => ({ value: item.id, label: item.title }))}
        onChange={(id) => onScopeChange(id as SearchScope)}
      />
    ) : null;
  const filters: FilterField[] = [];
  if (hasQuery && (facetPayloads.length > 0 || genre)) {
    filters.push({
      id: "genre",
      label: t("Genre"),
      value: genre,
      options: facets.settled
        ? facetPayloads.map(({ value, count }) => ({ value, label: value, count }))
        : [],
      anyLabel: t("All Genres"),
      searchPlaceholder: t("Search genres…"),
      searchLabel: t("Search genres"),
      clearSearchLabel: t("Clear genre search"),
      emptyLabel: t("No genres match"),
      onChange: setGenre,
    });
  }
  if (hasQuery && onLetterChange && (offersLetters || letter)) {
    filters.push({
      id: "letter",
      label: t("Starts With"),
      value: letter,
      options: ALPHABET_LETTERS.map((initial) => ({
        value: initial,
        label: initial === "#" ? t("Numbers and Symbols") : initial,
      })),
      anyLabel: t("Any Letter"),
      searchLabel: t("Search letters"),
      onChange: onLetterChange,
    });
  }

  return (
    <div className="astrid-page--scroll astrid-search">
      {channelReader}
      <div className="astrid-search__header">
        <h1 className="astrid-page__title">{hasQuery ? t("Search") : t("Explore")}</h1>
        {hasQuery && loaded?.total && loaded.totalExact ? (
          <span className="astrid-carousel__count">
            {t(loaded.total === 1 ? "1 result" : "{count} results", { count: loaded.total })}
          </span>
        ) : null}
        {hasQuery && loaded?.semanticUsed ? (
          <Tooltip label={t("Includes titles that fit what you described, not only exact words")}>
            <span className="astrid-search__semantic">
              <Icon name="sparkle" size={12} />
              {t("Matched by meaning")}
            </span>
          </Tooltip>
        ) : null}
        {shown.loading && shown.answer ? (
          <SearchProgress className="astrid-search__progress" />
        ) : null}
      </div>

      <span role="status" className="astrid-visually-hidden">
        {found > 0 ? t(found === 1 ? "1 result" : "{count} results", { count: found }) : ""}
      </span>
      {scopes || filters.length ? (
        <FilterToolbar
          label={t("Search filters")}
          leading={scopes}
          filters={filters}
          onClear={clearFilters}
          reserveChipRow={hasQuery && filters.length > 0}
        />
      ) : null}

      {hasQuery ? (
        <div aria-busy={shown.pending || shown.loading || undefined}>
          <QueryView
            channels={shown.answer?.matches}
            onClearFilters={
              (shown.isCurrent ? genre : loaded?.genreFilter) ? clearFilters : undefined
            }
            onClearLetter={
              (shown.isCurrent ? letter : loaded?.letterFilter) && onLetterChange
                ? () => onLetterChange(undefined)
                : undefined
            }
            onClearSearch={onClearSearch}
            state={loaded}
            error={shown.answer?.error}
            loading={shown.loading && !shown.answer}
            pending={shown.pending || shown.loading}
            retry={() => void search.reload()}
            loadMore={shown.isCurrent ? loadMore : undefined}
            openTitle={openTitle}
            openPerson={openPerson}
            playCard={playCard}
            onEditMetadata={onEditMetadata}
            onMatch={onMatch}
            onRefreshMetadata={onRefreshMetadata}
          />
        </div>
      ) : (
        <SuggestionsView
          data={suggestions.data}
          loading={suggestions.loading && !suggestions.data}
          openTitle={openTitle}
          openPerson={openPerson}
          playCard={playCard}
          onEditMetadata={onEditMetadata}
          onMatch={onMatch}
          onRefreshMetadata={onRefreshMetadata}
        />
      )}
    </div>
  );
}

/** One row, so the titles stay in sight. The Live TV page has the rest. */
const CHANNEL_RESULTS = 3;

function QueryView({
  channels,
  onClearSearch,
  onClearLetter,
  onClearFilters,
  state,
  error,
  loading,
  pending,
  retry,
  loadMore,
  openTitle,
  openPerson,
  playCard,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: {
  channels?: LiveTVMatches;
  onClearSearch?: () => void;
  /** Present while a letter narrows the titles. */
  onClearLetter?: () => void;
  /** Present while a genre narrows the titles, with or without a letter. */
  onClearFilters?: () => void;
  state?: SearchState;
  error?: { code: string; message: string };
  loading: boolean;
  pending: boolean;
  retry: () => void;
  loadMore?: () => Promise<SearchState | undefined>;
  openTitle: (itemID: string) => void;
  openPerson: (personID: string, name: string) => void;
  playCard: (card: CatalogCardPayload) => void;
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
}) {
  useSeriesCounts(state?.items ?? []);
  const titles = useTitleSelection({
    items: state?.items ?? [],
    scope: [state?.query, state?.scope, state?.genreFilter, state?.letterFilter].join("\u0000"),
    hasMore: state?.hasMore,
    canRefreshMetadata: onRefreshMetadata !== undefined,
  });
  if (error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Search failed")}
        detail={error.message}
        retry={retry}
      />
    );
  }
  if (!state || state.loading === "idle" || state.loading === "loading")
    return loading ? <SearchSkeleton /> : null;
  if (state.loading === "failed" && state.failure) {
    return (
      <StateView
        icon="warningCircle"
        title={state.failure.title}
        detail={state.failure.message}
        retry={state.failure.canRetry ? retry : undefined}
      />
    );
  }
  const isEmpty = state.items.length === 0 && state.people.length === 0 && !state.hasMore;
  const nothing = onClearFilters ? (
    <StateView
      icon="search"
      title={t("No results")}
      detail={t("No titles matching “{query}” match these filters.", { query: state.query })}
      action={{ label: t("Clear filters"), onClick: onClearFilters }}
    />
  ) : onClearLetter ? (
    <StateView
      icon="search"
      title={t("No results")}
      detail={t("No titles matching “{query}” start with this letter.", { query: state.query })}
      action={{ label: t("Show any letter"), onClick: onClearLetter }}
    />
  ) : (
    <StateView
      icon="search"
      title={t("No results")}
      detail={`${t("Nothing matches “{query}”.", { query: state.query })} ${t("Check the spelling, or try something else.")}`}
      action={onClearSearch ? { label: t("Clear search"), onClick: onClearSearch } : undefined}
    />
  );
  if (isEmpty && !channels?.items.length) return nothing;
  return (
    <div className="astrid-search__results">
      {state.people.length > 0 ? (
        <section className="astrid-search__group" aria-label={t("People")}>
          <h2 className="astrid-search__group-title">{t("People")}</h2>
          <PeopleRow people={state.people} onOpen={openPerson} />
        </section>
      ) : null}
      {channels ? (
        <LiveTVSearchGroup
          matches={pending ? { ...channels, isLoadingMore: true } : channels}
          openTitle={openTitle}
        />
      ) : null}
      {state.items.length > 0 ? (
        <section className="astrid-search__group" aria-label={t("Titles")}>
          {titles.toolbar(
            <div className="astrid-page__heading">
              <h2 className="astrid-search__group-title">{t("Titles")}</h2>
              {titles.button}
            </div>,
          )}
          <div className="astrid-grid" role="list">
            {state.items.map((card) => (
              <PosterCard
                key={card.id}
                card={card}
                inList
                onOpen={openTitle}
                onPlay={playCard}
                onEditMetadata={onEditMetadata ? () => onEditMetadata(card) : undefined}
                onMatch={onMatch ? () => onMatch(card) : undefined}
                onRefreshMetadata={onRefreshMetadata ? () => onRefreshMetadata(card) : undefined}
                selection={cardSelection(titles.cards, card.id)}
              />
            ))}
          </div>
        </section>
      ) : null}
      {state.hasMore && !state.isLoadingMore && loadMore && (
        <PageContinuation key={state.items.length} shown={state.items.length} loadMore={loadMore} />
      )}
    </div>
  );
}

function SuggestionsView({
  data,
  loading,
  openTitle,
  openPerson,
  playCard,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: {
  data?: SearchSuggestions;
  loading: boolean;
  openTitle: (itemID: string) => void;
  openPerson: (personID: string, name: string) => void;
  playCard: (card: CatalogCardPayload) => void;
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
}) {
  const terms = useLibraryTerms();
  useSeriesCounts(data?.topResults ?? []);
  const titles = useTitleSelection({
    items: data?.topResults ?? [],
    scope: "suggestions",
    canRefreshMetadata: onRefreshMetadata !== undefined,
  });
  if (loading) {
    return <SearchSkeleton suggestions />;
  }
  if (!data || (data.topResults.length === 0 && data.people.length === 0)) {
    return (
      <StateView
        icon="search"
        title={t("Search your library")}
        detail={t("Find {movies} and {shows} by title, or cast and crew by name.", {
          movies: terms.movies.plural,
          shows: terms.shows.plural,
        })}
      />
    );
  }
  return (
    <>
      {data.topResults.length > 0 ? (
        <section className="astrid-search__group" aria-label={t("Top results")}>
          {titles.toolbar(
            <div className="astrid-page__heading">
              <h2 className="astrid-search__group-title">{t("Top results")}</h2>
              {titles.button}
            </div>,
          )}
          <div className="astrid-grid" role="list">
            {data.topResults.map((card) => (
              <PosterCard
                key={card.id}
                card={card}
                inList
                onOpen={openTitle}
                onPlay={playCard}
                onEditMetadata={onEditMetadata ? () => onEditMetadata(card) : undefined}
                onMatch={onMatch ? () => onMatch(card) : undefined}
                onRefreshMetadata={onRefreshMetadata ? () => onRefreshMetadata(card) : undefined}
                selection={cardSelection(titles.cards, card.id)}
              />
            ))}
          </div>
        </section>
      ) : null}
      {data.people.length > 0 ? (
        <section className="astrid-search__group" aria-label={t("People")}>
          <h2 className="astrid-search__group-title">{t("People")}</h2>
          <PeopleRow people={data.people} onOpen={openPerson} />
        </section>
      ) : null}
    </>
  );
}

function PeopleRow({
  people,
  onOpen,
}: {
  people: SearchPersonPayload[];
  onOpen: (personID: string, name: string) => void;
}) {
  return (
    <div className="astrid-search__people">
      {people.map((person) => (
        <button
          key={person.id}
          className="astrid-search__person"
          onClick={() => onOpen(person.id, person.name)}
        >
          <span className="astrid-search__person-photo">
            {person.photoURL ? (
              <ArtworkImage
                src={person.photoURL}
                kind="photo"
                mediaID={person.id}
                alt=""
                loading="lazy"
              />
            ) : (
              <Icon name="user" size={20} />
            )}
          </span>
          <span className="astrid-search__person-name">{person.name}</span>
        </button>
      ))}
    </div>
  );
}

function SearchSkeleton({ suggestions = false }: { suggestions?: boolean }) {
  const titles = (
    <>
      <Skeleton height={22} width={140} />
      <GridSkeleton count={suggestions ? 8 : undefined} />
    </>
  );
  return (
    <div className="astrid-search__group" role="status" aria-busy="true" aria-label={t("Loading…")}>
      {suggestions ? titles : null}
      <Skeleton height={22} width={110} />
      <div className="astrid-search__people astrid-search__people--loading">
        {Array.from({ length: 32 }, (_, index) => (
          <div className="astrid-search__person" key={index}>
            <Skeleton width={76} height={76} radius={38} />
            <Skeleton width={68} height={13} />
          </div>
        ))}
      </div>
      {!suggestions ? titles : null}
    </div>
  );
}

/** Appends a later `search.more` page: cards seen once, in arrival order. */
export function appendState(previous: SearchState | undefined, next: SearchState): SearchState {
  if (!previous) return next;
  if (
    previous.scope !== next.scope ||
    previous.query !== next.query ||
    previous.genreFilter !== next.genreFilter ||
    previous.letterFilter !== next.letterFilter ||
    next.loading !== "loaded"
  )
    return previous;
  const seen = new Set(previous.items.map((card) => card.id));
  const knownPeople = new Set(previous.people.map((person) => person.id));
  return {
    ...next,
    items: [...previous.items, ...next.items.filter((card) => !seen.has(card.id))],
    people: [...previous.people, ...next.people.filter((person) => !knownPeople.has(person.id))],
  };
}
