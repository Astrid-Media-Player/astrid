import { errorMessage } from "../../bridge/client";
// The Account settings: the signed-in Silo account (shared by every household
// profile), the account password, and the Sign-in section's material — linked
// sign-in providers, signed-in devices, app keys and the acting profile's
// settings devices. These are account-level concerns, distinct from the acting
// profile's own settings.
import { useCallback, useEffect, useRef, useState } from "react";
import { Commands } from "../../bridge/types";
import type {
  AccountSecurityState,
  InputFieldName,
  LoginSessionPayload,
  SettingsDevicePayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { reasonFrom, withReason } from "../../components/common/toastMessages";
import { showToast } from "../../components/common/toasts";
import { Button } from "../../components/common/Button";
import { Notice } from "../../components/common/Notice";
import { FieldError, invalidProps } from "../../components/forms/FieldError";
import {
  commandFailure,
  fieldMessage,
  formMessage,
  type InputFailure,
} from "../../components/forms/inputFailure";
import { Icon, type IconName } from "../../components/common/Icon";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Switch } from "../../components/common/Switch";
import { t, formatInstant as formatInstantLocalized } from "../../i18n";
import { SavingStatus, SettingsFact, SettingsRow } from "./SettingsRow";

/** Loads the account-level settings material (password capability, login
 * sessions, linked identities, devices) once per mount. */
export function useAccountSecurityState(): {
  state: AccountSecurityState | null;
  loading: boolean;
  error: string | null;
  reload: () => void;
} {
  const bridge = useBridge();
  const [state, setState] = useState<AccountSecurityState | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const reload = useCallback(() => {
    let cancelled = false;
    setLoading(true);
    setError(null);
    bridge
      .send<AccountSecurityState>(Commands.settingsAccount, {})
      .then((next) => {
        if (!cancelled) setState(next);
      })
      .catch((cause) => {
        if (!cancelled)
          setError(errorMessage(cause, t("Couldn't load your account details. Try again.")));
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
  }, [bridge]);
  useEffect(() => {
    reload();
  }, [reload]);
  return { state, loading, error, reload };
}

/** Formats an ISO 8601 instant for display in the active locale, falling back
 * to the raw text when it is not a date. */
export function formatInstant(raw: string | undefined | null): string {
  return formatInstantLocalized(raw);
}

/** The glyph that stands for a device, by the platform name the server
 * reported (`tvOS`, `iOS`, `macOS`, …). An unknown or empty platform gets the
 * generic laptop. */
export function platformIcon(platform: string | undefined | null): IconName {
  const value = (platform ?? "").toLowerCase();
  if (value === "tvos" || value.includes("tv")) return "tv";
  if (value.includes("ipad") || value.includes("tablet")) return "tablet";
  if (
    value.includes("ios") ||
    value.includes("iphone") ||
    value.includes("android") ||
    value.includes("phone")
  ) {
    return "phone";
  }
  if (value.includes("web") || value.includes("browser")) return "globe";
  if (/^mac(?:os| os|intosh|$)/.test(value)) return "mac";
  return "laptop";
}

/** The email provider name for a linked identity row. */
function identityName(identity: { providerName: string; providerID: string }): string {
  return identity.providerName || identity.providerID;
}

/** The small leading glyph on a settings row. */
function RowIcon({ name }: { name: IconName }) {
  return <Icon name={name} size={16} className="astrid-settings-row-icon" />;
}

/** The Account section's Password card: change (or first set) the account
 * password. Shown in the same fact-row layout as the rest of Settings. */
export function SettingsAccountCard({
  state,
  reload,
}: {
  state: AccountSecurityState | null;
  reload: () => void;
}) {
  const bridge = useBridge();
  const [current, setCurrent] = useState("");
  const [next, setNext] = useState("");
  const [confirm, setConfirm] = useState("");
  const [signOutOthers, setSignOutOthers] = useState(false);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<InputFailure>();
  // Only this form knows the repeated password, so it judges the match itself.
  const [mismatch, setMismatch] = useState(false);
  const [done, setDone] = useState<"changed" | "set" | null>(null);

  const password = state?.password;
  if (!state) return null;
  if (!password) {
    return (
      <section className="astrid-settings-card" data-setting="password" aria-label={t("Password")}>
        <header className="astrid-settings-card__head">
          <h3>{t("Password")}</h3>
        </header>
        <p className="astrid-settings-card__note">
          {state.failures?.password ?? t("This server doesn't offer password changes here.")}
        </p>
      </section>
    );
  }
  const capability = password.capability;
  const canChange = capability.allowed && capability.state === "available";
  const canAdd = capability.addPassword && capability.state === "available";
  const changeIncomplete = !next || (!canAdd && (!current || !confirm));
  const currentError = fieldMessage(failure, "currentPassword");
  const nextError = fieldMessage(failure, "newPassword");
  const confirmError = mismatch
    ? t("The new passwords don't match. Type the new password again.")
    : undefined;
  const formError = formMessage(failure, ["currentPassword", "newPassword"]);
  const correct = (field: InputFieldName) => {
    if (failure?.fields.includes(field)) setFailure(undefined);
  };
  const rules = [
    t("At least {count} characters", { count: capability.minimumPasswordLength }),
    ...(password.policy?.requireUppercase ? [t("One uppercase letter")] : []),
    ...(password.policy?.requireSpecial ? [t("One symbol or punctuation mark")] : []),
  ];

  const submit = () => {
    if (busy) return;
    if (!canAdd && next !== confirm) {
      setMismatch(true);
      return;
    }
    setBusy(true);
    setFailure(undefined);
    setDone(null);
    const command = canAdd ? Commands.settingsAddPassword : Commands.settingsChangePassword;
    const payload = canAdd
      ? { newPassword: next }
      : {
          currentPassword: current,
          newPassword: next,
          signOutOthers: capability.signOutOtherSessions && signOutOthers,
        };
    bridge
      .send<AccountSecurityState>(command, payload)
      .then(() => {
        setCurrent("");
        setNext("");
        setConfirm("");
        setSignOutOthers(false);
        setDone(canAdd ? "set" : "changed");
        reload();
      })
      .catch((cause) => setFailure(commandFailure(cause, t("Could not sync from server"))))
      .finally(() => setBusy(false));
  };

  return (
    <section className="astrid-settings-card" data-setting="password" aria-label={t("Password")}>
      <header className="astrid-settings-card__head">
        <h3>{t("Password")}</h3>
        <p className="astrid-settings-card__hint">
          {canAdd
            ? t("This account doesn't have a password set.")
            : t("Your Silo account password.")}
        </p>
      </header>
      {!canChange && !canAdd ? (
        <p className="astrid-settings-card__note">
          {t("Only the primary profile can change the account password.")}
        </p>
      ) : (
        <>
          <dl className="astrid-settings-facts">
            {!canAdd ? (
              <SettingsFact
                field
                label={
                  <label htmlFor="astrid-settings-current-password">{t("Current password")}</label>
                }
              >
                <div className="astrid-settings-inline-field">
                  <div className="astrid-settings-inline-field__control">
                    <input
                      id="astrid-settings-current-password"
                      className="astrid-input"
                      type="password"
                      autoComplete="current-password"
                      value={current}
                      disabled={busy}
                      {...invalidProps("astrid-settings-current-password-error", currentError)}
                      onChange={(event) => {
                        setCurrent(event.target.value);
                        correct("currentPassword");
                      }}
                    />
                    <FieldError
                      id="astrid-settings-current-password-error"
                      message={currentError}
                    />
                  </div>
                </div>
              </SettingsFact>
            ) : null}
            <SettingsFact
              field
              label={<label htmlFor="astrid-settings-new-password">{t("New password")}</label>}
            >
              <div className="astrid-settings-inline-field">
                <div className="astrid-settings-inline-field__control">
                  <input
                    id="astrid-settings-new-password"
                    className="astrid-input"
                    type="password"
                    autoComplete="new-password"
                    value={next}
                    disabled={busy}
                    {...invalidProps("astrid-settings-new-password-error", nextError)}
                    onChange={(event) => {
                      setNext(event.target.value);
                      correct("newPassword");
                      setMismatch(false);
                    }}
                  />
                  <FieldError id="astrid-settings-new-password-error" message={nextError} />
                </div>
              </div>
            </SettingsFact>
            {!canAdd ? (
              <SettingsFact
                field
                label={
                  <label htmlFor="astrid-settings-confirm-password">
                    {t("Confirm new password")}
                  </label>
                }
              >
                <div className="astrid-settings-inline-field">
                  <div className="astrid-settings-inline-field__control">
                    <input
                      id="astrid-settings-confirm-password"
                      className="astrid-input"
                      type="password"
                      autoComplete="new-password"
                      value={confirm}
                      disabled={busy}
                      {...invalidProps("astrid-settings-confirm-password-error", confirmError)}
                      onChange={(event) => {
                        setConfirm(event.target.value);
                        setMismatch(false);
                      }}
                    />
                    <FieldError
                      id="astrid-settings-confirm-password-error"
                      message={confirmError}
                    />
                  </div>
                </div>
              </SettingsFact>
            ) : null}
            {capability.signOutOtherSessions && !canAdd ? (
              <SettingsFact label={t("Sign out of other devices")}>
                <Switch
                  checked={signOutOthers}
                  disabled={busy}
                  label={t("Sign out of other devices")}
                  onChange={setSignOutOthers}
                />
              </SettingsFact>
            ) : null}
          </dl>
          <p className="astrid-settings-card__note">{rules.join(" · ")}</p>
          {formError ? <Notice tone="error">{formError}</Notice> : null}
          {done ? (
            <Notice tone="success">
              {t(done === "set" ? "Password set." : "Password changed.")}
            </Notice>
          ) : null}
          <div className="astrid-settings-card__actions">
            {busy && <SavingStatus />}
            <Button
              variant="primary"
              size="sm"
              disabled={busy || changeIncomplete}
              onClick={submit}
            >
              {canAdd ? t("Set password") : t("Change password")}
            </Button>
          </div>
        </>
      )}
    </section>
  );
}

/** The Linked sign-in card: external sign-in providers (SSO) connected to the
 * account, with unlink where the server allows it. */
export function SettingsIdentitiesCard({
  state,
  reload,
}: {
  state: AccountSecurityState | null;
  reload: () => void;
}) {
  const bridge = useBridge();
  const [pendingID, setPendingID] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const identities = state?.identities;
  if (!state) return null;
  if (!identities) {
    return (
      <section
        className="astrid-settings-card"
        data-setting="identities"
        aria-label={t("Linked sign-in")}
      >
        <header className="astrid-settings-card__head">
          <h3>{t("Linked sign-in")}</h3>
        </header>
        <p className="astrid-settings-card__note">
          {state.failures?.identities ?? t("Your server doesn't show linked sign-in providers.")}
        </p>
      </section>
    );
  }
  const unlink = (id: string) => {
    setPendingID(null);
    setBusy(true);
    setError(null);
    bridge
      .send<AccountSecurityState>(Commands.settingsUnlinkIdentity, { id })
      .then(() => reload())
      .catch((cause) =>
        setError(errorMessage(cause, t("That sign-in provider couldn't be unlinked. Try again."))),
      )
      .finally(() => setBusy(false));
  };
  return (
    <section
      className="astrid-settings-card"
      data-setting="identities"
      aria-label={t("Linked sign-in")}
    >
      <header className="astrid-settings-card__head">
        <h3>{t("Linked sign-in")}</h3>
        <p className="astrid-settings-card__hint">{t("Providers linked to your account.")}</p>
      </header>
      {error ? <Notice tone="error">{error}</Notice> : null}
      {identities.items.length === 0 ? (
        <p className="astrid-settings-card__note">
          {t("No sign-in providers are linked to this account.")}
        </p>
      ) : (
        <div className="astrid-pref-list">
          {identities.items.map((identity) => (
            <SettingsRow
              key={identity.id}
              data-identity-row={identity.id}
              actionsLabel={identityName(identity)}
              label={
                <>
                  <RowIcon name="link" />
                  {identityName(identity)}
                  <span className="astrid-settings-badge" data-tone="accent">
                    {t("Linked")}
                  </span>
                </>
              }
              details={
                <span className="astrid-pref-row__detail">
                  {[
                    identity.displayName || identity.username,
                    identity.email,
                    identity.lastSignInAt
                      ? t("Last used {time}", { time: formatInstant(identity.lastSignInAt) })
                      : identity.linkedAt
                        ? t("Linked {time}", { time: formatInstant(identity.linkedAt) })
                        : null,
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </span>
              }
            >
              {identities.canUnlink ? (
                <Button
                  size="sm"
                  variant="subtle"
                  disabled={busy}
                  onClick={() => setPendingID(identity.id)}
                >
                  {t("Unlink")}
                </Button>
              ) : null}
            </SettingsRow>
          ))}
        </div>
      )}
      {pendingID ? (
        <ConfirmDialog
          title={t("Unlink this sign-in provider?")}
          message={t(
            "You won't be able to sign in with this provider any more. Any other ways to sign in will not be affected.",
          )}
          icon="linkBreak"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={t("Unlink")}
          busy={busy}
          onCancel={() => setPendingID(null)}
          onConfirm={() => unlink(pendingID)}
        />
      ) : null}
    </section>
  );
}

/** The Sessions card: the account's signed-in devices, with a Sign out action
 * on every session other than this one. */
export function SettingsSessionsCard({
  state,
  reload,
}: {
  state: AccountSecurityState | null;
  reload: () => void;
}) {
  const bridge = useBridge();
  const [pending, setPending] = useState<LoginSessionPayload | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const sessions = state?.sessions;
  if (!state) return null;
  if (!sessions) {
    return (
      <section
        className="astrid-settings-card"
        data-setting="sessions"
        aria-label={t("Signed-in devices")}
      >
        <header className="astrid-settings-card__head">
          <h3>{t("Signed-in devices")}</h3>
        </header>
        <p className="astrid-settings-card__note">
          {state.failures?.sessions ?? t("Your server doesn't list signed-in devices.")}
        </p>
      </section>
    );
  }
  const canRevokeOthers = sessions.capabilities?.revokeOtherSessions ?? true;
  const items = sessions.sessions;
  const revoke = (session: LoginSessionPayload) => {
    setPending(null);
    setBusy(true);
    setError(null);
    bridge
      .send<AccountSecurityState>(Commands.settingsRevokeSession, { id: session.id })
      .then(() => reload())
      .catch((cause) =>
        setError(errorMessage(cause, t("That device couldn't be signed out. Try again."))),
      )
      .finally(() => setBusy(false));
  };

  return (
    <section
      className="astrid-settings-card"
      data-setting="sessions"
      aria-label={t("Signed-in devices")}
    >
      <header className="astrid-settings-card__head">
        <h3>{t("Signed-in devices")}</h3>
      </header>
      {error ? <Notice tone="error">{error}</Notice> : null}
      {items.length === 0 ? (
        <p className="astrid-settings-card__note">{t("No devices are signed in.")}</p>
      ) : (
        <div className="astrid-pref-list">
          {items.map((session) => {
            const signedIn = t("Signed in {time}", { time: formatInstant(session.createdAt) });
            const activity = session.lastSeenAt
              ? t("Last seen {time}", { time: formatInstant(session.lastSeenAt) })
              : signedIn;
            return (
              <SettingsRow
                key={session.id}
                data-session-current={session.current || undefined}
                actionsLabel={session.deviceName || t("Unknown device")}
                className="astrid-session"
                leading={<RowIcon name={platformIcon(session.devicePlatform)} />}
                label={
                  <>
                    {session.deviceName || t("Unknown device")}
                    {session.current ? (
                      <span className="astrid-settings-badge">{t("This device")}</span>
                    ) : null}
                  </>
                }
                details={
                  session.ipAddress || session.lastSeenAt ? (
                    <details className="astrid-pref-row__detail astrid-accordion-details">
                      <summary>{activity}</summary>
                      <div className="astrid-accordion-body">
                        {session.lastSeenAt ? <div>{signedIn}</div> : null}
                        {session.ipAddress ? <div>{session.ipAddress}</div> : null}
                      </div>
                    </details>
                  ) : (
                    <span className="astrid-pref-row__detail">{activity}</span>
                  )
                }
              >
                {!session.current ? (
                  <Button
                    size="sm"
                    variant="subtle"
                    disabled={busy || !canRevokeOthers}
                    onClick={() => setPending(session)}
                  >
                    {t("Sign out")}
                  </Button>
                ) : null}
              </SettingsRow>
            );
          })}
        </div>
      )}
      {sessions.hasMore ? (
        <p className="astrid-settings-card__note">
          {t("Only the most recent sign-ins are listed.")}
        </p>
      ) : null}
      {pending ? (
        <ConfirmDialog
          title={t("Sign out this device?")}
          message={t("“{device}” will need to sign back in again.", {
            device: pending.deviceName || t("Unknown device"),
          })}
          icon="signOut"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={t("Sign out")}
          busy={busy}
          onCancel={() => setPending(null)}
          onConfirm={() => revoke(pending)}
        />
      ) : null}
    </section>
  );
}

/** The App keys card: the account's enrolled app and device keys (device
 * sign-in, other apps), with revocation where the session may manage them. */
export function SettingsAppKeysCard({
  state,
  reload,
}: {
  state: AccountSecurityState | null;
  reload: () => void;
}) {
  const bridge = useBridge();
  const [pending, setPending] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const appKeys = state?.appKeys;
  if (!state || !appKeys || !appKeys.canList) return null;
  if (appKeys.keys.length === 0) return null;
  const revoke = (id: string) => {
    setPending(null);
    setBusy(true);
    setError(null);
    bridge
      .send<AccountSecurityState>(Commands.settingsRevokeAppKey, { id })
      .then(() => reload())
      .catch((cause) =>
        setError(errorMessage(cause, t("That key couldn't be revoked. Try again."))),
      )
      .finally(() => setBusy(false));
  };
  return (
    <section className="astrid-settings-card" data-setting="keys" aria-label={t("App keys")}>
      <header className="astrid-settings-card__head">
        <h3>{t("App keys")}</h3>
        <p className="astrid-settings-card__hint">
          {t("Devices and apps that sign in with a key.")}
        </p>
      </header>
      {error ? <Notice tone="error">{error}</Notice> : null}
      <div className="astrid-pref-list">
        {appKeys.keys.map((key) => (
          <SettingsRow
            key={key.id}
            actionsLabel={key.name || t("Unknown device")}
            label={
              <>
                <RowIcon name="key" />
                {key.name || t("Unknown device")}
                {key.status === "pending" ? (
                  <span className="astrid-settings-badge">{t("Waiting for approval")}</span>
                ) : null}
              </>
            }
            details={
              <span className="astrid-pref-row__detail">
                {[
                  key.kind === "app" ? t("App") : t("Device"),
                  key.platform,
                  key.enrolledAt
                    ? t("Added {time}", { time: formatInstant(key.enrolledAt) })
                    : null,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </span>
            }
          >
            {appKeys.canManage ? (
              <Button size="sm" variant="subtle" disabled={busy} onClick={() => setPending(key.id)}>
                {t("Revoke")}
              </Button>
            ) : null}
          </SettingsRow>
        ))}
      </div>
      {pending ? (
        <ConfirmDialog
          title={t("Revoke this key?")}
          message={t("The key stops working and anything signed in with it is signed out.")}
          icon="key"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={t("Revoke")}
          busy={busy}
          onCancel={() => setPending(null)}
          onConfirm={() => revoke(pending)}
        />
      ) : null}
    </section>
  );
}

type DeviceCommand =
  | typeof Commands.settingsRenameDevice
  | typeof Commands.settingsClearDeviceSettings
  | typeof Commands.settingsForgetDevice;

const nameOf = (device: SettingsDevicePayload) => device.customName || device.deviceName;

/** The toast once the server has changed `device`. A rename to nothing puts
 * the device's own name back. */
export function deviceChanged(
  command: DeviceCommand,
  device: SettingsDevicePayload,
  customName?: string,
): string {
  const name = nameOf(device);
  switch (command) {
    case Commands.settingsRenameDevice:
      return t("“{name}” has been renamed to “{newName}”.", {
        name,
        newName: customName || device.deviceName,
      });
    case Commands.settingsClearDeviceSettings:
      return t("The settings for “{name}” have been cleared.", { name });
    case Commands.settingsForgetDevice:
      return t("“{name}” has been forgotten.", { name });
  }
}

function deviceUnchanged(command: DeviceCommand, name: string): string {
  switch (command) {
    case Commands.settingsRenameDevice:
      return t("Could not rename “{name}”.", { name });
    case Commands.settingsClearDeviceSettings:
      return t("Could not clear the settings for “{name}”.", { name });
    case Commands.settingsForgetDevice:
      return t("Could not forget “{name}”.", { name });
  }
}

/** The Devices card: the acting profile's settings devices. Rename, clear
 * settings, or forget a device. */
export function SettingsDevicesCard({
  state,
  reload,
}: {
  state: AccountSecurityState | null;
  reload: () => void;
}) {
  const bridge = useBridge();
  const [editing, setEditing] = useState<string | null>(null);
  const [name, setName] = useState("");
  const [confirmClear, setConfirmClear] = useState<SettingsDevicePayload | null>(null);
  const [confirmForget, setConfirmForget] = useState<SettingsDevicePayload | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();

  const card = useRef<HTMLElement>(null);
  const stopEditing = (deviceID: string) => {
    setEditing(null);
    const row = Array.from(
      card.current?.querySelectorAll<HTMLElement>("[data-device-row]") ?? [],
    ).find((element) => element.dataset.deviceRow === deviceID);
    row?.querySelector<HTMLElement>(".astrid-settings-device-actions button")?.focus();
  };
  if (!state) return null;
  const devices = state.devices ?? [];
  const run = (command: DeviceCommand, device: SettingsDevicePayload, customName?: string) => {
    setConfirmClear(null);
    setConfirmForget(null);
    setBusy(true);
    setError(undefined);
    bridge
      .send<AccountSecurityState>(command, {
        deviceID: device.deviceID,
        ...(command === Commands.settingsRenameDevice ? { customName: customName || null } : {}),
      })
      .then(() => {
        setEditing(null);
        showToast({ message: deviceChanged(command, device, customName), tone: "success" });
        reload();
      })
      .catch((cause: unknown) =>
        setError(withReason(deviceUnchanged(command, nameOf(device)), reasonFrom(cause))),
      )
      .finally(() => setBusy(false));
  };

  return (
    <section
      ref={card}
      className="astrid-settings-card"
      data-setting="devices"
      aria-label={t("Devices")}
    >
      <header className="astrid-settings-card__head">
        <h3>{t("Devices")}</h3>
        <p className="astrid-settings-card__hint">
          {t("Devices that have saved settings for your profile.")}
        </p>
      </header>
      {state.failures?.devices ? (
        <p className="astrid-settings-card__note">{state.failures.devices}</p>
      ) : null}
      {busy && <SavingStatus />}
      {error ? (
        <div className="astrid-settings-profile-card__error" role="alert">
          <Icon name="warningCircle" size={13} />
          <span>{error}</span>
        </div>
      ) : null}
      {devices.length === 0 ? (
        <p className="astrid-settings-card__note">
          {t("No devices have saved settings for this profile yet.")}
        </p>
      ) : (
        <div className="astrid-pref-list">
          {devices.map((device) => {
            const isCurrent = device.isCurrentDevice;
            const displayName = nameOf(device);
            const saveName = () => run(Commands.settingsRenameDevice, device, name.trim());
            return (
              <SettingsRow
                key={device.deviceID}
                data-device-row={device.deviceID}
                actionsLabel={displayName}
                controlClassName="astrid-settings-device-actions"
                label={
                  <>
                    <RowIcon name={platformIcon(device.devicePlatform)} />
                    {displayName}
                    {isCurrent ? (
                      <span className="astrid-settings-badge">{t("This device")}</span>
                    ) : null}
                  </>
                }
                details={
                  <>
                    <span className="astrid-pref-row__detail">
                      {[
                        device.profileName,
                        device.changedCount > 0
                          ? t(
                              "{count, plural, one {# setting of its own} other {# settings of its own}}",
                              {
                                count: device.changedCount,
                              },
                            )
                          : t("Uses the profile's settings"),
                        device.lastSeenAt
                          ? t("Last seen {time}", { time: formatInstant(device.lastSeenAt) })
                          : null,
                      ]
                        .filter(Boolean)
                        .join(" · ")}
                    </span>
                    {editing === device.deviceID ? (
                      <div className="astrid-settings-inline-field" data-owns-escape>
                        <input
                          className="astrid-input"
                          type="text"
                          autoFocus
                          maxLength={120}
                          placeholder={device.deviceName}
                          aria-label={t("Device name")}
                          value={name}
                          disabled={busy}
                          onChange={(event) => setName(event.target.value)}
                          onKeyDown={(event) => {
                            if (event.key === "Enter") saveName();
                            if (event.key === "Escape") stopEditing(device.deviceID);
                          }}
                        />
                        <Button size="sm" variant="primary" disabled={busy} onClick={saveName}>
                          {t("Save")}
                        </Button>
                        <Button
                          size="sm"
                          variant="subtle"
                          disabled={busy}
                          onClick={() => stopEditing(device.deviceID)}
                        >
                          {t("Cancel")}
                        </Button>
                      </div>
                    ) : null}
                  </>
                }
              >
                <Button
                  size="sm"
                  variant="subtle"
                  disabled={busy}
                  onClick={() => {
                    setEditing(device.deviceID);
                    setName(device.customName ?? "");
                  }}
                >
                  {t("Rename")}
                </Button>
                {device.changedCount > 0 ? (
                  <Button
                    size="sm"
                    variant="subtle"
                    disabled={busy}
                    onClick={() => setConfirmClear(device)}
                  >
                    {t("Clear settings")}
                  </Button>
                ) : null}
                {!isCurrent ? (
                  <Button
                    size="sm"
                    variant="subtle"
                    disabled={busy}
                    onClick={() => setConfirmForget(device)}
                  >
                    {t("Forget")}
                  </Button>
                ) : null}
              </SettingsRow>
            );
          })}
        </div>
      )}
      {confirmClear ? (
        <ConfirmDialog
          title={t("Clear this device's settings?")}
          message={t("The device goes back to this profile's own settings.")}
          icon="settings"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={t("Clear settings")}
          busy={busy}
          onCancel={() => setConfirmClear(null)}
          onConfirm={() => run(Commands.settingsClearDeviceSettings, confirmClear)}
        />
      ) : null}
      {confirmForget ? (
        <ConfirmDialog
          title={t("Forget this device?")}
          message={t(
            "The settings it saved for this profile are cleared and the device will be removed from the list.",
          )}
          icon="devices"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={t("Forget")}
          busy={busy}
          onCancel={() => setConfirmForget(null)}
          onConfirm={() => run(Commands.settingsForgetDevice, confirmForget)}
        />
      ) : null}
    </section>
  );
}
