import type { ReactNode } from "react";
import type { Commands } from "../../bridge/types";
import { useConnectionCheck } from "../../hooks/useConnectionCheck";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";

export function ConnectionBanner({
  failed,
  description,
  action,
}: {
  failed?: boolean;
  description?: string;
  action?: ReactNode;
}) {
  const disconnected = t("Connection lost");
  return (
    <div className="astrid-connection-banner" data-testid="connection-interruption">
      <div className="astrid-connection-banner__status" role="status">
        <Icon name="wifiSlash" size={16} />
        <span className="astrid-connection-check-slot">
          <span>{failed ? t("Still offline") : disconnected}</span>
          {failed && (
            <span className="astrid-connection-check-slot__space" aria-hidden="true">
              {disconnected}
            </span>
          )}
        </span>
        {description && <span className="astrid-visually-hidden">{description}</span>}
      </div>
      {action}
    </div>
  );
}

/** Native restoration owns banner visibility. A manual check only changes its feedback. */
export function ConnectionCheckBanner({
  command,
  description,
}: {
  command: typeof Commands.connectionCheck | typeof Commands.connectionRetry;
  description?: string;
}) {
  const { status, checking, checkConnection } = useConnectionCheck(command);
  return (
    <ConnectionBanner
      failed={status === "failed"}
      description={description}
      action={
        <Button
          type="button"
          className="astrid-connection-check-button"
          variant="subtle"
          size="sm"
          busyLabel={checking ? t("Checking…") : undefined}
          disabled={checking}
          onClick={checkConnection}
          data-testid="connection-interruption-retry"
        >
          {t("Check connection")}
        </Button>
      }
    />
  );
}
