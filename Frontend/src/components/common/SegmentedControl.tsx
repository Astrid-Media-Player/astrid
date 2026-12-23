// A compact segmented control: a row of mutually exclusive pill buttons, one
// selected at a time. Used for small fixed option sets (the Show-only
// Watched / Media filters, the synced chart's media and time window) where a
// native select feels heavy and hard to hit.
import { Fragment, type ReactNode } from "react";
import { Tooltip } from "./Tooltip";

export interface SegmentedOption {
  value: string;
  label: ReactNode;
  disabled?: boolean;
  /** Accessible name when the visible label is icon-only. */
  ariaLabel?: string;
  /** Optional hover/focus tooltip describing an icon-only option. */
  tooltip?: string;
}

export function SegmentedControl({
  value,
  options,
  onChange,
  ariaLabel,
  className,
}: {
  value: string;
  options: SegmentedOption[];
  onChange: (next: string) => void;
  /** Accessible name for the group. */
  ariaLabel: string;
  className?: string;
}) {
  const classes = ["astrid-segmented", className].filter(Boolean).join(" ");
  return (
    <div className={classes} role="group" aria-label={ariaLabel}>
      {options.map((option) => {
        const selected = option.value === value;
        const button = (
          <button
            type="button"
            aria-pressed={selected}
            aria-label={option.ariaLabel}
            className="astrid-segmented__option"
            disabled={option.disabled}
            onClick={() => {
              if (!selected) onChange(option.value);
            }}
          >
            {option.label}
          </button>
        );
        if (!option.tooltip) return <Fragment key={option.value}>{button}</Fragment>;
        return (
          <Tooltip key={option.value} label={option.tooltip}>
            {button}
          </Tooltip>
        );
      })}
    </div>
  );
}
