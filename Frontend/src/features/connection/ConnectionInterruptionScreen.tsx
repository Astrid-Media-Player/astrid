import { useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type {
  ConnectionInterruptedPayload,
  ConnectionRestoredPayload,
  ConnectionRetryResult,
} from "../../bridge/types";
import { ServerLink } from "./ServerLink";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";
import astridLogo from "../../assets/astrid-mark.svg";

/**
 * The full-screen connection-interruption screen.
 *
 * It is an overlay, not a navigation: the browsing interface underneath stays
 * mounted with its route, history, scroll positions, open overlays and the
 * native player exactly as they were. The overlay appears when native emits
 * `connection.interrupted` and dismisses itself when `connection.restored`
 * arrives. "Try again" sends `connection.retry`, which runs the same
 * single-flight recovery as the automatic reconnection; the screen stays up
 * (with the preserved state untouched) if the attempt fails, and the single
 * status line is the only loading indicator — the button keeps its label and
 * just dims while a manual attempt is in flight.
 */
export function ConnectionInterruptionScreen({
  initialInterruption,
  launching = false,
}: {
  launching?: boolean;
  initialInterruption?: ConnectionInterruptedPayload;
}) {
  const bridge = useBridge();
  const manageServers = useServerManager();
  const [interrupted, setInterrupted] = useState<ConnectionInterruptedPayload | null>(
    initialInterruption ?? null,
  );
  const [attempting, setAttempting] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef, interrupted !== null);
  // A retry request in flight: a second press joins it instead of sending a
  // second command.
  const retryInFlight = useRef(false);

  useBridgeEvent<ConnectionInterruptedPayload>(Events.connectionInterrupted, (payload) => {
    if (!payload) return;
    setInterrupted(payload);
    // A new interruption replaces the previous one: any stale retry state is
    // dropped.
    setAttempting(false);
    retryInFlight.current = false;
  });

  useBridgeEvent<ConnectionRestoredPayload>(Events.connectionRestored, () => {
    setInterrupted(null);
    setAttempting(false);
    retryInFlight.current = false;
  });

  // The retry button and the automatic reconnection share the same
  // mechanism; a manual attempt is a single command that resolves when the
  // probe finishes. On success the `connection.restored` event dismisses the
  // screen; on failure the screen says so and stays.
  const openDownloads = () => {
    void bridge.send(Commands.connectionOpenDownloads, {}).catch(() => {});
    setInterrupted(null);
    window.dispatchEvent(new Event("astrid:openDownloads"));
  };

  const retry = () => {
    if (retryInFlight.current) return;
    retryInFlight.current = true;
    setAttempting(true);
    bridge
      .send<ConnectionRetryResult>(Commands.connectionRetry, {})
      .then((result) => {
        // On success the `connection.restored` event is the single dismissal
        // path; on failure the screen simply stays up and the button returns
        // to its rest state.
        if (result?.connected) return;
      })
      .catch(() => {})
      .finally(() => {
        retryInFlight.current = false;
        setAttempting(false);
      });
  };

  if (!interrupted) {
    return null;
  }

  return (
    <div
      ref={dialogRef}
      className="astrid-interruption"
      role="alertdialog"
      aria-modal="true"
      aria-labelledby="astrid-connection-interruption-title"
      aria-describedby="astrid-connection-interruption-body"
      data-testid="connection-interruption"
    >
      <header className="astrid-connection-interruption__brand">
        <img
          className="astrid-connection-interruption__logo"
          src={astridLogo}
          alt="Astrid"
          draggable={false}
        />
      </header>
      <div className="astrid-connection-interruption">
        <div className="astrid-connection-interruption__content">
          <h1
            id="astrid-connection-interruption-title"
            className="astrid-connection-interruption__title"
          >
            {launching ? t("Can’t connect to your Silo server") : t("Connection interrupted")}
          </h1>
          <p
            id="astrid-connection-interruption-body"
            className="astrid-connection-interruption__body"
          >
            {launching
              ? t(
                  "Check your Mac's network connection and make sure your server can be reached. Astrid will continue automatically when it connects.",
                )
              : t(
                  "Astrid can't reach your Silo server right now. You'll be brought back automatically when the connection returns.",
                )}
          </p>
          {interrupted.serverAddress ? (
            <p className="astrid-connection-interruption__server">
              <span className="astrid-connection-interruption__server-label">
                {t("Server details")}
              </span>
              <span className="astrid-connection-interruption__server-address">
                <ServerLink address={interrupted.serverAddress} />
              </span>
            </p>
          ) : null}
          {interrupted.playbackPreserved ? (
            <p className="astrid-connection-interruption__reassurance">
              {t("Playback will continue when the connection returns.")}
            </p>
          ) : null}

          <div className="astrid-connection-interruption__status" role="status" aria-live="polite">
            {attempting ? (
              <>
                <Icon
                  name="spinner"
                  size={15}
                  className="astrid-connection-interruption__spinner"
                />
                <span>{t("Connecting…")}</span>
              </>
            ) : (
              <span>{t("Trying to reconnect…")}</span>
            )}
          </div>

          {interrupted.hasLocalDownloads ? (
            <button
              type="button"
              className="astrid-button astrid-connection-interruption__downloads"
              onClick={openDownloads}
            >
              {t("Open Downloads")}
            </button>
          ) : null}
          <button
            type="button"
            className="astrid-button astrid-connection-interruption__retry"
            data-variant="primary"
            data-testid="connection-interruption-retry"
            disabled={attempting}
            aria-busy={attempting || undefined}
            onClick={retry}
          >
            {t("Try again")}
          </button>
          <button
            type="button"
            className="astrid-button"
            data-variant="subtle"
            onClick={() => manageServers()}
          >
            {t("Manage servers…")}
          </button>
        </div>
      </div>
    </div>
  );
}
