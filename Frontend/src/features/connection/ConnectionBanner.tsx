import type { ReactNode } from "react";
import type { Commands } from "../../bridge/types";
import { useConnectionCheck } from "../../hooks/useConnectionCheck";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";

/** Pass `interrupted` to keep the banner mounted while its visibility follows
 * native availability. Omit it where the banner only mounts during an outage. */
export function ConnectionBanner({
  failed,
  description,
  action,
  interrupted,
}: {
  failed?: boolean;
  description?: string;
  action?: ReactNode;
  interrupted?: boolean;
}) {
  const disconnected = t("Connection lost");
  const message = failed ? t("Still offline") : disconnected;
  const persistent = interrupted !== undefined;
  return (
    <>
      {persistent && (
        <span
          className="astrid-visually-hidden"
          role="status"
          data-testid="connection-announcement"
        >
          {interrupted ? `${message} ${description ?? ""}` : ""}
        </span>
      )}
      <div
        className="astrid-connection-banner"
        data-testid="connection-interruption"
        data-interrupted={interrupted || undefined}
        {...(interrupted === false ? { inert: "" } : {})}
      >
        <div className="astrid-connection-banner__status" role={persistent ? undefined : "status"}>
          <Icon name="wifiSlash" size={16} />
          <span className="astrid-connection-check-slot">
            <span>{message}</span>
            {failed && (
              <span className="astrid-connection-check-slot__space" aria-hidden="true">
                {disconnected}
              </span>
            )}
          </span>
          {!persistent && description && (
            <span className="astrid-visually-hidden">{description}</span>
          )}
        </div>
        {action}
      </div>
    </>
  );
}

/** Native restoration owns banner visibility. A manual check only changes its feedback. */
export function ConnectionCheckBanner({
  command,
  description,
  interrupted,
}: {
  command: typeof Commands.connectionCheck | typeof Commands.connectionRetry;
  description?: string;
  interrupted?: boolean;
}) {
  const active = interrupted ?? true;
  const { status, checking, checkConnection } = useConnectionCheck(command, active);
  return (
    <ConnectionBanner
      failed={status === "failed"}
      description={description}
      interrupted={interrupted}
      action={
        <Button
          type="button"
          className="astrid-connection-check-button"
          variant="subtle"
          size="sm"
          busyLabel={checking ? t("Checking…") : undefined}
          disabled={!active || checking}
          onClick={checkConnection}
          data-testid="connection-interruption-retry"
        >
          {t("Check connection")}
        </Button>
      }
    />
  );
}
