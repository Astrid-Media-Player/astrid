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
        <span className="astrid-connection-notice__title">
          {status === "failed" ? t("Could not reconnect to the server.") : t("Connection lost")}
        </span>
        <span className="astrid-visually-hidden">
          {t("Server actions are unavailable. Check Downloads for offline playback.")}
        </span>
      </span>
      <Button
        busyLabel={checking ? t("Checking…") : undefined}
        size="sm"
        disabled={checking}
        onClick={checkConnection}
        data-testid="connection-interruption-retry"
      >
        {status === "failed" || status === "retrying" ? t("Try again") : t("Check connection")}
      </Button>
    </div>
  );
}
