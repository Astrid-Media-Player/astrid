import { useEffect, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type { ServerSummary, SignInState } from "../../bridge/types";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useSlowWait } from "../../hooks/useSlowWait";
import { useEscapeToCancel } from "../../hooks/useEscapeToCancel";
import { claimFocus } from "../../utils/focus";
import { SessionTransition } from "../../app/SessionTransition";
import { Button } from "../../components/common/Button";
import { AuthHeader } from "../connection/AuthHeader";
import { ServerLink, serverLabel } from "../connection/ServerLink";
import { Icon } from "../../components/common/Icon";
import { Input, Select } from "../../components/forms/Input";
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
  const [missing, setMissing] = useState<"username" | "password">();
  const [resetting, setResetting] = useState(false);
  const screen = useRef<HTMLDivElement>(null);
  const form = useRef<HTMLFormElement>(null);
  const usernameField = useRef<HTMLInputElement>(null);
  const passwordField = useRef<HTMLInputElement>(null);
  const waiting = useRef<HTMLDivElement>(null);
  const retry = useRef<HTMLButtonElement>(null);
  const choices = useRef<HTMLDivElement>(null);
  /** The button that began the last attempt, to return to if it fails. */
  const lastChoice = useRef<string>();
  /** The view whose first control has been focused. */
  const startedView = useRef<string>();
  const [choiceHeight, setChoiceHeight] = useState(0);
  const [sending, setSending] = useState<"password" | "choice" | "cancel">();
  const [failed, setFailed] = useState(false);
  // A bridge event can overtake the initial read or a command reply.
  const revision = useRef(0);
  const prefilled = useRef(false);
  const apply = (next: SignInState) => {
    setState(next);
    const previous = next?.previousUsername;
    if (!previous || prefilled.current) return;
    prefilled.current = true;
    setUsername((current) => current || previous);
  };
  useBridgeEvent<SignInState>(Events.signInChanged, (next) => {
    revision.current++;
    apply(next);
    setFailed(false);
  });
  useEffect(() => {
    const read = revision.current;
    void bridge.send<SignInState>(Commands.signInState, {}).then(
      (next) => {
        if (revision.current === read) apply(next);
      },
      () => {
        if (revision.current === read) setFailed(true);
      },
    );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bridge]);

  const submit = async (login: Login | null) => {
    const kind = !login
      ? "cancel"
      : "method" in login && login.method === "password"
        ? "password"
        : "choice";
    setShowPassword(false);
    if (choices.current) setChoiceHeight(choices.current.offsetHeight);
    setSending(kind);
    startedView.current = undefined;
    setFailed(false);
    const request = ++revision.current;
    try {
      const next = await bridge.send<SignInState>(
        login ? Commands.signInStart : Commands.signInCancel,
        login ?? {},
      );
      if (revision.current === request) apply(next);
    } catch {
      if (revision.current === request) setFailed(true);
    } finally {
      setSending((current) => (current === kind ? undefined : current));
    }
  };
  const choose = (id: string, login: Login) => {
    lastChoice.current = id;
    void submit(login);
  };

  const signingIn =
    sending === "password" || (state?.stage === "waiting" && state.activity === "password");
  const pending = signingIn || sending !== undefined;
  const canCancel = useSlowWait(signingIn);
  const offered = state?.stage === "ready" || signingIn;
  const providers = state?.nativeSignInServed ? state.providers : [];
  const empty = !providers.length && !state?.deviceAvailable && !state?.passwordLoginAvailable;
  const view =
    !failed && (!state || state.stage === "loading" || state.stage === "signedIn")
      ? "loading"
      : !state || !(offered || state.stage === "waiting") || (offered && empty)
        ? "retry"
        : !offered
          ? "waiting"
          : state.passwordLoginAvailable
            ? "form"
            : "choices";

  // Each view starts at the control that continues sign-in, once no command
  // holds that control disabled.
  useEffect(() => {
    if (sending || startedView.current === view) return;
    startedView.current = view;
    if (view === "waiting") claimFocus(waiting.current);
    else if (view === "retry") claimFocus(retry.current);
    else if (view !== "loading") {
      const buttons = [
        ...(screen.current?.querySelectorAll<HTMLButtonElement>("[data-choice]") ?? []),
      ];
      const resumed = buttons.find((button) => button.dataset.choice === lastChoice.current);
      lastChoice.current = undefined;
      const start =
        view === "choices"
          ? buttons[0]
          : usernameField.current?.value
            ? passwordField.current
            : usernameField.current;
      claimFocus(resumed ?? start);
    }
  }, [view, sending]);

  // A password attempt that ends without a session hands the form back.
  const wasSigningIn = useRef(false);
  useEffect(() => {
    const ended = wasSigningIn.current && !signingIn;
    wasSigningIn.current = signingIn;
    if (!ended || view !== "form") return;
    const field =
      state?.errorFields?.includes("username") && !state.errorFields.includes("password")
        ? usernameField.current
        : passwordField.current;
    // Typing replaces a refused password. After a failed connection it stays
    // ready to send again.
    if (claimFocus(field, form.current) && state?.errorFields?.length) field?.select();
  }, [signingIn, view, state?.errorFields]);

  useEscapeToCancel(screen, signingIn || view === "waiting", () => void submit(null));

  const withdrawError = () => {
    setMissing(undefined);
    setState(
      (current) => current && { ...current, errorMessage: undefined, errorFields: undefined },
    );
  };
  const signIn = () => {
    if (pending) return;
    const name = username.trim();
    const password = passwordField.current?.value ?? "";
    if (!name) {
      setMissing("username");
      usernameField.current?.focus();
    } else if (!password) {
      // Return in the username field moves on. It is not a mistake to report.
      const advancing = document.activeElement === usernameField.current;
      setMissing(advancing ? undefined : "password");
      passwordField.current?.focus();
    } else {
      setMissing(undefined);
      void submit({
        method: "password",
        username: name,
        password,
        ...(provider ? { provider } : {}),
      });
    }
  };
  const resetPassword = async () => {
    if (!username.trim()) {
      setMissing("username");
      usernameField.current?.focus();
      return;
    }
    setResetting(true);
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
      setResetting(false);
    }
  };
  if (view === "loading") {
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
  const heading = server
    ? t("Sign in to {server}", { server: serverLabel(server.baseURL) })
    : t("Sign in");
  const usernameError =
    missing === "username"
      ? t("Enter your username.")
      : state?.errorFields?.includes("username")
        ? state.errorMessage
        : undefined;
  const passwordError =
    missing === "password"
      ? t("Enter your password.")
      : state?.errorFields?.includes("password")
        ? state.errorMessage
        : undefined;
  const cancelButton = canCancel ? (
    <Button
      type="button"
      variant="subtle"
      className="astrid-auth__cancel"
      onClick={() => void submit(null)}
    >
      {t("Cancel")}
    </Button>
  ) : null;

  return (
    <div className="astrid-screen astrid-auth" ref={screen}>
      <div className="astrid-screen__inner">
        <AuthHeader>
          <h2 className="astrid-auth__heading">
            {server && !device ? <ServerLink address={server.baseURL} label={heading} /> : heading}
          </h2>
        </AuthHeader>
        {server?.baseURL.startsWith("http://") && offered ? (
          <p className="astrid-screen__subtitle">{t("This connection uses unencrypted HTTP.")}</p>
        ) : null}
        {failed || (state?.errorMessage && !state.errorFields?.length) ? (
          <div role="alert" className="astrid-screen__error">
            <Icon name="warningCircle" size={16} />
            <span>{failed ? t("Couldn’t complete sign-in. Try again.") : state?.errorMessage}</span>
          </div>
        ) : null}
        {state && offered ? (
          <div key="choices" className="astrid-form" ref={choices}>
            {state.notes.map((note) => (
              <p key={note.id} className="astrid-screen__subtitle">
                {note.text}
              </p>
            ))}
            {state.passwordLoginAvailable ? (
              <form
                ref={form}
                className="astrid-form"
                noValidate
                onSubmit={(event) => {
                  event.preventDefault();
                  signIn();
                }}
              >
                <Input
                  ref={usernameField}
                  label={t("Username")}
                  name="username"
                  autoComplete="username"
                  autoCorrect="off"
                  autoCapitalize="off"
                  spellCheck={false}
                  required
                  maxLength={254}
                  readOnly={signingIn}
                  invalid={!!usernameError}
                  error={passwordError ? undefined : usernameError}
                  aria-describedby={
                    usernameError && passwordError ? "sign-in-password-error" : undefined
                  }
                  value={username}
                  onChange={(e) => {
                    withdrawError();
                    setUsername(e.target.value);
                  }}
                />
                <Input
                  ref={passwordField}
                  id="sign-in-password"
                  label={t("Password")}
                  type={showPassword ? "text" : "password"}
                  name="password"
                  autoComplete="current-password"
                  autoCorrect="off"
                  autoCapitalize="off"
                  spellCheck={false}
                  required
                  maxLength={1024}
                  readOnly={signingIn}
                  invalid={!!passwordError}
                  error={passwordError}
                  onChange={withdrawError}
                  trailingAction={
                    <Button
                      type="button"
                      size="sm"
                      variant="subtle"
                      icon={showPassword ? "eyeSlash" : "eye"}
                      aria-label={showPassword ? t("Hide password") : t("Show password")}
                      onMouseDown={(event) => event.preventDefault()}
                      onClick={() => setShowPassword((shown) => !shown)}
                    />
                  }
                />
                {state.credentialProviders?.length ? (
                  <Select
                    label={t("Account type")}
                    value={provider}
                    disabled={signingIn}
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
                <div className="astrid-form__actions">
                  <Button
                    type="submit"
                    variant="primary"
                    busyLabel={signingIn ? t("Signing in…") : undefined}
                  >
                    {t("Sign in")}
                  </Button>
                  <span className="astrid-visually-hidden" role="status">
                    {signingIn ? t("Signing in…") : ""}
                  </span>
                </div>
                {state.passwordResetAvailable ? (
                  <Button
                    type="button"
                    variant="subtle"
                    disabled={resetting || signingIn}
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
                data-choice={provider.id}
                disabled={pending}
                variant={state.passwordLoginAvailable ? "default" : "primary"}
                onClick={() => choose(provider.id, { providerID: provider.id })}
              >
                {t("Continue with {provider}", { provider: provider.displayName })}
              </Button>
            ))}
            {state.deviceAvailable && !canCancel ? (
              <Button
                data-choice="device"
                disabled={pending}
                onClick={() => choose("device", { method: "device" })}
              >
                {t("Sign in with a device code")}
              </Button>
            ) : null}
            {state.deviceAvailable ? cancelButton : null}
          </div>
        ) : state?.stage === "waiting" ? (
          <div
            key="waiting"
            ref={waiting}
            className="astrid-form astrid-auth__waiting"
            role="group"
            aria-label={heading}
            tabIndex={-1}
            style={{ minHeight: choiceHeight }}
          >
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
                {t("Finish signing in in your browser.")}
              </p>
            )}
            <Button onClick={() => void submit(null)}>{t("Cancel")}</Button>
          </div>
        ) : null}
        {failed || view === "retry" ? (
          <Button ref={retry} disabled={pending} onClick={() => void submit({ method: "retry" })}>
            {t("Try again")}
          </Button>
        ) : null}
        {/* Without a device code there is no other row to give up. */}
        {cancelButton && !state?.deviceAvailable ? (
          cancelButton
        ) : (
          <Button
            type="button"
            variant="subtle"
            onClick={(event) => {
              // The manager returns focus to what had it. WebKit does not focus
              // a clicked button.
              event.currentTarget.focus();
              manageServers();
            }}
          >
            {t("Manage servers…")}
          </Button>
        )}
      </div>
    </div>
  );
}
