import { Tooltip } from "./Tooltip";
import { forwardRef } from "react";
import type { ButtonHTMLAttributes, ReactNode } from "react";
import { ContextMenu, type ContextMenuProps } from "../menus/ContextMenu";
import { Icon, type IconName, type IconProps } from "./Icon";

export type ButtonVariant = "default" | "primary" | "subtle" | "destructive";
export type ButtonSize = "sm" | "md" | "lg";

export interface ButtonProps extends ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: ButtonVariant;
  size?: ButtonSize;
  /** Leading icon by semantic name. */
  icon?: IconName;
  iconWeight?: IconProps["weight"];
  children?: ReactNode;
  /** Adds a separate menu trigger. Supply a localized label for the chevron. */
  menu?: Pick<ContextMenuProps, "items" | "onSelect" | "itemDetail"> & { label: string };
}

/** The forwarded ref and native button attributes belong to the main action. */
export const Button = forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { variant = "default", size = "md", icon, iconWeight, className, children, menu, title, ...rest },
  ref,
) {
  const iconOnly = icon !== undefined && (children === undefined || children === null);
  const classes = ["astrid-button", className].filter(Boolean).join(" ");
  const action = (
    <button
      ref={ref}
      className={classes}
      data-variant={variant}
      data-size={size}
      data-icon-only={iconOnly || undefined}
      {...rest}
    >
      {icon ? (
        <Icon name={icon} weight={iconWeight} size={size === "sm" ? 16 : size === "lg" ? 20 : 18} />
      ) : null}
      {children}
    </button>
  );
  const tooltip = title ?? (iconOnly ? rest["aria-label"] : undefined);
  const mainAction = tooltip ? <Tooltip label={tooltip}>{action}</Tooltip> : action;
  if (!menu?.items.length) return mainAction;

  const { label, ...options } = menu;
  return (
    <div className="astrid-split-button">
      {mainAction}
      <ContextMenu trigger="trigger" {...options} disabled={rest.disabled}>
        {(expanded) => (
          <Tooltip label={label}>
            <button
              type="button"
              className="astrid-button astrid-split-button__trigger"
              data-variant={variant}
              data-size={size}
              disabled={rest.disabled}
              aria-label={label}
              aria-haspopup="menu"
              aria-expanded={expanded}
            >
              <Icon name="chevronDown" size={size === "lg" ? 16 : 14} />
            </button>
          </Tooltip>
        )}
      </ContextMenu>
    </div>
  );
});
