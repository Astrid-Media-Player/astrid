import { Commands } from "../../bridge/types";
import { useConnectionCheck } from "../../hooks/useConnectionCheck";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";

/** Only native restoration removes the banner. A late retry reply belongs
 * to the mounted outage that started it. */
export function ConnectionBanner() {
  const { status, checking, checkConnection } = useConnectionCheck(Commands.connectionRetry);

  return (
    <div
      className="astrid-connection-notice astrid-connection-banner"
      data-testid="connection-interruption"
    >
      <Icon name="wifiSlash" size={16} />
      <span role="status">
        <span className="astrid-connection-notice__title">{t("Connection lost")}</span>
        {status === "failed" ? (
          <span className="astrid-connection-notice__message">
            {" "}
            {t("Still unable to connect.")}
          </span>
        ) : null}
      </span>
      <Button
        size="sm"
        disabled={checking}
        aria-busy={checking}
        onClick={checkConnection}
        data-testid="connection-interruption-retry"
      >
        {checking ? t("Checking…") : t("Check connection")}
      </Button>
    </div>
  );
}
