// A setting row: a title and a short description on the left, a toggle switch
// on the right. Used where a boolean option sits inside a form (collection
// sharing, the library tab switch) instead of a small checkbox.
import { useId } from "react";
import { FieldDescriptionContext } from "../forms/fieldDescription";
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
  const detailID = useId();
  return (
    <div className="astrid-switch-row" data-disabled={disabled || undefined}>
      <div className="astrid-switch-row__text">
        <span className="astrid-switch-row__title">{title}</span>
        {detail ? (
          <span id={detailID} className="astrid-switch-row__detail">
            {detail}
          </span>
        ) : null}
      </div>
      <FieldDescriptionContext.Provider value={detail ? detailID : undefined}>
        <Switch checked={checked} disabled={disabled} label={title} onChange={onChange} />
      </FieldDescriptionContext.Provider>
    </div>
  );
}
