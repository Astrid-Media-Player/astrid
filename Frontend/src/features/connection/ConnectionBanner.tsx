import { Commands } from "../../bridge/types";
import { useConnectionCheck } from "../../hooks/useConnectionCheck";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";

/** Only native restoration removes the banner. A late retry reply belongs
 * to the mounted outage that started it. */
export function ConnectionBanner() {
  const { status, checking, checkConnection } = useConnectionCheck(Commands.connectionRetry);
  const checkLabel = t("Check connection");
  const failure = t("Could not reconnect to the server.");

  return (
    <div
      className="astrid-connection-notice astrid-connection-banner"
      data-testid="connection-interruption"
    >
      <Icon name="wifiSlash" size={16} />
      <span role="status">
        <span className="astrid-connection-notice__title astrid-connection-check-slot">
          <span>{status === "failed" ? failure : t("Connection lost")}</span>
          <span className="astrid-connection-check-slot__space" aria-hidden="true">
            {failure}
          </span>
        </span>
        <span className="astrid-visually-hidden">
          {t("Server actions are unavailable. Check Downloads for offline playback.")}
        </span>
      </span>
      <Button
        className="astrid-connection-check-button"
        busyLabel={checking ? t("Checking…") : undefined}
        size="sm"
        disabled={checking}
        onClick={checkConnection}
        data-testid="connection-interruption-retry"
      >
        <span className="astrid-connection-check-slot">
          <span>{status === "failed" ? t("Try again") : checkLabel}</span>
          <span className="astrid-connection-check-slot__space" aria-hidden="true">
            {checkLabel}
          </span>
        </span>
      </Button>
    </div>
  );
}
