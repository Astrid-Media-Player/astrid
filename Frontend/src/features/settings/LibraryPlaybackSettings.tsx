// Audio and subtitle choices for single libraries, which Silo applies above
// the profile's own settings.
import { useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import type {
  LibraryPlaybackPreference,
  LibraryPlaybackSettingsState,
  PreferenceGroupPayload,
  SettingsLibraryPayload,
} from "../../bridge/types";
import { Commands } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { Notice } from "../../components/common/Notice";
import { SearchableSelect } from "../../components/forms/SearchableSelect";
import { useCommandState } from "../../hooks/useCommandState";
import { languageName, t } from "../../i18n";
import { SettingsDisclosure } from "./SettingsDisclosure";
import { SettingsFact } from "./SettingsRow";

type Field = Exclude<keyof LibraryPlaybackPreference, "library_id"> | "subtitle_fallback_language";

export function LibraryPlaybackSettings({
  libraries,
  groups,
}: {
  libraries: SettingsLibraryPayload[];
  groups: PreferenceGroupPayload[];
}) {
  const bridge = useBridge();
  // Books and music have no picture to subtitle.
  const video = libraries.filter((library) => /movie|series|tv|show|mixed/i.test(library.type));
  const libraryIDs = video.map(({ id }) => id);
  const { data, replace } = useCommandState<LibraryPlaybackSettingsState>(
    Commands.personalLibraryPlayback,
    { libraryIDs },
  );
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  if (!data || video.length < 2) return null;

  const options = (key: string) =>
    (groups.flatMap((group) => group.items).find((item) => item.key === key)?.options ?? [])
      .filter((option) => option.value)
      .map((option) => ({
        value: option.value,
        label: option.label || languageName(option.value),
      }));
  const save = (
    libraryID: string,
    edit: { changes: Partial<Record<Field, string | boolean | null>> } | { resetSubtitles: true },
  ) => {
    setBusy(true);
    setError(undefined);
    bridge
      .send<LibraryPlaybackSettingsState>(Commands.personalLibraryPlayback, {
        libraryID,
        libraryIDs,
        ...edit,
      })
      .then(replace)
      .catch((reason: { message?: string }) => setError(reason?.message ?? t("Could not save")))
      .finally(() => setBusy(false));
  };

  return (
    <section className="astrid-settings-card" aria-label={t("By Library")}>
      <header className="astrid-settings-card__head">
        <h3>{t("By Library")}</h3>
        <p className="astrid-settings-card__hint">
          {t("Use different languages or subtitles in one library.")}
        </p>
      </header>
      {error ? <Notice tone="error">{error}</Notice> : null}
      {video.map((library) => {
        const saved = data.items.find((entry) => entry.library_id === library.id);
        const subtitles = data.subtitles.find((entry) => entry.libraryID === library.id);
        const forced = saved?.show_forced_subtitles;
        const picker = (
          field: Field,
          label: string,
          choices: { value: string; label: string }[],
          value: string,
          parse: (value: string) => string | boolean = (next) => next,
          disabled = false,
        ) => (
          <SettingsFact field label={label}>
            <SearchableSelect
              aria-label={`${library.name}: ${label}`}
              value={value}
              disabled={busy || disabled}
              options={[
                { value: "", label: t("Same as My Settings") },
                ...choices,
                ...(value && !choices.some((choice) => choice.value === value)
                  ? [{ value, label: languageName(value) }]
                  : []),
              ]}
              onChange={(next) => {
                if (
                  field === "subtitle_mode" &&
                  next === "always" &&
                  subtitles &&
                  !subtitles.hasPreferredLanguage
                ) {
                  setError(t("Choose a preferred subtitle language to use Always on."));
                  return;
                }
                save(library.id, { changes: { [field]: next ? parse(next) : null } });
              }}
            />
          </SettingsFact>
        );
        return (
          <SettingsDisclosure
            key={library.id}
            name={`library-playback.${library.id}`}
            label={library.name}
          >
            <dl className="astrid-settings-facts astrid-settings-facts--library-playback">
              {picker(
                "audio_language",
                t("Audio language"),
                options("playback.audio_language"),
                saved?.audio_language ?? "",
              )}
              {picker(
                "subtitle_mode",
                t("Subtitles"),
                options("playback.subtitle_mode"),
                saved?.subtitle_mode ?? "",
              )}
              {picker(
                "subtitle_language",
                t("Subtitle language"),
                options("playback.subtitle_language"),
                saved?.subtitle_language ?? "",
                (next) => next,
                subtitles?.mode === "off",
              )}
              {subtitles &&
                picker(
                  "subtitle_fallback_language",
                  t("Fallback subtitle language"),
                  [
                    { value: "none", label: t("None") },
                    ...options("playback.subtitle_fallback_language"),
                  ],
                  subtitles.fallbackOverride === "" ? "none" : (subtitles.fallbackOverride ?? ""),
                  (next) => (next === "none" ? "" : next),
                  subtitles.mode === "off" || !subtitles.hasPreferredLanguage,
                )}
              {picker(
                "show_forced_subtitles",
                t("Forced subtitles"),
                [
                  { value: "on", label: t("On") },
                  { value: "off", label: t("Off") },
                ],
                forced === undefined ? "" : forced ? "on" : "off",
                (next) => next === "on",
              )}
            </dl>
            {subtitles && data.canResetSubtitles && (
              <Button
                type="button"
                size="sm"
                disabled={busy}
                onClick={() => save(library.id, { resetSubtitles: true })}
              >
                {t("Reset subtitle settings")}
              </Button>
            )}
          </SettingsDisclosure>
        );
      })}
    </section>
  );
}
