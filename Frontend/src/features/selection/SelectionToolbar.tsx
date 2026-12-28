import type { ReactNode } from "react";
import { Button } from "../../components/common/Button";
import type { IconName } from "../../components/common/Icon";
import { ContextMenu, type ContextMenuItem } from "../../components/menus/ContextMenu";
import type { Selection } from "../../hooks/useSelection";
import { formatCount, t } from "../../i18n";

export interface SelectionAction {
  id: string;
  label: string;
  icon?: IconName;
  destructive?: boolean;
  /** Why the action does not suit this selection. It is shown, but does nothing. */
  unavailable?: string;
  onSelect: () => void;
}

/** The button that turns selection mode on, for a page's own toolbar. */
export function SelectButton({ selection }: { selection: Selection<unknown> }) {
  return (
    <Button type="button" size="sm" icon="checkCircle" onClick={selection.start}>
      {t("Select")}
    </Button>
  );
}

/** Holds a page's toolbar and puts the selection bar over it. The toolbar keeps
 * its place underneath, so nothing below moves when selection starts or ends. */
export function SelectionSlot({
  active,
  bar,
  children,
}: {
  active: boolean;
  bar: ReactNode;
  children: ReactNode;
}) {
  return (
    <div className="astrid-selection-slot" data-active={active || undefined}>
      <div className="astrid-selection-slot__page" {...(active ? { inert: "" } : {})}>
        {children}
      </div>
      {active ? bar : null}
    </div>
  );
}

/** How many titles are selected and what can be done with them. */
export function SelectionBar({
  selection,
  actions,
  moreActions = [],
  busy = false,
  hasMore = false,
  children,
}: {
  selection: Selection<unknown>;
  actions: SelectionAction[];
  /** Less common actions, behind the ⋯ menu. */
  moreActions?: SelectionAction[];
  busy?: boolean;
  /** The list goes on past what is loaded, which Select all does not reach. */
  hasMore?: boolean;
  /** Page controls that stay useful while selecting, such as the layout. */
  children?: ReactNode;
}) {
  const count = selection.selected.length;
  const idle = count === 0 || busy;
  const menu: ContextMenuItem[] = moreActions.map((action) => ({
    id: action.id,
    label: action.label,
    icon: action.icon,
    destructive: action.destructive,
    disabled: action.unavailable !== undefined,
    separatorBefore: action.destructive,
  }));
  const reasons = Object.fromEntries(
    moreActions.flatMap(({ id, unavailable }) => (unavailable ? [[id, unavailable]] : [])),
  );
  return (
    <div className="astrid-selection-bar" role="toolbar" aria-label={t("Selection")}>
      <strong className="astrid-selection-bar__count" role="status">
        {t("{count} selected", { count: formatCount(count) })}
      </strong>
      <Button
        type="button"
        size="sm"
        variant="subtle"
        title={hasMore ? t("Selects the titles loaded so far") : undefined}
        disabled={busy || selection.allSelected}
        onClick={selection.selectAll}
      >
        {t("Select all")}
      </Button>
      <span className="astrid-selection-bar__divider" aria-hidden="true" />
      {actions.map((action) => (
        <Button
          key={action.id}
          type="button"
          size="sm"
          icon={action.icon}
          variant={action.destructive ? "destructive" : "default"}
          title={idle ? undefined : action.unavailable}
          disabled={idle}
          aria-disabled={action.unavailable !== undefined || undefined}
          onClick={action.unavailable === undefined ? action.onSelect : undefined}
        >
          {action.label}
        </Button>
      ))}
      {menu.length > 0 ? (
        <ContextMenu
          trigger="trigger"
          disabled={idle}
          items={menu}
          itemDetail={reasons}
          onSelect={(id) => moreActions.find((action) => action.id === id)?.onSelect()}
        >
          {(expanded) => (
            <Button
              type="button"
              size="sm"
              icon="more"
              aria-label={t("More actions")}
              aria-haspopup="menu"
              aria-expanded={expanded}
              disabled={idle}
            />
          )}
        </ContextMenu>
      ) : null}
      <div className="astrid-selection-bar__end">
        {children}
        <Button type="button" size="sm" onClick={selection.end}>
          {t("Done")}
        </Button>
      </div>
    </div>
  );
}
