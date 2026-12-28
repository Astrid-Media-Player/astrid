import type { ReactNode } from "react";
import { Icon } from "./Icon";

// Astrid's checkbox: a small square control accented with the brand colour for
// secondary boolean choices inside a form or settings row (such as "Apply to
// all devices"). Ordinary on/off settings use Switch or SwitchRow instead.
export function Checkbox({
  checked,
  indeterminate = false,
  disabled = false,
  label,
  onChange,
  className,
}: {
  checked: boolean;
  /** Some of what it stands for is on, and some is not. */
  indeterminate?: boolean;
  disabled?: boolean;
  /** Visible label text; also names the checkbox. */
  label: ReactNode;
  onChange: (next: boolean) => void;
  className?: string;
}) {
  return (
    <label
      className={["astrid-checkbox", className].filter(Boolean).join(" ")}
      data-disabled={disabled || undefined}
    >
      <input
        type="checkbox"
        className="astrid-checkbox__input"
        checked={checked}
        ref={(node) => {
          if (node) node.indeterminate = indeterminate;
        }}
        disabled={disabled}
        onChange={(event) => onChange(event.target.checked)}
      />
      <span className="astrid-checkbox__box" aria-hidden="true">
        {indeterminate ? (
          <Icon name="minus" size={12} />
        ) : checked ? (
          <Icon name="check" size={12} />
        ) : null}
      </span>
      <span className="astrid-checkbox__label">{label}</span>
    </label>
  );
}
