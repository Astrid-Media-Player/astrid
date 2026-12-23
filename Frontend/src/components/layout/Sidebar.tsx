import { SidebarRow } from "./SidebarRow";
import { Tooltip } from "../common/Tooltip";
import { useLayoutEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import { Icon, type IconName } from "../common/Icon";
import { CircularProgress } from "../common/CircularProgress";
import { ContextMenu } from "../menus/ContextMenu";
import { t } from "../../i18n";

export interface SidebarDestination {
  id: string;
  title: string;
  icon: IconName;
  /** A library action (scan, metadata refresh) is running for this row: draw
   * a subtle active-operation spinner beside the label. */
  busy?: boolean;
  /** Download activity fraction (0..1); shows a subtle progress ring. */
  progress?: number;
  /** True when active work has no known fraction yet. */
  progressIndeterminate?: boolean;
  /** The accessible label describing that active operation or progress. */
  activityLabel?: string;
}

export interface SidebarGroup {
  title?: string;
  /** The group's role: the pinned items (drawn directly under Home) or the
   * ordinary visible items. */
  kind?: "pinned" | "visible";
  destinations: SidebarDestination[];
}

export interface SidebarProps {
  /** The Home destination; always first. */
  home: SidebarDestination;
  /** The household's libraries, listed directly under Home (no heading). */
  libraries?: SidebarDestination[];
  /** The other pages, set apart below the libraries by a gap. */
  secondary?: SidebarDestination[];
  /**
   * The arranged sidebar (pins, order, hidden items): Home is still far to
   * the left, these groups follow in the given order and replace the default
   * `libraries`/`secondary` grouping.
   */
  groups?: SidebarGroup[];
  /** Right-click menu for a destination row: the actions it offers (pin,
   * hide, …) and what each does. Rows without a menu just select. */
  destinationMenu?: (destination: SidebarDestination) =>
    | {
        items: {
          id: string;
          label: string;
          icon?: IconName;
          disabled?: boolean;
          separatorBefore?: boolean;
        }[];
        onSelect: (action: string) => void;
      }
    | undefined;
  /** The currently selected destination id. */
  selectedID?: string | null;
  onSelect: (id: string) => void;
  /** Compact = collapsed rail of icons (the native 72pt rail). */
  compact?: boolean;
  /** Footer content (the account / profile control). */
  footer?: ReactNode;
  /**
   * Optional trailing control for a destination row (for example the
   * clickable download activity indicator). It is rendered beside the row
   * button rather than inside it, so activating it never selects the row and
   * the row keeps its normal navigation click target.
   */
  destinationAccessory?: (destination: SidebarDestination) => ReactNode;
}

interface PillRect {
  top: number;
  left: number;
  width: number;
  height: number;
}

/**
 * The app's navigation sidebar, mirroring the native `MainShell` sidebar:
 * Home at the top, the libraries directly below it, then the other pages
 * separated by a gap.
 *
 * The selected item is marked by a floating pill behind the rows; when the
 * selection changes the pill glides from the old row to the new one on the
 * shared settle curve, while the rows' icons and labels colour in place.
 */
export function Sidebar({
  home,
  libraries = [],
  secondary = [],
  selectedID,
  onSelect,
  compact = false,
  footer,
  groups,
  destinationMenu,
  destinationAccessory,
}: SidebarProps) {
  const scrollRef = useRef<HTMLDivElement>(null);
  const rowRefs = useRef(new Map<string, HTMLButtonElement>());
  const [pill, setPill] = useState<PillRect | null>(null);
  // Whether the pill has been placed once: the first placement appears
  // without travelling from 0,0; later ones glide from the previous position.
  const hasPlaced = useRef(false);

  const registerRow = (id: string) => (element: HTMLButtonElement | null) => {
    if (element) {
      rowRefs.current.set(id, element);
    } else {
      rowRefs.current.delete(id);
    }
  };

  // Measure the selected row relative to the scrolling list and move the pill.
  useLayoutEffect(() => {
    const measure = () => {
      const scroller = scrollRef.current;
      const row = selectedID ? rowRefs.current.get(selectedID) : undefined;
      if (!scroller || !row) {
        setPill(null);
        hasPlaced.current = false;
        return;
      }
      const scrollerRect = scroller.getBoundingClientRect();
      const rowRect = row.getBoundingClientRect();
      const next: PillRect = {
        top: rowRect.top - scrollerRect.top + scroller.scrollTop,
        left: rowRect.left - scrollerRect.left + scroller.scrollLeft,
        width: rowRect.width,
        height: rowRect.height,
      };
      setPill((previous) =>
        previous &&
        previous.top === next.top &&
        previous.left === next.left &&
        previous.width === next.width &&
        previous.height === next.height
          ? previous
          : next,
      );
      hasPlaced.current = true;
    };
    measure();
    // Rows move when the sidebar collapses/expands, when libraries load, or
    // when the window resizes: re-measure on any of those. Observing every
    // row also catches width/height changes while the sidebar transitions.
    const observer = typeof ResizeObserver !== "undefined" ? new ResizeObserver(measure) : null;
    if (scrollRef.current) observer?.observe(scrollRef.current);
    rowRefs.current.forEach((row) => observer?.observe(row));
    window.addEventListener("resize", measure);
    return () => {
      observer?.disconnect();
      window.removeEventListener("resize", measure);
    };
  }, [selectedID, compact, home, libraries.length, secondary.length, groups]);

  return (
    <nav
      className="astrid-sidebar"
      data-compact={compact || undefined}
      aria-label={t("Navigation")}
    >
      <div className="astrid-sidebar__scroll" ref={scrollRef}>
        {/* The floating selection indicator behind the rows. */}
        <span
          className="astrid-sidebar__pill"
          aria-hidden="true"
          data-ready={pill && hasPlaced.current ? true : undefined}
          style={
            pill
              ? {
                  transform: `translate(${pill.left}px, ${pill.top}px)`,
                  width: pill.width,
                  height: pill.height,
                }
              : undefined
          }
        />
        {/* Home and the items below it share one list so Home is grouped with
            the navigation instead of floating in a separate block. */}
        {groups ? (
          groups.map((group, index) => {
            const destinations = index === 0 ? [home, ...group.destinations] : group.destinations;
            return (
              <div
                key={group.kind ?? index}
                className={
                  index > 0 && group.kind === "visible" ? "astrid-sidebar__secondary" : undefined
                }
                data-group={group.kind}
              >
                <SidebarGroupList
                  title={index === 0 ? undefined : group.title}
                  destinations={destinations}
                  selectedID={selectedID}
                  onSelect={onSelect}
                  compact={compact}
                  registerRow={registerRow}
                  destinationMenu={destinationMenu}
                  destinationAccessory={destinationAccessory}
                />
              </div>
            );
          })
        ) : (
          <>
            <SidebarGroupList
              destinations={libraries.length > 0 ? [home, ...libraries] : [home]}
              selectedID={selectedID}
              onSelect={onSelect}
              compact={compact}
              registerRow={registerRow}
              destinationMenu={destinationMenu}
              destinationAccessory={destinationAccessory}
            />
            {secondary.length > 0 ? (
              <div className="astrid-sidebar__secondary">
                <SidebarGroupList
                  destinations={secondary}
                  selectedID={selectedID}
                  onSelect={onSelect}
                  compact={compact}
                  registerRow={registerRow}
                  destinationMenu={destinationMenu}
                  destinationAccessory={destinationAccessory}
                />
              </div>
            ) : null}
          </>
        )}
      </div>
      {footer ? <div className="astrid-sidebar__footer">{footer}</div> : null}
    </nav>
  );
}

function SidebarGroupList({
  title,
  destinations,
  selectedID,
  onSelect,
  compact,
  registerRow,
  destinationMenu,
  destinationAccessory,
}: {
  title?: string;
  destinations: SidebarDestination[];
  selectedID?: string | null;
  onSelect: (id: string) => void;
  compact: boolean;
  registerRow: (id: string) => (element: HTMLButtonElement | null) => void;
  destinationMenu?: SidebarProps["destinationMenu"];
  destinationAccessory?: SidebarProps["destinationAccessory"];
}) {
  return (
    <div className="astrid-sidebar__group">
      {title && !compact ? <div className="astrid-sidebar__heading">{title}</div> : null}
      {destinations.map((destination) => {
        const selected = destination.id === selectedID;
        const menu = destinationMenu?.(destination);
        const accessory = destinationAccessory?.(destination);
        const row = (
          <Tooltip
            key={destination.id}
            label={compact ? (destination.activityLabel ?? destination.title) : undefined}
          >
            <SidebarRow
              ref={registerRow(destination.id)}
              className="astrid-sidebar__row"
              icon={destination.icon}
              selected={selected}
              aria-label={compact ? destination.title : undefined}
              aria-current={selected ? "page" : undefined}
              aria-haspopup={menu ? "menu" : undefined}
              onClick={() => onSelect(destination.id)}
            >
              {!compact ? <span className="astrid-sidebar__label">{destination.title}</span> : null}
              {!accessory && destination.progress !== undefined ? (
                <Tooltip label={compact ? undefined : destination.activityLabel}>
                  <span className="astrid-sidebar__progress">
                    <CircularProgress
                      value={destination.progress}
                      indeterminate={destination.progressIndeterminate}
                      size={14}
                      stroke={2}
                      label={destination.activityLabel}
                    />
                  </span>
                </Tooltip>
              ) : !accessory && destination.busy ? (
                // A library action (Scan Library Files / Refresh All Metadata)
                // is running: a restrained spinner sits at the row's trailing
                // edge without changing the row's layout.
                <Tooltip label={compact ? undefined : destination.activityLabel}>
                  <span
                    className="astrid-sidebar__busy"
                    role="status"
                    aria-label={destination.activityLabel}
                  >
                    <Icon name="spinner" size={13} className="astrid-spin" />
                  </span>
                </Tooltip>
              ) : null}
            </SidebarRow>
          </Tooltip>
        );
        const menuRow = menu ? (
          <ContextMenu key={destination.id} items={menu.items} onSelect={menu.onSelect}>
            {row}
          </ContextMenu>
        ) : (
          row
        );
        if (!accessory) return menuRow;
        return (
          <div key={destination.id} className="astrid-sidebar__item" data-has-accessory>
            {menuRow}
            <div className="astrid-sidebar__accessory">{accessory}</div>
          </div>
        );
      })}
    </div>
  );
}
