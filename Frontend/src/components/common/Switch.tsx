// A macOS-style toggle switch for boolean settings: a pill track with a round
// thumb that slides across, accented when on. Used by the Settings page and
// the new-profile dialog.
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
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      className="astrid-switch"
      data-on={checked || undefined}
      disabled={disabled}
      onClick={() => onChange(!checked)}
    >
      <span className="astrid-switch__thumb" aria-hidden="true" />
    </button>
  );
}
