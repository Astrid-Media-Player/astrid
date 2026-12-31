import {
  useEffect,
  useRef,
  useState,
  type CSSProperties,
  type KeyboardEvent,
  type RefObject,
} from "react";
import type { LiveTVGuide, LiveTVGuideCell, LiveTVGuideRow } from "../../bridge/types";
import { PageContinuation } from "../../components/common/PageContinuation";
import { Skeleton } from "../../components/common/Skeleton";
import { Tooltip } from "../../components/common/Tooltip";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { Icon } from "../../components/common/Icon";
import { formatClock, t } from "../../i18n";
import { ChannelLogo } from "./ChannelLogo";
import { channelMenu, runChannelAction, type LiveTVActions } from "./LiveTVCard";
import { cellTitle, HALF_HOUR_MS, programBadge, timeRange } from "./liveTVText";

/** An hour narrower than this leaves half-hour programmes unreadable. */
const HOUR_WIDTH = 320;
const CHANNEL_WIDTH = 240;
/** A cell this small a share of the window cannot show its own title. */
const NARROW_CELL = 0.12;

/** How many hours of guide the page has room for, in half hours. */
export function guideHours(width: number): number {
  if (!(width > 0)) return 3;
  const hours = Math.floor(((width - CHANNEL_WIDTH) / HOUR_WIDTH) * 2) / 2;
  return Math.min(6, Math.max(1.5, hours));
}

export function useGuideHours(container: RefObject<HTMLElement | null>): number {
  const [hours, setHours] = useState(3);
  useEffect(() => {
    const element = container.current;
    if (!element || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(() => setHours(guideHours(element.clientWidth)));
    observer.observe(element);
    return () => observer.disconnect();
  }, [container]);
  return hours;
}

function halfHours(startMs: number, endMs: number): number[] {
  const marks: number[] = [];
  for (let mark = startMs; mark < endMs; mark += HALF_HOUR_MS) marks.push(mark);
  return marks;
}

const percent = (value: number) => `${value * 100}%`;

/** Programme widths that tile a row, as the loaded guide's do. */
const SKELETON_ROWS = [
  [34, 22, 44],
  [16, 50, 34],
  [50, 16, 34],
  [66, 34],
];

export function GuideSkeleton() {
  return (
    <div className="astrid-guide" role="status" aria-busy="true" aria-label={t("Loading guide")}>
      <div className="astrid-guide__ruler">
        <div />
        <div className="astrid-guide__track" />
      </div>
      {Array.from({ length: 10 }, (_, row) => (
        <div key={row} className="astrid-guide__row">
          <div className="astrid-guide__channel">
            <span className="astrid-guide__channel-number" />
            <Skeleton width={56} height={36} radius={6} />
            <Skeleton width="55%" height={13} radius={4} />
          </div>
          <div className="astrid-guide__track">
            {SKELETON_ROWS[row % SKELETON_ROWS.length]!.map((width, index, widths) => (
              <div
                key={index}
                className="astrid-guide__cell-slot"
                style={{
                  left: `${widths.slice(0, index).reduce((sum, part) => sum + part, 0)}%`,
                  width: `${width}%`,
                }}
              >
                <Skeleton height="100%" radius={6} />
              </div>
            ))}
          </div>
        </div>
      ))}
    </div>
  );
}

/** Moves focus between programmes: along a row, or to what is on beside it. */
function moveFocus(event: KeyboardEvent<HTMLDivElement>) {
  const keys = ["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"];
  if (!keys.includes(event.key)) return;
  const cell = (event.target as HTMLElement).closest<HTMLElement>("[data-guide-cell]");
  if (!cell) return;
  event.preventDefault();
  guideTarget(cell, event.key)?.focus();
}

export function guideTarget(cell: HTMLElement, key: string): HTMLElement | undefined {
  let row = cell.closest("[data-guide-row]");
  if (!row) return;
  const cellsIn = (element: Element) =>
    Array.from(element.querySelectorAll<HTMLElement>("[data-guide-cell]:enabled")).filter(
      (candidate) =>
        !candidate.closest("[hidden], [inert], [aria-hidden=true]") &&
        candidate.checkVisibility?.({ visibilityProperty: true }) !== false,
    );
  if (key === "ArrowLeft" || key === "ArrowRight") {
    const cells = cellsIn(row);
    const index = cells.indexOf(cell);
    return index < 0 ? undefined : cells[index + (key === "ArrowRight" ? 1 : -1)];
  }
  if (key !== "ArrowUp" && key !== "ArrowDown") return;
  const at = Number(cell.dataset.start);
  // Prefer the programme airing at this instant. Across a gap, compare
  // interval edges, with ties going to the upcoming programme.
  while (row) {
    row = key === "ArrowDown" ? row.nextElementSibling : row.previousElementSibling;
    if (!row?.matches("[data-guide-row]")) return;
    let closest: HTMLElement | undefined;
    let distance = Infinity;
    for (const other of cellsIn(row)) {
      const start = Number(other.dataset.start);
      const end = Number(other.dataset.end);
      if (start <= at && at < end) return other;
      const gap = Math.max(start - at, at - end);
      if (gap <= distance) {
        closest = other;
        distance = gap;
      }
    }
    if (closest) return closest;
  }
}

export function GuideView({
  guide,
  hasMore,
  loadMore,
  nowMs,
  actions,
  openCell,
  busy,
}: {
  guide: LiveTVGuide;
  hasMore: boolean;
  loadMore: () => Promise<{ items: readonly unknown[] } | undefined>;
  nowMs: number;
  actions: LiveTVActions;
  openCell: (row: LiveTVGuideRow, cell: LiveTVGuideCell) => void;
  /** Another window is on its way: this one stays up until it lands. */
  busy: boolean;
}) {
  const { startMs, endMs, page } = guide;
  const length = endMs - startMs;
  const place = (ms: number) => Math.min(1, Math.max(0, (ms - startMs) / length));
  const showsNow = nowMs >= startMs && nowMs < endMs;
  const gridRef = useRef<HTMLDivElement>(null);
  return (
    <>
      {/* biome-ignore lint/a11y/noStaticElementInteractions: arrow keys move between the buttons inside */}
      <div
        className="astrid-guide"
        ref={gridRef}
        data-busy={busy || undefined}
        aria-busy={busy}
        onKeyDown={moveFocus}
      >
        <div className="astrid-guide__ruler" aria-hidden="true">
          <div className="astrid-guide__corner" />
          <div className="astrid-guide__track">
            {halfHours(startMs, endMs).map((mark) => (
              <span
                key={mark}
                className="astrid-guide__mark"
                style={{ left: percent(place(mark)) }}
              >
                {formatClock(mark, page.timeZone)}
              </span>
            ))}
            {showsNow ? (
              <span className="astrid-guide__now-tag" style={{ left: percent(place(nowMs)) }} />
            ) : null}
          </div>
        </div>
        {guide.rows.map((row) => (
          <GuideRow
            key={row.channel.id}
            row={row}
            nowMs={nowMs}
            timeZone={page.timeZone}
            place={place}
            nowAt={showsNow ? place(nowMs) : undefined}
            actions={actions}
            openCell={openCell}
          />
        ))}
      </div>
      {hasMore ? <PageContinuation shown={guide.rows.length} loadMore={loadMore} /> : null}
    </>
  );
}

function GuideRow({
  row,
  nowMs,
  timeZone,
  place,
  nowAt,
  actions,
  openCell,
}: {
  row: LiveTVGuideRow;
  nowMs: number;
  timeZone: string;
  place: (ms: number) => number;
  nowAt?: number;
  actions: LiveTVActions;
  openCell: (row: LiveTVGuideRow, cell: LiveTVGuideCell) => void;
}) {
  const { channel, cells } = row;
  const now = cells.find((cell) => cell.startMs <= nowMs && nowMs < cell.endMs)?.program;
  const item = { channel, now };
  return (
    <div className="astrid-guide__row" data-guide-row role="group" aria-label={channel.name}>
      <ContextMenu
        items={channelMenu(item)}
        onSelect={(action) => runChannelAction(action, item, actions)}
      >
        <button
          type="button"
          className="astrid-guide__channel"
          aria-label={t("Watch {channel}", { channel: channel.name })}
          disabled={!channel.isPlayable}
          onClick={() => actions.watch(channel)}
        >
          <span className="astrid-guide__channel-number">{channel.number}</span>
          <ChannelLogo channel={channel} size="sm" />
          <span className="astrid-guide__channel-name">{channel.name}</span>
          {channel.isFavorite ? <Icon name="heart" size={13} weight="fill" /> : null}
        </button>
      </ContextMenu>
      <div className="astrid-guide__track">
        {nowAt === undefined ? null : (
          <span className="astrid-guide__now" style={{ left: percent(nowAt) }} aria-hidden="true" />
        )}
        {cells.map((cell) => {
          const left = place(cell.startMs);
          const width = place(cell.endMs) - left;
          if (width <= 0) return null;
          const isOn = cell.startMs <= nowMs && nowMs < cell.endMs && cell.kind !== "unavailable";
          const isListed = cell.kind !== "unavailable" && !cell.program?.isUnlisted;
          const title = cellTitle(cell);
          const program = cell.program;
          const times = program?.isUnlisted
            ? undefined
            : timeRange(program?.startMs ?? cell.startMs, program?.endMs ?? cell.endMs, timeZone);
          const label = [title, program?.detail, times, isOn && isListed && t("On now")]
            .filter(Boolean)
            .join(", ");
          const button = (
            <button
              type="button"
              className="astrid-guide__cell"
              data-guide-cell
              data-start={cell.startMs}
              data-end={cell.endMs}
              data-on={(isOn && isListed) || undefined}
              data-unlisted={!isListed || undefined}
              data-kind={cell.kind}
              data-past={cell.endMs <= nowMs || undefined}
              disabled={cell.kind === "unavailable"}
              aria-label={label}
              style={
                isOn && nowAt !== undefined
                  ? ({ "--elapsed": percent((nowAt - left) / width) } as CSSProperties)
                  : undefined
              }
              onClick={() => openCell(row, cell)}
            >
              <span className="astrid-guide__title">{title}</span>
              <span className="astrid-guide__detail">
                {isListed
                  ? [
                      program && programBadge(program),
                      formatClock(program?.startMs ?? cell.startMs, timeZone),
                      program?.detail,
                    ]
                      .filter(Boolean)
                      .join(" · ")
                  : null}
              </span>
            </button>
          );
          return (
            <div
              key={cell.startMs}
              className="astrid-guide__cell-slot"
              style={{ left: percent(left), width: percent(width) }}
            >
              {width < NARROW_CELL ? <Tooltip label={label}>{button}</Tooltip> : button}
            </div>
          );
        })}
      </div>
    </div>
  );
}
