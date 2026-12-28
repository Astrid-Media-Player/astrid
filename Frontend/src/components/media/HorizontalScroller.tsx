import { Tooltip } from "../common/Tooltip";
import { useCallback, useEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import { Icon } from "../common/Icon";
import { LiveItems } from "./LiveItems";
import { t } from "../../i18n";
import { prefersReducedMotion } from "../../utils/reducedMotion";

/** Slack for sub-pixel rounding, so a row that just fits reports no arrow. */
const SCROLL_TOLERANCE = 1;

/** Whether the row has content before or after what is visible. The edges are
 * read from the track's own scroll geometry: a row whose last card is only
 * partly hidden still reports an end to reach, and one within the tolerance of
 * its end does not. */
export function rowScrollEdges(track: HTMLDivElement): { left: boolean; right: boolean } {
  const content = track.scrollWidth;
  const container = track.clientWidth;
  const offset = Math.abs(track.scrollLeft);
  const canScroll = content > container + SCROLL_TOLERANCE;
  return {
    left: canScroll && offset > SCROLL_TOLERANCE,
    right: canScroll && offset + container < content - SCROLL_TOLERANCE,
  };
}

/** How far one arrow press moves: most of the visible row, snapping to items. */
function pageStep(track: HTMLDivElement, itemSelector: string): number {
  const step = track.clientWidth * 0.85;
  const item = track.querySelector<HTMLElement>(itemSelector);
  if (!item) return step;
  const style =
    typeof window.getComputedStyle === "function" ? window.getComputedStyle(track) : null;
  const gap = style ? Number.parseFloat(style.columnGap) || 0 : 0;
  const itemWidth = item.getBoundingClientRect().width + gap;
  if (!(itemWidth > 0)) return step;
  return Math.max(itemWidth, Math.floor(step / itemWidth) * itemWidth);
}

/**
 * A horizontally scrolling strip with the shared arrow behaviour: the track
 * hides its scrollbar, arrows sit over its edges and appear only while they
 * would move it (none at the start; only the backward arrow at the end).
 * Used by poster rows, the cast row and the seasons row.
 */
export function HorizontalScroller({
  className,
  trackClassName,
  itemSelector,
  itemCount,
  live,
  ariaLabel,
  role,
  children,
}: {
  className: string;
  /** The scrolling element's class name. */
  trackClassName: string;
  /** Selector for one item inside the track (used to measure the page step). */
  itemSelector: string;
  /** Changes when the items change so the edges are measured again. */
  itemCount: number;
  /** Animates live changes to the items (`LiveItems`). */
  live?: { ids: readonly string[]; revision?: number };
  ariaLabel: string;
  /** `list` when every item in the track is a `listitem`. */
  role?: "list";
  children: ReactNode;
}) {
  const trackRef = useRef<HTMLDivElement>(null);
  const [edges, setEdges] = useState({ left: false, right: false });

  const updateEdges = useCallback(() => {
    const track = trackRef.current;
    if (!track) return;
    const next = rowScrollEdges(track);
    setEdges((previous) =>
      previous.left === next.left && previous.right === next.right ? previous : next,
    );
  }, []);

  useEffect(() => {
    const track = trackRef.current;
    if (!track) return;
    updateEdges();
    track.addEventListener("scroll", updateEdges, { passive: true });
    // Items arrive after the first paint (and images after that); a resize of
    // the track or its items changes what is visible.
    const observer = typeof ResizeObserver !== "undefined" ? new ResizeObserver(updateEdges) : null;
    observer?.observe(track);
    for (const child of Array.from(track.children)) observer?.observe(child);
    track.addEventListener("load", updateEdges, true);
    window.addEventListener("resize", updateEdges);
    return () => {
      track.removeEventListener("scroll", updateEdges);
      track.removeEventListener("load", updateEdges, true);
      observer?.disconnect();
      window.removeEventListener("resize", updateEdges);
    };
  }, [itemCount, updateEdges]);

  const scrollByPage = (direction: -1 | 1) => {
    const track = trackRef.current;
    if (!track) return;
    track.scrollBy?.({
      left: direction * pageStep(track, itemSelector),
      behavior: prefersReducedMotion() ? "auto" : "smooth",
    });
  };

  return (
    <div className={`astrid-strip ${className}`} role="group" aria-label={ariaLabel}>
      <div className={`astrid-strip__track ${trackClassName}`} ref={trackRef} role={role}>
        {live ? (
          <LiveItems container={trackRef} ids={live.ids} revision={live.revision} axis="x">
            {children}
          </LiveItems>
        ) : (
          children
        )}
      </div>
      {edges.left ? (
        <Tooltip label={t("Scroll left")}>
          <button
            type="button"
            className="astrid-row__arrow"
            data-side="left"
            aria-label={t("Scroll left")}
            onClick={() => scrollByPage(-1)}
          >
            <Icon name="chevronLeft" size={15} />
          </button>
        </Tooltip>
      ) : null}
      {edges.right ? (
        <Tooltip label={t("Scroll right")}>
          <button
            type="button"
            className="astrid-row__arrow"
            data-side="right"
            aria-label={t("Scroll right")}
            onClick={() => scrollByPage(1)}
          >
            <Icon name="chevronRight" size={15} />
          </button>
        </Tooltip>
      ) : null}
    </div>
  );
}
