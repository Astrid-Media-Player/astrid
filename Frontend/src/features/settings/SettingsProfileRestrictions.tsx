// The Profile section's Restrictions card. Silo lets only the household's
// primary profile change restrictions, so any other profile sees its own here
// without controls. The primary profile edits the others from the profile
// picker.
import type {
  ProfileRestrictionChanges,
  SettingsLibraryPayload,
  SettingsProfilePayload,
} from "../../bridge/types";
import { t } from "../../i18n";
import {
  ProfileRestrictionFields,
  qualityLabel,
  ratingLabel,
} from "../profiles/ProfileRestrictionFields";
import { SettingsDisclosure } from "./SettingsDisclosure";
import { SettingsFact } from "./SettingsRow";

export function SettingsProfileRestrictions({
  profile,
  libraries,
  busy,
  onProfile,
}: {
  profile: SettingsProfilePayload;
  libraries: SettingsLibraryPayload[];
  busy: boolean;
  onProfile: (changes: ProfileRestrictionChanges) => Promise<boolean> | void;
}) {
  return (
    <section
      className="astrid-settings-card"
      data-setting="restrictions"
      aria-label={t("Restrictions")}
    >
      <header className="astrid-settings-card__head">
        <h3>{t("Restrictions")}</h3>
        <p className="astrid-settings-card__hint">
          {profile.isPrimary
            ? t(
                "These apply to this profile on every device. To restrict another profile, choose Switch Profile, then Restrictions from that profile's menu.",
              )
            : t("Restrictions are managed by the primary profile.")}
        </p>
      </header>
      <SettingsDisclosure name="profile-restrictions" label={t("Show restrictions")}>
        {profile.isPrimary ? (
          <ProfileRestrictionFields
            restrictions={profile.restrictions}
            isPrimary
            libraries={libraries}
            busy={busy}
            onChange={(changes) => void onProfile(changes)}
          />
        ) : (
          <RestrictionSummary profile={profile} libraries={libraries} />
        )}
      </SettingsDisclosure>
    </section>
  );
}

function RestrictionSummary({
  profile,
  libraries,
}: {
  profile: SettingsProfilePayload;
  libraries: SettingsLibraryPayload[];
}) {
  const limits = profile.restrictions;
  const age = limits.maxAdvisoryAge;
  return (
    <dl className="astrid-settings-facts">
      <SettingsFact label={t("Content rating limit")}>
        {ratingLabel(limits.maxContentRating)}
      </SettingsFact>
      {limits.maxAdvisoryAgeSupported ? (
        <SettingsFact label={t("Advisory age limit")}>
          {age ? t("Ages {age} and under", { age }) : t("No limit")}
        </SettingsFact>
      ) : null}
      {age && limits.requireAdvisoryAge ? (
        <SettingsFact label={t("Titles without an advisory age")}>{t("Hidden")}</SettingsFact>
      ) : null}
      <SettingsFact label={t("Playback quality limit")}>
        {qualityLabel(limits.maxPlaybackQuality)}
      </SettingsFact>
      {limits.requestsAllowedSupported ? (
        <SettingsFact label={t("Requests")}>
          {limits.requestsAllowed ? t("Allowed") : t("Not allowed")}
        </SettingsFact>
      ) : null}
      <SettingsFact label={t("Libraries")}>
        {limits.libraryRestrictionsEnabled
          ? libraries.map((library) => library.name).join(", ") || t("None")
          : t("All libraries")}
      </SettingsFact>
    </dl>
  );
}
