import type { ReactNode } from "react";
import { t } from "../../i18n";
import { Button, type ButtonProps } from "./Button";
import { Icon, type IconName } from "./Icon";

/**
 * A full-area empty, unavailable or failure state.
 *
 * The pattern is deliberately spare: one standalone outline glyph, a short
 * title, a sentence that says what happened and what to expect, and a single
 * clear primary action (the retry when a failure is recoverable, or the one
 * step that moves the user on). A secondary text button is offered only where
 * a natural "go elsewhere" exists alongside the primary. No icon container,
 * no illustration chrome, no decorative gradients.
 */
export function StateView({
  icon,
  title,
  detail,
  retry,
  retryLabel,
  action,
  secondary,
  compact = false,
}: {
  icon: IconName;
  title: string;
  detail?: ReactNode;
  /** Recoverable failure: one primary "Try again" button. */
  retry?: () => void;
  /** Overrides the retry button's label where a more specific verb fits. */
  retryLabel?: string;
  /** The one primary action for an empty state (e.g. "Search titles"). */
  action?: Pick<ButtonProps, "busyLabel" | "className" | "disabled"> & {
    label: string;
    onClick: () => void;
  };
  /** An optional quiet second path (e.g. "Browse libraries"). */
  secondary?: { label: string; onClick: () => void };
  /** Tighter layout for dialog-sized slots. */
  compact?: boolean;
}) {
  const primary =
    action ?? (retry ? { label: retryLabel ?? t("Try again"), onClick: retry } : undefined);
  // Compact states sit in a dialog, under its own heading.
  const Title = compact ? "h3" : "h2";
  return (
    <div
      className="astrid-state"
      data-compact={compact || undefined}
      role={retry ? "alert" : "status"}
    >
      <span className="astrid-state__glyph" aria-hidden="true">
        <Icon name={icon} size={compact ? 24 : 32} />
      </span>
      <Title className="astrid-state__title">{title}</Title>
      {detail ? <span className="astrid-state__detail">{detail}</span> : null}
      {primary || secondary ? (
        <div className="astrid-state__actions">
          {primary ? (
            <Button
              type="button"
              variant="primary"
              className={action?.className}
              busyLabel={action?.busyLabel}
              disabled={action?.disabled}
              onClick={primary.onClick}
            >
              {primary.label}
            </Button>
          ) : null}
          {secondary ? (
            <Button type="button" variant="subtle" onClick={secondary.onClick}>
              {secondary.label}
            </Button>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
