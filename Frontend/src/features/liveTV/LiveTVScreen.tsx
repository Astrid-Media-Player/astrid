import { useEffect, useMemo, useRef, useState, type RefObject } from "react";
import {
  Commands,
  Events,
  type HomeSectionPayload,
  type LiveTVChannel,
  type LiveTVFilter,
  type LiveTVGuide,
  type LiveTVGuideRow,
  type LiveTVItem,
  type LiveTVLineup,
  type LiveTVOnNow,
  type LiveTVState,
} from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { StateView } from "../../components/common/StateView";
import { Tooltip } from "../../components/common/Tooltip";
import { Select } from "../../components/forms/Input";
import { SearchableSelect } from "../../components/forms/SearchableSelect";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { useStoredChoice } from "../../hooks/useStoredChoice";
import { t } from "../../i18n";
import { GuideSkeleton, GuideView, useGuideHours } from "./GuideView";
import type { LiveTVActions } from "./LiveTVCard";
import { LastWatched } from "./LiveTVCard";
import { LiveTVSheet } from "./LiveTVSheet";
import {
  DAY_MS,
  dayLabel,
  dayOf,
  GUIDE_FUTURE_MS,
  GUIDE_PAST_MS,
  guideStart,
  nextProgramChange,
  programKinds,
  sourceFilter,
  sourceValue,
  unavailableText,
} from "./liveTVText";
import { OnNowSkeleton, OnNowView } from "./OnNowView";
import { type LiveTVNotice, useChannelActions } from "./useChannelActions";
import { useLiveTVList, useServerNow } from "./useLiveTVList";
import "./liveTV.css";

const HOUR_MS = 60 * 60_000;
const SEARCH_DELAY_MS = 280;
const ON_NOW_PAGE = 48;
const GUIDE_PAGE = 30;
const VIEW_KEY = "astrid.liveTV.view";
const VIEWS: [string, ...string[]] = ["onNow", "guide"];

function ViewSkeleton({ view }: { view: string }) {
  return view === "guide" ? <GuideSkeleton /> : <OnNowSkeleton />;
}

/**
 * The Live TV page: what is on every channel now, or the guide. Native reads
 * the server and plays the channels; the page formats what it is given and
 * names channels, programmes and filters.
 */
export function LiveTVScreen({
  filter = {},
  onFilterChange,
  homeSections,
  openTitle,
  onNotice,
  onOpenAdmin,
}: {
  filter?: LiveTVFilter;
  /** The filter lives with the route, so Back returns to the same channels. */
  onFilterChange: (filter: LiveTVFilter) => void;
  homeSections: HomeSectionPayload[];
  openTitle: (itemID: string) => void;
  onNotice?: LiveTVNotice;
  /** Present for an administrator, who can turn Live TV on. */
  onOpenAdmin?: () => void;
}) {
  const state = useCommandState<LiveTVState>(Commands.liveTVState);
  useBridgeEvent<LiveTVState>(Events.liveTVStateChanged, state.replace);
  const availability = state.data?.availability;
  const [view] = useStoredChoice(VIEW_KEY, VIEWS);

  if (availability === "available") {
    return (
      <LiveTVChannels
        filter={filter}
        onFilterChange={onFilterChange}
        homeSections={homeSections}
        openTitle={openTitle}
        onNotice={onNotice}
      />
    );
  }
  const isKnown = availability !== undefined || state.error !== undefined;
  const reason = unavailableText(availability, onOpenAdmin !== undefined);
  const canRetry = availability === "error" || availability === "unknown" || !availability;
  const canTurnOn = ["disabled", "notConfigured", "notAllowed"].includes(availability ?? "");
  return (
    <div className="astrid-page--scroll astrid-live">
      <header className="astrid-live__header">
        <h2 className="astrid-page__title">{t("Live TV")}</h2>
      </header>
      {isKnown ? (
        <StateView
          icon="liveTV"
          title={reason.title}
          detail={reason.detail}
          retry={canRetry ? () => void state.reload() : undefined}
          action={
            canTurnOn && onOpenAdmin
              ? { label: t("Open server admin"), onClick: onOpenAdmin }
              : undefined
          }
        />
      ) : state.loading ? (
        <ViewSkeleton view={view} />
      ) : null}
    </div>
  );
}

function LiveTVChannels({
  filter,
  onFilterChange,
  homeSections,
  openTitle,
  onNotice,
}: Required<Pick<Parameters<typeof LiveTVScreen>[0], "homeSections" | "openTitle">> & {
  filter: LiveTVFilter;
  onFilterChange: (filter: LiveTVFilter) => void;
  onNotice?: LiveTVNotice;
}) {
  const pageRef = useRef<HTMLDivElement>(null);
  const [view, setView] = useStoredChoice(VIEW_KEY, VIEWS);
  const lineup = useCommandState<LiveTVLineup>(Commands.liveTVLineup);
  useBridgeEvent(Events.liveTVChanged, () => void lineup.sync());
  const [customising, setCustomising] = useState(false);
  const query = useMemo(() => ({ ...filter }), [filter]);
  const listKey = JSON.stringify(query);
  const isMoving = Boolean(filter.search || filter.programKind);

  const now = useServerNow(lineup.data?.clockOffsetMs);
  const { actionsFor, withFavorite, dialog } = useChannelActions({
    nowMs: now,
    timeZone: lineup.data?.timeZone,
    openTitle,
    onNotice,
  });
  const actions = actionsFor(query);
  const last = lineup.data?.lastWatched;
  const isFiltered = listKey !== "{}";
  const shared = { query, listKey, isMoving, actions, withFavorite };

  return (
    <div className="astrid-page--scroll astrid-live" ref={pageRef}>
      <header className="astrid-live__header">
        <h2 className="astrid-page__title">{t("Live TV")}</h2>
        <SegmentedControl
          ariaLabel={t("Live TV view")}
          value={view}
          onChange={setView}
          options={[
            { value: "onNow", label: t("On now") },
            { value: "guide", label: t("Guide") },
          ]}
        />
        <div className="astrid-live__tools">
          <ChannelSearch
            value={filter.search ?? ""}
            onChange={(search) => onFilterChange({ ...filter, search: search || undefined })}
          />
          <div className="astrid-live__select">
            <ChannelPicker lineup={lineup.data} filter={filter} onChange={onFilterChange} />
          </div>
          <div className="astrid-live__select">
            <Select
              aria-label={t("Programme type")}
              value={filter.programKind ?? ""}
              onChange={(event) =>
                onFilterChange({ ...filter, programKind: event.target.value || undefined })
              }
            >
              <option value="">{t("All programmes")}</option>
              {programKinds().map((kind) => (
                <option key={kind.value} value={kind.value}>
                  {kind.label}
                </option>
              ))}
            </Select>
          </div>
          <Button
            type="button"
            icon="pencil"
            aria-label={t("Customise Live TV")}
            disabled={!lineup.data}
            onClick={() => setCustomising(true)}
          />
        </div>
      </header>
      {last && !isFiltered && view === "onNow" ? (
        <LastWatched item={withFavorite(last)} nowMs={now} actions={actions} />
      ) : null}
      {view === "guide" ? (
        <GuidePage {...shared} container={pageRef} clear={() => onFilterChange({})} />
      ) : (
        <OnNowPage {...shared} isFiltered={isFiltered} clear={() => onFilterChange({})} />
      )}
      {customising && lineup.data ? (
        <LiveTVSheet
          lineup={lineup.data}
          homeSections={homeSections}
          onClose={() => setCustomising(false)}
          onSaved={(message) => onNotice?.(message, "success")}
        />
      ) : null}
      {dialog}
    </div>
  );
}

function ChannelSearch({ value, onChange }: { value: string; onChange: (value: string) => void }) {
  const [text, setText] = useState(value);
  const latest = useRef(onChange);
  latest.current = onChange;
  useEffect(() => setText(value), [value]);
  useEffect(() => {
    if (text.trim() === value) return;
    const timer = window.setTimeout(() => latest.current(text.trim()), SEARCH_DELAY_MS);
    return () => window.clearTimeout(timer);
  }, [text, value]);
  return (
    <div className="astrid-search-field" role="search">
      <Icon name="search" size={16} className="astrid-search-field__icon" />
      <input
        className="astrid-search-field__input"
        type="search"
        placeholder={t("Channel, number or programme…")}
        aria-label={t("Search channels and programmes")}
        value={text}
        maxLength={200}
        spellCheck={false}
        autoComplete="off"
        autoCorrect="off"
        onChange={(event) => setText(event.target.value)}
        onKeyDown={(event) => {
          if (event.key !== "Escape") return;
          event.preventDefault();
          setText("");
        }}
      />
      {text ? (
        <Tooltip label={t("Clear search")}>
          <button
            type="button"
            className="astrid-search-field__clear"
            aria-label={t("Clear search")}
            onClick={() => setText("")}
          >
            <Icon name="close" size={12} />
          </button>
        </Tooltip>
      ) : null}
    </div>
  );
}

function ChannelPicker({
  lineup,
  filter,
  onChange,
}: {
  lineup?: LiveTVLineup;
  filter: LiveTVFilter;
  onChange: (filter: LiveTVFilter) => void;
}) {
  const options = [
    { value: "all", label: t("All channels") },
    { value: "favorites", label: t("Favourite channels") },
    ...(lineup?.collections ?? [])
      .filter((collection) => !collection.isHidden)
      .map((collection) => ({
        value: `collection:${collection.id}`,
        label: collection.name,
        detail: t("Collection"),
      })),
    ...(lineup?.groups ?? []).map((group) => ({
      value: `group:${group.name}`,
      label: group.name,
      detail: t("Group"),
    })),
  ];
  return (
    <SearchableSelect
      aria-label={t("Channels")}
      value={sourceValue(filter)}
      options={options}
      placeholder={t("All channels")}
      searchLabel={t("Search collections and groups")}
      onChange={(value) =>
        onChange({
          search: filter.search,
          programKind: filter.programKind,
          ...sourceFilter(value),
        })
      }
    />
  );
}

interface ListPageProps {
  query: LiveTVFilter;
  listKey: string;
  isMoving: boolean;
  actions: LiveTVActions;
  withFavorite: <Row extends { channel: LiveTVChannel }>(row: Row) => Row;
  clear: () => void;
}

function OnNowPage({
  query,
  listKey,
  isMoving,
  actions,
  withFavorite,
  isFiltered,
  clear,
}: ListPageProps & { isFiltered: boolean }) {
  const list = useLiveTVList<LiveTVItem, LiveTVOnNow>({
    command: Commands.liveTVOnNow,
    query: { ...query },
    listKey,
    pageSize: ON_NOW_PAGE,
    field: "items",
    isMoving,
    nextChangeMs: ({ items }) => nextProgramChange(items),
  });
  const page = list.data?.page;
  const now = useServerNow(page?.clockOffsetMs);
  if (list.error)
    return <ListError message={list.error.message} retry={() => void list.reload()} />;
  if (!page) return list.loading ? <OnNowSkeleton /> : null;
  if (list.rows.length === 0) {
    return <NoChannels query={query} isPartial={page.isPartial} clear={clear} view="onNow" />;
  }
  return (
    <section className="astrid-live__section" aria-label={t("On now")}>
      {isFiltered ? <ChannelCount total={page.total} isPartial={page.isPartial} /> : null}
      <OnNowView
        items={list.rows.map(withFavorite)}
        hasMore={page.hasMore}
        loadMore={list.loadMore}
        nowMs={now}
        timeZone={page.timeZone}
        actions={actions}
      />
    </section>
  );
}

function GuidePage({
  query,
  listKey,
  isMoving,
  actions,
  withFavorite,
  container,
  clear,
}: ListPageProps & { container: RefObject<HTMLDivElement | null> }) {
  const hours = useGuideHours(container);
  // Unset follows the clock: the guide moves on by itself until it is paged.
  const [chosenStart, setChosenStart] = useState<number>();
  const [clockOffset, setClockOffset] = useState(0);
  const now = useServerNow(clockOffset);
  const startMs = chosenStart ?? guideStart(now);
  const endMs = startMs + hours * HOUR_MS;
  const list = useLiveTVList<LiveTVGuideRow, LiveTVGuide>({
    command: Commands.liveTVGuide,
    query: { ...query, startMs, endMs },
    listKey,
    pageSize: GUIDE_PAGE,
    field: "rows",
    isMoving,
  });
  const guide = list.data;
  const page = guide?.page;
  const offset = page?.clockOffsetMs;
  useEffect(() => {
    if (offset !== undefined) setClockOffset(offset);
  }, [offset]);
  const timeZone = page?.timeZone;
  const go = (ms: number) => {
    const first = guideStart(now - GUIDE_PAST_MS);
    const last = guideStart(now + GUIDE_FUTURE_MS) - hours * HOUR_MS;
    setChosenStart(Math.min(last, Math.max(first, guideStart(ms))));
  };
  const days = Array.from({ length: 17 }, (_, index) => now + (index - 2) * DAY_MS);
  const isBusy = !list.settled && guide !== undefined;

  return (
    <section className="astrid-live__section" aria-label={t("Guide")}>
      <div className="astrid-live__section-head">
        <div className="astrid-guide__controls">
          <Button
            type="button"
            size="sm"
            icon="chevronLeft"
            aria-label={t("Earlier")}
            disabled={startMs <= guideStart(now - GUIDE_PAST_MS)}
            onClick={() => go(startMs - hours * HOUR_MS)}
          />
          <Button
            type="button"
            size="sm"
            disabled={chosenStart === undefined}
            onClick={() => setChosenStart(undefined)}
          >
            {t("Now")}
          </Button>
          <Button
            type="button"
            size="sm"
            icon="chevronRight"
            aria-label={t("Later")}
            disabled={endMs >= now + GUIDE_FUTURE_MS}
            onClick={() => go(endMs)}
          />
          <div className="astrid-live__select">
            <Select
              aria-label={t("Day")}
              value={dayOf(startMs, timeZone)}
              onChange={(event) => {
                const index = days.findIndex((day) => dayOf(day, timeZone) === event.target.value);
                const day = days[index];
                // The same time of day, on the day that was picked.
                if (day !== undefined)
                  go(startMs + (index - dayIndex(days, startMs, timeZone)) * DAY_MS);
              }}
            >
              {days.map((day) => (
                <option key={dayOf(day, timeZone)} value={dayOf(day, timeZone)}>
                  {dayLabel(day, now, timeZone)}
                </option>
              ))}
            </Select>
          </div>
          {isBusy ? <Busy label={t("Loading guide")} /> : null}
        </div>
        {page ? <ChannelCount total={page.total} isPartial={page.isPartial} /> : null}
      </div>
      {list.error ? (
        <ListError message={list.error.message} retry={() => void list.reload()} />
      ) : !guide ? (
        list.loading ? (
          <GuideSkeleton />
        ) : null
      ) : list.rows.length === 0 ? (
        <NoChannels query={query} isPartial={guide.page.isPartial} clear={clear} view="guide" />
      ) : (
        <GuideView
          guide={{ ...guide, rows: guide.rows.map(withFavorite) }}
          hasMore={guide.page.hasMore}
          loadMore={list.loadMore}
          nowMs={now}
          actions={actions}
          busy={isBusy}
          openCell={(row, cell) => {
            if (cell.program && !cell.program.isUnlisted) {
              actions.openProgram({ channel: row.channel, now: cell.program });
            } else if (row.channel.isPlayable) {
              actions.watch(row.channel.id);
            }
          }}
        />
      )}
    </section>
  );
}

function dayIndex(days: number[], ms: number, timeZone?: string): number {
  return days.findIndex((day) => dayOf(day, timeZone) === dayOf(ms, timeZone));
}

function Busy({ label }: { label: string }) {
  return (
    <span className="astrid-live__busy" role="status" aria-label={label}>
      <Icon name="spinner" size={14} className="astrid-spin" />
    </span>
  );
}

function ChannelCount({ total, isPartial }: { total: number; isPartial: boolean }) {
  return (
    <span className="astrid-live__count" role="status">
      {isPartial ? (
        <>
          <Icon name="spinner" size={13} className="astrid-spin" />
          {t("Still searching…")}
        </>
      ) : total === 1 ? (
        t("1 channel")
      ) : (
        t("{count} channels", { count: total })
      )}
    </span>
  );
}

function ListError({ message, retry }: { message: string; retry: () => void }) {
  return (
    <StateView
      icon="warningCircle"
      title={t("Unable to load channels")}
      detail={message}
      retry={retry}
    />
  );
}

function NoChannels({
  query,
  isPartial,
  clear,
  view,
}: {
  query: LiveTVFilter;
  isPartial: boolean;
  view: string;
  clear: () => void;
}) {
  if (isPartial) return <ViewSkeleton view={view} />;
  if (query.favoritesOnly && !query.search && !query.programKind) {
    return (
      <StateView
        icon="heart"
        title={t("No favourite channels yet")}
        detail={t("Click the heart on a channel to add it here.")}
        action={{ label: t("Show all channels"), onClick: clear }}
      />
    );
  }
  const isFiltered = Object.values(query).some(Boolean);
  return isFiltered ? (
    <StateView
      icon="search"
      title={t("No channels match")}
      detail={t("Try a different search, or clear the filters.")}
      action={{ label: t("Show all channels"), onClick: clear }}
    />
  ) : (
    <StateView
      icon="liveTV"
      title={t("No channels yet")}
      detail={t("They'll show up here once your server admin adds some.")}
    />
  );
}
