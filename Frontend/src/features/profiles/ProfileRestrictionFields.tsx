// A profile's restriction controls, shared by the household editor in the
// profile picker and the primary profile's own Settings page.
import { useEffect, useState } from "react";
import { Switch } from "../../components/common/Switch";
import { SearchableSelect } from "../../components/forms/SearchableSelect";
import type {
  ProfileRestrictionChanges,
  ProfileRestrictionsPayload,
  SettingsLibraryPayload,
} from "../../bridge/types";
import { t } from "../../i18n";
import { SettingsFact } from "../settings/SettingsRow";

/** Silo compares ratings by age, so one value covers every national system.
 * The labels are certificate codes and are not translated. */
const RATINGS: [value: string, label: string][] = [
  ["G", "G / TV-G / U"],
  ["6", "6 / FSK 6"],
  ["PG", "PG / TV-PG / TV-Y7"],
  ["12", "12 / 12A / FSK 12"],
  ["PG-13", "PG-13 / TV-14"],
  ["15", "15 / MA 15+"],
  ["16", "16 / FSK 16"],
  ["R", "R / TV-MA / NC-17 / 18"],
];

export function ratingLabel(rating: string): string {
  if (!rating) return t("No limit");
  return RATINGS.find(([value]) => value === rating)?.[1] ?? rating;
}

export function qualityLabel(quality: string): string {
  if (!quality) return t("No limit");
  return quality === "2160p" ? "4K" : quality;
}

/** Keeps a value set by another client that is not one of the usual choices. */
function withCurrent(values: string[], current: string): string[] {
  return current && !values.includes(current) ? [...values, current] : values;
}

const parseTags = (text: string) =>
  text
    .split(",")
    .map((tag) => tag.trim())
    .filter(Boolean);

export function ProfileRestrictionFields({
  restrictions,
  isPrimary,
  libraries,
  busy,
  draft = false,
  onChange,
}: {
  restrictions: ProfileRestrictionsPayload;
  isPrimary: boolean;
  libraries: SettingsLibraryPayload[];
  busy: boolean;
  /** Changes are held for a Save button, so typed text reports as it changes
   * instead of when the field is left. */
  draft?: boolean;
  onChange: (changes: ProfileRestrictionChanges) => void;
}) {
  const savedTags = restrictions.excludedTags.join(", ");
  const [tags, setTags] = useState(savedTags);
  useEffect(() => {
    // Leave text that already means the same, such as a comma just typed.
    setTags((typed) => (parseTags(typed).join(", ") === savedTags ? typed : savedTags));
  }, [savedTags]);
  const commitTags = (text: string) => {
    const next = parseTags(text);
    if (next.join(", ") !== savedTags) onChange({ excludedTags: next });
  };
  const age = restrictions.maxAdvisoryAge ?? null;
  const allowed = restrictions.allowedLibraryIDs;
  // Settings uses its compact select. The dialog keeps one column of equal widths.
  const selectClass = draft ? undefined : "astrid-pref-select--control";

  const changeAge = (value: string) => {
    if (value) onChange({ maxAdvisoryAge: Number(value) });
    // The flag has no effect alone and would return with the next limit.
    else if (restrictions.requireAdvisoryAge && restrictions.requireAdvisoryAgeSupported)
      onChange({ maxAdvisoryAge: null, requireAdvisoryAge: false });
    else onChange({ maxAdvisoryAge: null });
  };

  return (
    <dl className="astrid-settings-facts">
      <SettingsFact field label={t("Content rating limit")}>
        <SearchableSelect
          className={selectClass}
          aria-label={t("Content rating limit")}
          value={restrictions.maxContentRating}
          disabled={busy}
          options={[
            "",
            ...withCurrent(
              RATINGS.map(([value]) => value),
              restrictions.maxContentRating,
            ),
          ].map((value) => ({ value, label: value ? ratingLabel(value) : t("No Limit") }))}
          onChange={(value) => onChange({ maxContentRating: value || null })}
        />
      </SettingsFact>

      {restrictions.maxAdvisoryAgeSupported ? (
        <SettingsFact field label={t("Advisory age limit")}>
          <SearchableSelect
            className={selectClass}
            aria-label={t("Advisory age limit")}
            value={age === null ? "" : String(age)}
            disabled={busy}
            options={[
              { value: "", label: t("No Limit") },
              ...Array.from({ length: 21 }, (_, index) => ({
                value: String(index + 1),
                label: t("Ages {age} and Under", { age: index + 1 }),
              })),
            ]}
            onChange={changeAge}
          />
        </SettingsFact>
      ) : null}

      {restrictions.maxAdvisoryAgeSupported && restrictions.requireAdvisoryAgeSupported ? (
        <SettingsFact label={t("Hide titles without an advisory age")}>
          <Switch
            checked={restrictions.requireAdvisoryAge && age !== null}
            disabled={busy || age === null}
            label={t("Hide titles without an advisory age")}
            onChange={(next) => onChange({ requireAdvisoryAge: next })}
          />
        </SettingsFact>
      ) : null}

      <SettingsFact field label={t("Playback quality limit")}>
        <SearchableSelect
          className={selectClass}
          aria-label={t("Playback quality limit")}
          value={restrictions.maxPlaybackQuality}
          disabled={busy}
          options={["", ...withCurrent(["1080p", "2160p"], restrictions.maxPlaybackQuality)].map(
            (value) => ({ value, label: value ? qualityLabel(value) : t("No Limit") }),
          )}
          onChange={(value) => onChange({ maxPlaybackQuality: value || null })}
        />
      </SettingsFact>

      {restrictions.requestsAllowedSupported ? (
        <SettingsFact label={t("Allow requests")}>
          <Switch
            checked={restrictions.requestsAllowed}
            disabled={busy}
            label={t("Allow requests")}
            onChange={(next) => onChange({ requestsAllowed: next })}
          />
        </SettingsFact>
      ) : null}

      {restrictions.excludedTagsSupported ? (
        <SettingsFact
          field
          label={<label htmlFor="astrid-profile-excluded-tags">{t("Hide titles tagged")}</label>}
        >
          <div className="astrid-settings-inline-field">
            <input
              id="astrid-profile-excluded-tags"
              className="astrid-input"
              type="text"
              autoComplete="off"
              spellCheck={false}
              placeholder={t("e.g. gore, horror")}
              value={tags}
              disabled={busy}
              onChange={(event) => {
                setTags(event.target.value);
                if (draft) commitTags(event.target.value);
              }}
              onBlur={() => commitTags(tags)}
              onKeyDown={(event) => {
                if (event.key === "Enter" && !draft) event.currentTarget.blur();
              }}
            />
          </div>
        </SettingsFact>
      ) : null}

      {isPrimary ? null : (
        <SettingsFact label={t("Limit libraries")}>
          <Switch
            checked={restrictions.libraryRestrictionsEnabled}
            disabled={busy}
            label={t("Limit libraries")}
            onChange={(next) => onChange({ libraryRestrictionsEnabled: next })}
          />
        </SettingsFact>
      )}
      {!isPrimary && restrictions.libraryRestrictionsEnabled
        ? libraries.map((library) => (
            <SettingsFact key={library.id} label={library.name}>
              <Switch
                checked={allowed.includes(library.id)}
                disabled={busy}
                label={t("Show {library}", { library: library.name })}
                onChange={(next) =>
                  onChange({
                    allowedLibraryIDs: next
                      ? [...allowed, library.id]
                      : allowed.filter((id) => id !== library.id),
                  })
                }
              />
            </SettingsFact>
          ))
        : null}
    </dl>
  );
}
