import { useEffect, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type { ServerSummary, SignInState } from "../../bridge/types";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useSlowWait } from "../../hooks/useSlowWait";
import { useEscapeToCancel } from "../../hooks/useEscapeToCancel";
import { claimFocus } from "../../utils/focus";
import { Notice } from "../../components/common/Notice";
import { Spinner } from "../../components/common/Spinner";
import { Button } from "../../components/common/Button";
import { ServerLink } from "../connection/ServerLink";
import { Input, Select } from "../../components/forms/Input";
import { t } from "../../i18n";

type Login =
  | { providerID: string }
  | { method: "password"; username: string; password: string; provider?: string }
  | { method: "device" | "retry" };

export function SignInScreen({
  server,
  covered = false,
}: {
  server?: ServerSummary;
  covered?: boolean;
}) {
  const bridge = useBridge();
  const manageServers = useServerManager();
  const [state, setState] = useState<SignInState | null>(null);
  const [showPassword, setShowPassword] = useState(false);
  const [username, setUsername] = useState("");
  const [provider, setProvider] = useState("");
  const [resetNotice, setResetNotice] = useState<{ text: string; failed?: boolean }>();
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
  const [waitingHeight, setWaitingHeight] = useState(0);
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
    if (choices.current && kind === "choice") setWaitingHeight(choices.current.offsetHeight);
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
    if (covered || sending || startedView.current === view) return;
    startedView.current = view;
    const closingDialog = document.activeElement?.closest("[data-closing]");
    if (view === "waiting") claimFocus(waiting.current, closingDialog);
    else if (view === "retry") claimFocus(retry.current, closingDialog);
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
      claimFocus(resumed ?? start, closingDialog);
    }
  }, [view, sending, covered]);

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
    setResetNotice(undefined);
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
      setResetNotice({ text: t("If the account exists, Silo will email a reset link.") });
    } catch {
      setResetNotice({ text: t("Try again."), failed: true });
    } finally {
      setResetting(false);
    }
  };
  const loading = view === "loading";
  const prompt = state?.devicePrompt;
  const device = state?.activity === "device";
  const heading = t("Sign in to your server");
  const browserOnly = state?.notes.find((note) => note.id === "no-native-handoff");
  const passwordlessGuidance =
    providers.length && state?.deviceAvailable
      ? t("Continue in your browser or use a device code.")
      : providers.length
        ? t("Continue in your browser.")
        : state?.deviceAvailable
          ? t("Use a device code to sign in.")
          : undefined;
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
  const transportWarning = server?.baseURL.startsWith("http://") ? (
    <Notice tone="warning">
      <strong>{t("Unencrypted connection")}</strong>
      <span>{t("Sign in over HTTP only on a network you trust.")}</span>
    </Notice>
  ) : null;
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
    <div className="astrid-auth__step" ref={screen}>
      <h1 className="astrid-auth__heading">{heading}</h1>
      {server ? <ServerLink key={server.baseURL} address={server.baseURL} /> : null}
      {loading ? (
        <div className="astrid-auth__status" role="status">
          <Spinner size="section" />
          {state?.stage === "signedIn" ? t("Signed in") : t("Checking sign-in methods…")}
        </div>
      ) : null}
      {browserOnly && view !== "waiting" && !loading ? (
        <Notice tone={empty ? "error" : "neutral"}>
          <strong>{t("Browser sign-in required")}</strong>
          <span>{browserOnly.text}</span>
        </Notice>
      ) : null}
      {!loading &&
      (failed ||
        ((!browserOnly || !empty) && state?.errorMessage && !state.errorFields?.length)) ? (
        <Notice tone="error">
          <strong>{t("Couldn’t sign in")}</strong>
          <span>{failed ? t("Try again.") : state?.errorMessage}</span>
        </Notice>
      ) : null}
      {state?.passwordLoginAvailable ? transportWarning : null}
      {state && offered && !empty ? (
        <div key="choices" className="astrid-form astrid-auth__content" ref={choices}>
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
              {resetNotice ? (
                <Notice tone={resetNotice.failed ? "error" : "success"}>
                  <strong>
                    {resetNotice.failed ? t("Couldn’t request a reset") : t("Reset requested")}
                  </strong>
                  <span>{resetNotice.text}</span>
                </Notice>
              ) : null}
            </form>
          ) : null}
          {!state.passwordLoginAvailable && passwordlessGuidance ? (
            <p className="astrid-auth__guidance">{passwordlessGuidance}</p>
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
          className="astrid-form astrid-auth__waiting astrid-auth__content"
          role="group"
          aria-label={heading}
          tabIndex={-1}
          style={{ minBlockSize: waitingHeight || undefined }}
        >
          {device ? (
            <div className="astrid-auth__code">
              {prompt ? (
                <>
                  <p className="astrid-auth__guidance">
                    {t("Check this code before approving sign-in.")}
                  </p>
                  <strong>{prompt.code}</strong>
                  <ServerLink address={prompt.address} activationURL={prompt.activationURL} />
                  <p className="astrid-auth__guidance" role="status">
                    {prompt.opened
                      ? t("Waiting for approval in your browser.")
                      : t("Open the activation page to approve sign-in.")}
                  </p>
                </>
              ) : (
                <div className="astrid-auth__status" role="status">
                  <Spinner />
                  {t("Requesting a device code…")}
                </div>
              )}
            </div>
          ) : (
            <Notice tone="neutral">
              <strong>{t("Waiting for browser sign-in")}</strong>
              <span>{t("Finish signing in in your browser, then return to Astrid.")}</span>
            </Notice>
          )}
          <Button onClick={() => void submit(null)}>{t("Cancel")}</Button>
        </div>
      ) : null}
      {state?.passwordLoginAvailable ? null : transportWarning}
      {view === "retry" || (!loading && failed) ? (
        <Button
          ref={retry}
          variant="primary"
          disabled={pending}
          onClick={() => void submit({ method: "retry" })}
        >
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
          disabled={pending || view === "waiting"}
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
  );
}
