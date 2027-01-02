import {
  AccordionIndicator,
  AccordionPanel,
  restoreAccordionFocus,
} from "../../components/common/Accordion";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { Button } from "../../components/common/Button";
import { useEffect, useId, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type {
  ConnectedServerPayload,
  ConnectionState,
  ConnectionTransport,
} from "../../bridge/types";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useSlowWait } from "../../hooks/useSlowWait";
import { useEscapeToCancel } from "../../hooks/useEscapeToCancel";
import { claimFocus } from "../../utils/focus";
import { NearbyServers } from "./NearbyServers";
import { ServerLink } from "./ServerLink";
import { Notice } from "../../components/common/Notice";
import { Input } from "../../components/forms/Input";
import { t } from "../../i18n";

/** The "Connect to your server" screen, driven by the native connection model. */
export function ConnectionScreen({
  embedded = false,
  covered = false,
  handoff = false,
  editing,
  onSaved,
  onBusy,
}: {
  embedded?: boolean;
  covered?: boolean;
  handoff?: boolean;
  /** The saved address being corrected, when embedded for an edit. */
  editing?: string;
  onSaved?: () => void | Promise<void>;
  onBusy?: (busy: boolean) => void;
} = {}) {
  const bridge = useBridge();
  const manageServers = useServerManager();
  const [address, setAddress] = useState(editing ?? "");
  const [transport, setTransport] = useState<ConnectionTransport>("auto");
  const [port, setPort] = useState("");
  const [state, setState] = useState<ConnectionState | null>(null);
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [setupServer, setSetupServer] = useState<ConnectedServerPayload>();
  const setupActions = useRef<HTMLDivElement>(null);
  const [connectionFailed, setConnectionFailed] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const form = useRef<HTMLFormElement>(null);
  const addressField = useRef<HTMLInputElement>(null);
  const portField = useRef<HTMLInputElement>(null);
  const pending =
    handoff ||
    submitting ||
    !!state?.isConnecting ||
    (!embedded && state?.connectedServer?.needsSetup === false);
  const canCancel = useSlowWait(
    pending && !handoff && state?.connectedServer?.needsSetup !== false,
  );
  const portRefused = state?.errorFields?.includes("port") ?? false;
  const advancedOpen = showAdvanced || portRefused;
  const advancedID = useId();

  // Async completion of a connect arrives as connection.changed events.
  useBridgeEvent<ConnectionState>(Events.connectionChanged, (next) => {
    if (embedded) return;
    const server = next.connectedServer;
    if (server?.needsSetup && !next.isConnecting) {
      setSetupServer((current) => (current?.baseURL === server.baseURL ? current : server));
    }
    setState(next);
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

  useEffect(() => {
    if (!covered && !embedded) {
      claimFocus(addressField.current, document.activeElement?.closest("[data-closing]"));
    }
  }, [covered, embedded]);
  useEffect(() => {
    if (setupServer) claimFocus(setupActions.current, form.current);
  }, [setupServer]);

  // An attempt that ends without a server hands the form back.
  const wasPending = useRef(false);
  useEffect(() => {
    const ended = wasPending.current && !pending;
    wasPending.current = pending;
    if (!ended || state?.connectedServer) return;
    if (portRefused) setShowAdvanced(true);
    claimFocus(portRefused ? portField.current : addressField.current, form.current);
  }, [pending, portRefused, state?.connectedServer]);

  const clearFailure = () => {
    setConnectionFailed(false);
    setState(
      (current) =>
        current && {
          ...current,
          errorMessage: undefined,
          errorFields: undefined,
          attempts: [],
        },
    );
  };

  /** What was said about the last attempt no longer fits a changed field. */
  const withdrawError = () => {
    clearFailure();
    setSetupServer(undefined);
  };

  const connect = () => {
    if (pending) return;
    previewVersion.current++;
    clearFailure();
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
      .then(async (next) => {
        // A cancelled draft has no state to report.
        if (next) setState(next);
        if (next?.connectedServer?.needsSetup) setSetupServer(next.connectedServer);
        if (next?.connectedServer?.needsSetup === false) await onSaved?.();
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
  useEscapeToCancel(form, pending && !handoff, cancel);

  const cancelButton = canCancel ? (
    <Button type="button" variant="subtle" onClick={cancel}>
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
            <details className="astrid-auth__details">
              <summary>{t("Connection addresses")}</summary>
              <ul>
                {state.candidates.map((candidate) => (
                  <li key={candidate} dir="ltr">
                    {candidate}
                  </li>
                ))}
              </ul>
            </details>
          ) : null}
        </div>
      </AccordionPanel>
    </div>
  );

  const managesSavedServers = !embedded && state?.hasSavedServers;
  const error = connectionFailed ? t("Try again.") : state?.errorMessage;
  const formError = error && (connectionFailed || !state?.errorFields?.length);
  const action = editing ? t("Save address") : t("Connect");
  const busyLabel = editing ? t("Checking address…") : t("Connecting…");

  return (
    <div className={embedded ? "astrid-servers__editor astrid-auth__step" : "astrid-auth__step"}>
      {embedded ? null : <h1 className="astrid-auth__heading">{t("Connect to your server")}</h1>}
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
          <p className="astrid-auth__guidance">
            {t(
              "Use the new address for the same server. Your downloads and playback choices stay on this Mac. You may need to sign in again.",
            )}
          </p>
        ) : null}
        <Input
          ref={addressField}
          label={t("Server address")}
          value={address}
          placeholder={t("192.168.1.20 or silo.example.com")}
          invalid={state?.errorFields?.includes("address")}
          error={state?.errorFields?.includes("address") ? state.errorMessage : undefined}
          readOnly={pending}
          onChange={(event) => {
            withdrawError();
            setAddress(event.target.value);
          }}
          autoFocus={embedded}
          autoComplete="off"
          autoCorrect="off"
          autoCapitalize="off"
          spellCheck={false}
        />
        {editing || setupServer ? null : (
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
        {setupServer ? (
          <div ref={setupActions} tabIndex={-1} className="astrid-form">
            <Notice tone="neutral">
              <strong>{t("Finish setting up Silo")}</strong>
              <span>{t("Complete setup in your browser, then try again in Astrid.")}</span>
            </Notice>
            <ServerLink address={setupServer.baseURL} />
          </div>
        ) : null}
        {state?.transportNotice === "unencryptedHTTP" ||
        (setupServer && !setupServer.isEncrypted) ? (
          <Notice tone="warning">
            <strong>{t("Unencrypted connection")}</strong>
            <span>{t("Use HTTP only on a network you trust.")}</span>
          </Notice>
        ) : state?.transportNotice === "automaticHTTP" && !setupServer ? (
          <Notice tone="neutral">
            <strong>{t("Automatic connection")}</strong>
            <span>
              {t("Astrid tries HTTPS first. If it can’t connect, it may try unencrypted HTTP.")}
            </span>
          </Notice>
        ) : null}
        {formError ? (
          <Notice tone="error">
            <strong>{t("Couldn’t connect")}</strong>
            <span>{error}</span>
          </Notice>
        ) : null}
        {advanced}
        <div
          className="astrid-form__actions astrid-auth__actions"
          data-cancellable={canCancel || undefined}
        >
          <Button type="submit" variant="primary" busyLabel={pending ? busyLabel : undefined}>
            {setupServer ? t("Try again") : action}
          </Button>
          <span className="astrid-auth__cancel-slot">{cancelButton}</span>
          <span className="astrid-visually-hidden" role="status">
            {pending ? busyLabel : ""}
          </span>
        </div>
        {state?.errorMessage && state.attempts.length > 0 && !state.errorFields?.length ? (
          <AttemptList state={state} />
        ) : null}
        {managesSavedServers ? (
          <Button
            type="button"
            variant="subtle"
            disabled={pending}
            onClick={(event) => {
              event.currentTarget.focus();
              manageServers();
            }}
          >
            {t("Manage servers…")}
          </Button>
        ) : null}
      </form>
    </div>
  );
}

function AttemptList({ state }: { state: ConnectionState }) {
  return (
    <details className="astrid-auth__details">
      <summary>{t("Connection details")}</summary>
      <ul>
        {state.attempts.map((attempt) => (
          <li key={attempt.address}>
            <bdi>{attempt.address}</bdi>
            <span>{attempt.summary}</span>
          </li>
        ))}
      </ul>
    </details>
  );
}
