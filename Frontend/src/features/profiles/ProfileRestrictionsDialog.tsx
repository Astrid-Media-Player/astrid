import { useState } from "react";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import type {
  ProfilePayload,
  ProfileRestrictionChanges,
  ProfileRestrictionsPayload,
  SettingsLibraryPayload,
} from "../../bridge/types";
import { t } from "../../i18n";
import { DialogFrame } from "../../components/common/DialogFrame";
import { ProfileRestrictionFields } from "./ProfileRestrictionFields";

/** Edits what one household profile may see and play. Nothing is sent until
 * Save, and only the members that changed are sent. */
export function ProfileRestrictionsDialog({
  profile,
  restrictions,
  libraries,
  busy,
  error,
  onCancel,
  onSave,
}: {
  profile: ProfilePayload;
  restrictions: ProfileRestrictionsPayload;
  libraries: SettingsLibraryPayload[];
  busy: boolean;
  error?: string;
  onCancel: () => void;
  onSave: (changes: ProfileRestrictionChanges) => void;
}) {
  const [changes, setChanges] = useState<ProfileRestrictionChanges>({});
  const shown: ProfileRestrictionsPayload = {
    ...restrictions,
    ...changes,
    maxContentRating:
      changes.maxContentRating === undefined
        ? restrictions.maxContentRating
        : (changes.maxContentRating ?? ""),
    maxPlaybackQuality:
      changes.maxPlaybackQuality === undefined
        ? restrictions.maxPlaybackQuality
        : (changes.maxPlaybackQuality ?? ""),
  };
  const changed = Object.fromEntries(
    Object.entries(changes).filter(([key, value]) => {
      const saved = restrictions[key as keyof ProfileRestrictionsPayload];
      return JSON.stringify(value || null) !== JSON.stringify(saved || null);
    }),
  ) as ProfileRestrictionChanges;
  const seesNothing =
    !profile.isPrimary && shown.libraryRestrictionsEnabled && shown.allowedLibraryIDs.length === 0;

  return (
    <DialogFrame
      className="astrid-edit-profile astrid-profile-restrictions"
      titleID="astrid-profile-restrictions-title"
      busy={busy}
      onCancel={onCancel}
    >
      <h2
        id="astrid-profile-restrictions-title"
        className="astrid-confirm__title astrid-edit-profile__title"
      >
        {t("Restrictions for {name}", { name: profile.name })}
      </h2>
      <form
        className="astrid-new-profile__form"
        onSubmit={(event) => {
          event.preventDefault();
          if (!busy && Object.keys(changed).length > 0) onSave(changed);
        }}
      >
        <ProfileRestrictionFields
          restrictions={shown}
          isPrimary={profile.isPrimary}
          libraries={libraries}
          busy={busy}
          draft
          onChange={(next) => setChanges((current) => ({ ...current, ...next }))}
        />
        {seesNothing ? (
          <p className="astrid-pref-row__detail" role="status">
            {t("With no libraries chosen, this profile won't see anything.")}
          </p>
        ) : null}
        {error ? (
          <p className="astrid-profile-dialog__error" role="alert">
            <Icon name="warningCircle" size={14} />
            <span>{error}</span>
          </p>
        ) : null}
        <div className="astrid-confirm__actions">
          <Button
            type="button"
            className="astrid-confirm__button"
            onClick={onCancel}
            disabled={busy}
          >
            {t("Cancel")}
          </Button>
          <Button
            type="submit"
            className="astrid-confirm__button"
            variant="primary"
            disabled={busy || Object.keys(changed).length === 0}
          >
            {busy ? t("Saving…") : t("Save changes")}
          </Button>
        </div>
      </form>
    </DialogFrame>
  );
}
