// A compact segmented control: a row of mutually exclusive pill buttons, one
// selected at a time. Used for small fixed option sets (the Show-only
// Watched / Media filters, the synced chart's media and time window) where a
// native select feels heavy and hard to hit.
import { Fragment, forwardRef, useImperativeHandle, useRef } from "react";
import type { ComponentPropsWithoutRef, ReactNode } from "react";
import { useHeldDisabled } from "../../hooks/useHeldDisabled";
import { SelectionIndicator } from "./SelectionIndicator";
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
      <SegmentIndicator />
      {options.map((option) => {
        const selected = option.value === value;
        const button = (
          <SegmentButton
            aria-pressed={selected}
            aria-label={option.ariaLabel}
            disabled={option.disabled}
            onClick={() => {
              if (!selected) onChange(option.value);
            }}
          >
            {option.label}
          </SegmentButton>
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

/** One option. It keeps focus while the choice is being saved. */
const SegmentButton = forwardRef<HTMLButtonElement, ComponentPropsWithoutRef<"button">>(
  function SegmentButton({ disabled, onClick, ...props }, ref) {
    const button = useRef<HTMLButtonElement>(null);
    useImperativeHandle(ref, () => button.current as HTMLButtonElement);
    const { isHeld, props: disabledProps } = useHeldDisabled(button, disabled);
    return (
      <button
        {...props}
        {...disabledProps}
        ref={button}
        type="button"
        className="astrid-segmented__option"
        onClick={isHeld ? undefined : onClick}
      />
    );
  },
);

/** Tabs and value controls share the same visual selection, with distinct ARIA states. */
export function SegmentIndicator() {
  return (
    <SelectionIndicator
      className="astrid-segmented__indicator"
      itemSelector=".astrid-segmented__option"
      selectedSelector=':is([aria-pressed="true"], [aria-selected="true"])'
    />
  );
}
