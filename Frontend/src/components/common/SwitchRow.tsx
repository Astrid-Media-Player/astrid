// A setting row: a title and a short description on the left, a toggle switch
// on the right. Used where a boolean option sits inside a form (collection
// sharing, the library tab switch) instead of a small checkbox.
import { Switch } from "./Switch";

export function SwitchRow({
  title,
  detail,
  checked,
  disabled = false,
  onChange,
}: {
  title: string;
  detail?: string;
  checked: boolean;
  disabled?: boolean;
  onChange: (next: boolean) => void;
}) {
  return (
    <div className="astrid-switch-row" data-disabled={disabled || undefined}>
      <div className="astrid-switch-row__text">
        <span className="astrid-switch-row__title">{title}</span>
        {detail ? <span className="astrid-switch-row__detail">{detail}</span> : null}
      </div>
      <Switch checked={checked} disabled={disabled} label={title} onChange={onChange} />
    </div>
  );
}
