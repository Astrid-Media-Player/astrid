import {
  AccordionIndicator,
  AccordionPanel,
  restoreAccordionFocus,
} from "../../components/common/Accordion";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { Button } from "../../components/common/Button";
import { useEffect, useId, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type { ConnectionState, ConnectionTransport } from "../../bridge/types";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useSlowWait } from "../../hooks/useSlowWait";
import { useEscapeToCancel } from "../../hooks/useEscapeToCancel";
import { claimFocus } from "../../utils/focus";
import { NearbyServers } from "./NearbyServers";
import { ServerLink } from "./ServerLink";
import { AuthHeader } from "./AuthHeader";
import { Icon } from "../../components/common/Icon";
import { Input } from "../../components/forms/Input";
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
  const form = useRef<HTMLFormElement>(null);
  const addressField = useRef<HTMLInputElement>(null);
  const portField = useRef<HTMLInputElement>(null);
  const pending = submitting || !!state?.isConnecting;
  const canCancel = useSlowWait(pending);
  const portRefused = state?.errorFields?.includes("port") ?? false;
  const advancedOpen = showAdvanced || portRefused;
  const advancedID = useId();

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

  // An attempt that ends without a server hands the form back.
  const wasPending = useRef(false);
  useEffect(() => {
    const ended = wasPending.current && !pending;
    wasPending.current = pending;
    if (!ended || state?.connectedServer) return;
    if (portRefused) setShowAdvanced(true);
    claimFocus(portRefused ? portField.current : addressField.current, form.current);
  }, [pending, portRefused, state?.connectedServer]);

  /** What was said about the last attempt no longer fits a changed field. */
  const withdrawError = () => {
    setConnectionFailed(false);
    setState(
      (current) =>
        current && { ...current, errorMessage: undefined, errorFields: undefined, attempts: [] },
    );
  };

  const connect = () => {
    if (pending) return;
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
        // A cancelled draft has no state to report.
        if (next) setState(next);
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
      void bridge.send(Commands.manageServers, { action: "cancel" }).catch(() => {});
      return;
    }
    bridge.send<ConnectionState>(Commands.connectCancel, {}).then(setState, () => {});
  };
  useEscapeToCancel(form, pending, cancel);

  const cancelButton = canCancel ? (
    <Button
      type="button"
      variant={embedded ? "default" : "subtle"}
      className={embedded ? undefined : "astrid-auth__cancel"}
      onClick={cancel}
    >
      {t("Cancel")}
    </Button>
  ) : null;

  const advanced = (
    <div className="astrid-connection-advanced">
      <button
        type="button"
        className="astrid-provider astrid-advanced"
        aria-expanded={advancedOpen}
        aria-controls={advancedID}
        onClick={(event) => {
          if (advancedOpen && !portRefused) restoreAccordionFocus(event.currentTarget);
          setShowAdvanced(!advancedOpen);
        }}
      >
        <span>{t("Advanced options")}</span>
        <AccordionIndicator size={14} />
      </button>

      <AccordionPanel id={advancedID} expanded={advancedOpen} unmountOnCollapse>
        <div className="astrid-form astrid-connection-advanced__fields">
          <SegmentedControl
            ariaLabel={t("Protocol")}
            options={[
              { value: "auto", label: t("Auto"), disabled: pending },
              { value: "https", label: "HTTPS", disabled: pending },
              { value: "http", label: "HTTP", disabled: pending },
            ]}
            value={transport}
            onChange={(next) => {
              withdrawError();
              setTransport(next as typeof transport);
            }}
          />
          <Input
            ref={portField}
            label={t("Port")}
            value={port}
            placeholder={transport === "auto" ? t("Auto") : transport === "https" ? "443" : "80"}
            invalid={portRefused}
            error={portRefused ? state?.errorMessage : undefined}
            readOnly={pending}
            autoComplete="off"
            onChange={(e) => {
              withdrawError();
              setPort(e.target.value);
            }}
          />
          {state?.candidates && state.candidates.length > 0 && !state.errorMessage ? (
            <div className="astrid-note">
              <Icon name="info" size={14} />
              <span>{t("Will try {candidates}", { candidates: state.candidates.join(", ") })}</span>
            </div>
          ) : null}
        </div>
      </AccordionPanel>
    </div>
  );

  return (
    <div className={embedded ? "astrid-servers__editor" : "astrid-screen astrid-auth"}>
      <div className="astrid-screen__inner">
        {embedded ? null : <AuthHeader />}

        {state?.connectedServer ? (
          <ConnectedState state={state} />
        ) : (
          <form
            ref={form}
            className="astrid-form"
            noValidate
            onSubmit={(event) => {
              event.preventDefault();
              connect();
            }}
          >
            {editing ? (
              <p className="astrid-screen__subtitle">
                {t(
                  "Use this when the same server has a new address. Downloads and playback choices on this Mac are kept, but you will need to sign in again.",
                )}
              </p>
            ) : null}
            {editing ? null : (
              <NearbyServers
                disabled={pending}
                onPick={(found) => {
                  withdrawError();
                  setAddress(found);
                  setTransport("auto");
                  setPort("");
                  addressField.current?.focus();
                }}
              />
            )}
            <Input
              ref={addressField}
              label={t("Server address")}
              value={address}
              placeholder={t("192.168.1.20 or silo.example.com")}
              invalid={state?.errorFields?.includes("address")}
              error={state?.errorFields?.includes("address") ? state.errorMessage : undefined}
              readOnly={pending}
              onChange={(e) => {
                withdrawError();
                setAddress(e.target.value);
              }}
              autoFocus
              autoComplete="off"
              autoCorrect="off"
              autoCapitalize="off"
              spellCheck={false}
            />

            {connectionFailed || (state?.errorMessage && !state.errorFields?.length) ? (
              <div className="astrid-screen__error" role="alert">
                <Icon name="warningCircle" size={16} />
                <span>
                  {connectionFailed ? t("Couldn’t connect. Try again.") : state?.errorMessage}
                </span>
              </div>
            ) : null}

            {embedded ? advanced : null}

            {state?.transportWarning ? (
              <div className="astrid-note">
                <Icon name="warning" size={14} />
                <span>{state.transportWarning}</span>
              </div>
            ) : null}
            <div className="astrid-form__actions">
              {embedded ? cancelButton : null}
              <Button
                type="submit"
                variant="primary"
                busyLabel={pending ? t("Connecting…") : undefined}
              >
                {editing ? t("Save") : t("Connect")}
              </Button>
              <span className="astrid-visually-hidden" role="status">
                {pending ? t("Connecting…") : ""}
              </span>
            </div>

            {/* Cancel takes the closed disclosure's row, so nothing moves. */}
            {embedded ? null : (
              <>
                {cancelButton}
                {cancelButton && !advancedOpen ? null : advanced}
              </>
            )}

            {!embedded && state?.hasSavedServers ? (
              <Button
                type="button"
                variant="subtle"
                disabled={canCancel}
                onClick={(event) => {
                  if (pending) return;
                  // The manager returns focus to what had it. WebKit does not
                  // focus a clicked button.
                  event.currentTarget.focus();
                  manageServers();
                }}
              >
                {t("Manage servers…")}
              </Button>
            ) : null}
            {state?.errorMessage && state.attempts.length > 1 ? (
              <AttemptList state={state} />
            ) : null}
          </form>
        )}
      </div>
    </div>
  );
}

function ConnectedState({ state }: { state: ConnectionState }) {
  const server = state.connectedServer!;
  return (
    <div className="astrid-screen__inner">
      <div className="astrid-state astrid-state--connected" role="status">
        <Icon name="checkCircle" size={32} />
        <h2 className="astrid-screen__title">{t("Connected")}</h2>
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
