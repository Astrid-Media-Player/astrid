// A compact segmented control: a row of mutually exclusive pill buttons, one
// selected at a time. Used for small fixed option sets (the Show-only
// Watched / Media filters, the synced chart's media and time window) where a
// native select feels heavy and hard to hit.
import type { ReactNode } from "react";

export interface SegmentedOption {
  value: string;
  label: ReactNode;
  disabled?: boolean;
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
        return (
          <button
            key={option.value}
            type="button"
            aria-pressed={selected}
            className="astrid-segmented__option"
            disabled={option.disabled}
            onClick={() => {
              if (!selected) onChange(option.value);
            }}
          >
            {option.label}
          </button>
        );
      })}
    </div>
  );
}
