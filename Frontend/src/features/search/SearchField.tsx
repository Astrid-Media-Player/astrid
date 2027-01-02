import { kindName, type LibraryTerms, useLibraryTerms } from "../../libraryTerms";
import { useEffect, useRef, useState, type RefObject } from "react";
import {
  Commands,
  Events,
  type CatalogCardPayload,
  type SearchScope,
  type SearchState,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Button } from "../../components/common/Button";
import { PageContinuation } from "../../components/common/PageContinuation";
import { appendState } from "./SearchScreen";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useAppearance } from "../../appearance";
import {
  SPOILER_IMAGE_CLASS,
  cardEpisodeWatchState,
  episodeSpoilerPrefs,
  hidesEpisodeImage,
} from "../../episodeSpoilers";
import { useCommandState } from "../../hooks/useCommandState";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { t } from "../../i18n";
import { type LiveTVMatches, LiveTVQuickRows, searchesLiveTV } from "../liveTV";
import {
  PREVIEW_HINT_DELAY_MS,
  SearchProgress,
  useSearchChannels,
  useSearchPresentation,
} from "./SearchPresentation";
import "./SearchField.css";

interface Actions {
  openTitle: (id: string) => void;
  openPerson: (id: string, name: string) => void;
  playCard: (card: CatalogCardPayload) => void;
  scope: SearchScope;
  /** The profile has channels to watch, so a search looks among them too. */
  hasLiveTV?: boolean;
}

const QUICK_CHANNELS = 3;
/** `--motion-fast`, which the panel fades over. */
const PANEL_FADE_MS = 120;

export function recentSearches(previous: string[], query: string) {
  const term = query.trim();
  return term
    ? [term, ...previous.filter((item) => item.toLowerCase() !== term.toLowerCase())].slice(0, 5)
    : previous;
}

export function SearchField({
  input,
  disabled = false,
  value,
  pageQuery,
  onChange,
  onClear,
  onSubmit,
  ...actions
}: Actions & {
  input: RefObject<HTMLInputElement>;
  disabled?: boolean;
  value: string;
  pageQuery?: string;
  onChange: (value: string) => void;
  onClear: () => void;
  onSubmit: (query: string, scope: SearchScope) => void;
}) {
  const field = useRef<HTMLDivElement>(null);
  const [open, setOpen] = useState(false);
  const showingResults = open && !disabled;
  useEffect(() => {
    if (disabled) setOpen(false);
  }, [disabled]);
  const [recent, setRecent] = useState<string[]>([]);
  const query = value.trim();
  // The panel keeps what it showed until it has faded out.
  const [shownQuery, setShownQuery] = useState<string>();
  useEffect(() => {
    if (showingResults) {
      setShownQuery(query);
      return;
    }
    const timer = window.setTimeout(() => setShownQuery(undefined), PANEL_FADE_MS);
    return () => window.clearTimeout(timer);
  }, [showingResults, query]);
  const panelQuery = showingResults ? query : (shownQuery ?? query);
  const mountsResults = showingResults || (!disabled && shownQuery !== undefined);
  useEffect(() => {
    if (!open) return;
    const outside = (event: Event) => {
      if (!field.current?.contains(event.target as Node)) {
        setOpen(false);
        if (pageQuery !== undefined) onChange(pageQuery);
      }
    };
    document.addEventListener("pointerdown", outside, true);
    document.addEventListener("focusin", outside, true);
    return () => {
      document.removeEventListener("pointerdown", outside, true);
      document.removeEventListener("focusin", outside, true);
    };
  }, [open, pageQuery, onChange]);

  const commit = () => {
    setRecent((previous) => recentSearches(previous, query));
    setOpen(false);
    // The page being opened sends its own requests, so stop the preview's first.
    setShownQuery(undefined);
    input.current?.blur();
  };
  const submit = () => {
    commit();
    onSubmit(query, actions.scope);
  };
  return (
    <div
      className="astrid-search-field astrid-global-search"
      role="search"
      ref={field}
      onKeyDown={(event) => {
        if (disabled || event.nativeEvent.isComposing) return;
        if (event.key === "Escape") {
          event.preventDefault();
          event.stopPropagation();
          if (pageQuery !== undefined) onChange(pageQuery);
          setOpen(false);
          input.current?.blur();
        } else if (event.key === "Enter" && event.target === input.current) {
          event.preventDefault();
          submit();
        } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
          const controls = Array.from(
            field.current?.querySelectorAll<HTMLElement>("input, .astrid-quick-search button") ??
              [],
          );
          const index = controls.indexOf(event.target as HTMLElement);
          event.preventDefault();
          setOpen(true);
          controls[
            (index + (event.key === "ArrowDown" ? 1 : -1) + controls.length) % controls.length
          ]?.focus();
        }
      }}
    >
      <Icon name="search" size={17} className="astrid-search-field__icon" />
      <input
        ref={input}
        disabled={disabled}
        className="astrid-search-field__input"
        type="search"
        role="combobox"
        placeholder={
          actions.hasLiveTV
            ? t("Search titles, people and channels…")
            : t("Search titles and people…")
        }
        aria-label={
          actions.hasLiveTV
            ? t("Search titles, people and channels")
            : t("Search titles and people")
        }
        aria-haspopup="dialog"
        aria-expanded={showingResults}
        aria-controls="quick-search"
        value={value}
        maxLength={200}
        spellCheck={false}
        autoComplete="off"
        autoCorrect="off"
        onFocus={() => setOpen(true)}
        onClick={() => setOpen(true)}
        onChange={(event) => {
          onChange(event.target.value);
          setOpen(true);
        }}
      />
      {value ? (
        <Tooltip label={t("Clear search")}>
          <button
            type="button"
            disabled={disabled}
            className="astrid-search-field__clear"
            aria-label={t("Clear search")}
            onClick={() => {
              onClear();
              if (open) input.current?.focus();
            }}
          >
            <Icon name="close" size={12} />
          </button>
        </Tooltip>
      ) : null}
      <div
        id="quick-search"
        role="dialog"
        aria-label={t("Search")}
        aria-hidden={!showingResults}
        {...(!showingResults ? { inert: "" } : {})}
        className="astrid-menu astrid-quick-search"
        data-open={showingResults || undefined}
      >
        {panelQuery ? (
          mountsResults ? (
            <QuickResults query={panelQuery} commit={commit} submit={submit} {...actions} />
          ) : null
        ) : (
          <>
            <h3>{t("Recent searches")}</h3>
            {recent.length === 0 ? (
              <p>{t("No recent searches")}</p>
            ) : (
              recent.map((term) => (
                <div className="quick-row" key={term}>
                  <button
                    className="astrid-account-menu__item"
                    type="button"
                    onClick={() => {
                      onChange(term);
                      input.current?.focus();
                    }}
                  >
                    <Icon name="history" size={16} />
                    <span>{term}</span>
                  </button>
                  <Button
                    variant="subtle"
                    size="sm"
                    icon="close"
                    type="button"
                    aria-label={t("Remove {query} from recent searches", { query: term })}
                    onClick={() => {
                      setRecent(recent.filter((item) => item !== term));
                      input.current?.focus();
                    }}
                  />
                </div>
              ))
            )}
          </>
        )}
      </div>
    </div>
  );
}

export function resultDetails(card: CatalogCardPayload, terms: LibraryTerms) {
  if (card.kind === "audiobook")
    return [kindName(card.kind, terms), card.subtitle].filter(Boolean).join(" · ");
  if (card.kind === "episode")
    return [card.seriesTitle, card.episodeLabel ?? t("Episode")].filter(Boolean).join(" · ");
  const kind = card.isSeries
    ? kindName("series", terms)
    : card.kind === "movie"
      ? kindName("movie", terms)
      : card.subtitle;
  return [card.year, kind].filter(Boolean).join(" · ");
}

function QuickResults({
  query,
  submit,
  ...actions
}: Actions & { query: string; commit: () => void; submit: () => void }) {
  const bridge = useBridge();
  const includeChannels = Boolean(actions.hasLiveTV) && searchesLiveTV(actions.scope);
  const [startedQuery, setStartedQuery] = useState<string>();
  useEffect(() => setStartedQuery(undefined), [query]);
  useBridgeEvent<string>(Events.searchPreviewStarted, (started) => {
    if (started === query) setStartedQuery(started);
  });
  const { channelReader, matches } = useSearchChannels(
    startedQuery === query ? query : undefined,
    includeChannels,
    QUICK_CHANNELS,
  );
  const search = useCommandState<SearchState>(
    Commands.searchQuery,
    { query, scope: actions.scope, preview: true, includeChannels },
    undefined,
    { loadingHint: false },
  );
  useEffect(
    () => () => {
      void bridge.send(Commands.searchQuery, { query: "", preview: true }).catch(() => {});
    },
    [bridge],
  );
  useTitleChangeRefresh(() => (search.settled ? search.refresh() : search.reload()));
  const shown = useSearchPresentation(
    search,
    matches,
    JSON.stringify([query, actions.scope, includeChannels]),
    PREVIEW_HINT_DELAY_MS,
  );
  return (
    <>
      {channelReader}
      <div className="astrid-quick-search__list" aria-busy={shown.pending || undefined}>
        {shown.answer ? (
          <Preview
            {...actions}
            data={shown.answer.data}
            failed={Boolean(shown.answer.error || shown.answer.data?.failure)}
            channels={shown.answer.matches}
            loadMore={
              shown.isCurrent
                ? () => search.continuePage(Commands.searchMore, { preview: true }, appendState)
                : undefined
            }
          />
        ) : null}
      </div>
      <footer>
        {shown.loading ? <SearchProgress className="astrid-quick-search__status" /> : null}
        <Button type="button" size="sm" onClick={submit}>
          {t("View More Results")}
        </Button>
      </footer>
    </>
  );
}

function Preview({
  commit,
  openTitle,
  openPerson,
  playCard,
  channels,
  data,
  failed,
  loadMore,
}: Actions & {
  commit: () => void;
  channels: LiveTVMatches;
  data?: SearchState;
  failed: boolean;
  loadMore?: () => Promise<SearchState | undefined>;
}) {
  const terms = useLibraryTerms();
  const appearance = useAppearance();
  const hasChannels = channels.items.length > 0;
  const found = data ? data.items.length + data.people.length + channels.items.length : 0;
  const liveTV = <LiveTVQuickRows matches={channels} onPick={commit} />;
  if (failed)
    return (
      <>
        <p role="status">{t("Search failed")}</p>
        {liveTV}
      </>
    );
  if (!data?.items.length && !data?.people.length && !data?.hasMore) {
    if (hasChannels) return liveTV;
    return <p role="status">{t("No results found")}</p>;
  }
  if (!data) return liveTV;
  const titleRow = (card: CatalogCardPayload) => {
    const hideStill =
      card.kind === "episode" &&
      hidesEpisodeImage(
        episodeSpoilerPrefs(appearance),
        cardEpisodeWatchState(card),
        card.posterURL ? card.posterIsEpisodeStill : card.backdropIsEpisodeStill,
      );
    return (
      <div className="quick-row" key={card.id}>
        <Tooltip clippedText={(trigger) => trigger.querySelector(".quick-copy small")}>
          <button
            type="button"
            className="astrid-menu-item"
            onClick={() => {
              commit();
              openTitle(card.id);
            }}
          >
            <span className="quick-art">
              <Icon name="movies" size={18} />
              <ArtworkImage
                loading="lazy"
                src={card.posterURL ?? card.backdropURL}
                kind={card.posterURL ? "poster" : "backdrop"}
                mediaID={card.id}
                className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
              />
            </span>
            <span className="quick-copy">
              <strong>{card.title}</strong>
              <small>{resultDetails(card, terms)}</small>
            </span>
          </button>
        </Tooltip>
        {card.isDirectlyPlayable ? (
          <Button
            type="button"
            variant="subtle"
            icon="play"
            aria-label={t("Play {title}", { title: card.title })}
            onClick={() => {
              commit();
              playCard(card);
            }}
          />
        ) : null}
      </div>
    );
  };
  // Keep people and channels within reach even when a title search spans many pages.
  const isSplit = data.people.length > 0 || hasChannels;
  const split = isSplit ? 5 : data.items.length;
  return (
    <>
      <span role="status" className="astrid-visually-hidden">
        {t(found === 1 ? "1 result" : "{count} results", { count: found })}
      </span>
      {data.items.length ? <h3>{isSplit ? t("Top results") : t("Titles")}</h3> : null}
      {data.items.slice(0, split).map(titleRow)}
      {liveTV}
      {data.people.length ? <h3>{t("People")}</h3> : null}
      {data.people.map((person) => (
        <div className="quick-row" key={person.id}>
          <button
            type="button"
            className="astrid-menu-item"
            onClick={() => {
              commit();
              openPerson(person.id, person.name);
            }}
          >
            <span className="quick-art quick-person">
              <Icon name="user" size={18} />
              <ArtworkImage loading="lazy" src={person.photoURL} kind="photo" mediaID={person.id} />
            </span>
            <span className="quick-copy">
              <strong>{person.name}</strong>
              <small>{t("Actor")}</small>
            </span>
          </button>
        </div>
      ))}
      {data.items.length > split ? <h3>{t("More titles")}</h3> : null}
      {data.items.slice(split).map(titleRow)}
      {data.hasMore && loadMore ? (
        <PageContinuation shown={data.items.length} loadMore={loadMore} />
      ) : null}
    </>
  );
}
