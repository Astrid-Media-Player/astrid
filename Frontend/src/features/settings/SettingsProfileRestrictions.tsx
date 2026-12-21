// The Profile section's Restrictions card: the acting profile's content,
// request and library limits (`max_content_rating`, `max_advisory_age`,
// `require_advisory_age`, `requests_allowed`, `library_restrictions_enabled`
// and `allowed_library_ids`). Collapsed by default since most profiles don't
// need content restrictions.
import { useEffect, useState } from "react";
import { Switch } from "../../components/common/Switch";
import type { SettingsProfilePayload } from "../../bridge/types";
import { t } from "../../i18n";
import type { ProfileLibraryOption } from "./SettingsProfileCard";
import { SettingsDisclosure } from "./SettingsDisclosure";
import { SettingsFact } from "./SettingsRow";

export function SettingsProfileRestrictions({
  profile,
  libraries,
  busy,
  onProfile,
}: {
  profile: SettingsProfilePayload;
  libraries: ProfileLibraryOption[];
  busy: boolean;
  onProfile: (payload: Record<string, unknown>) => Promise<boolean> | void;
}) {
  const currentRating = profile.maxContentRating ?? "";
  const currentAdvisoryAge = profile.maxAdvisoryAge ?? null;
  const libraryIDs = profile.allowedLibraryIDs ?? [];
  const [rating, setRating] = useState(currentRating);
  const [age, setAge] = useState(currentAdvisoryAge != null ? String(currentAdvisoryAge) : "");
  useEffect(() => {
    setRating(currentRating);
  }, [currentRating]);
  useEffect(() => {
    setAge(currentAdvisoryAge != null ? String(currentAdvisoryAge) : "");
  }, [currentAdvisoryAge]);

  const commitRating = () => {
    const trimmed = rating.trim();
    if (trimmed !== currentRating) onProfile({ maxContentRating: trimmed || null });
  };
  const commitAge = () => {
    const trimmed = age.trim();
    if (trimmed === (currentAdvisoryAge != null ? String(currentAdvisoryAge) : "")) return;
    if (!trimmed) {
      onProfile({ maxAdvisoryAge: null });
      return;
    }
    const parsed = Number.parseInt(trimmed, 10);
    if (!Number.isFinite(parsed)) {
      setAge(currentAdvisoryAge != null ? String(currentAdvisoryAge) : "");
      return;
    }
    onProfile({ maxAdvisoryAge: Math.max(1, Math.min(21, parsed)) });
  };
  const toggleLibrary = (id: string, checked: boolean) => {
    const next = checked
      ? [...libraryIDs.filter((value) => value !== id), id]
      : libraryIDs.filter((value) => value !== id);
    onProfile({ allowedLibraryIDs: next });
  };

  return (
    <section className="astrid-settings-card" aria-label={t("Restrictions")}>
      <header className="astrid-settings-card__head">
        <h3>{t("Restrictions")}</h3>
        <p className="astrid-settings-card__hint">
          {t("Restrictions apply to this profile on every device they use.")}
        </p>
      </header>
      <SettingsDisclosure name="profile-restrictions" label={t("Show restrictions")}>
        <dl className="astrid-settings-facts">
          <SettingsFact
            field
            label={
              <label htmlFor="astrid-settings-profile-rating">{t("Content rating limit")}</label>
            }
          >
            <div className="astrid-settings-inline-field">
              <input
                id="astrid-settings-profile-rating"
                className="astrid-input"
                type="text"
                maxLength={32}
                placeholder={t("e.g. PG-13")}
                value={rating}
                disabled={busy}
                onChange={(event) => setRating(event.target.value)}
                onBlur={commitRating}
                onKeyDown={(event) => {
                  if (event.key === "Enter") event.currentTarget.blur();
                }}
              />
            </div>
          </SettingsFact>

          {profile.maxAdvisoryAgeSupported !== false ? (
            <SettingsFact
              field
              label={
                <label htmlFor="astrid-settings-profile-advisory-age">
                  {t("Advisory age limit")}
                </label>
              }
            >
              <div className="astrid-settings-inline-field">
                <input
                  id="astrid-settings-profile-advisory-age"
                  className="astrid-input"
                  type="number"
                  min={1}
                  max={21}
                  placeholder={t("1 to 21")}
                  value={age}
                  disabled={busy}
                  onChange={(event) => setAge(event.target.value)}
                  onBlur={commitAge}
                  onKeyDown={(event) => {
                    if (event.key === "Enter") event.currentTarget.blur();
                  }}
                />
              </div>
            </SettingsFact>
          ) : null}

          {profile.requireAdvisoryAgeSupported !== false ? (
            <SettingsFact label={t("Hide titles without an advisory age")}>
              <Switch
                checked={profile.requireAdvisoryAge ?? false}
                disabled={busy}
                label={t("Hide titles without an advisory age")}
                onChange={(next) => onProfile({ requireAdvisoryAge: next })}
              />
            </SettingsFact>
          ) : null}

          {profile.requestsAllowedSupported !== false ? (
            <SettingsFact label={t("Allow requests")}>
              <Switch
                checked={profile.requestsAllowed ?? true}
                disabled={busy}
                label={t("Allow requests")}
                onChange={(next) => onProfile({ requestsAllowed: next })}
              />
            </SettingsFact>
          ) : null}

          {!profile.isPrimary ? (
            <SettingsFact label={t("Limit libraries")}>
              <Switch
                checked={profile.libraryRestrictionsEnabled ?? false}
                disabled={busy}
                label={t("Limit libraries")}
                onChange={(next) => onProfile({ libraryRestrictionsEnabled: next })}
              />
            </SettingsFact>
          ) : null}

          {!profile.isPrimary && profile.libraryRestrictionsEnabled ? (
            <>
              <h4 className="astrid-settings-card__subhead">
                {t("Libraries this profile can see")}
              </h4>
              {libraries.length === 0 ? (
                <p className="astrid-settings-card__note">
                  {t("No libraries are available for this profile.")}
                </p>
              ) : (
                <dl
                  className="astrid-settings-facts"
                  aria-label={t("Libraries this profile can see")}
                >
                  {libraries.map((library) => {
                    const checked = libraryIDs.includes(library.id);
                    return (
                      <SettingsFact key={library.id} label={library.name}>
                        <Switch
                          checked={checked}
                          disabled={busy}
                          label={library.name}
                          onChange={(next) => toggleLibrary(library.id, next)}
                        />
                      </SettingsFact>
                    );
                  })}
                </dl>
              )}
            </>
          ) : null}
        </dl>
      </SettingsDisclosure>
    </section>
  );
}
