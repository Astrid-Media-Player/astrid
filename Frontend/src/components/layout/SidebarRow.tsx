import { forwardRef, type ComponentPropsWithoutRef } from "react";
import { SelectionIndicator } from "../common/SelectionIndicator";
import { Icon, type IconName } from "../common/Icon";

export const SIDEBAR_ICON_SIZE = 18;

interface SidebarRowProps extends ComponentPropsWithoutRef<"button"> {
  icon: IconName;
  selected: boolean;
}

/** Shared presentation for navigation links and sidebar tabs. */
export const SidebarRow = forwardRef<HTMLButtonElement, SidebarRowProps>(function SidebarRow(
  { icon, selected, className, children, ...props },
  ref,
) {
  return (
    <button
      {...props}
      ref={ref}
      type="button"
      className={`astrid-nav-row ${className ?? ""}`}
      data-selected={selected || undefined}
    >
      <Icon name={icon} size={SIDEBAR_ICON_SIZE} weight={selected ? "fill" : "regular"} />
      {children}
    </button>
  );
});

export function SidebarIndicator() {
  return (
    <SelectionIndicator
      className="astrid-sidebar__pill"
      itemSelector=".astrid-nav-row"
      selectedSelector="[data-selected]"
    />
  );
}
