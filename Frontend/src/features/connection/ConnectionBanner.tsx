import { Commands } from "../../bridge/types";
import { useConnectionCheck } from "../../hooks/useConnectionCheck";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";

/** The banner stays in place while its visibility follows native availability. */
export function ConnectionBanner({ interrupted }: { interrupted: boolean }) {
  const { status, checking, checkConnection } = useConnectionCheck(
    Commands.connectionRetry,
    interrupted,
  );
  const checkLabel = t("Check connection");
  const failure = t("Could not reconnect to the server.");
  const message = status === "failed" ? failure : t("Connection lost");

  return (
    <>
      <span className="astrid-visually-hidden" role="status" data-testid="connection-announcement">
        {interrupted
          ? `${message} ${t("Server actions are unavailable. Check Downloads for offline playback.")}`
          : ""}
      </span>
      <div
        className="astrid-connection-notice astrid-connection-banner"
        data-testid="connection-interruption"
        data-interrupted={interrupted || undefined}
        {...(!interrupted ? { inert: "" } : {})}
      >
        <Icon name="wifiSlash" size={16} />
        <span className="astrid-connection-notice__title astrid-connection-check-slot">
          <span>{message}</span>
          <span className="astrid-connection-check-slot__space" aria-hidden="true">
            {failure}
          </span>
        </span>
        <Button
          className="astrid-connection-check-button"
          busyLabel={checking ? t("Checking…") : undefined}
          size="sm"
          disabled={!interrupted || checking}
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
    </>
  );
}
