import { SidebarRow } from "./SidebarRow";
import { Tooltip } from "../common/Tooltip";
import type { ReactNode } from "react";
import { Icon, type IconName } from "../common/Icon";
import { ContextMenu } from "../menus/ContextMenu";
import { t } from "../../i18n";

export interface SidebarDestination {
  id: string;
  title: string;
  icon: IconName;
  /** A library action (scan, metadata refresh) is running for this row: draw
   * a subtle active-operation spinner beside the label. */
  busy?: boolean;
  /** The accessible label describing that active operation. */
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
}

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
}: SidebarProps) {
  return (
    <nav
      className="astrid-sidebar"
      data-compact={compact || undefined}
      aria-label={t("Navigation")}
    >
      <div className="astrid-sidebar__scroll">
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
            />
            {secondary.length > 0 ? (
              <div className="astrid-sidebar__secondary">
                <SidebarGroupList
                  destinations={secondary}
                  selectedID={selectedID}
                  onSelect={onSelect}
                  compact={compact}
                  destinationMenu={destinationMenu}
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
}: {
  title?: string;
  destinations: SidebarDestination[];
  selectedID?: string | null;
  onSelect: (id: string) => void;
  compact: boolean;
  destinationMenu?: SidebarProps["destinationMenu"];
}) {
  return (
    <div className="astrid-sidebar__group">
      {title && !compact ? <div className="astrid-sidebar__heading">{title}</div> : null}
      {destinations.map((destination) => {
        const selected = destination.id === selectedID;
        const menu = destinationMenu?.(destination);
        const row = (
          <Tooltip
            key={destination.id}
            label={compact ? (destination.activityLabel ?? destination.title) : undefined}
          >
            <SidebarRow
              className="astrid-sidebar__row"
              icon={destination.icon}
              selected={selected}
              aria-label={compact ? destination.title : undefined}
              aria-current={selected ? "page" : undefined}
              aria-haspopup={menu ? "menu" : undefined}
              onClick={() => onSelect(destination.id)}
            >
              {!compact ? <span className="astrid-sidebar__label">{destination.title}</span> : null}
              {destination.busy ? (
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
        if (!menu) return row;
        return (
          <ContextMenu key={destination.id} items={menu.items} onSelect={menu.onSelect}>
            {row}
          </ContextMenu>
        );
      })}
    </div>
  );
}
