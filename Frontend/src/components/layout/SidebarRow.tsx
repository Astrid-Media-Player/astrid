import { forwardRef, type ComponentPropsWithoutRef } from "react";
import { Icon, type IconName } from "../common/Icon";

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
      <Icon name={icon} size={18} weight={selected ? "fill" : "regular"} />
      {children}
    </button>
  );
});
