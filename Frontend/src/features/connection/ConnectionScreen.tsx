import { Button } from "../../components/common/Button";
import { useEffect, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type { ConnectionState, ConnectionTransport } from "../../bridge/types";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { NearbyServers } from "./NearbyServers";
import { ServerLink } from "./ServerLink";
import { AstridLogo } from "../../components/layout/AstridLogo";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";

/** The "Connect to your server" screen, driven by the native connection model. */
export function ConnectionScreen({
  embedded = false,
  editing,
  onSaved,
  onBusy,
}: {
  embedded?: boolean;
  /** The saved address being corrected, when embedded for an edit. */
  editing?: string;
  onSaved?: () => void;
  onBusy?: (busy: boolean) => void;
} = {}) {
  const bridge = useBridge();
  const manageServers = useServerManager();
  const [address, setAddress] = useState(editing ?? "");
  const [transport, setTransport] = useState<ConnectionTransport>("auto");
  const [port, setPort] = useState("");
  const [state, setState] = useState<ConnectionState | null>(null);
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [connectionFailed, setConnectionFailed] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  // Async completion of a connect arrives as connection.changed events.
  useBridgeEvent<ConnectionState>(Events.connectionChanged, (next) => {
    if (!embedded) setState(next);
  });

  const previewVersion = useRef(0);
  const formPayload = { address, transport, port };

  // Live preview (candidate summary, plain-HTTP warning) as the fields change.
  useEffect(() => {
    const version = ++previewVersion.current;
    const timer = window.setTimeout(() => {
      if (version !== previewVersion.current) return;
      bridge
        .send<ConnectionState>(
          embedded ? Commands.manageServers : Commands.connectPreview,
          embedded ? { ...formPayload, action: "preview" } : formPayload,
        )
        .then((next) => {
          if (version === previewVersion.current) setState(next);
        })
        .catch(() => {});
    }, 250);
    return () => {
      previewVersion.current++;
      window.clearTimeout(timer);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [address, transport, port, bridge, embedded]);

  useEffect(
    () => () => {
      if (embedded) void bridge.send(Commands.manageServers, { action: "cancel" }).catch(() => {});
    },
    [embedded, bridge],
  );

  const connect = () => {
    if (submitting || state?.isConnecting || !address.trim()) return;
    previewVersion.current++;
    setConnectionFailed(false);
    setSubmitting(true);
    onBusy?.(true);
    bridge
      .send<ConnectionState>(
        embedded ? Commands.manageServers : Commands.connect,
        embedded
          ? {
              ...formPayload,
              ...(editing ? { action: "edit", server: editing } : { action: "connect" }),
            }
          : formPayload,
      )
      .then((next) => {
        setState(next);
        if (next?.connectedServer) onSaved?.();
      })
      .catch(() => setConnectionFailed(true))
      .finally(() => {
        setSubmitting(false);
        onBusy?.(false);
      });
  };

  const cancel = () => {
    if (embedded) {
      void bridge.send(Commands.manageServers, { action: "cancel" });
      return;
    }
    bridge.send<ConnectionState>(Commands.connectCancel, {}).then(setState);
  };

  return (
    <div className={embedded ? "astrid-servers__editor" : "astrid-screen astrid-auth"}>
      <div className="astrid-screen__inner">
        {embedded ? null : (
          <header>
            <AstridLogo />
            <p className="astrid-screen__subtitle">{t("A media player for Silo servers.")}</p>
          </header>
        )}
        {!embedded ? <h1 className="astrid-screen__title">{t("Connect to Silo")}</h1> : null}

        {state?.connectedServer ? (
          <ConnectedState state={state} />
        ) : (
          <div className="astrid-form">
            {editing ? (
              <p className="astrid-screen__subtitle">
                {t(
                  "Use this when the same server has a new address. Downloads and playback choices on this Mac are kept, but you will need to sign in again.",
                )}
              </p>
            ) : null}
            {editing ? null : (
              <NearbyServers
                disabled={submitting || !!state?.isConnecting}
                onPick={(found) => {
                  setAddress(found);
                  setTransport("auto");
                  setPort("");
                }}
              />
            )}
            <label className="astrid-field">
              <span>{t("Server address")}</span>
              <input
                className="astrid-input"
                disabled={submitting}
                value={address}
                placeholder={t("192.168.1.20 or silo.example.com")}
                onChange={(e) => setAddress(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter") connect();
                }}
                autoFocus
                autoCorrect="off"
                autoCapitalize="off"
              />
            </label>

            {connectionFailed || state?.errorMessage ? (
              <div className="astrid-screen__error" role="alert">
                <Icon name="warningCircle" size={16} />
                <span>
                  {connectionFailed ? t("Couldn’t connect. Try again.") : state?.errorMessage}
                </span>
              </div>
            ) : null}

            <button
              className="astrid-provider astrid-advanced"
              aria-expanded={showAdvanced}
              onClick={() => setShowAdvanced((v) => !v)}
            >
              <span>{t("Advanced options")}</span>
              <Icon name={showAdvanced ? "chevronDown" : "chevronRight"} size={14} />
            </button>

            {showAdvanced ? (
              <div className="astrid-form">
                <div className="astrid-segmented" role="tablist" aria-label={t("Protocol")}>
                  {(["auto", "https", "http"] as const).map((value) => (
                    <button
                      key={value}
                      data-selected={transport === value || undefined}
                      onClick={() => setTransport(value)}
                    >
                      {value === "auto" ? t("Auto") : value.toUpperCase()}
                    </button>
                  ))}
                </div>
                <label className="astrid-field">
                  <span>{t("Port")}</span>
                  <input
                    className="astrid-input"
                    value={port}
                    placeholder={
                      transport === "auto" ? t("Auto") : transport === "https" ? "443" : "80"
                    }
                    onChange={(e) => setPort(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") connect();
                    }}
                  />
                </label>
              </div>
            ) : null}

            {state?.transportWarning ? (
              <div className="astrid-note">
                <Icon name="warning" size={14} />
                <span>{state.transportWarning}</span>
              </div>
            ) : null}
            {showAdvanced &&
            state?.candidates &&
            state.candidates.length > 0 &&
            !state.errorMessage ? (
              <div className="astrid-note">
                <Icon name="info" size={14} />
                <span>
                  {t("Will try {candidates}", { candidates: state.candidates.join(", ") })}
                </span>
              </div>
            ) : null}

            <div className="astrid-form__actions">
              {state?.isConnecting || submitting ? (
                <>
                  <span className="astrid-screen__subtitle">{t("Connecting…")}</span>
                  <Button onClick={cancel}>{t("Cancel")}</Button>
                </>
              ) : (
                <Button variant="primary" onClick={connect} disabled={address.trim().length === 0}>
                  {editing ? t("Save") : t("Connect")}
                </Button>
              )}
            </div>

            {!embedded && state?.hasSavedServers && !state.isConnecting ? (
              <Button type="button" variant="subtle" onClick={() => manageServers()}>
                {t("Manage servers…")}
              </Button>
            ) : null}
            {state?.errorMessage && state.attempts.length > 1 ? (
              <AttemptList state={state} />
            ) : null}
          </div>
        )}
      </div>
    </div>
  );
}

function ConnectedState({ state }: { state: ConnectionState }) {
  const server = state.connectedServer!;
  return (
    <div className="astrid-screen__inner">
      <div className="astrid-state astrid-state--connected">
        <Icon name="checkCircle" size={32} />
        <h1 className="astrid-screen__title">{t("Connected")}</h1>
        <ServerLink address={server.baseURL} />
        {server.needsSetup ? (
          <div className="astrid-screen__error">
            <Icon name="warningCircle" size={16} />
            <span>
              {t(
                "Your server has not finished setup. Finish setting it up in your web browser first, then you can sign in to Astrid.",
              )}
            </span>
          </div>
        ) : null}
        {!server.isEncrypted ? (
          <div className="astrid-note">
            <Icon name="warning" size={14} />
            <span>{t("Traffic to your server is not encrypted.")}</span>
          </div>
        ) : null}
      </div>
    </div>
  );
}

function AttemptList({ state }: { state: ConnectionState }) {
  return (
    <div className="astrid-form">
      <span className="astrid-screen__subtitle">{t("Addresses tried")}</span>
      {state.attempts.map((attempt) => (
        <div key={attempt.address} className="astrid-note">
          <Icon
            name={attempt.outcome === "connected" ? "checkCircle" : "warningCircle"}
            size={14}
          />
          <span>
            {attempt.address} — {attempt.summary}
          </span>
        </div>
      ))}
    </div>
  );
}
