import type { PreferenceItemPayload, PreferencesState } from "../../bridge/types";
import type { IconName } from "../../components/common/Icon";
import { t } from "../../i18n";
export type SettingsSection =
  | "account"
  | "sessions"
  | "server"
  | "profile"
  | "appearance"
  | "playback"
  | "downloads"
  | "tv"
  | "updates"
  | "audio"
  | "subtitles"
  | "navigation"
  | "catalog"
  | "devices";

export interface SectionSpec {
  id: SettingsSection;
  label: string;
  /** One-line description shown under the section heading. */
  description: string;
  icon: IconName;
  group: "settings" | "account" | "profile" | "server";
  category?: string;
  scopes: readonly Scope[];
}

export const sectionHeadings = {
  mac: "This Mac",
  profile: "Silo Profile",
  account: "Silo Account",
  server: "Server",
} as const;

export type Scope = keyof typeof sectionHeadings;
export const navigationHeadings = {
  settings: "Settings",
  profile: "Profile",
  account: "Account",
  server: "Server",
} as const;

export const legacySections: Record<string, SettingsSection> = {
  interface: "appearance",
  home: "navigation",
  player: "playback",
  output: "audio",
};

export function settingsSections(state?: PreferencesState | null): SectionSpec[] {
  const sections: SectionSpec[] = [
    {
      id: "appearance",
      label: "Appearance",
      description: "Customise how Astrid looks and choose your profile language.",
      icon: "paintBrush",
      group: "settings",
      scopes: ["mac", "profile"],
      category: "appearance",
    },
    {
      id: "navigation",
      label: "Navigation",
      description: "Choose how libraries, Home and rows open.",
      icon: "sidebar",
      group: "settings",
      scopes: ["mac", "profile"],
      category: "navigation",
    },
    {
      id: "playback",
      label: "Playback",
      description: "Skipping, prompts and what plays next.",
      icon: "play",
      group: "settings",
      scopes: ["mac", "profile"],
      category: "playback",
    },
    {
      id: "audio",
      label: "Audio",
      description: "Volume, audio output, language and theme music.",
      icon: "audio",
      group: "settings",
      scopes: ["mac", "profile"],
      category: "audio",
    },
    {
      id: "subtitles",
      label: "Subtitles",
      description: "Subtitle language, when they show and how they look.",
      icon: "subtitles",
      group: "settings",
      scopes: ["profile"],
      category: "subtitles",
    },
    {
      id: "tv",
      label: "Live TV",
      description: "Channel logos, guide times and buffering.",
      icon: "liveTV",
      group: "settings",
      scopes: ["mac", "profile"],
      category: "tv",
    },
    {
      id: "catalog",
      label: "Content & Search",
      description: "Episode spoilers, advisory ages and search.",
      icon: "library",
      group: "settings",
      scopes: ["profile"],
      category: "catalog",
    },
    {
      id: "downloads",
      label: "Downloads",
      description: "Choose the storage folder and when downloads run, and check disk space.",
      icon: "download",
      group: "settings",
      scopes: ["mac"],
    },
    {
      id: "updates",
      label: "Updates",
      description: "Keep Astrid up to date.",
      icon: "refresh",
      group: "settings",
      scopes: ["mac"],
    },
    {
      id: "profile",
      label: "Profile",
      description: "The Silo profile you're currently watching as.",
      icon: "profile",
      group: "profile",
      scopes: ["profile"],
    },
    {
      id: "devices",
      label: "Device Settings",
      description: "Devices that keep their own settings for this profile.",
      icon: "devices",
      group: "profile",
      scopes: ["profile"],
    },
    // Account: shared by every household profile on the login account.
    {
      id: "account",
      label: "Account & Security",
      description: "Details about your Silo server account.",
      icon: "account",
      group: "account",
      scopes: ["account"],
    },
    {
      id: "sessions",
      label: "Signed-in Devices",
      description: "See where your account is signed in, and which providers can sign in to it.",
      icon: "lock",
      group: "account",
      scopes: ["account"],
    },
  ];
  const summary = state?.profile?.isPrimary === false;
  const primaryAdmin = state?.role === "admin" && state.profile?.isPrimary === true;
  if (state?.server && (summary || primaryAdmin)) {
    sections.push({
      id: "server",
      label: "Server Information",
      description: summary
        ? "The Silo server you’re connected to."
        : "The connected server and information about it.",
      icon: "servers",
      group: "server",
      scopes: ["server"],
    });
  }
  return sections;
}

export function preferenceScope(item: PreferenceItemPayload): Scope {
  // Keep the fallback beside the preferred language when this Mac has an override.
  if (item.key === "playback.subtitle_fallback_language") return "profile";
  // Keep the scope selector in one place when Title art changes scope.
  return item.key === "ui.title_art" || item.writeScope !== "profile" ? "mac" : "profile";
}

// Swift resolves the write scope, even when the current value is inherited.
export function sectionPreferences(
  state: PreferencesState | null | undefined,
  spec: SectionSpec,
  scope?: Scope,
) {
  if (!spec.category) return;
  const items = state?.groups
    .filter(
      (group) =>
        group.id === spec.category ||
        (spec.id === "playback" && group.id === "player") ||
        (spec.id === "catalog" && group.id === "search"),
    )
    .flatMap((group) => group.items.filter((item) => !scope || preferenceScope(item) === scope));
  return items?.length ? { id: spec.id, title: t(spec.label), items } : undefined;
}

export function groupedSections<T extends { group: SectionSpec["group"]; scope?: Scope }>(
  sections: T[],
  searching = false,
) {
  const headings = searching ? { settings: "Settings", ...sectionHeadings } : navigationHeadings;
  return (Object.keys(headings) as (SectionSpec["group"] | Scope)[])
    .map((group) => ({
      group,
      heading: group === "mac" ? sectionHeadings.mac : headings[group],
      specs: sections.filter(
        (spec) => (searching ? (spec.scope ?? spec.group) : spec.group) === group,
      ),
    }))
    .filter((entry) => entry.specs.length > 0);
}
