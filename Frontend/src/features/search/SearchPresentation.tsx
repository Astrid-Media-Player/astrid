import { memo, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { SearchState } from "../../bridge/types";
import { Spinner } from "../../components/common/Spinner";
import type { CommandState } from "../../hooks/useCommandState";
import { t } from "../../i18n";
import { type LiveTVMatches, LiveTVSearch } from "../liveTV";

// An arc needs enough time on screen to read as feedback when a reply lands
// just after the delay. Keep it mounted across overlapping requests.
const MINIMUM_HINT_MS = 200;
export const SEARCH_HINT_DELAY_MS = 200;
// Toolbar edits include Swift's 250 ms typing debounce in their wait budget.
export const PREVIEW_HINT_DELAY_MS = 450;

function useSearchFeedback(pending: boolean, request: string, delay: number, active: boolean) {
  const [shownAt, setShownAt] = useState<number>();
  useEffect(() => {
    if (!active) {
      setShownAt(undefined);
      return;
    }
    if (pending && shownAt === undefined) {
      const timer = window.setTimeout(() => setShownAt(performance.now()), delay);
      return () => window.clearTimeout(timer);
    }
    if (!pending && shownAt !== undefined) {
      const remaining = MINIMUM_HINT_MS - (performance.now() - shownAt);
      if (remaining <= 0) {
        setShownAt(undefined);
        return;
      }
      const timer = window.setTimeout(() => setShownAt(undefined), remaining);
      return () => window.clearTimeout(timer);
    }
  }, [active, pending, request, delay, shownAt]);
  return active && shownAt !== undefined;
}

export function SearchProgress({ className }: { className?: string }) {
  return (
    <span className={className} role="status">
      <Spinner />
      {t("Searching…")}
    </span>
  );
}

interface ChannelSnapshot {
  query: string;
  matches: LiveTVMatches;
}

const NO_CHANNELS: LiveTVMatches = { items: [], total: 0, settled: true };
const AWAITING_CHANNELS: LiveTVMatches = { ...NO_CHANNELS, settled: false, isDue: true };

// Channel reads can remount per query without remounting the result rows or
// the loading indicator. Their snapshots are handed to the same display as
// the catalogue answer.
const ChannelReader = memo(function ChannelReader({
  query,
  limit,
  onMatches,
}: {
  query: string;
  limit: number;
  onMatches: (snapshot: ChannelSnapshot) => void;
}) {
  return (
    <LiveTVSearch query={query} limit={limit} enabled>
      {(matches) => <ReportMatches query={query} matches={matches} report={onMatches} />}
    </LiveTVSearch>
  );
});

function ReportMatches({
  query,
  matches,
  report,
}: ChannelSnapshot & { report: (snapshot: ChannelSnapshot) => void }) {
  useLayoutEffect(() => report({ query, matches }), [query, matches, report]);
  return null;
}

export function useSearchChannels(query: string | undefined, enabled: boolean, limit: number) {
  const [snapshot, setSnapshot] = useState<ChannelSnapshot>();
  useLayoutEffect(() => {
    setSnapshot((previous) => (enabled && previous?.query === query ? previous : undefined));
  }, [enabled, query]);
  const currentMatches = snapshot?.query === query ? snapshot?.matches : undefined;
  return {
    channelReader:
      enabled && query ? (
        <ChannelReader query={query} limit={limit} onMatches={setSnapshot} />
      ) : null,
    matches: enabled ? (currentMatches ?? AWAITING_CHANNELS) : NO_CHANNELS,
  };
}

interface SearchAnswer {
  data?: SearchState;
  error?: CommandState<SearchState>["error"];
  matches: LiveTVMatches;
}

export function useSearchPresentation(
  search: Pick<CommandState<SearchState>, "data" | "error" | "settled">,
  matches: LiveTVMatches,
  request: string,
  hintDelay: number,
  active = true,
) {
  const { data, error, settled } = search;
  const hasCatalogueRows = Boolean(data?.items.length || data?.people.length || data?.hasMore);
  const failed = Boolean(error || data?.failure);
  const awaitingChannels = !failed && (matches.isDue || (!hasCatalogueRows && !matches.settled));
  const pending = !settled || awaitingChannels;
  const loading = useSearchFeedback(pending, request, hintDelay, active);
  const current: SearchAnswer | undefined =
    active && !pending && !loading ? { data, error, matches } : undefined;
  const previous = useRef<SearchAnswer>();
  useLayoutEffect(() => {
    if (!active) previous.current = undefined;
    else if (current) {
      previous.current =
        !failed && (hasCatalogueRows || matches.items.length) ? current : undefined;
    }
  }, [active, current, failed, hasCatalogueRows, matches.items.length]);

  return {
    answer: active ? (current ?? previous.current) : undefined,
    isCurrent: current !== undefined,
    loading,
    pending: active && pending,
  };
}
