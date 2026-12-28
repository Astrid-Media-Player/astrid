// A macOS-style toggle switch for boolean settings: a pill track with a round
// thumb that slides across, accented when on. Used by the Settings page and
// the new-profile dialog.
import { useRef } from "react";
import { useHeldDisabled } from "../../hooks/useHeldDisabled";
import { useFieldDescription } from "../forms/fieldDescription";

export function Switch({
  checked,
  disabled = false,
  label,
  onChange,
}: {
  checked: boolean;
  disabled?: boolean;
  /** Accessible name for the switch. */
  label: string;
  onChange: (next: boolean) => void;
}) {
  const button = useRef<HTMLButtonElement>(null);
  const { isHeld, props: disabledProps } = useHeldDisabled(button, disabled);
  const description = useFieldDescription();
  return (
    <button
      ref={button}
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      aria-describedby={description}
      className="astrid-switch"
      data-on={checked || undefined}
      {...disabledProps}
      onClick={() => {
        if (!isHeld) onChange(!checked);
      }}
    >
      <span className="astrid-switch__thumb" aria-hidden="true" />
    </button>
  );
}
