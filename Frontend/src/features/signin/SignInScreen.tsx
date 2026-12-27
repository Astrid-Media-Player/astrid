import { useEffect, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type { ServerSummary, SignInState } from "../../bridge/types";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { SessionTransition } from "../../app/SessionTransition";
import { Button } from "../../components/common/Button";
import { ServerLink, serverLabel } from "../connection/ServerLink";
import { Select } from "../../components/forms/Input";
import { AstridLogo } from "../../components/layout/AstridLogo";
import { t } from "../../i18n";

type Login =
  | { providerID: string }
  | { method: "password"; username: string; password: string; provider?: string }
  | { method: "device" | "retry" };

export function SignInScreen({ server }: { server?: ServerSummary }) {
  const bridge = useBridge();
  const manageServers = useServerManager();
  const [state, setState] = useState<SignInState | null>(null);
  const [showPassword, setShowPassword] = useState(false);
  const [username, setUsername] = useState("");
  const [provider, setProvider] = useState("");
  const [resetNotice, setResetNotice] = useState<string>();
  const choices = useRef<HTMLDivElement>(null);
  const [choiceHeight, setChoiceHeight] = useState(0);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  // A bridge event can overtake the initial read or a command reply.
  const revision = useRef(0);
  useBridgeEvent<SignInState>(Events.signInChanged, (next) => {
    revision.current++;
    setState(next);
    setFailed(false);
  });
  useEffect(() => {
    const read = revision.current;
    void bridge.send<SignInState>(Commands.signInState, {}).then(
      (next) => {
        if (revision.current === read) setState(next);
      },
      () => {
        if (revision.current === read) setFailed(true);
      },
    );
  }, [bridge]);
  const submit = async (login: Login | null) => {
    setShowPassword(false);
    if (choices.current) setChoiceHeight(choices.current.offsetHeight);
    setBusy(true);
    setFailed(false);
    const request = ++revision.current;
    try {
      const next = await bridge.send<SignInState>(
        login ? Commands.signInStart : Commands.signInCancel,
        login ?? {},
      );
      if (revision.current === request) setState(next);
    } catch {
      if (revision.current === request) setFailed(true);
    } finally {
      setBusy(false);
    }
  };
  const resetPassword = async () => {
    setBusy(true);
    setResetNotice(undefined);
    try {
      await bridge.send(Commands.signInStart, {
        method: "resetPassword",
        username: username.trim(),
      });
      // The server never says whether the account exists.
      setResetNotice(t("If that account exists, a reset link is on its way to its email address."));
    } catch {
      setResetNotice(t("The reset email could not be requested. Try again."));
    } finally {
      setBusy(false);
    }
  };
  if (!failed && (!state || state.stage === "loading" || state.stage === "signedIn")) {
    return (
      <SessionTransition label={t("Connecting…")}>
        <Button variant="subtle" onClick={manageServers}>
          {t("Manage servers…")}
        </Button>
      </SessionTransition>
    );
  }
  const prompt = state?.devicePrompt;
  const device = state?.activity === "device";
  const providers = state?.nativeSignInServed ? state.providers : [];
  const empty = !providers.length && !state?.deviceAvailable && !state?.passwordLoginAvailable;
  return (
    <div className="astrid-screen astrid-auth">
      <div className="astrid-screen__inner">
        <header>
          <AstridLogo />
          <h1 className="astrid-screen__title">{t("Sign in")}</h1>
          <p className="astrid-screen__subtitle">
            {server ? (
              device ? (
                serverLabel(server.baseURL)
              ) : (
                <ServerLink address={server.baseURL} />
              )
            ) : null}
          </p>
        </header>
        {server?.baseURL.startsWith("http://") && state?.stage === "ready" ? (
          <p className="astrid-screen__subtitle">{t("This connection uses unencrypted HTTP.")}</p>
        ) : null}
        {failed || state?.errorMessage ? (
          <div role="alert" className="astrid-screen__error">
            {failed ? t("Couldn’t complete sign-in. Try again.") : state?.errorMessage}
          </div>
        ) : null}
        {state?.stage === "ready" ? (
          <div className="astrid-form" ref={choices}>
            {state.passwordLoginAvailable ? (
              <form
                className="astrid-form"
                onSubmit={(event) => {
                  event.preventDefault();
                  const password = String(new FormData(event.currentTarget).get("password") ?? "");
                  if (!busy && username.trim() && password)
                    void submit({
                      method: "password",
                      username: username.trim(),
                      password,
                      ...(provider ? { provider } : {}),
                    });
                }}
              >
                <label className="astrid-field">
                  {t("Username")}
                  <input
                    className="astrid-input"
                    autoComplete="username"
                    autoCorrect="off"
                    autoCapitalize="off"
                    required
                    maxLength={254}
                    value={username}
                    onChange={(e) => setUsername(e.target.value)}
                  />
                </label>
                <div className="astrid-field">
                  <label htmlFor="sign-in-password">{t("Password")}</label>
                  <div className="astrid-auth__password">
                    <input
                      id="sign-in-password"
                      className="astrid-input"
                      type={showPassword ? "text" : "password"}
                      name="password"
                      autoComplete="current-password"
                      autoCorrect="off"
                      autoCapitalize="off"
                      spellCheck={false}
                      required
                      maxLength={1024}
                    />
                    <Button
                      type="button"
                      size="sm"
                      variant="subtle"
                      icon={showPassword ? "eyeSlash" : "eye"}
                      aria-label={showPassword ? t("Hide password") : t("Show password")}
                      onMouseDown={(event) => event.preventDefault()}
                      onClick={() => setShowPassword((shown) => !shown)}
                    />
                  </div>
                </div>
                {state.credentialProviders?.length ? (
                  <Select
                    label={t("Account type")}
                    value={provider}
                    onChange={(event) => setProvider(event.target.value)}
                  >
                    <option value="">{t("Automatic")}</option>
                    {state.credentialProviders.map((entry) => (
                      <option key={entry.id} value={entry.id}>
                        {entry.displayName}
                      </option>
                    ))}
                  </Select>
                ) : null}
                <Button disabled={busy || !username.trim()} variant="primary">
                  {t("Sign in")}
                </Button>
                {state.passwordResetAvailable ? (
                  <Button
                    type="button"
                    variant="subtle"
                    disabled={busy || !username.trim()}
                    onClick={() => void resetPassword()}
                  >
                    {t("Email a password reset link")}
                  </Button>
                ) : null}
                {resetNotice ? <p role="status">{resetNotice}</p> : null}
              </form>
            ) : null}
            {providers.map((provider) => (
              <Button
                key={provider.id}
                disabled={busy}
                variant={state.passwordLoginAvailable ? "default" : "primary"}
                onClick={() => void submit({ providerID: provider.id })}
              >
                {t("Continue with {provider}", { provider: provider.displayName })}
              </Button>
            ))}
            {state.deviceAvailable ? (
              <Button disabled={busy} onClick={() => void submit({ method: "device" })}>
                {t("Sign in with a device code")}
              </Button>
            ) : null}
          </div>
        ) : state?.stage === "waiting" ? (
          <div className="astrid-form astrid-auth__waiting" style={{ minHeight: choiceHeight }}>
            {device ? (
              <div className="astrid-auth__code" role="status" aria-busy={!prompt}>
                {prompt ? (
                  <>
                    <span>{t("Check this code before approving sign-in.")}</span>
                    <strong>{prompt.code}</strong>
                    <ServerLink address={prompt.address} activationURL={prompt.activationURL} />
                    <p className="astrid-screen__subtitle">
                      {prompt.opened
                        ? t("Waiting for approval. If sign-in took you elsewhere, reopen the link.")
                        : t(
                            "Sign in if asked. Reopen the link if you don’t see the approval screen.",
                          )}
                    </p>
                  </>
                ) : (
                  <span className="astrid-screen__subtitle">{t("Requesting a code…")}</span>
                )}
              </div>
            ) : (
              <p className="astrid-screen__subtitle" role="status">
                {state.activity === "password"
                  ? t("Signing in…")
                  : t("Finish signing in in your browser.")}
              </p>
            )}
            <Button onClick={() => void submit(null)}>{t("Cancel")}</Button>
          </div>
        ) : null}
        {failed || (empty && state?.stage === "ready") ? (
          <Button disabled={busy} onClick={() => void submit({ method: "retry" })}>
            {t("Try again")}
          </Button>
        ) : null}
        <Button type="button" variant="subtle" onClick={() => manageServers()}>
          {t("Manage servers…")}
        </Button>
      </div>
    </div>
  );
}
