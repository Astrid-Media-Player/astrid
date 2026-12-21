import { ProfileImage } from "../../components/media/ProfileImage";
import { Tooltip } from "../../components/common/Tooltip";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Commands } from "../../bridge/types";
import type {
  ProfilePhotoCategoryPayload,
  ProfilePayload,
  ProfilePickerState,
} from "../../bridge/types";
import { SessionTransition } from "../../app/SessionTransition";
import { Button } from "../../components/common/Button";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { forgetSidebarLayout } from "../../utils/sidebarLayout";
import { Icon } from "../../components/common/Icon";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Switch } from "../../components/common/Switch";
import { Toast, ToastRegion } from "../../components/common/Toast";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { t } from "../../i18n";

/** The profile switcher, driven by the native `ProfilePickerModel`.
 *
 * A "who's watching" lineup rather than a form: the household's profile photos
 * in a centred row (with the Add profile tile at the end), each a large face with
 * the name beneath and a secondary line where there is something worth
 * saying. The chosen or unlocking profile is marked by a restrained blue ring
 * on its profile photo and a small check beside its name. A PIN-locked profile asks
 * for its PIN on a clean line beneath the row; nothing sits inside a card.
 *
 * Managing a profile is one click away on the profile itself: a quiet ⋯
 * control on the profile photo (or a right-click anywhere on the tile) opens the app's
 * context menu with Edit profile and — except for the server's primary
 * profile — Delete profile. Edit opens the profile editor (name, child
 * profile, PIN, preset profile photo); delete asks for confirmation first. Add
 * profile and Sign out stay where they already were. */
type PendingWrite =
  | { kind: "create"; name: string; isChild: boolean }
  | { kind: "edit"; profileID: string; name: string; changes: Record<string, unknown> }
  | { kind: "delete"; profileID: string; name: string };

/** A transient confirmation (or refusal) shown at the bottom of the screen. */
interface PickerNotice {
  message: string;
  tone: "success" | "error" | "neutral";
}

export function ProfilePickerScreen({
  interrupted = false,
  scopeServer,
  scopeAccount,
}: {
  /** The connected server and signed-in account, so a deleted profile's
   * locally saved sidebar layout can be forgotten. */
  interrupted?: boolean;
  scopeServer?: string;
  scopeAccount?: string;
} = {}) {
  const bridge = useBridge();
  const manageServers = useServerManager();
  const [state, setState] = useState<ProfilePickerState | null>(null);
  const [pin, setPin] = useState("");
  const [confirmingSignOut, setConfirmingSignOut] = useState(false);
  const [creatingProfile, setCreatingProfile] = useState(false);
  const [editingProfile, setEditingProfile] = useState<ProfilePayload | null>(null);
  const [deletingProfile, setDeletingProfile] = useState<ProfilePayload | null>(null);
  // Why the last create or edit was refused, shown inside that dialog.
  const [createError, setCreateError] = useState<string | undefined>(undefined);
  const [editError, setEditError] = useState<string | undefined>(undefined);
  // A household write waiting for the primary profile's PIN: Silo requires
  // the verified primary profile to create, edit or delete profiles. Once its
  // PIN is accepted, the stored write is sent again.
  const [pendingWrite, setPendingWrite] = useState<PendingWrite | null>(null);
  // The flash message at the bottom: a completed action (created, saved,
  // deleted) or the one-time notice the server sends when a remembered
  // profile could not be resumed as-is.
  const [notice, setNotice] = useState<PickerNotice | null>(null);
  // The native notice last shown, so it is not shown again after its toast
  // has been dismissed.
  const shownServerNotice = useRef<string | undefined>(undefined);
  // The profile just chosen (keyboard, pointer or the PIN prompt), shown as
  // the current one while the native answer is on its way, so the choice
  // registers at once.
  const [chosenID, setChosenID] = useState<string | null>(null);
  const pinInput = useRef<HTMLInputElement>(null);

  const [request, setRequest] = useState(0);
  const [requestFailed, setRequestFailed] = useState(false);
  // Resume a failed or deferred read when the native monitor clears the outage.
  // A populated picker keeps its PIN and any in-progress edits.
  const needsList = !state || !!state.listLoadFailed;
  useEffect(() => {
    if (interrupted || !needsList) return;
    let current = true;
    setRequestFailed(false);
    setState(null);
    bridge.send<ProfilePickerState>(Commands.profileList, {}).then(
      (next) => {
        if (current) setState(next);
      },
      () => {
        if (current) setRequestFailed(true);
      },
    );
    return () => {
      current = false;
    };
  }, [bridge, interrupted, needsList, request]);

  // The server's one-time notice (for example a profile that could not be
  // resumed) is shown as a toast once, then cleared on the server so a later
  // read does not bring it back.
  useEffect(() => {
    const serverNotice = state?.restoredProfileNotice;
    if (!serverNotice || shownServerNotice.current === serverNotice) return;
    shownServerNotice.current = serverNotice;
    setNotice({ message: serverNotice, tone: "neutral" });
  }, [state?.restoredProfileNotice]);

  const dismissNotice = () => {
    setNotice(null);
    if (state?.restoredProfileNotice) {
      bridge
        .send<ProfilePickerState>(Commands.profileClearNotice, {})
        .then(setState)
        .catch(() => {});
    }
  };

  const stage = state?.stage ?? "loading";
  const unlockingID = stage === "choosing" ? state?.unlockingProfileID : undefined;
  const unlockingProfile = unlockingID
    ? state?.profiles.find((entry) => entry.id === unlockingID)
    : undefined;
  // The profile the session is signed in as (the one the switcher was opened
  // from). Shown as active with a quiet "Signed in" line until the user picks
  // another profile.
  const signedInID = stage === "choosing" ? state?.activeProfileID : undefined;
  // The profile marked as current: the one waiting for its PIN, else the one
  // just chosen (while the native answer is on its way), else the profile the
  // session is signed in as.
  const pendingID = unlockingID ?? chosenID ?? undefined;
  const activeID = pendingID ?? signedInID;

  const select = (profileID: string) => {
    if (
      state?.unlockingProfileID != null ||
      state?.isCreatingProfile === true ||
      state?.isUpdatingProfile === true
    )
      return;
    setChosenID(profileID);
    bridge
      .send<ProfilePickerState>(Commands.profileSelect, { profileID })
      .then((next) => {
        setPin("");
        // A PIN-locked profile answers with itself still `choosing` and its
        // PIN prompt open; a plain profile answers `selected` and the native
        // session moves on to Home, replacing this screen.
        setChosenID(next.stage === "selected" ? null : profileID);
        setState(next);
      })
      .catch(() => setChosenID(null));
  };
  const pinLength = state?.pinLength ?? 4;
  const submitPIN = () => {
    if (!unlockingID || pin.length !== pinLength || state?.isCheckingPIN) return;
    bridge
      .send<ProfilePickerState>(Commands.profileSubmitPIN, { pin })
      .then((next) => {
        if (next.stage === "selected") setChosenID(null);
        setState(next);
      })
      .catch(() => {});
    setPin("");
  };
  const cancelPIN = () => {
    setPin("");
    setChosenID(null);
    bridge
      .send<ProfilePickerState>(Commands.profileCancelPIN, {})
      .then(setState)
      .catch(() => {});
  };
  const signOut = () =>
    bridge
      .send<ProfilePickerState>(Commands.signOut, {})
      .then(() => setConfirmingSignOut(false))
      .catch(() => {});

  // The PIN field takes focus as soon as a locked profile asks for it.
  useEffect(() => {
    if (unlockingProfile) pinInput.current?.focus();
  }, [unlockingProfile?.id]);

  const onGridKeyDown = (event: React.KeyboardEvent<HTMLDivElement>) => {
    const focusables = Array.from(
      event.currentTarget.querySelectorAll<HTMLElement>("[data-profile-tile]"),
    ).filter((element) => !element.hasAttribute("data-disabled"));
    if (focusables.length === 0) return;
    const current = focusables.indexOf(document.activeElement as HTMLElement);
    let next: number | undefined;
    switch (event.key) {
      case "ArrowRight":
      case "ArrowDown":
        next = current < 0 ? 0 : (current + 1) % focusables.length;
        break;
      case "ArrowLeft":
      case "ArrowUp":
        next =
          current < 0
            ? focusables.length - 1
            : (current - 1 + focusables.length) % focusables.length;
        break;
      case "Home":
        next = 0;
        break;
      case "End":
        next = focusables.length - 1;
        break;
      default:
        return;
    }
    event.preventDefault();
    focusables[next]?.focus();
  };

  const manageProfile = (profile: ProfilePayload, action: string) => {
    if (action === "edit") {
      setEditError(undefined);
      setEditingProfile(profile);
    }
    if (action === "delete") setDeletingProfile(profile);
  };

  const toastFor = (write: PendingWrite): string => {
    switch (write.kind) {
      case "create":
        return t("Created profile {name}", { name: write.name });
      case "edit":
        return t("Saved changes to {name}", { name: write.name });
      case "delete":
        return t("Deleted profile {name}", { name: write.name });
    }
  };

  // Sends one household write. A refusal that asks for the primary profile's
  // PIN opens the manager PIN prompt and keeps the write to replay after it is
  // verified; anything else is reported where the user made the change.
  const sendWrite = (write: PendingWrite) => {
    const command =
      write.kind === "create"
        ? Commands.profileCreate
        : write.kind === "edit"
          ? Commands.profileUpdate
          : Commands.profileDelete;
    const payload =
      write.kind === "create"
        ? { name: write.name, isChild: write.isChild }
        : write.kind === "edit"
          ? { profileID: write.profileID, ...write.changes }
          : { profileID: write.profileID };
    setState((current) => (current ? { ...current, errorMessage: undefined } : current));
    bridge
      .send<ProfilePickerState>(command, payload)
      .then((next) => {
        setState(next);
        if (next.managerPINProfileID) {
          setPendingWrite(write);
          return;
        }
        if (write.kind === "create") {
          if (next.errorMessage) {
            setCreateError(next.errorMessage);
          } else {
            setCreatingProfile(false);
            setCreateError(undefined);
            setNotice({ message: toastFor(write), tone: "success" });
          }
        } else if (write.kind === "edit") {
          if (next.errorMessage) {
            setEditError(next.errorMessage);
          } else {
            setEditingProfile(null);
            setEditError(undefined);
            setNotice({ message: toastFor(write), tone: "success" });
          }
        } else if (next.errorMessage) {
          // Deleting has no dialog left to show the refusal in: a toast does.
          setNotice({
            message: `${t("Couldn't delete {name}", { name: write.name })} — ${next.errorMessage}`,
            tone: "error",
          });
        } else {
          // The sidebar arrangement is keyed by profile id, so the deleted
          // profile's local preference is dropped with it (a profile the
          // server re-creates gets a new id and starts from the default).
          forgetSidebarLayout({
            server: scopeServer,
            account: scopeAccount,
            profile: write.profileID,
          });
          setNotice({ message: toastFor(write), tone: "success" });
        }
      })
      .catch((failure: unknown) => {
        const message =
          typeof failure === "object" && failure !== null && "message" in failure
            ? String((failure as { message?: unknown }).message ?? "")
            : "";
        if (write.kind === "create") setCreateError(message || t("Couldn’t create profile"));
        else if (write.kind === "edit")
          setEditError(message || t("The profile could not be saved. Please try this again."));
        else
          setNotice({ message: t("Couldn't delete {name}", { name: write.name }), tone: "error" });
      });
  };

  // The primary profile's PIN was accepted: replay the write that asked for it.
  const onManagerPINVerified = () => {
    const write = pendingWrite;
    setPendingWrite(null);
    if (write) sendWrite(write);
  };

  if ((stage === "loading" && !requestFailed) || stage === "selected") {
    return (
      <SessionTransition label={t("Connecting…")}>
        <Button variant="subtle" onClick={manageServers}>
          {t("Manage servers…")}
        </Button>
      </SessionTransition>
    );
  }

  const formDisabled =
    state?.unlockingProfileID != null ||
    state?.isCreatingProfile === true ||
    state?.isUpdatingProfile === true;

  return (
    <div className="astrid-screen astrid-profile-screen">
      <div className="astrid-screen__inner astrid-profile-screen__inner">
        {!needsList ? (
          <h1 className="astrid-screen__title astrid-profile-screen__title">
            {t("Who's watching today?")}
          </h1>
        ) : null}

        {state?.errorMessage ? (
          <div className="astrid-screen__error astrid-profile-screen__error" role="alert">
            <Icon name="warningCircle" size={16} />
            <span>{state.errorMessage}</span>
          </div>
        ) : null}

        {requestFailed || state?.listLoadFailed ? (
          <button
            className="astrid-button"
            data-variant="primary"
            onClick={() => setRequest((value) => value + 1)}
          >
            {t("Try again")}
          </button>
        ) : null}

        {stage === "choosing" && !needsList ? (
          <div
            className="astrid-profile-grid"
            role="group"
            aria-label={t("Who's watching today?")}
            onKeyDown={onGridKeyDown}
          >
            {state?.profiles.map((profile) => (
              <ProfileTile
                key={profile.id}
                profile={profile}
                disabled={
                  state.unlockingProfileID != null && state.unlockingProfileID !== profile.id
                }
                active={profile.id === activeID}
                status={
                  profile.id === pendingID
                    ? "pending"
                    : profile.id === signedInID && profile.id === activeID
                      ? "signedIn"
                      : undefined
                }
                hasPIN={profile.hasPIN}
                canManage={!formDisabled}
                canDelete={!profile.isPrimary && state.profiles.length > 1}
                onSelect={() => select(profile.id)}
                onManage={(action) => manageProfile(profile, action)}
              />
            ))}
            {state?.canCreateProfile ? (
              <NewProfileTile
                disabled={state?.unlockingProfileID != null || state?.isCreatingProfile === true}
                onSelect={() => setCreatingProfile(true)}
              />
            ) : null}
          </div>
        ) : null}

        {stage === "choosing" && unlockingProfile ? (
          <form
            className="astrid-profile-pin"
            aria-label={t("Enter the PIN for this profile")}
            onSubmit={(event) => {
              event.preventDefault();
              submitPIN();
            }}
          >
            <label className="astrid-profile-pin__label" htmlFor="astrid-profile-pin-input">
              {t("Enter the PIN for {name}", { name: unlockingProfile.name })}
            </label>
            <div className="astrid-profile-pin__row">
              <input
                ref={pinInput}
                id="astrid-profile-pin-input"
                className="astrid-input astrid-profile-pin__input"
                type="password"
                inputMode="numeric"
                autoComplete="off"
                value={pin}
                maxLength={pinLength}
                placeholder={t("PIN")}
                disabled={state?.isCheckingPIN === true}
                aria-invalid={state?.pinRejected || undefined}
                aria-describedby={state?.pinRejected ? "astrid-profile-pin-error" : undefined}
                onChange={(e) => setPin(e.target.value.replace(/\D/g, "").slice(0, pinLength))}
                onKeyDown={(e) => {
                  if (e.key === "Escape") {
                    e.preventDefault();
                    e.stopPropagation();
                    cancelPIN();
                  }
                }}
              />
              <button
                type="submit"
                className="astrid-button"
                data-variant="primary"
                disabled={pin.length !== pinLength || state?.isCheckingPIN === true}
              >
                {state?.isCheckingPIN ? t("Checking…") : t("Continue")}
              </button>
              <button
                type="button"
                className="astrid-button"
                data-variant="subtle"
                onClick={cancelPIN}
                disabled={state?.isCheckingPIN === true}
              >
                {t("Cancel")}
              </button>
            </div>
            {state?.pinRejected ? (
              <span
                id="astrid-profile-pin-error"
                className="astrid-profile-pin__error"
                role="alert"
              >
                <Icon name="warningCircle" size={14} />
                {t("The PIN was not accepted. Please try again.")}
              </span>
            ) : null}
          </form>
        ) : null}

        <div
          className="astrid-form__actions astrid-profile-screen__signout"
          style={{ justifyContent: "center" }}
        >
          <button
            type="button"
            className="astrid-button"
            data-variant="subtle"
            onClick={() => manageServers()}
          >
            {t("Manage servers…")}
          </button>
          <button
            className="astrid-button"
            data-variant="subtle"
            onClick={() => setConfirmingSignOut(true)}
          >
            {t("Sign out")}
          </button>
        </div>
      </div>

      {creatingProfile ? (
        <NewProfileDialog
          busy={state?.isCreatingProfile === true}
          error={createError}
          onCancel={() => {
            setCreatingProfile(false);
            setCreateError(undefined);
          }}
          onCreate={(name, isChild) => sendWrite({ kind: "create", name, isChild })}
        />
      ) : null}

      {editingProfile ? (
        <EditProfileDialog
          profile={editingProfile}
          categories={state?.profilePhotoCategories ?? []}
          busy={state?.isUpdatingProfile === true}
          error={editError}
          onCancel={() => {
            setEditingProfile(null);
            setEditError(undefined);
          }}
          onSave={(changes) =>
            sendWrite({
              kind: "edit",
              profileID: editingProfile.id,
              name: editingProfile.name,
              changes,
            })
          }
        />
      ) : null}

      {deletingProfile ? (
        <ConfirmDialog
          title={t("Delete {name}?", { name: deletingProfile.name })}
          message={t(
            "The profile and its watch history will be removed from this account. Please be sure as this cannot be undone.",
          )}
          icon="trash"
          destructive
          confirmLabel={t("Delete profile")}
          busy={state?.isUpdatingProfile === true}
          onCancel={() => setDeletingProfile(null)}
          onConfirm={() => {
            if (!deletingProfile) return;
            const target = deletingProfile;
            setDeletingProfile(null);
            sendWrite({ kind: "delete", profileID: target.id, name: target.name });
          }}
        />
      ) : null}

      {pendingWrite && state?.managerPINProfileID ? (
        <ManagerPINDialog
          profileName={
            state.profiles.find((entry) => entry.id === state.managerPINProfileID)?.name ?? ""
          }
          busy={state.isCheckingManagerPIN === true}
          rejected={state.managerPINRejected === true}
          onCancel={() => {
            setPendingWrite(null);
            bridge
              .send<ProfilePickerState>(Commands.profileCancelManagerPIN, {})
              .then(setState)
              .catch(() => {});
          }}
          onSubmit={(value) => {
            bridge
              .send<ProfilePickerState>(Commands.profileSubmitManagerPIN, { pin: value })
              .then((next) => {
                setState(next);
                if (!next.managerPINProfileID) onManagerPINVerified();
              })
              .catch(() => {});
          }}
        />
      ) : null}

      {confirmingSignOut ? (
        <ConfirmDialog
          title={t("Sign out?")}
          message={t("Are you sure you want to sign out of Astrid?")}
          icon="signOut"
          destructive
          confirmLabel={t("Sign out")}
          onCancel={() => setConfirmingSignOut(false)}
          onConfirm={signOut}
        />
      ) : null}

      {notice ? (
        <ToastRegion>
          <Toast
            message={notice.message}
            tone={notice.tone}
            icon={
              notice.tone === "success"
                ? "checkCircle"
                : notice.tone === "error"
                  ? "warningCircle"
                  : undefined
            }
            dismissAfter={notice.tone === "error" ? 6000 : 3500}
            onDismiss={dismissNotice}
          />
        </ToastRegion>
      ) : null}
    </div>
  );
}

/** One profile tile: a large round face, its name, and an optional secondary
 * line. The profile photo is the hit area together with the name; a quiet ⋯ control
 * on the profile photo (or a right-click on the tile) opens the management menu. */
function ProfileTile({
  profile,
  disabled,
  active,
  status,
  hasPIN,
  canManage,
  canDelete,
  onSelect,
  onManage,
}: {
  profile: ProfilePayload;
  disabled: boolean;
  active: boolean;
  /** `pending` while this profile is being entered; `signedIn` when it is the
   * profile the session is currently signed in as. */
  status?: "pending" | "signedIn";
  hasPIN: boolean;
  canManage: boolean;
  canDelete: boolean;
  onSelect: () => void;
  onManage: (action: string) => void;
}) {
  const moreRef = useRef<HTMLButtonElement>(null);

  const items = [
    { id: "edit", label: t("Edit profile"), icon: "pencil" as const },
    ...(canDelete
      ? [
          {
            id: "delete",
            label: t("Delete profile"),
            icon: "trash" as const,
            destructive: true,
            separatorBefore: true,
          },
        ]
      : []),
  ];

  // The ⋯ control opens the same menu as a right-click, anchored just under
  // the control: a synthetic contextmenu carries the position the shared
  // ContextMenu already understands.
  const openMenuFromButton = (event: React.MouseEvent<HTMLButtonElement>) => {
    event.preventDefault();
    event.stopPropagation();
    const button = event.currentTarget;
    const rect = button.getBoundingClientRect();
    button.dispatchEvent(
      new MouseEvent("contextmenu", {
        bubbles: true,
        cancelable: true,
        clientX: rect.right,
        clientY: rect.bottom,
      }),
    );
  };

  const secondary = profileSecondary(profile, status);

  return (
    <ContextMenu items={items} onSelect={onManage}>
      <div className="astrid-profile-tile-wrap">
        <button
          type="button"
          className="astrid-profile-tile"
          data-profile-tile
          data-active={active || undefined}
          data-signed-in={status === "signedIn" || undefined}
          data-disabled={disabled || undefined}
          disabled={disabled}
          aria-current={active || undefined}
          aria-label={
            status === "signedIn"
              ? t("{name}, signed in", { name: profile.name })
              : hasPIN
                ? t("{name}, needs a PIN", { name: profile.name })
                : profile.name
          }
          onClick={onSelect}
        >
          <span className="astrid-profile-tile__face">
            <ProfilePhoto
              id={profile.id}
              name={profile.name}
              avatarURL={profile.avatarURL}
              size={104}
              hasPIN={hasPIN}
              active={active}
            />
          </span>
          <span className="astrid-profile-tile__name-row">
            <span className="astrid-profile-name">{profile.name}</span>
            {active ? (
              <span className="astrid-profile-tile__check" aria-hidden="true">
                <Icon name="check" size={15} />
              </span>
            ) : null}
          </span>
          {secondary ? (
            <span className="astrid-profile-tile__meta" data-status={status || undefined}>
              {secondary}
            </span>
          ) : null}
        </button>
        {canManage && !disabled ? (
          <Tooltip label={t("Manage {name}", { name: profile.name })}>
            <button
              ref={moreRef}
              type="button"
              className="astrid-profile-tile__more"
              aria-label={t("Manage {name}", { name: profile.name })}
              aria-haspopup="menu"
              onClick={openMenuFromButton}
            >
              <Icon name="moreVertical" size={16} />
            </button>
          </Tooltip>
        ) : null}
      </div>
    </ContextMenu>
  );
}

/** Secondary line under a profile's name, when there is something worth
 * saying: the profile being entered or the one signed in first, then a child
 * profile or a PIN. An ordinary profile carries no line at all. */
export function profileSecondary(
  profile: ProfilePayload,
  status: "pending" | "signedIn" | undefined,
): string | undefined {
  const facts: string[] = [];
  if (status === "pending") facts.push(t("Signing in…"));
  if (status === "signedIn") facts.push(t("Signed in"));
  if (profile.isChild) facts.push(t("Child profile"));
  if (profile.hasPIN && !status) facts.push(t("PIN protected"));
  return facts.length > 0 ? facts.join(" · ") : undefined;
}

export function NewProfileTile({
  disabled,
  onSelect,
}: {
  disabled: boolean;
  onSelect: () => void;
}) {
  return (
    <button
      type="button"
      className="astrid-profile-tile astrid-profile-tile--new"
      data-profile-tile
      data-disabled={disabled || undefined}
      disabled={disabled}
      onClick={onSelect}
    >
      <span className="astrid-profile-photo--new">{t("Add profile")}</span>
    </button>
  );
}

/** The new-profile dialog: a name and whether it is a child profile, then
 * Create. The server validates and answers the updated picker state. */
export function NewProfileDialog({
  busy,
  error,
  onCancel,
  onCreate,
}: {
  busy: boolean;
  /** Why the last creation was refused, shown inside the dialog. */
  error?: string;
  onCancel: () => void;
  onCreate: (name: string, isChild: boolean) => void;
}) {
  const [name, setName] = useState("");
  const [isChild, setIsChild] = useState(false);
  const [open, setOpen] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);
  const trimmed = name.trim();

  // Enter animation: mount hidden, then flip to open on the next frame so the
  // backdrop fades in and the dialog settles with a small scale.
  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape" && !busy) {
        event.stopPropagation();
        onCancel();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onCancel]);

  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      data-open={open || undefined}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !busy) onCancel();
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog astrid-new-profile"
        role="dialog"
        aria-modal="true"
        aria-labelledby="astrid-new-profile-title"
      >
        <span className="astrid-confirm__icon" aria-hidden="true">
          <Icon name="plus" size={24} />
        </span>
        <h2 id="astrid-new-profile-title" className="astrid-confirm__title">
          {t("New profile")}
        </h2>
        <p className="astrid-confirm__message">
          {t("Who is this profile for? You can change this later at any time.")}
        </p>
        <form
          className="astrid-new-profile__form"
          onSubmit={(event) => {
            event.preventDefault();
            if (trimmed && !busy) onCreate(trimmed, isChild);
          }}
        >
          <label className="astrid-field" htmlFor="astrid-new-profile-name">
            <span>{t("Profile name")}</span>
            <input
              id="astrid-new-profile-name"
              className="astrid-input"
              type="text"
              value={name}
              maxLength={64}
              placeholder={t("e.g. Alex")}
              autoFocus
              autoComplete="off"
              spellCheck={false}
              disabled={busy}
              onChange={(event) => setName(event.target.value)}
            />
          </label>
          <div className="astrid-new-profile__toggle">
            <div className="astrid-new-profile__toggle-text">
              <span>{t("Child profile")}</span>
              <span className="astrid-pref-row__detail">
                {t("Only applies parental controls once it has been configured on your server.")}
              </span>
            </div>
            <Switch
              checked={isChild}
              disabled={busy}
              label={t("Child profile")}
              onChange={setIsChild}
            />
          </div>
          {error ? (
            <p className="astrid-profile-dialog__error" role="alert">
              <Icon name="warningCircle" size={14} />
              <span>{error}</span>
            </p>
          ) : null}
          <div className="astrid-confirm__actions">
            <button
              type="button"
              className="astrid-button astrid-confirm__button"
              onClick={onCancel}
              disabled={busy}
            >
              {t("Cancel")}
            </button>
            <button
              type="submit"
              className="astrid-button astrid-confirm__button"
              data-variant="primary"
              disabled={busy || trimmed.length === 0}
            >
              {busy ? t("Creating…") : t("Create profile")}
            </button>
          </div>
        </form>
      </div>
    </div>,
    document.body,
  );
}

/** The edit-profile dialog, raised from a tile's management menu: display
 * name, child profile, PIN (set, change or remove) and a preset profile photo
 * when the server offers one. Only the fields that changed are sent
 * (`profile.update`), in one partial edit. */
export function EditProfileDialog({
  profile,
  categories,
  busy,
  error,
  onCancel,
  onSave,
}: {
  profile: ProfilePayload;
  categories: ProfilePhotoCategoryPayload[];
  busy: boolean;
  /** Why the last save was refused, shown inside the dialog. */
  error?: string;
  onCancel: () => void;
  onSave: (changes: Record<string, unknown>) => void;
}) {
  const [name, setName] = useState(profile.name);
  const [isChild, setIsChild] = useState(profile.isChild);
  const [pin, setPin] = useState("");
  const [clearPIN, setClearPIN] = useState(false);
  const [open, setOpen] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);
  // A chosen preset id, or undefined when the profile photo is left as it is.
  const [selectedPreset, setSelectedPreset] = useState<string | undefined>(undefined);

  const presets = useMemo(() => categories.flatMap((category) => category.presets), [categories]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape" && !busy) {
        event.stopPropagation();
        onCancel();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onCancel]);

  const trimmedName = name.trim();
  const pinTrimmed = pin.trim();
  const nameChanged = trimmedName.length > 0 && trimmedName !== profile.name;
  const childChanged = isChild !== profile.isChild;
  const pinChanged = pinTrimmed.length > 0;
  const photoChanged = selectedPreset !== undefined;
  const canSave =
    !busy &&
    trimmedName.length > 0 &&
    (nameChanged || childChanged || pinChanged || clearPIN || photoChanged);

  const submit = (event: React.FormEvent) => {
    event.preventDefault();
    if (!canSave) return;
    const changes: Record<string, unknown> = {};
    if (nameChanged) changes.name = trimmedName;
    if (childChanged) changes.isChild = isChild;
    if (pinChanged) changes.pin = pinTrimmed;
    else if (clearPIN) changes.pin = null;
    if (photoChanged) changes.profilePhotoPreset = selectedPreset;
    onSave(changes);
  };

  const toggleClearPIN = () => {
    setClearPIN((current) => !current);
    setPin("");
  };

  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      data-open={open || undefined}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !busy) onCancel();
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog astrid-edit-profile"
        role="dialog"
        aria-modal="true"
        aria-labelledby="astrid-edit-profile-title"
      >
        <h2
          id="astrid-edit-profile-title"
          className="astrid-confirm__title astrid-edit-profile__title"
        >
          {t("Edit profile")}
        </h2>
        <form className="astrid-new-profile__form" onSubmit={submit}>
          <label className="astrid-field" htmlFor="astrid-edit-profile-name">
            <span>{t("Profile name")}</span>
            <input
              id="astrid-edit-profile-name"
              className="astrid-input"
              type="text"
              value={name}
              maxLength={64}
              autoComplete="off"
              spellCheck={false}
              disabled={busy}
              onChange={(event) => setName(event.target.value)}
            />
          </label>

          <div className="astrid-new-profile__toggle">
            <div className="astrid-new-profile__toggle-text">
              <span>{t("Child profile")}</span>
              <span className="astrid-pref-row__detail">
                {t("Only applies parental controls once it has been configured on your server.")}
              </span>
            </div>
            <Switch
              checked={isChild}
              disabled={busy}
              label={t("Child profile")}
              onChange={setIsChild}
            />
          </div>

          <div className="astrid-edit-profile__pin">
            <label className="astrid-edit-profile__field-label" htmlFor="astrid-edit-profile-pin">
              {t("PIN")}
            </label>
            {profile.hasPIN && clearPIN ? (
              <div className="astrid-edit-profile__pin-clearing">
                <span>{t("The PIN will be removed.")}</span>
                <button
                  type="button"
                  className="astrid-button"
                  data-size="sm"
                  data-variant="subtle"
                  disabled={busy}
                  onClick={toggleClearPIN}
                >
                  {t("Cancel")}
                </button>
              </div>
            ) : (
              <div className="astrid-edit-profile__pin-row">
                <input
                  id="astrid-edit-profile-pin"
                  className="astrid-input"
                  type="password"
                  inputMode="numeric"
                  autoComplete="off"
                  value={pin}
                  disabled={busy}
                  placeholder={profile.hasPIN ? t("New PIN") : t("PIN (numbers)")}
                  onChange={(event) => setPin(event.target.value.replace(/\D/g, "").slice(0, 8))}
                />
                {profile.hasPIN ? (
                  <button
                    type="button"
                    className="astrid-button"
                    data-size="sm"
                    data-variant="subtle"
                    disabled={busy}
                    onClick={() => {
                      setPin("");
                      toggleClearPIN();
                    }}
                  >
                    {t("Remove PIN")}
                  </button>
                ) : null}
              </div>
            )}
          </div>

          {presets.length > 0 ? (
            <div
              className="astrid-edit-profile__photos"
              role="group"
              aria-label={t("Choose preset photo")}
            >
              <span className="astrid-edit-profile__field-label">{t("Profile photo")}</span>
              <div className="astrid-edit-profile__photo-grid">
                {presets.map((option) => {
                  const selected = selectedPreset === option.id;
                  return (
                    <Tooltip key={option.id} label={option.label}>
                      <button
                        type="button"
                        className="astrid-edit-profile__photo"
                        data-selected={selected || undefined}
                        aria-pressed={selected}
                        aria-label={option.label}
                        disabled={busy}
                        onClick={() => setSelectedPreset(option.id)}
                      >
                        <ArtworkImage src={option.url} alt="" draggable={false} loading="lazy" />
                      </button>
                    </Tooltip>
                  );
                })}
              </div>
            </div>
          ) : null}

          {error ? (
            <p className="astrid-profile-dialog__error" role="alert">
              <Icon name="warningCircle" size={14} />
              <span>{error}</span>
            </p>
          ) : null}

          <div className="astrid-confirm__actions">
            <button
              type="button"
              className="astrid-button astrid-confirm__button"
              onClick={onCancel}
              disabled={busy}
            >
              {t("Cancel")}
            </button>
            <button
              type="submit"
              className="astrid-button astrid-confirm__button"
              data-variant="primary"
              disabled={!canSave || busy}
            >
              {busy ? t("Saving…") : t("Save changes")}
            </button>
          </div>
        </form>
      </div>
    </div>,
    document.body,
  );
}

/** The primary profile's PIN prompt, raised when a household write (creating,
 * editing or deleting a profile) needs the verified household manager — the
 * account's primary profile — and its PIN has not been entered this session.
 * A rejected PIN keeps the prompt open and says so. */
export function ManagerPINDialog({
  profileName,
  busy,
  rejected,
  onCancel,
  onSubmit,
}: {
  profileName: string;
  busy: boolean;
  rejected: boolean;
  onCancel: () => void;
  onSubmit: (pin: string) => void;
}) {
  const [pin, setPin] = useState("");
  const [open, setOpen] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);
  const length = 4;

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);
  useEffect(() => {
    if (rejected) setPin("");
    input.current?.focus();
  }, [rejected]);
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape" && !busy) {
        event.stopPropagation();
        onCancel();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onCancel]);

  const submit = (event: React.FormEvent) => {
    event.preventDefault();
    if (pin.length !== length || busy) return;
    onSubmit(pin);
  };

  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      data-open={open || undefined}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !busy) onCancel();
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog astrid-manager-pin"
        role="dialog"
        aria-modal="true"
        aria-labelledby="astrid-manager-pin-title"
      >
        <h2 id="astrid-manager-pin-title" className="astrid-confirm__title">
          {t("Primary profile's PIN")}
        </h2>
        <p className="astrid-confirm__message">
          {profileName
            ? t("Enter {name}'s PIN to manage profiles.", { name: profileName })
            : t("Enter the primary profile's PIN to manage profiles.")}
        </p>
        <form className="astrid-manager-pin__form" onSubmit={submit}>
          <label className="astrid-visually-hidden" htmlFor="astrid-manager-pin-input">
            {t("PIN")}
          </label>
          <input
            ref={input}
            id="astrid-manager-pin-input"
            className="astrid-input astrid-manager-pin__input"
            type="password"
            inputMode="numeric"
            autoComplete="off"
            value={pin}
            maxLength={length}
            placeholder={t("PIN")}
            disabled={busy}
            aria-invalid={rejected || undefined}
            onChange={(event) => setPin(event.target.value.replace(/\D/g, "").slice(0, length))}
          />
          {rejected ? (
            <span className="astrid-profile-pin__error" role="alert">
              <Icon name="warningCircle" size={14} />
              {t("The PIN was not accepted. Please try again.")}
            </span>
          ) : null}
          <div className="astrid-confirm__actions">
            <button
              type="button"
              className="astrid-button astrid-confirm__button"
              onClick={onCancel}
              disabled={busy}
            >
              {t("Cancel")}
            </button>
            <button
              type="submit"
              className="astrid-button astrid-confirm__button"
              data-variant="primary"
              disabled={pin.length !== length || busy}
            >
              {busy ? t("Checking…") : t("Continue")}
            </button>
          </div>
        </form>
      </div>
    </div>,
    document.body,
  );
}

function ProfilePhoto({
  id,
  name,
  avatarURL,
  size,
  hasPIN,
  active,
}: {
  id: string;
  name: string;
  avatarURL?: string;
  size: number;
  hasPIN?: boolean;
  active?: boolean;
}) {
  return (
    <div
      className="astrid-profile-photo"
      data-active={active || undefined}
      style={{ width: size, height: size, fontSize: size * 0.42 }}
    >
      <ProfileImage id={id} url={avatarURL} fallback={name.charAt(0).toUpperCase()} />
      {hasPIN ? (
        <span className="astrid-profile-photo__lock">
          <Icon name="lock" size={14} />
        </span>
      ) : null}
    </div>
  );
}
