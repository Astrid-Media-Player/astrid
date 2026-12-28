import { Tooltip } from "./Tooltip";
import { forwardRef, useImperativeHandle, useRef } from "react";
import type { ButtonHTMLAttributes, ReactNode } from "react";
import { ContextMenu, type ContextMenuProps } from "../menus/ContextMenu";
import { useHeldDisabled } from "../../hooks/useHeldDisabled";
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
  {
    variant = "default",
    size = "md",
    icon,
    iconWeight,
    className,
    children,
    menu,
    title,
    disabled,
    onClick,
    ...rest
  },
  ref,
) {
  const button = useRef<HTMLButtonElement>(null);
  useImperativeHandle(ref, () => button.current as HTMLButtonElement);
  const { isHeld, props: disabledProps } = useHeldDisabled(button, disabled);
  const iconOnly = icon !== undefined && (children === undefined || children === null);
  const classes = ["astrid-button", className].filter(Boolean).join(" ");
  const action = (
    <button
      ref={button}
      className={classes}
      data-variant={variant}
      data-size={size}
      data-icon-only={iconOnly || undefined}
      {...rest}
      {...disabledProps}
      onClick={isHeld ? (event) => event.preventDefault() : onClick}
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
      <ContextMenu trigger="trigger" {...options} disabled={disabled}>
        {(expanded) => (
          <Tooltip label={label}>
            <button
              type="button"
              className="astrid-button astrid-split-button__trigger"
              data-variant={variant}
              data-size={size}
              disabled={disabled}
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
