import { Tabs } from "../../components/common/Tabs";
import { SearchInput } from "../../components/forms/SearchInput";
import { Button } from "../../components/common/Button";
import { ProfileImage } from "../../components/media/ProfileImage";
// The Account section's editable profile card: display name, profile photo
// (preset picker, upload with crop, remove), child profile flag and PIN. Each
// change goes to the server through the Settings bridge commands; the answer
// replaces the state.
//
// The profile photo area is a single portrait block: the current photo, a
// short status line, and one tidy row of actions — change the photo or pick a
// preset, and remove the photo only when one is set. Choosing a photo opens
// the crop dialog before the (cropped, square) result is uploaded.
import { Tooltip } from "../../components/common/Tooltip";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useEffect, useMemo, useRef, useState } from "react";
import { Notice } from "../../components/common/Notice";
import { FieldError, invalidProps } from "../../components/forms/FieldError";
import {
  fieldMessage,
  formMessage,
  useCorrectable,
  useRequiredField,
  type InputFailure,
} from "../../components/forms/inputFailure";
import { Icon } from "../../components/common/Icon";
import { Switch } from "../../components/common/Switch";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import type { ProfilePhotoCategoryPayload, SettingsProfilePayload } from "../../bridge/types";
import { t } from "../../i18n";
import { ProfilePhotoCropDialog, loadImageFile, type LoadedImage } from "./ProfilePhotoCropDialog";
import { validateProfilePhotoFile } from "./profilePhotoCrop";
import { SettingsFact, SettingsLabel } from "./SettingsRow";
import { PROFILE_PIN_LENGTH, pinDigits } from "../profiles/profilePIN";

export interface ProfileActionHandlers {
  /** Sends `preferences.profile` with one field. */
  onProfile: (payload: Record<string, unknown>) => Promise<boolean> | void;
  /** Sends `preferences.uploadProfilePhoto` with the cropped photo. */
  onUploadPhoto: (file: File) => Promise<boolean> | void;
  /** Sends `preferences.removeProfilePhoto` (an uploaded photo). */
  onRemovePhoto: () => Promise<boolean> | void;
}

export function SettingsProfileCard({
  profile,
  categories,
  uploadEnabled,
  busy,
  error,
  handlers,
}: {
  profile: SettingsProfilePayload;
  categories: ProfilePhotoCategoryPayload[];
  uploadEnabled: boolean;
  busy: boolean;
  /** Why the last write was refused, beside the field it belongs to. */
  error?: InputFailure;
  handlers: ProfileActionHandlers;
}) {
  const [name, setName] = useState(profile.name);
  const [pin, setPin] = useState("");
  const [pickerOpen, setPickerOpen] = useState(false);
  const [activeCategory, setActiveCategory] = useState<string | null>(null);
  const [presetQuery, setPresetQuery] = useState("");
  const [localError, setLocalError] = useState<string | undefined>(undefined);
  const [crop, setCrop] = useState<LoadedImage | null>(null);
  const [cropBusy, setCropBusy] = useState(false);
  const [cropAttempted, setCropAttempted] = useState(false);
  const [confirmingRemovePIN, setConfirmingRemovePIN] = useState(false);
  const [confirmingRemovePhoto, setConfirmingRemovePhoto] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);

  // Follow the server's answer when it changes (a save, a fresh read).
  useEffect(() => {
    setName(profile.name);
  }, [profile.name]);

  const trimmedName = name.trim();
  const required = useRequiredField(name, t("Enter a name for the profile."));
  const [failure, correct] = useCorrectable(error);
  const nameError = required.error ?? fieldMessage(failure, "name");
  const pinError = fieldMessage(failure, "pin");
  const formError = formMessage(failure, profile.isChild ? ["name"] : ["name", "pin"]);
  const commitName = () => {
    if (trimmedName && trimmedName !== profile.name && !busy)
      handlers.onProfile({ name: trimmedName });
  };
  const commitPIN = () => {
    const value = pin.trim();
    if (value.length !== PROFILE_PIN_LENGTH || busy) return;
    // A refused PIN stays, to be corrected.
    void Promise.resolve(handlers.onProfile({ pin: value })).then((saved) => {
      if (saved !== false) setPin("");
    });
  };

  const initials = (profile.name || "?").charAt(0).toUpperCase();
  const hasPhoto = profile.avatarSource !== "none" && !!profile.avatarURL;
  const busyNow = busy || cropBusy;

  const totalPresets = useMemo(
    () => categories.reduce((count, category) => count + category.presets.length, 0),
    [categories],
  );
  const category = useMemo(() => {
    if (categories.length === 0) return undefined;
    return categories.find((entry) => entry.id === activeCategory) ?? categories[0];
  }, [activeCategory, categories]);
  const normalizedQuery = presetQuery.trim().toLowerCase();
  const visibleCategories = useMemo(() => {
    if (!normalizedQuery) return category ? [category] : [];
    return categories
      .map((entry) => ({
        ...entry,
        presets: entry.presets.filter(
          (preset) =>
            preset.label.toLowerCase().includes(normalizedQuery) ||
            preset.id.toLowerCase().includes(normalizedQuery),
        ),
      }))
      .filter((entry) => entry.presets.length > 0);
  }, [categories, category, normalizedQuery]);

  const pickFile = (file: File | undefined) => {
    if (!file) return;
    const verdict = validateProfilePhotoFile(file);
    if (!verdict.ok) {
      setLocalError(
        verdict.reason === "type"
          ? t("That photo is not a JPEG, PNG or WebP image.")
          : t("The photo is larger than 10 MB. Choose a smaller one."),
      );
      return;
    }
    setLocalError(undefined);
    setCropAttempted(false);
    loadImageFile(file)
      .then((loaded) => setCrop(loaded))
      .catch(() => setLocalError(t("That photo could not be prepared. Try another one.")));
  };

  const confirmCrop = (file: File) => {
    if (cropBusy) return;
    setCropBusy(true);
    setCropAttempted(true);
    Promise.resolve(handlers.onUploadPhoto(file))
      .then((ok) => {
        if (ok === false) return;
        setCrop(null);
        setCropAttempted(false);
      })
      .finally(() => setCropBusy(false));
  };

  const removePhoto = () => {
    if (busyNow) return;
    setLocalError(undefined);
    if (profile.avatarSource === "upload") handlers.onRemovePhoto();
    else handlers.onProfile({ profilePhotoPreset: null });
  };

  const selectPreset = (presetID: string) => {
    setPickerOpen(false);
    setLocalError(undefined);
    handlers.onProfile({ profilePhotoPreset: presetID });
  };

  const status = hasPhoto
    ? profile.avatarSource === "upload"
      ? t("Custom photo")
      : t("Preset photo")
    : t("No photo");

  return (
    <section
      className="astrid-settings-card astrid-settings-profile-card"
      aria-label={t("Profile")}
    >
      <header className="astrid-settings-card__head">
        <h3>{t("Profile")}</h3>
      </header>

      <div className="astrid-settings-profile-edit">
        <div data-setting="photo" className="astrid-settings-photo">
          <span className="astrid-settings-photo__frame">
            <ProfileImage
              id={profile.id}
              url={profile.avatarURL}
              className="astrid-settings-photo__image"
              fallback={
                <span
                  className="astrid-settings-photo__image astrid-settings-photo__image--fallback"
                  aria-hidden="true"
                >
                  {initials}
                </span>
              }
            />
          </span>
          <div className="astrid-settings-photo__meta">
            <SettingsLabel>{t("Profile photo")}</SettingsLabel>
            <span className="astrid-settings-photo__status astrid-pref-row__detail">{status}</span>
            <div className="astrid-settings-photo__actions">
              {uploadEnabled ? (
                <>
                  <Button
                    type="button"
                    size="sm"
                    variant="primary"
                    disabled={busyNow}
                    onClick={() => fileInput.current?.click()}
                  >
                    <Icon name={hasPhoto ? "crop" : "upload"} size={16} />
                    {hasPhoto ? t("Change photo…") : t("Upload photo…")}
                  </Button>
                  <input
                    ref={fileInput}
                    type="file"
                    accept="image/jpeg,image/png,image/webp"
                    hidden
                    data-testid="profile-photo-file-input"
                    onChange={(event) => {
                      const file = event.target.files?.[0];
                      pickFile(file);
                      event.target.value = "";
                    }}
                  />
                </>
              ) : null}
              {totalPresets > 0 ? (
                <Button
                  type="button"
                  size="sm"
                  disabled={busyNow}
                  aria-expanded={pickerOpen}
                  onClick={() => setPickerOpen((open) => !open)}
                >
                  {t("Choose preset photo")}
                </Button>
              ) : null}
              {hasPhoto ? (
                <Button
                  type="button"
                  className="astrid-settings-photo__remove"
                  size="sm"
                  disabled={busyNow}
                  onClick={() => setConfirmingRemovePhoto(true)}
                >
                  {t("Remove photo")}
                </Button>
              ) : null}
            </div>
          </div>
        </div>

        {pickerOpen && totalPresets > 0 ? (
          <div
            className="astrid-settings-photo-picker"
            role="group"
            aria-label={t("Choose preset photo")}
          >
            <div className="astrid-settings-photo-picker__head">
              {categories.length > 1 ? (
                <Tabs
                  ariaLabel={t("Profile photo categories")}
                  items={categories}
                  value={category?.id}
                  onChange={setActiveCategory}
                />
              ) : (
                <span className="astrid-settings-photo-picker__label">{category?.label}</span>
              )}
              {totalPresets > 12 ? (
                <SearchInput
                  size="sm"
                  className="astrid-settings-photo-picker__search"
                  label={t("Search profile photos")}
                  value={presetQuery}
                  onChange={setPresetQuery}
                />
              ) : null}
            </div>
            {visibleCategories.length === 0 ? (
              <span className="astrid-settings-photo-picker__empty">
                {t("No profile photos match this search.")}
              </span>
            ) : (
              visibleCategories.map((entry) => (
                <div key={entry.id} className="astrid-settings-photo-picker__category">
                  {normalizedQuery ? (
                    <span className="astrid-settings-photo-picker__label">{entry.label}</span>
                  ) : null}
                  <div className="astrid-settings-photo-picker__grid">
                    {entry.presets.map((preset) => {
                      const selected = profile.avatar === `preset:${preset.id}`;
                      return (
                        <Tooltip key={preset.id} label={preset.label}>
                          <button
                            type="button"
                            className="astrid-settings-photo-picker__preset"
                            data-selected={selected || undefined}
                            aria-pressed={selected}
                            aria-label={preset.label}
                            disabled={busyNow}
                            onClick={() => selectPreset(preset.id)}
                          >
                            <ArtworkImage
                              src={preset.url}
                              kind="presetAvatar"
                              mediaID={preset.id}
                              alt=""
                              draggable={false}
                              loading="lazy"
                            />
                          </button>
                        </Tooltip>
                      );
                    })}
                  </div>
                </div>
              ))
            )}
          </div>
        ) : null}

        {localError ? <Notice tone="error">{localError}</Notice> : null}

        <dl className="astrid-settings-facts">
          <SettingsFact
            field
            label={<label htmlFor="astrid-settings-profile-name">{t("Display name")}</label>}
          >
            <div className="astrid-settings-inline-field">
              <div className="astrid-settings-inline-field__control">
                <input
                  id="astrid-settings-profile-name"
                  className="astrid-input"
                  type="text"
                  maxLength={64}
                  value={name}
                  disabled={busyNow}
                  {...invalidProps("astrid-settings-profile-name-error", nameError)}
                  onChange={(event) => {
                    setName(event.target.value);
                    correct();
                  }}
                  onBlur={() => {
                    required.onBlur();
                    commitName();
                  }}
                  onKeyDown={(event) => {
                    if (event.key === "Enter") event.currentTarget.blur();
                  }}
                />
                <FieldError id="astrid-settings-profile-name-error" message={nameError} />
              </div>
            </div>
          </SettingsFact>

          <SettingsFact label={t("Child profile")}>
            <Switch
              checked={profile.isChild}
              // Only the household's primary profile may change this.
              disabled={busyNow || !profile.isPrimary}
              label={t("Child profile")}
              onChange={(next) => handlers.onProfile({ isChild: next })}
            />
          </SettingsFact>

          <SettingsFact
            field
            label={
              profile.isChild ? (
                <span data-setting="pin">{t("PIN")}</span>
              ) : (
                <label data-setting="pin" htmlFor="astrid-settings-profile-pin">
                  {t("PIN")}
                </label>
              )
            }
          >
            {profile.isChild ? (
              // A child profile's PIN is managed by the household's primary
              // profile: a child cannot remove or replace its own PIN here.
              <div className="astrid-settings-profile-pin-locked" data-testid="child-pin-locked">
                <span>{profile.hasPIN ? t("PIN is set") : t("4-digit PIN")}</span>
                <span className="astrid-settings-profile-card__hint">
                  {t("Profile PINs are managed by the primary profile.")}
                </span>
              </div>
            ) : (
              <div className="astrid-settings-inline-field">
                <div className="astrid-settings-inline-field__control">
                  <input
                    id="astrid-settings-profile-pin"
                    className="astrid-input"
                    type="password"
                    inputMode="numeric"
                    maxLength={PROFILE_PIN_LENGTH}
                    autoComplete="new-password"
                    placeholder={profile.hasPIN ? t("New 4-digit PIN") : t("No PIN set")}
                    value={pin}
                    disabled={busyNow}
                    {...invalidProps("astrid-settings-profile-pin-error", pinError)}
                    onChange={(event) => {
                      setPin(pinDigits(event.target.value));
                      correct();
                    }}
                    onKeyDown={(event) => {
                      if (event.key === "Enter") commitPIN();
                    }}
                  />
                  <FieldError id="astrid-settings-profile-pin-error" message={pinError} />
                </div>
                {pin.trim() ? (
                  <Button
                    type="button"
                    size="sm"
                    disabled={busyNow || pin.length !== PROFILE_PIN_LENGTH}
                    onClick={commitPIN}
                  >
                    {t("Save PIN")}
                  </Button>
                ) : null}
                {profile.hasPIN ? (
                  <Button
                    type="button"
                    size="sm"
                    disabled={busyNow}
                    onClick={() => setConfirmingRemovePIN(true)}
                  >
                    {t("Remove PIN")}
                  </Button>
                ) : null}
              </div>
            )}
          </SettingsFact>

          {profile.isPrimary ? (
            <SettingsFact label={t("Profile type")}>{t("Primary profile")}</SettingsFact>
          ) : null}
        </dl>

        {formError && !crop ? <Notice tone="error">{formError}</Notice> : null}
      </div>

      {confirmingRemovePIN ? (
        <ConfirmDialog
          title={t("Remove PIN?")}
          message={t("Anyone signed in to this account will be able to open this profile.")}
          icon="lock"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={t("Remove PIN")}
          busy={busyNow}
          onCancel={() => setConfirmingRemovePIN(false)}
          onConfirm={() => {
            setConfirmingRemovePIN(false);
            void handlers.onProfile({ pin: null });
          }}
        />
      ) : null}

      {confirmingRemovePhoto ? (
        <ConfirmDialog
          title={t("Remove photo?")}
          message={t("You can choose another one later.")}
          icon="image"
          destructive
          cancelLabel={t("Cancel")}
          confirmLabel={t("Remove photo")}
          busy={busyNow}
          onCancel={() => setConfirmingRemovePhoto(false)}
          onConfirm={() => {
            setConfirmingRemovePhoto(false);
            removePhoto();
          }}
        />
      ) : null}

      {crop ? (
        <ProfilePhotoCropDialog
          image={crop}
          busy={busyNow}
          error={cropAttempted && !cropBusy ? error?.message : undefined}
          onCancel={() => {
            if (busyNow) return;
            setCrop(null);
            setCropAttempted(false);
          }}
          onConfirm={confirmCrop}
        />
      ) : null}
    </section>
  );
}
