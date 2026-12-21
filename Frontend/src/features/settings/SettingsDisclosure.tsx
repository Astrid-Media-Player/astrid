import { useId, useState, type ReactNode } from "react";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";
import { SettingsLabel } from "./SettingsRow";

interface Props {
  name: string;
  label?: string;
  reveal?: boolean;
  children: ReactNode;
}

// Like sidebar compactness, this is local presentation state. Search results
// bypass the disclosure without changing the user's last explicit choice.
export function SettingsDisclosure({ reveal, ...props }: Props) {
  return reveal ? <>{props.children}</> : <Disclosure key={props.name} {...props} />;
}

function Disclosure({ name, label = t("Advanced options"), children }: Props) {
  const id = useId();
  const storageKey = `astrid.settings.expanded.${name}`;
  const [expanded, setExpanded] = useState(() => {
    try {
      return window.localStorage.getItem(storageKey) === "1";
    } catch {
      return false;
    }
  });

  function toggle() {
    setExpanded(!expanded);
    try {
      window.localStorage.setItem(storageKey, expanded ? "0" : "1");
    } catch {
      // The control still works when WebKit storage is unavailable.
    }
  }

  return (
    <div className="astrid-settings-disclosure">
      <button type="button" aria-expanded={expanded} aria-controls={id} onClick={toggle}>
        <SettingsLabel>{label}</SettingsLabel>
        <Icon name={expanded ? "chevronDown" : "chevronRight"} size={14} />
      </button>
      <div id={id} hidden={!expanded}>
        {children}
      </div>
    </div>
  );
}
