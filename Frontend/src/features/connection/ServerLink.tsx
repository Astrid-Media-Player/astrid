import { useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { t } from "../../i18n";

/** Keep the port and reverse-proxy prefix that distinguish saved servers. */
export function serverLabel(address: string) {
  return address.replace(/^https?:\/\//i, "").replace(/\/$/, "");
}

export function ServerLink({
  address,
  activationURL,
  label,
}: {
  address: string;
  activationURL?: string;
  /** Text to show in place of the address. */
  label?: string;
}) {
  const bridge = useBridge();
  const [failed, setFailed] = useState(false);
  const destination = activationURL ?? address;
  const action = activationURL ? t("Open activation page") : t("Open Silo");
  return (
    <span className="astrid-server-link">
      <span className="astrid-server-link__address" dir="ltr">
        {label ?? (activationURL && address.startsWith("http://") ? address : serverLabel(address))}
      </span>
      <Tooltip label={address}>
        <a
          href={destination}
          aria-label={t("{action} in your browser at {address}", { action, address })}
          onClick={(event) => {
            event.preventDefault();
            setFailed(false);
            void bridge
              .send(Commands.openExternal, { url: destination })
              .catch(() => setFailed(true));
          }}
        >
          {action}
          <Icon name="externalLink" size={14} />
        </a>
      </Tooltip>
      {failed ? <span role="alert">{t("Couldn’t open this address.")}</span> : null}
    </span>
  );
}
