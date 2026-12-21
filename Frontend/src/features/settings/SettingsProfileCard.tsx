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
import { Icon } from "../../components/common/Icon";
import { Switch } from "../../components/common/Switch";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import type { ProfilePhotoCategoryPayload, SettingsProfilePayload } from "../../bridge/types";
import { t } from "../../i18n";
import { ProfilePhotoCropDialog, loadImageFile, type LoadedImage } from "./ProfilePhotoCropDialog";
import { validateProfilePhotoFile } from "./profilePhotoCrop";
import { SettingsFact, SettingsLabel } from "./SettingsRow";

export interface ProfileActionHandlers {
  /** Sends `preferences.profile` with one field. */
  onProfile: (payload: Record<string, unknown>) => Promise<boolean> | void;
  /** Sends `preferences.uploadProfilePhoto` with the cropped photo. */
  onUploadPhoto: (file: File) => Promise<boolean> | void;
  /** Sends `preferences.removeProfilePhoto` (an uploaded photo). */
  onRemovePhoto: () => Promise<boolean> | void;
}

/** The libraries the profile may browse, for the library-restrictions picker. */
export interface ProfileLibraryOption {
  id: string;
  name: string;
  type: string;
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
  error?: string;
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
  const commitName = () => {
    if (trimmedName && trimmedName !== profile.name && !busy)
      handlers.onProfile({ name: trimmedName });
  };
  const commitPIN = () => {
    const value = pin.trim();
    if (!value || busy) return;
    handlers.onProfile({ pin: value });
    setPin("");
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
          : t("The photo is larger than 10 MB. Please pick a smaller photo."),
      );
      return;
    }
    setLocalError(undefined);
    setCropAttempted(false);
    loadImageFile(file)
      .then((loaded) => setCrop(loaded))
      .catch(() => setLocalError(t("That photo could not be prepared. Please try another one.")));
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
        <div className="astrid-settings-photo">
          <span className="astrid-settings-photo__frame" data-empty={!hasPhoto || undefined}>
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
                  <button
                    type="button"
                    className="astrid-button astrid-settings-photo__primary"
                    data-size="sm"
                    data-variant="primary"
                    disabled={busyNow}
                    onClick={() => fileInput.current?.click()}
                  >
                    <Icon name={hasPhoto ? "crop" : "upload"} size={16} />
                    {hasPhoto ? t("Change photo…") : t("Upload photo…")}
                  </button>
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
                <button
                  type="button"
                  className="astrid-button astrid-button--subtle-dark"
                  data-size="sm"
                  disabled={busyNow}
                  aria-expanded={pickerOpen}
                  onClick={() => setPickerOpen((open) => !open)}
                >
                  {t("Choose preset photo")}
                </button>
              ) : null}
              {hasPhoto ? (
                <button
                  type="button"
                  className="astrid-button astrid-button--subtle-dark astrid-settings-photo__remove"
                  data-size="sm"
                  disabled={busyNow}
                  onClick={() => setConfirmingRemovePhoto(true)}
                >
                  {t("Remove photo")}
                </button>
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
                <div
                  className="astrid-settings-photo-picker__tabs"
                  role="tablist"
                  aria-label={t("Profile photo categories")}
                >
                  {categories.map((entry) => (
                    <button
                      key={entry.id}
                      type="button"
                      role="tab"
                      className="astrid-settings-photo-picker__tab"
                      aria-selected={entry.id === category?.id}
                      onClick={() => setActiveCategory(entry.id)}
                    >
                      {entry.label}
                    </button>
                  ))}
                </div>
              ) : (
                <span className="astrid-settings-photo-picker__label">{category?.label}</span>
              )}
              {totalPresets > 12 ? (
                <span className="astrid-settings-photo-picker__search">
                  <Icon name="search" size={13} />
                  <input
                    type="search"
                    className="astrid-input"
                    value={presetQuery}
                    placeholder={t("Search profile photos")}
                    aria-label={t("Search profile photos")}
                    spellCheck={false}
                    autoComplete="off"
                    onChange={(event) => setPresetQuery(event.target.value)}
                  />
                </span>
              ) : null}
            </div>
            {visibleCategories.length === 0 ? (
              <span className="astrid-settings-photo-picker__empty">
                {t("Sorry! No profile photos match this search.")}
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

        {localError ? (
          <div className="astrid-settings-profile-card__error" role="alert">
            <Icon name="warningCircle" size={13} />
            <span>{localError}</span>
          </div>
        ) : null}

        <dl className="astrid-settings-facts">
          <SettingsFact
            field
            label={<label htmlFor="astrid-settings-profile-name">{t("Display name")}</label>}
          >
            <div className="astrid-settings-inline-field">
              <input
                id="astrid-settings-profile-name"
                className="astrid-input"
                type="text"
                maxLength={64}
                value={name}
                disabled={busyNow}
                onChange={(event) => setName(event.target.value)}
                onBlur={commitName}
                onKeyDown={(event) => {
                  if (event.key === "Enter") event.currentTarget.blur();
                }}
              />
            </div>
          </SettingsFact>

          <SettingsFact label={t("Child profile")}>
            <Switch
              checked={profile.isChild}
              disabled={busyNow}
              label={t("Child profile")}
              onChange={(next) => handlers.onProfile({ isChild: next })}
            />
          </SettingsFact>

          <SettingsFact
            field
            label={
              profile.isChild ? (
                <span>{t("PIN")}</span>
              ) : (
                <label htmlFor="astrid-settings-profile-pin">{t("PIN")}</label>
              )
            }
          >
            {profile.isChild ? (
              // A child profile's PIN is managed by the household's primary
              // profile: a child cannot remove or replace its own PIN here.
              <div className="astrid-settings-profile-pin-locked" data-testid="child-pin-locked">
                <span>{profile.hasPIN ? t("PIN is set") : t("No PIN set")}</span>
                <span className="astrid-settings-profile-card__hint">
                  {t("Profile PINs are managed by the primary profile.")}
                </span>
              </div>
            ) : (
              <div className="astrid-settings-inline-field">
                <input
                  id="astrid-settings-profile-pin"
                  className="astrid-input"
                  type="password"
                  inputMode="numeric"
                  autoComplete="new-password"
                  placeholder={
                    profile.hasPIN
                      ? t("A pin is set. To change it, type in a new one.")
                      : t("No PIN set")
                  }
                  value={pin}
                  disabled={busyNow}
                  onChange={(event) => setPin(event.target.value)}
                  onKeyDown={(event) => {
                    if (event.key === "Enter") commitPIN();
                  }}
                />
                {pin.trim() ? (
                  <button
                    type="button"
                    className="astrid-button astrid-button--subtle-dark"
                    data-size="sm"
                    disabled={busyNow}
                    onClick={commitPIN}
                  >
                    {t("Save PIN")}
                  </button>
                ) : null}
                {profile.hasPIN ? (
                  <button
                    type="button"
                    className="astrid-button astrid-button--subtle-dark"
                    data-size="sm"
                    disabled={busyNow}
                    onClick={() => setConfirmingRemovePIN(true)}
                  >
                    {t("Remove PIN")}
                  </button>
                ) : null}
              </div>
            )}
          </SettingsFact>

          {profile.isPrimary ? (
            <SettingsFact label={t("Acting profile")}>{t("Primary profile")}</SettingsFact>
          ) : null}
        </dl>

        {error && !crop ? (
          <div className="astrid-settings-profile-card__error" role="alert">
            <Icon name="warningCircle" size={13} />
            <span>{error}</span>
          </div>
        ) : null}
      </div>

      {confirmingRemovePIN ? (
        <ConfirmDialog
          title={t("Remove PIN?")}
          message={t(
            "Please be aware that anyone using this device will be able to use this profile unrestricted.",
          )}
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
          message={t(
            "Are you sure you want to remove this photo? You'll be able to choose another one.",
          )}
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
          error={cropAttempted && !cropBusy ? error : undefined}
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
