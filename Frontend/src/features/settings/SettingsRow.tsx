import { useId } from "react";
import { FieldDescriptionContext } from "../../components/forms/fieldDescription";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";
import type { ReactNode } from "react";
import { Switch } from "../../components/common/Switch";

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
  /** Names the row's buttons as a group, for actions such as "Sign out" that say
   * nothing about what they act on. */
  actionsLabel?: string;
  leading?: ReactNode;
  className?: string;
  controlClassName?: string;
}

export function SettingsRow({
  label,
  details,
  actionsLabel,
  leading,
  children,
  className = "",
  controlClassName = "",
  ...attributes
}: SettingsRowProps) {
  const detailsID = useId();
  return (
    <div className={`astrid-pref-row ${className}`.trim()} {...attributes}>
      {leading}
      <div className="astrid-pref-row__text">
        <SettingsLabel className="astrid-pref-row__label">{label}</SettingsLabel>
        {details ? (
          <div id={detailsID} className="astrid-pref-row__details">
            {details}
          </div>
        ) : null}
      </div>
      <FieldDescriptionContext.Provider value={details ? detailsID : undefined}>
        <div
          className={`astrid-pref-row__control ${controlClassName}`.trim()}
          role={actionsLabel ? "group" : undefined}
          aria-label={actionsLabel}
        >
          {children}
        </div>
      </FieldDescriptionContext.Provider>
    </div>
  );
}

/** A switch for something this Mac remembers rather than the server. */
export function ClientSwitchRow({
  label,
  detail,
  checked,
  disabled,
  "data-setting": setting,
  writing = false,
  onChange,
}: {
  label: string;
  detail: string;
  checked: boolean;
  disabled: boolean;
  "data-setting"?: string;
  writing?: boolean;
  onChange: (enabled: boolean) => void;
}) {
  return (
    <SettingsRow
      data-setting={setting}
      label={label}
      details={<span className="astrid-pref-row__detail">{detail}</span>}
      data-writing={writing || undefined}
    >
      <Switch checked={checked} disabled={disabled} label={label} onChange={onChange} />
    </SettingsRow>
  );
}

export function SavingStatus() {
  return (
    <span className="astrid-settings__saving" role="status">
      <Icon name="spinner" className="astrid-spin" size={13} />
      {t("Saving…")}
    </span>
  );
}
