import type { ReactNode } from "react";

interface RowProps {
  label: ReactNode;
  children: ReactNode;
}

export function SettingsLabel({
  children,
  className = "",
}: {
  children: ReactNode;
  className?: string;
}) {
  return <span className={`astrid-settings-label ${className}`.trim()}>{children}</span>;
}

// Preserve definition-list semantics for account, profile and server fields.
export function SettingsFact({
  label,
  children,
  field,
  mono,
}: RowProps & { field?: boolean; mono?: boolean }) {
  return (
    <div
      className={
        field ? "astrid-settings-fact astrid-settings-fact--field" : "astrid-settings-fact"
      }
    >
      <dt>
        <SettingsLabel>{label}</SettingsLabel>
      </dt>
      <dd data-mono={mono || undefined}>{children}</dd>
    </div>
  );
}

interface SettingsRowProps extends RowProps {
  details?: ReactNode;
  leading?: ReactNode;
  className?: string;
  controlClassName?: string;
}

export function SettingsRow({
  label,
  details,
  leading,
  children,
  className = "",
  controlClassName = "",
  ...attributes
}: SettingsRowProps) {
  return (
    <div className={`astrid-pref-row ${className}`.trim()} {...attributes}>
      {leading}
      <div className="astrid-pref-row__text">
        <SettingsLabel className="astrid-pref-row__label">{label}</SettingsLabel>
        {details}
      </div>
      <div className={`astrid-pref-row__control ${controlClassName}`.trim()}>{children}</div>
    </div>
  );
}
