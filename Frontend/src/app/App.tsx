// The hosted application root: boots the bridge, reports `app.ready`, and
// renders the real session state the native side reports. The first concrete
// screens are migrated by the next strand; this root owns only boot, the
// bridge-missing error state, and the state-driven shell.
import { Button } from "../components/common/Button";
import { ToastHost } from "../components/common/Toast";
import { clearToasts, connectNativeToasts } from "../components/common/toasts";
import { Component, useEffect, useLayoutEffect, useState } from "react";
import type { ReactNode } from "react";
import { BridgeProvider, resolveBridge, useBridge } from "./BridgeContext";
import { isBridgeError } from "../bridge/client";
import { SessionService } from "../services/sessionService";
import { Events } from "../bridge/types";
import type { AppLanguagePayload, AppStateSnapshot } from "../bridge/types";
import { AppShell } from "./AppShell";
import { SessionTransition } from "./SessionTransition";
import { useLocale } from "../hooks/useLocale";
import { applyResolvedLanguage, t } from "../i18n";
import astridLogo from "../assets/astrid-mark.svg";
import "../styles/tokens.css";
import "../styles/base.css";
import "../styles/layout.css";
import "../styles/screens.css";
import "../styles/posterGlow.css";
import "../styles/seasonal.css";
import "../styles/systemDisplay.css";

type BootState =
  | { phase: "loading" }
  | { phase: "ready"; snapshot: AppStateSnapshot; session: number }
  | { phase: "error"; message: string };

export function App() {
  // Resolve the bridge once: a new client identity on a parent re-render
  // would re-run every effect that depends on `useBridge()`.
  const [bridge] = useState(resolveBridge);

  if (!bridge) {
    // A plain browser opened against the Vite dev server has no native host:
    // say how to reach the app instead of showing a bridge error. In the
    // packaged app the bridge is always installed at document start.
    if (import.meta.env.DEV) {
      return <DevServerMissingState />;
    }
    return <BridgeMissingState />;
  }

  return (
    <BridgeProvider bridge={bridge}>
      <ErrorBoundary>
        <AppBoot />
      </ErrorBoundary>
      <ToastHost />
    </BridgeProvider>
  );
}

/** Reports readiness, waits for the initial snapshot, and tracks changes. */
function AppBoot() {
  const bridge = useBridge();
  const [state, setState] = useState<BootState>({ phase: "loading" });
  useLayoutEffect(() => connectNativeToasts(bridge), [bridge]);
  const sessionVersion = state.phase === "ready" ? state.session : 0;
  const snapshot = state.phase === "ready" ? state.snapshot : undefined;
  useLayoutEffect(clearToasts, [
    sessionVersion,
    snapshot?.server?.baseURL,
    snapshot?.account?.id,
    snapshot?.profile?.id,
  ]);
  // Subscribe this root to locale changes so applying a language re-renders
  // the whole tree (screens, overlays, toasts) in the new catalog.
  useLocale();

  useEffect(() => {
    const session = new SessionService(bridge);
    const applySnapshot = (snapshot: AppStateSnapshot, newSession = false) => {
      // The snapshot carries the resolved interface language (the acting
      // profile's `ui.app_language`, matched against the shipped languages).
      if (snapshot.language) applyResolvedLanguage(snapshot.language);
      setState((previous) => ({
        phase: "ready",
        snapshot,
        session: (previous.phase === "ready" ? previous.session : 0) + Number(newSession),
      }));
    };

    const unsubscribeSnapshot = session.onSnapshot((snapshot) => applySnapshot(snapshot, true));
    const unsubscribeChanged = session.onStateChanged(applySnapshot);
    // A language change after a mounted screen (the preference changed, or
    // the profile/session changed) arrives as `app.languageChanged`.
    const unsubscribeLanguage = bridge.on<AppLanguagePayload>(Events.languageChanged, (payload) => {
      if (payload?.language) applyResolvedLanguage(payload.language);
    });

    session
      .ready()
      .then(() => {
        // `app.ready` answered; the snapshot arrives via the event. If it was
        // already delivered before this promise resolved, keep the state.
        session.getState().then((snapshot) => {
          setState((previous) =>
            previous.phase === "loading" ? { phase: "ready", snapshot, session: 0 } : previous,
          );
          if (snapshot.language) applyResolvedLanguage(snapshot.language);
        });
      })
      .catch((error) => {
        const message = isBridgeError(error) ? error.message : String(error);
        setState({ phase: "error", message });
      });

    return () => {
      unsubscribeSnapshot();
      unsubscribeChanged();
      unsubscribeLanguage();
    };
  }, [bridge]);

  switch (state.phase) {
    case "loading":
      return <SessionTransition label={t("Starting Astrid…")} />;
    case "error":
      return <ProblemState detail={state.message} onRetry={() => window.location.reload()} />;
    case "ready":
      return <AppShell snapshot={state.snapshot} session={state.session} />;
  }
}

/** Shows a readable failure instead of a blank window if a screen throws. */
class ErrorBoundary extends Component<{ children: ReactNode }, { error: Error | null }> {
  state = { error: null as Error | null };

  static getDerivedStateFromError(error: Error) {
    return { error };
  }

  componentDidCatch() {
    console.error("Astrid interface error");
  }

  render() {
    if (this.state.error) {
      return (
        <ProblemState
          detail={this.state.error.message || String(this.state.error)}
          onRetry={() => window.location.reload()}
        />
      );
    }
    return this.props.children;
  }
}

/** The app's problem page: the logo, one short line, the detail when there is
 * one, and a retry button — nothing else. */
export function ProblemState({
  title = t("Something went wrong"),
  detail,
  onRetry,
}: {
  title?: string;
  detail?: string;
  onRetry?: () => void;
}) {
  return (
    <div className="astrid-problem" role="alert">
      <img className="astrid-problem__logo" src={astridLogo} alt="Astrid" draggable={false} />
      <h1 className="astrid-problem__title">{title}</h1>
      {detail ? <p className="astrid-problem__detail">{detail}</p> : null}
      {onRetry ? (
        <Button type="button" className="astrid-problem__retry" variant="primary" onClick={onRetry}>
          {t("Try again")}
        </Button>
      ) : null}
    </div>
  );
}

function BridgeMissingState() {
  return (
    <ProblemState title={t("Astrid couldn't start")} detail={t("Quit and open Astrid again.")} />
  );
}

/** Shown in a plain browser on the Vite dev server, where there is no bridge. */
function DevServerMissingState() {
  return (
    <ProblemState
      title={t("This window isn't hosted by Astrid")}
      detail={t("Open the Astrid app instead, or run Scripts/start-dev.sh.")}
      onRetry={() => window.location.reload()}
    />
  );
}
