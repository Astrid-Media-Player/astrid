import { downloadOptionLabels } from "./DownloadOptionsCard";
import type {
  AccountSecurityState,
  PreferencesState,
  PreferenceGroupPayload,
} from "../../bridge/types";
import { t } from "../../i18n";
import { searchWords, settingsMatcher } from "./settingsSearch";
import {
  sectionHeadings,
  preferenceScope,
  type Scope,
  settingsSections,
  sectionPreferences,
  type SectionSpec,
  type SettingsSection,
} from "./settingsSections";
import {
  isAdvancedPreference,
  preferenceDetail,
  preferenceOptionLabel,
  preferenceTitle,
} from "./settingsText";
import { subtitleSearchLabels } from "./SubtitleAppearanceSettings";
function channelLogosDetail() {
  return t(
    "Show logos on Live TV cards and in programme details. Channels without a logo keep their name.",
  );
}
function automaticUpdatesDetail() {
  return t(
    "Check for new stable Astrid releases when the app opens on this Mac. You choose whether to download and install an update.",
  );
}
function dockProgressDetail() {
  return t("Show a playback or download progress bar on Astrid’s Dock icon.");
}
function remoteDetail() {
  return t(
    "Let the Silo app on your phone control playback on this Mac. Nearby devices can see your server address during playback. Approve each connection on your Mac.",
  );
}
type LocalControl =
  | "shortcuts"
  | "badges"
  | "controls"
  | "countdown"
  | "dockProgress"
  | "remote"
  | "channelLogos"
  | "updateChecks"
  | "volume"
  | "downmix"
  | "sources"
  | "appearance"
  | "brightness";

const controlMatches = (selected?: LocalControl) => ({
  shortcuts: selected === "shortcuts",
  badges: selected === "badges",
  controls: selected === "controls",
  countdown: selected === "countdown",
  dockProgress: selected === "dockProgress",
  remote: selected === "remote",
  channelLogos: selected === "channelLogos",
  updateChecks: selected === "updateChecks",
  volume: selected === "volume",
  downmix: selected === "downmix",
  sources: selected === "sources",
  appearance: selected === "appearance",
  brightness: selected === "brightness",
});

type LocalDefinition = {
  section: SettingsSection;
  label: string;
  detail: string;
  keywords?: string;
};
export const localSettings = {
  shortcuts: () => ({
    section: "playback",
    label: t("Keyboard shortcuts"),
    detail: t("Search shortcuts"),
    keywords: "accessibility keyboard context menu keys",
  }),
  badges: () => ({
    section: "playback",
    label: t("Poster badge preview"),
    detail: t("Saved colours"),
    keywords: "accessibility contrast",
  }),
  controls: () => ({
    section: "playback",
    label: t("Player controls"),
    detail: t("Controls stay visible while they have keyboard focus."),
    keywords: "accessibility timing extended always visible",
  }),
  countdown: () => ({
    section: "playback",
    label: t("Next Up countdown"),
    detail: t("Applies when Next Up is enabled for your profile."),
    keywords: "accessibility timing wait for play now",
  }),
  dockProgress: () => ({
    section: "playback",
    label: t("Show progress in the Dock"),
    detail: dockProgressDetail(),
  }),
  remote: () => ({
    section: "playback",
    label: t("Silo Remote"),
    detail: remoteDetail(),
    keywords: "disconnect phone iphone pairing",
  }),
  channelLogos: () => ({
    section: "tv",
    label: t("Use channel logos"),
    detail: channelLogosDetail(),
    keywords: "show logos instead of channel names",
  }),
  updateChecks: () => ({
    section: "updates",
    label: t("Automatically check for updates on launch"),
    detail: automaticUpdatesDetail(),
  }),
  volume: () => ({
    section: "audio",
    label: t("Volume"),
    detail: "",
    keywords: "sound loudness mute",
  }),
  downmix: () => ({
    section: "audio",
    label: t("Downmix to stereo"),
    detail: t("Play multichannel audio as stereo. Applies the next time you start playback."),
    keywords: "sound",
  }),
  sources: () => ({
    section: "audio",
    label: t("Hide commentary tracks"),
    detail: t(
      "Keep audio description and the selected track in the list. Choose Show All Audio Tracks in the player to see hidden tracks.",
    ),
    keywords: "sound audio source filter",
  }),
} satisfies Record<Exclude<LocalControl, "appearance" | "brightness">, () => LocalDefinition>;

function localControls(): [SettingsSection, LocalControl, string, ...string[]][] {
  const subtitles = subtitleSearchLabels();
  const result: [SettingsSection, LocalControl, string, ...string[]][] = [];
  for (const key of Object.keys(localSettings) as (keyof typeof localSettings)[]) {
    const { section, label, detail, keywords }: LocalDefinition = localSettings[key]();
    result.push([section, key, label, detail, keywords ?? ""]);
  }
  result.push(
    ["subtitles", "appearance", subtitles.appearance[0]!, ...subtitles.appearance.slice(1)],
    ["subtitles", "brightness", subtitles.brightness[0]!, ...subtitles.brightness.slice(1)],
  );
  return result;
}

function cardTargets(): [SettingsSection, string, string, string][] {
  const [alerts, alertsDetail, networks, networksDetail] = downloadOptionLabels();
  return [
    ["downloads", "sendsAlerts", alerts, alertsDetail],
    ["downloads", "usesLimitedNetworks", networks, networksDetail],
    ["account", "password", t("Password"), "change set password security"],
    ["account", "account", t("Account details"), "username email role"],
    ["profile", "photo", t("Profile photo"), "avatar picture upload"],
    ["profile", "pin", t("PIN"), "parental lock"],
    ["profile", "restrictions", t("Restrictions"), "parental controls libraries"],
    ["sessions", "identities", t("Linked sign-in"), "identities provider login"],
    ["sessions", "sessions", t("Signed-in devices"), "sessions log out sign out"],
    ["sessions", "keys", t("App keys"), "revoke"],
    ["downloads", "folder", t("Download folder"), "directory location move finder"],
    ["devices", "devices", t("Device settings"), "rename forget clear device overrides"],
    ["server", "server", t("Server Information"), "address connection version"],
  ];
}

export interface SettingsResult extends SectionSpec {
  scope?: Scope;
  resultID: string;
  title: string;
  target?: string;
  option?: string;
  rank: number;
  preferences?: PreferenceGroupPayload;
  local?: Record<LocalControl, boolean>;
}

/** Each result previews one setting or a whole section. Group-only queries
 * keep the normal sidebar order and do not expand every row in that group. */
export function searchSettings(
  state: PreferencesState | null | undefined,
  query: string,
  security?: AccountSecurityState | null,
): SettingsResult[] {
  const phrase = searchWords(query)
    .replace(/\bsettings\b/g, "")
    .trim()
    .replace(/\s+/g, " ");
  if (!phrase && query.trim() && !searchWords(query)) return [];
  const scopes = (Object.keys(sectionHeadings) as Scope[]).flatMap((group) =>
    [searchWords(t(sectionHeadings[group])), group, ...(group === "mac" ? ["local"] : [])].map(
      (prefix) => ({ group, prefix }),
    ),
  );
  const scope = scopes.find(({ prefix }) => phrase === prefix || phrase.startsWith(prefix + " "));
  // A leading group restricts the results, while words elsewhere can match the breadcrumb.
  // Silo Remote is the name of a Mac control, not a scope prefix.
  const silo =
    !scope &&
    (phrase === "silo" ||
      (phrase.startsWith("silo ") &&
        !"silo remote".startsWith(phrase) &&
        !phrase.startsWith("silo remote ")));
  const remaining = scope
    ? phrase.slice(scope.prefix.length).trim()
    : silo
      ? phrase.slice(4).trim()
      : phrase;
  const match = settingsMatcher(remaining);
  const controls = remaining ? localControls() : [];
  const cards = remaining ? cardTargets() : [];
  const results: SettingsResult[] = [];
  for (const spec of settingsSections(state)) {
    const available = spec.scopes.filter(
      (entry) => (!scope || entry === scope.group) && (!silo || entry !== "mac"),
    );
    if (!available.length) continue;
    const selectedScope = available.length === 1 ? available[0] : undefined;
    const preferences = sectionPreferences(state, spec, selectedScope);
    const label = t(spec.label);
    const heading = available.map((entry) => t(sectionHeadings[entry])).join(" ");
    const section = { ...spec, scope: selectedScope, resultID: spec.id, title: label, preferences };
    const normalizedLabel = searchWords(label);
    if (!remaining) {
      results.push({ ...section, rank: normalizedLabel === phrase ? 100 : 90 });
      continue;
    }
    const context = (entry: Scope) =>
      t(sectionHeadings[entry]) +
      " " +
      label +
      (entry === "mac" ? " local" + (spec.id === "audio" ? " output" : "") : "");
    const sectionRank = match(label, heading, [
      selectedScope && spec.scopes.length > 1 ? "" : t(spec.description),
      available.includes("mac") && spec.id === "audio"
        ? "audio output options sound"
        : spec.id === "playback"
          ? "player"
          : spec.id === "navigation" && available.includes("profile")
            ? "home"
            : "",
    ]);
    const includeChildren =
      normalizedLabel === remaining || normalizedLabel.startsWith(remaining + " ");
    const before = results.length;
    if (sectionRank >= 8) results.push({ ...section, rank: sectionRank });
    for (const [id, target, title, keywords] of cards) {
      if (id !== spec.id) continue;
      if (
        target === "keys" &&
        security !== undefined &&
        !(security?.appKeys?.canList && security.appKeys.keys.length)
      )
        continue;
      if (id === "server" && state?.profile?.isPrimary === false) continue;
      const rank = match(title, context(spec.scopes[0]!), [keywords]) || (includeChildren ? 1 : 0);
      if (rank && (title !== label || sectionRank < 8))
        results.push({ ...section, resultID: id + "-" + target, target, title, rank });
    }
    for (const item of preferences?.items ?? []) {
      const title = preferenceTitle(item);
      const details = [
        preferenceDetail(item),
        ...(isAdvancedPreference(item) ? [t("Advanced options")] : []),
      ];
      let rank = match(title, context(preferenceScope(item)), details, item.key);
      let option: string | undefined;
      if (!rank && !includeChildren) {
        for (const choice of item.options) {
          const text = preferenceOptionLabel(item, choice, choice.label);
          rank = match(title, context(preferenceScope(item)), [text], item.key);
          if (rank) {
            option = text;
            break;
          }
        }
      }
      if (!rank && includeChildren) rank = 1;
      if (rank && preferences)
        results.push({
          ...spec,
          scope: preferenceScope(item),
          resultID: spec.id + "-" + item.key,
          target: item.key,
          option,
          title,
          rank,
          preferences: { ...preferences, items: [item] },
          local: controlMatches(),
        });
    }
    for (const [id, control, title, ...details] of controls) {
      if (id !== spec.id) continue;
      const controlScope = id === "subtitles" ? "profile" : "mac";
      if (!available.includes(controlScope)) continue;
      const rank = match(title, context(controlScope), details) || (includeChildren ? 1 : 0);
      if (rank)
        results.push({
          ...spec,
          scope: controlScope,
          resultID: id + "-" + control,
          target: control,
          title,
          rank,
          local: controlMatches(control),
        });
    }
    if (results.length === before && sectionRank) results.push({ ...section, rank: sectionRank });
  }
  return results.sort((a, b) => b.rank - a.rank);
}
