import { SidebarIndicator, SidebarRow } from "./SidebarRow";
import { Tooltip } from "../common/Tooltip";
import type { ReactNode } from "react";
import type { IconName } from "../common/Icon";
import { CircularProgress } from "../common/CircularProgress";
import { ContextMenu, type ContextMenuProps } from "../menus/ContextMenu";
import { t } from "../../i18n";

export interface SidebarDestination {
  id: string;
  title: string;
  icon: IconName;
  /** Server destinations carry availability; local destinations omit it. */
  disabled?: boolean;
  /** A library action (scan, metadata refresh) is running for this row, or its
   * changes are arriving: draw the progress ring, turning, beside
   * the label. */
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
        onOpen?: ContextMenuProps["onOpen"];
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
  return (
    <nav
      className="astrid-sidebar"
      data-compact={compact || undefined}
      aria-label={t("Navigation")}
    >
      <div className="astrid-sidebar__scroll">
        <SidebarIndicator />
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
  destinationMenu,
  destinationAccessory,
}: {
  title?: string;
  destinations: SidebarDestination[];
  selectedID?: string | null;
  onSelect: (id: string) => void;
  compact: boolean;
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
            disabled={destination.disabled}
            label={compact ? (destination.activityLabel ?? destination.title) : undefined}
            clippedText={
              compact
                ? undefined
                : (row) => row.querySelector<HTMLElement>(".astrid-sidebar__label")
            }
          >
            <SidebarRow
              className="astrid-sidebar__row"
              icon={destination.icon}
              disabled={destination.disabled}
              availabilityBadge={destination.disabled !== undefined}
              selected={selected}
              aria-label={
                compact
                  ? [destination.title, destination.activityLabel].filter(Boolean).join(", ")
                  : undefined
              }
              aria-current={selected ? "page" : undefined}
              onClick={() => onSelect(destination.id)}
            >
              {!compact ? <span className="astrid-sidebar__label">{destination.title}</span> : null}
              {!accessory && (destination.busy || destination.progress !== undefined) ? (
                // The same ring for every kind of work, at the row's trailing
                // edge so the row's layout does not change.
                <Tooltip label={compact ? undefined : destination.activityLabel}>
                  <span className="astrid-sidebar__progress">
                    <CircularProgress
                      value={destination.progress ?? 0}
                      indeterminate={destination.busy || destination.progressIndeterminate}
                      size={14}
                      stroke={2}
                      label={destination.activityLabel}
                    />
                  </span>
                </Tooltip>
              ) : null}
            </SidebarRow>
          </Tooltip>
        );
        const menuRow = menu ? (
          <ContextMenu
            key={destination.id}
            items={menu.items}
            disabled={destination.disabled}
            onSelect={menu.onSelect}
            onOpen={menu.onOpen}
            surface="chrome"
          >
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
