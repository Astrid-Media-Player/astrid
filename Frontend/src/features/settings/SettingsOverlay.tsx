// The Settings experience: a large centred modal window over the application
// (a dark, blurred backdrop dims what is underneath), with a dark sidebar of
// grouped sections — including a settings search — and an independently
// scrolling dark content pane.
//
// Settings are written to the server as soon as they change (no save button);
// a refused write reverts the control and says why.
import { Button } from "../../components/common/Button";
import { SheetHeader } from "../../components/common/SheetHeader";
import { Slider } from "../../components/forms/Slider";
import { SidebarRow } from "../../components/layout/SidebarRow";
import { Tooltip } from "../../components/common/Tooltip";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { useConnectionCheck } from "../../hooks/useConnectionCheck";
import { useServerUnavailable } from "../../hooks/useServerUnavailable";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { Commands, Events, type PlaybackStateSnapshot } from "../../bridge/types";
import type {
  EnabledPreferencePayload,
  PhoneRemoteSettings,
  PreferenceGroupPayload,
  PreferenceItemPayload,
  PreferencesState,
  SettingsServerPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useCommandState } from "../../hooks/useCommandState";
import { Icon, type IconName } from "../../components/common/Icon";
import { LibraryPlaybackSettings } from "./LibraryPlaybackSettings";
import { SubtitleAppearanceSettings, subtitleSearchLabels } from "./SubtitleAppearanceSettings";
import { Skeleton } from "../../components/common/Skeleton";
import { Select } from "../../components/forms/Input";
import {
  SEARCHABLE_SELECT_THRESHOLD,
  SearchableSelect,
} from "../../components/forms/SearchableSelect";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Checkbox } from "../../components/common/Checkbox";
import { Switch } from "../../components/common/Switch";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { StateView } from "../../components/common/StateView";
import { formatCount, isShippedLocale, languageName, t } from "../../i18n";
import {
  isAdvancedPreference,
  preferenceDetail,
  preferenceOptionLabel,
  preferenceTitle,
  preferenceUnsetLabel,
} from "./settingsText";
import { useLogoLabels } from "../liveTV";
import { SettingsDisclosure } from "./SettingsDisclosure";
import { DownloadsStorageSettings } from "./DownloadsStorageSettings";
import { SettingsProfileCard } from "./SettingsProfileCard";
import { SettingsProfileRestrictions } from "./SettingsProfileRestrictions";
import {
  useAccountSecurityState,
  SettingsAccountCard,
  SettingsSessionsCard,
  SettingsIdentitiesCard,
  SettingsAppKeysCard,
  SettingsDevicesCard,
} from "./SettingsAccountPanel";
import { SettingsFact, SettingsLabel, SettingsRow } from "./SettingsRow";

export type SettingsSection =
  | "account"
  | "sessions"
  | "server"
  | "profile"
  | "appearance"
  | "playback"
  | "downloads"
  | "player"
  | "tv"
  | "updates"
  | "audio"
  | "subtitles"
  | "navigation"
  | "catalog"
  | "search"
  | "devices";

interface SectionSpec {
  id: SettingsSection;
  label: string;
  /** One-line description shown under the section heading. */
  description: string;
  icon: IconName;
  /** Sidebar group the section belongs to: the login account, the acting
   * profile, or the connected server. */
  group: "account" | "profile" | "server";
  /** The settings category the section lists; absent for account/profile/server. */
  category?: string;
}

export function settingsSections(state?: PreferencesState | null): SectionSpec[] {
  const sections: SectionSpec[] = [
    // Profile: the household profile you're watching as.
    {
      id: "profile",
      label: "Profile",
      description: "The profile you're currently signed in as.",
      icon: "profile",
      group: "profile",
    },
    {
      id: "appearance",
      label: "Appearance",
      description: "Tweak how Astrid looks for your profile.",
      icon: "paintBrush",
      group: "profile",
      category: "appearance",
    },
    {
      id: "playback",
      label: "Playback",
      description: "Adjust how playback works in Astrid.",
      icon: "play",
      group: "profile",
      category: "playback",
    },
    {
      id: "audio",
      label: "Audio",
      description: "Preferred audio language and additional audio preferences.",
      icon: "audio",
      group: "profile",
      category: "audio",
    },
    {
      id: "subtitles",
      label: "Subtitles",
      description: "Subtitle language, mode and appearance.",
      icon: "subtitles",
      group: "profile",
      category: "subtitles",
    },
    {
      id: "player",
      label: "Player",
      description: "Playback controls and device behaviour on this Mac.",
      icon: "player",
      group: "profile",
      category: "player",
    },
    {
      id: "tv",
      label: "Live TV",
      description: "Guide times, buffering and channel logos.",
      icon: "liveTV",
      group: "profile",
      category: "tv",
    },
    {
      id: "downloads",
      label: "Downloads",
      description:
        "Storage used by offline downloads, available disk space and removing downloads from this Mac.",
      icon: "download",
      group: "profile",
    },
    {
      id: "navigation",
      label: "Navigation",
      description: "Change how Home and rows appear for your profile.",
      icon: "sidebar",
      group: "profile",
      category: "navigation",
    },
    {
      id: "catalog",
      label: "Content",
      description: "Metadata language, advisory ages and episode spoilers.",
      icon: "library",
      group: "profile",
      category: "catalog",
    },
    {
      id: "search",
      label: "Search",
      description: "Tweak how search works for your profile.",
      icon: "search",
      group: "profile",
      category: "search",
    },
    {
      id: "devices",
      label: "Devices",
      description: "Devices that have saved settings for this profile.",
      icon: "devices",
      group: "profile",
    },
    {
      id: "updates",
      label: "Updates",
      description: "Keep Astrid up to date on this Mac.",
      icon: "refresh",
      group: "profile",
    },
    // Account: shared by every household profile on the login account.
    {
      id: "account",
      label: "Account",
      description: "Details about your Silo server account.",
      icon: "account",
      group: "account",
    },
    {
      id: "sessions",
      label: "Sign-in",
      description: "An overview of devices that are signed into your account.",
      icon: "lock",
      group: "account",
    },
  ];
  const summary = state?.profile?.isPrimary === false;
  const primaryAdmin = state?.role === "admin" && state.profile?.isPrimary === true;
  if (state?.server && (summary || primaryAdmin)) {
    sections.push({
      id: "server",
      label: "Server",
      description: summary
        ? "The Silo server you’re connected to."
        : "The connected server and information about it.",
      icon: "servers",
      group: "server",
    });
  }
  return sections;
}

/** Keep section-only matches intact. A more specific hit narrows the pane to
 * the matching preferences or local control groups. */
export function searchSettings(state: PreferencesState | null | undefined, query: string) {
  const term = query.trim().toLowerCase().replace(/\s+/g, " ");
  const includes = (text: string) => text.toLowerCase().includes(term);
  const exact = (text: string) => text.toLowerCase() === term;
  return settingsSections(state)
    .map((spec) => {
      const preferences = state?.groups.find((group) => group.id === spec.category);
      const label = t(spec.label);
      const whole = !term || exact(label);
      const items = whole
        ? []
        : (preferences?.items.filter(
            (item) =>
              includes(preferenceTitle(item)) ||
              includes(preferenceDetail(item)) ||
              includes(item.key),
          ) ?? []);
      const audio = spec.id === "audio" && !whole;
      const subtitles = spec.id === "subtitles" && !whole ? subtitleSearchLabels() : undefined;
      const audioGroup =
        audio &&
        [
          t("Audio options"),
          t("These settings apply only to this Mac and are not synced with your server."),
        ].some(includes);
      const controls = {
        dockProgress:
          spec.id === "player" &&
          !whole &&
          [t("Show progress in the Dock"), dockProgressDetail()].some(includes),
        remote:
          spec.id === "player" &&
          !whole &&
          [t("Silo Remote"), remoteDetail(), t("Disconnect phone")].some(includes),
        channelLogos:
          spec.id === "tv" &&
          !whole &&
          [t("Show logos instead of channel names"), channelLogosDetail()].some(includes),
        updateChecks:
          spec.id === "updates" &&
          !whole &&
          [t("Automatically check for updates on launch"), automaticUpdatesDetail()].some(includes),
        volume: audioGroup || (audio && includes(t("Volume"))),
        downmix:
          audioGroup ||
          (audio &&
            [
              t("Downmix to stereo"),
              t(
                "Play multichannel audio as stereo on this Mac. Please be aware this only applies to new playback sessions.",
              ),
            ].some(includes)),
        sources:
          audioGroup ||
          (audio &&
            [
              t("Audio source filter"),
              t("Hide commentary and audio-description tracks from Astrid's players audio menu."),
            ].some(includes)),
        appearance: subtitles?.appearance.some(includes) ?? false,
        brightness: subtitles?.brightness.some(includes) ?? false,
      };
      const specific = items.length > 0 || Object.values(controls).some(Boolean);
      const rank =
        whole || items.some((item) => exact(preferenceTitle(item)))
          ? 3
          : specific
            ? 2
            : includes(label) || includes(t(spec.description))
              ? 1
              : 0;
      return {
        ...spec,
        rank,
        preferences: !specific
          ? preferences
          : preferences && items.length
            ? { ...preferences, items }
            : undefined,
        local: specific ? controls : undefined,
      };
    })
    .filter((result) => result.rank > 0)
    .sort((a, b) => b.rank - a.rank);
}

/** How long the close transition runs before the overlay unmounts (matches
 * the CSS transition in screens.css). */
const CLOSE_ANIMATION_MS = 220;

/** Settings rendered as a full-screen sheet over the window. Escape, the
 * Close button or a click outside the dialog closes it (unless a write is in
 * flight); the browsing screen underneath is preserved. */
export function SettingsOverlay({
  onClose,
  serverUnavailable,
}: {
  onClose: () => void;
  serverUnavailable?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const [closing, setClosing] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);
  // Writes in flight (set/reset/profile/profile photo); while any is pending a
  // click-away or Escape is ignored so a change is not abandoned mid-save.
  const pendingWrites = useRef(0);
  const closeTimer = useRef<number | undefined>(undefined);

  // Enter animation: mount hidden, then flip to open on the next frame so the
  // sheet scales/fades in rather than appearing abruptly.
  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);

  useEffect(
    () => () => {
      if (closeTimer.current !== undefined) window.clearTimeout(closeTimer.current);
    },
    [],
  );

  const requestClose = useCallback(() => {
    if (pendingWrites.current > 0 || closing) return;
    setClosing(true);
    closeTimer.current = window.setTimeout(onClose, CLOSE_ANIMATION_MS);
  }, [closing, onClose]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (
        event.target instanceof HTMLSelectElement &&
        event.target.getAttribute("aria-expanded") === "true"
      )
        return;
      if (event.key !== "Escape") return;
      // A dialog raised on top of Settings (the profile photo cropper, a confirmation)
      // owns Escape: it closes that dialog, not the whole sheet.
      if (document.querySelector(".astrid-dialog-backdrop")) return;
      event.stopPropagation();
      requestClose();
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [requestClose]);

  // Runs a write while counting it as pending, so the dialog cannot be
  // dismissed until it answers.
  const trackWrite = useCallback(<T,>(run: () => Promise<T>): Promise<T> => {
    pendingWrites.current += 1;
    return run().finally(() => {
      pendingWrites.current = Math.max(0, pendingWrites.current - 1);
    });
  }, []);

  const sheet = (
    <div
      ref={dialogRef}
      className="astrid-settings-overlay"
      data-open={open && !closing ? true : undefined}
      data-closing={closing || undefined}
      role="dialog"
      aria-modal="true"
      aria-label={t("Settings")}
      onMouseDown={(event) => {
        // A press on the dimmed backdrop (not inside the dialog) closes it.
        if (event.target === event.currentTarget) requestClose();
      }}
    >
      <SettingsPanel
        onClose={requestClose}
        trackWrite={trackWrite}
        serverUnavailable={serverUnavailable}
      />
    </div>
  );
  if (typeof document === "undefined" || !document.body) return sheet;
  return createPortal(sheet, document.body);
}

/** The inner two-panel surface: sidebar + scrolling content. Exported so the
 * sidebar/list structure can be rendered on its own in tests. */
export function SettingsPanel({
  onClose,
  trackWrite,
  serverUnavailable,
}: {
  onClose: () => void;
  serverUnavailable?: boolean;
  /** Counts a write as pending while it runs (absent when rendered alone). */
  trackWrite?: <T>(run: () => Promise<T>) => Promise<T>;
}) {
  const bridge = useBridge();
  const track = trackWrite ?? (<T,>(run: () => Promise<T>) => run());
  const preferences = useCommandState<PreferencesState>(Commands.preferencesState, {});
  const accountSecurity = useAccountSecurityState();
  const [section, setSection] = useState<SettingsSection>("profile");
  const [searchSelection, setSearchSelection] = useState<SettingsSection>();
  const [query, setQuery] = useState("");
  const [synced, setSynced] = useState<PreferencesState | null>(null);
  const [writeErrors, setWriteErrors] = useState<Record<string, string>>({});
  // A profile or profile photo write is in flight: its controls disable until the
  // server answers, so a click never looks dead while the request runs.
  const [pendingProfile, setPendingProfile] = useState(false);

  // The latest sync/write answer replaces the loaded state until the next
  // server read (or the sheet remounts).
  const state = synced ?? preferences.data;
  const offline = useServerUnavailable(serverUnavailable);
  useBridgeEvent<PreferencesState>(Events.preferencesChanged, setSynced);
  useBridgeEvent(Events.connectionRestored, () => {
    accountSecurity.reload();
    if (!state?.syncError) return;
    bridge.send<PreferencesState>(Commands.preferencesSync, {}).then(setSynced, () => {});
  });

  // Writes a setting to the server as soon as the control changes. The answer
  // carries the whole settings state (the server's normalized value, or the
  // previous value and the refusal when it failed).
  const setValue = (
    item: PreferenceItemPayload,
    value: boolean | string | number,
    allDevices?: boolean,
  ) => {
    const optimistic = applyValueToState(state ?? null, item.key, value);
    if (optimistic) {
      setSynced(optimistic);
      setWriteErrors((current) => {
        const next = { ...current };
        delete next[item.key];
        return next;
      });
    }
    track(() =>
      bridge.send<PreferencesState>(Commands.preferencesSet, {
        key: item.key,
        value,
        ...(allDevices === undefined ? {} : { allDevices }),
      }),
    )
      .then((next) => {
        setSynced(next);
        const failure = next.groups
          .flatMap((group) => group.items)
          .find((entry) => entry.key === item.key)?.writeError;
        if (failure) {
          setWriteErrors((current) => ({ ...current, [item.key]: failure }));
        }
      })
      .catch((error) => {
        setWriteErrors((current) => ({
          ...current,
          [item.key]: error?.message ?? t("Could not sync from server"),
        }));
        if (state) setSynced(state);
      });
  };

  const resetValue = (item: PreferenceItemPayload) => {
    track(() => bridge.send<PreferencesState>(Commands.preferencesReset, { key: item.key }))
      .then((next) => {
        setSynced(next);
        const failure = next.groups
          .flatMap((group) => group.items)
          .find((entry) => entry.key === item.key)?.writeError;
        if (failure) {
          setWriteErrors((current) => ({ ...current, [item.key]: failure }));
        }
      })
      .catch((error) => {
        setWriteErrors((current) => ({
          ...current,
          [item.key]: error?.message ?? t("Could not sync from server"),
        }));
      });
  };

  // Profile writes: each answers the refreshed settings state (the profile's
  // new fields, or the refusal).
  // Resolves true when the server accepted the write; a refusal lands in the
  // state's `profileError` for the profile card to show.
  const runProfileWrite = (write: () => Promise<PreferencesState>): Promise<boolean> => {
    if (!state || pendingProfile) return Promise.resolve(false);
    const previous = state;
    setPendingProfile(true);
    return track(write)
      .then((next) => {
        setSynced(next);
        return !next.profileError;
      })
      .catch((error) => {
        setSynced({
          ...previous,
          profileError: error?.message ?? t("Could not sync from server"),
        });
        return false;
      })
      .finally(() => setPendingProfile(false));
  };
  const sendProfile = (payload: Record<string, unknown>) =>
    runProfileWrite(() => bridge.send<PreferencesState>(Commands.preferencesProfile, payload));
  const uploadPhoto = (file: File): Promise<boolean> => {
    if (!state) return Promise.resolve(false);
    const current = state;
    return new Promise((resolve) => {
      const reader = new FileReader();
      reader.onload = () => {
        const result = typeof reader.result === "string" ? reader.result : "";
        const comma = result.indexOf(",");
        const data = comma >= 0 ? result.slice(comma + 1) : result;
        resolve(
          runProfileWrite(() =>
            bridge.send<PreferencesState>(Commands.preferencesUploadProfilePhoto, {
              data,
              filename: file.name || "profile-photo.jpg",
              contentType: file.type || "image/jpeg",
            }),
          ),
        );
      };
      reader.onerror = () => {
        setSynced({
          ...current,
          profileError: t("That photo could not be prepared. Please try another one."),
        });
        resolve(false);
      };
      reader.readAsDataURL(file);
    });
  };
  const removePhoto = (): Promise<boolean> =>
    runProfileWrite(() =>
      bridge.send<PreferencesState>(Commands.preferencesRemoveProfilePhoto, {}),
    );

  const results = searchSettings(state, query);
  const selection = query.trim() ? searchSelection : section;
  const active = results.find((result) => result.id === selection) ?? results[0];
  const group = active?.preferences;
  const local = active?.local;
  const content = useRef<HTMLDivElement>(null);
  const searchInput = useRef<HTMLInputElement>(null);
  useLayoutEffect(() => {
    if (content.current) content.current.scrollTop = 0;
  }, [active?.id, query]);
  const clearSearch = () => {
    setSearchSelection(undefined);
    setQuery("");
    searchInput.current?.focus();
  };

  const failed = !state && preferences.error;
  const loadFailure = state?.loading === "failed" ? state.failure : undefined;
  const unavailable = !!failed || !!loadFailure || (offline && state?.loading !== "loaded");
  // Settings kept on the server stay readable but cannot change offline.
  const remote = (children: React.ReactNode) => (
    <div className="astrid-settings__remote" {...(offline ? { inert: "" } : {})}>
      {children}
    </div>
  );

  return (
    <div className="astrid-settings">
      <Tooltip label={t("Close")}>
        <button
          type="button"
          className="astrid-settings__close"
          aria-label={t("Close")}
          onClick={onClose}
        >
          <Icon name="close" size={15} />
        </button>
      </Tooltip>
      <SettingsSidebar
        sections={results}
        activeID={active?.id ?? section}
        onSelect={(id) => {
          setSection(id);
          setSearchSelection(id);
        }}
        query={query}
        inputRef={searchInput}
        onQueryChange={(value) => {
          setSearchSelection(undefined);
          setQuery(value);
        }}
      />

      <div
        ref={content}
        className="astrid-settings__content"
        role="region"
        aria-label={active ? t(active.label) : t("No settings match.")}
        tabIndex={0}
      >
        <div className="astrid-settings__content-inner">
          {active && (
            <SheetHeader heading="h2" title={t(active.label)} description={t(active.description)} />
          )}

          {/* Keep local volume above the floating mini player, even while
              server preferences are loading or unavailable. */}
          {active?.id === "audio" && (!local || local.volume) && (
            <div className="astrid-settings-card">
              <PlayerVolumeRow />
            </div>
          )}

          {active?.id === "downloads" ? (
            <DownloadsStorageSettings />
          ) : active?.id === "updates" ? (
            <UpdatesCard />
          ) : unavailable ? (
            <>
              {offline ? (
                <OfflineSettings />
              ) : (
                <StateView
                  icon="warningCircle"
                  title={loadFailure?.title ?? t("Unable to load settings")}
                  detail={loadFailure?.message ?? preferences.error?.message}
                  retry={loadFailure?.canRetry === false ? undefined : preferences.reload}
                />
              )}
              {active?.id === "audio" && (!local || local.downmix || local.sources) && (
                <AudioClientSettings matches={local} />
              )}
            </>
          ) : !state || (preferences.loading && state.loading !== "loaded") ? (
            preferences.loading || !state ? (
              <SettingsContentSkeleton />
            ) : null
          ) : (
            <>
              {offline ? (
                active?.id === "server" ? null : (
                  <div className="astrid-settings__banner" data-tone="error" role="status">
                    <Icon name="wifiSlash" size={15} />
                    <span>
                      {t("Connection lost. You can change these when Astrid reconnects.")}
                    </span>
                  </div>
                )
              ) : state.syncError ? (
                <div className="astrid-settings__banner" data-tone="error" role="alert">
                  <Icon name="warningCircle" size={15} />
                  <span>{state.syncError}</span>
                </div>
              ) : null}

              {!active ? (
                <StateView
                  icon="search"
                  title={t("No settings match.")}
                  action={{ label: t("Clear search"), onClick: clearSearch }}
                />
              ) : active.id === "account" ? (
                remote(<AccountSection state={state} accountSecurity={accountSecurity} />)
              ) : active.id === "sessions" ? (
                remote(
                  <div className="astrid-settings-tab">
                    <SettingsIdentitiesCard
                      state={accountSecurity.state}
                      reload={accountSecurity.reload}
                    />
                    <SettingsSessionsCard
                      state={accountSecurity.state}
                      reload={accountSecurity.reload}
                    />
                    <SettingsAppKeysCard
                      state={accountSecurity.state}
                      reload={accountSecurity.reload}
                    />
                  </div>,
                )
              ) : active.id === "profile" ? (
                remote(
                  <ProfileSection
                    state={state}
                    isUpdatingProfile={state.isUpdatingProfile || pendingProfile}
                    onProfile={sendProfile}
                    onUploadPhoto={uploadPhoto}
                    onRemovePhoto={removePhoto}
                  />,
                )
              ) : active.id === "devices" ? (
                remote(
                  <SettingsDevicesCard
                    state={accountSecurity.state}
                    reload={accountSecurity.reload}
                  />,
                )
              ) : active.id === "server" ? (
                state.profile?.isPrimary === false ? (
                  <SettingsCard title={state.server?.name || "Silo"}>
                    <ServerConnectionCheck />
                  </SettingsCard>
                ) : (
                  <ServerDetails server={state.server} />
                )
              ) : active.id === "audio" ? (
                <>
                  {(!local || group) &&
                    remote(
                      <CategorySettings
                        reveal={!!local}
                        group={group}
                        writeErrors={writeErrors}
                        onSet={setValue}
                        onReset={resetValue}
                      />,
                    )}
                  {!local && <ThemeMusicServerNote state={state} />}
                  {(!local || local.downmix || local.sources) && (
                    <AudioClientSettings matches={local} />
                  )}
                </>
              ) : active.id === "subtitles" ? (
                remote(
                  <>
                    {(!local || group) && (
                      <CategorySettings
                        reveal={!!local}
                        group={group}
                        writeErrors={writeErrors}
                        onSet={setValue}
                        onReset={resetValue}
                      />
                    )}
                    {(!local || local.appearance || local.brightness) && (
                      <SubtitleAppearanceSettings track={track} matches={local} />
                    )}
                    {!local && state ? (
                      <LibraryPlaybackSettings
                        libraries={state.libraries ?? []}
                        groups={state.groups}
                      />
                    ) : null}
                  </>,
                )
              ) : ["playback", "player", "tv"].includes(active.id) &&
                !group?.items.length ? null : (
                remote(
                  <CategorySettings
                    reveal={!!local}
                    group={group}
                    writeErrors={writeErrors}
                    onSet={setValue}
                    onReset={resetValue}
                  />,
                )
              )}
            </>
          )}
          {active?.id === "tv" && (!local || local.channelLogos) && <ChannelLogosCard />}
          {active?.id === "player" && (!local || local.dockProgress) && <DockProgressCard />}
          {active?.id === "player" && (!local || local.remote) && <PhoneRemoteCard />}
        </div>
      </div>
    </div>
  );
}

/** Splits the visible sections into their labelled sidebar groups, keeping the
 * declared order: the login account first, then the acting profile, then the
 * connected server. */
export function groupedSections<
  T extends { id: SettingsSection; group: "account" | "profile" | "server" },
>(sections: T[]): { group: "account" | "profile" | "server"; heading: string; specs: T[] }[] {
  const heading = {
    account: "Account",
    profile: "Profile",
    server: "Server",
  } as const;
  const groups: ("profile" | "account" | "server")[] = ["profile", "account", "server"];
  return groups
    .map((group) => ({
      group,
      heading: heading[group],
      specs: sections.filter((spec) => spec.group === group),
    }))
    .filter((entry) => entry.specs.length > 0);
}

function SettingsSidebar({
  sections,
  activeID,
  onSelect,
  query,
  inputRef,
  onQueryChange,
}: {
  sections: SectionSpec[];
  activeID: SettingsSection;
  onSelect: (id: SettingsSection) => void;
  query: string;
  inputRef: React.RefObject<HTMLInputElement>;
  onQueryChange: (value: string) => void;
}) {
  const rowRefs = useRef(new Map<SettingsSection, HTMLButtonElement>());

  const registerRow = useCallback(
    (id: SettingsSection) => (element: HTMLButtonElement | null) => {
      if (element) rowRefs.current.set(id, element);
      else rowRefs.current.delete(id);
    },
    [],
  );

  // Arrow keys move between sections when focus is in the list.
  const onListKeyDown = (event: React.KeyboardEvent) => {
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
    event.preventDefault();
    const index = sections.findIndex((candidate) => candidate.id === activeID);
    const step = event.key === "ArrowDown" ? 1 : -1;
    const next = sections[(index + step + sections.length) % sections.length];
    if (!next) return;
    onSelect(next.id);
    rowRefs.current.get(next.id)?.focus();
  };

  return (
    <aside className="astrid-settings__sidebar" aria-label={t("Settings sections")}>
      <div className="astrid-settings__search">
        <span className="astrid-settings__search-icon" aria-hidden="true">
          <Icon name="search" size={14} />
        </span>
        <input
          ref={inputRef}
          type="search"
          className="astrid-settings__search-input"
          placeholder={t("Search settings")}
          aria-label={t("Search settings")}
          value={query}
          spellCheck={false}
          autoComplete="off"
          autoCorrect="off"
          onChange={(event) => onQueryChange(event.target.value)}
        />
        {query ? (
          <Tooltip label={t("Clear search")}>
            <button
              type="button"
              className="astrid-settings__search-clear"
              aria-label={t("Clear search")}
              onClick={() => {
                onQueryChange("");
                inputRef.current?.focus();
              }}
            >
              <Icon name="close" size={12} />
            </button>
          </Tooltip>
        ) : null}
      </div>

      <nav className="astrid-settings__nav" aria-label={t("Settings sections")}>
        {sections.length === 0 ? (
          <div className="astrid-settings__nav-empty">{t("No settings match.")}</div>
        ) : null}
        <div className="astrid-settings__nav-list" role="list" onKeyDown={onListKeyDown}>
          {groupedSections(sections).map((entry) => (
            <div
              key={entry.group}
              className="astrid-settings__nav-group"
              role="group"
              aria-label={t(entry.heading)}
            >
              <span className="astrid-settings__nav-heading" aria-hidden="true">
                {t(entry.heading)}
              </span>
              {entry.specs.map((spec) => {
                const selected = spec.id === activeID;
                return (
                  <SidebarRow
                    key={spec.id}
                    ref={registerRow(spec.id)}
                    role="listitem"
                    className="astrid-settings__nav-item"
                    aria-current={selected ? "page" : undefined}
                    icon={spec.icon}
                    selected={selected}
                    tabIndex={selected ? 0 : -1}
                    onClick={() => onSelect(spec.id)}
                  >
                    <span>{t(spec.label)}</span>
                  </SidebarRow>
                );
              })}
            </div>
          ))}
        </div>
      </nav>
    </aside>
  );
}

/** Replaces one item's value in a settings state, without a server round-trip. */
export function applyValueToState(
  state: PreferencesState | null,
  key: string,
  value: boolean | string | number,
): PreferencesState | null {
  if (!state) return null;
  return {
    ...state,
    groups: state.groups.map((group) => ({
      ...group,
      items: group.items.map((item) => {
        if (item.key !== key) return item;
        const isSet = value !== item.defaultValue;
        return {
          ...item,
          value,
          isSet,
          source: isSet ? item.writeScope : "default",
          isWriting: true,
        };
      }),
    })),
  };
}

function SettingsCard({
  title,
  hint,
  children,
}: {
  title: string;
  hint?: string;
  children?: React.ReactNode;
}) {
  return (
    <section className="astrid-settings-card" aria-label={title}>
      <header className="astrid-settings-card__head">
        <h3>{title}</h3>
        {hint ? <p className="astrid-settings-card__hint">{hint}</p> : null}
      </header>
      {children}
    </section>
  );
}

/** The Account section: the signed-in account's details (shared by every
 * profile on the account) and the account password. The acting profile's own
 * details live in the Profile section. */
function AccountSection({
  state,
  accountSecurity,
}: {
  state: PreferencesState;
  accountSecurity: ReturnType<typeof useAccountSecurityState>;
}) {
  const account = state.account;
  if (!account) {
    return (
      <StateView
        icon="account"
        title={t("Account details are unavailable.")}
        detail={t("Your server did not report any profile preferences at this time.")}
      />
    );
  }
  const linkedProviders = (accountSecurity.state?.identities?.items ?? [])
    .map((identity) => identity.providerName || identity.providerID)
    .filter(Boolean);
  const rows: { label: string; value: string }[] = [
    { label: t("Username"), value: account.username || state.accountName },
    ...(account.email || state.accountEmail
      ? [{ label: t("Email"), value: account.email || state.accountEmail }]
      : []),
    ...(linkedProviders.length > 0
      ? [{ label: t("Linked sign-in"), value: linkedProviders.join(", ") }]
      : []),
    {
      label: t("Role"),
      value: (account.role || state.role) === "admin" ? t("Administrator") : t("Member"),
    },
    {
      label: t("Downloads allowed"),
      value: account.downloadAllowed ? t("Yes") : t("No"),
    },
  ];
  return (
    <div className="astrid-settings-tab">
      <SettingsCard
        title={t("Account")}
        hint={t(
          "Your account details are managed by your server admin and cannot be changed inside Astrid.",
        )}
      >
        <dl className="astrid-settings-facts">
          {rows.map((row) => (
            <SettingsFact key={row.label} label={row.label}>
              {row.value}
            </SettingsFact>
          ))}
        </dl>
      </SettingsCard>
      {accountSecurity.loading && !accountSecurity.state ? <SettingsContentSkeleton /> : null}
      {accountSecurity.error ? (
        <div className="astrid-settings__banner" data-tone="error" role="alert">
          <Icon name="warningCircle" size={15} />
          <span>{accountSecurity.error}</span>
        </div>
      ) : null}
      {accountSecurity.state ? (
        <SettingsAccountCard state={accountSecurity.state} reload={accountSecurity.reload} />
      ) : null}
    </div>
  );
}

/** The Profile section: the acting profile's editable details (name, photo,
 * PIN, child flag) and its content/library restrictions. */
function ProfileSection({
  state,
  isUpdatingProfile,
  onProfile,
  onUploadPhoto,
  onRemovePhoto,
}: {
  state: PreferencesState;
  isUpdatingProfile: boolean;
  onProfile: (payload: Record<string, unknown>) => Promise<boolean>;
  onUploadPhoto: (file: File) => Promise<boolean>;
  onRemovePhoto: () => Promise<boolean>;
}) {
  if (!state.profile) {
    return (
      <StateView
        icon="profile"
        title={t("Profile details are currently unavailable.")}
        detail={t("Your server did not report any profile preferences at this time.")}
      />
    );
  }
  return (
    <div className="astrid-settings-tab" data-writing={isUpdatingProfile || undefined}>
      <SettingsProfileCard
        profile={state.profile}
        categories={state.profilePhotoCategories}
        uploadEnabled={state.profilePhotoUploadEnabled}
        busy={isUpdatingProfile}
        error={state.profileError}
        handlers={{ onProfile, onUploadPhoto, onRemovePhoto }}
      />
      <SettingsProfileRestrictions
        profile={state.profile}
        libraries={state.libraries ?? []}
        busy={isUpdatingProfile}
        onProfile={onProfile}
      />
    </div>
  );
}

/** Stands in for server settings that were never read. The browsing banner is
 * behind the sheet, so the check is offered here too. */
function OfflineSettings() {
  const { status, checking, checkConnection } = useConnectionCheck(Commands.connectionCheck);
  return (
    <StateView
      icon="wifiSlash"
      title={t("These settings aren't available offline")}
      detail={
        status === "failed"
          ? t("Still unable to connect.")
          : t("They'll load when Astrid reconnects to your server.")
      }
      action={{
        label: checking ? t("Checking…") : t("Check connection"),
        onClick: () => void checkConnection(),
      }}
      compact
    />
  );
}

function ServerConnectionCheck() {
  const { status, checking, checkConnection } = useConnectionCheck(Commands.connectionCheck);

  return (
    <div className="astrid-server-check">
      <Button
        type="button"
        className="astrid-button--subtle-dark"
        size="sm"
        disabled={checking}
        aria-busy={checking}
        onClick={checkConnection}
      >
        {checking && <Icon name="spinner" size={13} className="astrid-spin" />}
        {checking ? t("Checking…") : t("Check connection")}
      </Button>
      <span className="astrid-server-check__result" role="status" data-status={status}>
        {(status === "success" || status === "failed") && (
          <>
            <Icon name={status === "success" ? "checkCircle" : "xCircle"} size={16} />
            {t(
              status === "success" ? "Connected to Silo." : "Couldn’t connect to Silo. Try again.",
            )}
          </>
        )}
      </span>
    </div>
  );
}

function ServerDetails({ server }: { server?: SettingsServerPayload }) {
  const bridge = useBridge();
  if (!server || !server.baseURL) {
    return (
      <StateView
        icon="servers"
        title={t("Server details are unavailable.")}
        detail={t("Your server did not report any profile preferences at this time.")}
      />
    );
  }
  const rows: { label: string; value?: string; mono?: boolean }[] = [
    ...(server.name ? [{ label: t("Name"), value: server.name }] : []),
    { label: t("Address"), value: server.address || server.baseURL, mono: true },
    ...(server.address && server.address !== server.baseURL
      ? [{ label: t("Server URL"), value: server.baseURL, mono: true }]
      : []),
    ...(server.version ? [{ label: t("Version"), value: server.version }] : []),
  ];
  const diagnostics: typeof rows = [
    ...(server.serverID ? [{ label: t("Server ID"), value: server.serverID, mono: true }] : []),
    ...(server.apiMajor !== undefined
      ? [{ label: t("API version"), value: String(server.apiMajor) }]
      : []),
    ...(server.manifestRevision !== undefined
      ? [{ label: t("Settings manifest revision"), value: String(server.manifestRevision) }]
      : []),
    ...(server.definitionCount !== undefined
      ? [{ label: t("Setting definitions"), value: formatCount(server.definitionCount) }]
      : []),
    ...(server.contractDigest
      ? [{ label: t("Contract digest"), value: server.contractDigest, mono: true }]
      : []),
  ];
  const links: { label: string; url: string }[] = [
    ...(server.openAPIURL ? [{ label: t("Open API document"), url: server.openAPIURL }] : []),
    ...(server.apiDocsURL ? [{ label: t("API documentation"), url: server.apiDocsURL }] : []),
  ];
  const facts = (items: typeof rows) => (
    <dl className="astrid-settings-facts">
      {items.map((row) => (
        <SettingsFact key={row.label} mono={row.mono} label={row.label}>
          {row.value}
        </SettingsFact>
      ))}
    </dl>
  );
  return (
    <div className="astrid-settings-tab">
      <SettingsCard title={t("Server")}>
        <ServerConnectionCheck />
        {facts(rows)}
      </SettingsCard>

      <SettingsCard title={t("Links")}>
        <div className="astrid-settings-links">
          <button
            type="button"
            className="astrid-settings-link"
            onClick={() => void bridge.send(Commands.openAdmin, {}).catch(() => {})}
          >
            <SettingsLabel>{t("Manage admin")}</SettingsLabel>
            <Icon name="externalLink" size={13} />
          </button>
          <span className="astrid-settings-link__hint astrid-pref-row__detail">
            {t("Clicking this will open the admin page in your web browser.")}
          </span>
        </div>
      </SettingsCard>
      {(diagnostics.length > 0 || links.length > 0) && (
        <SettingsDisclosure name="server">
          {diagnostics.length > 0 && facts(diagnostics)}
          <div className="astrid-settings-links">
            {links.map((link) => (
              <button
                key={link.label}
                type="button"
                className="astrid-settings-link"
                onClick={() =>
                  void bridge.send(Commands.openExternal, { url: link.url }).catch(() => {})
                }
              >
                <SettingsLabel>{link.label}</SettingsLabel>
                <Icon name="externalLink" size={13} />
              </button>
            ))}
          </div>
        </SettingsDisclosure>
      )}
    </div>
  );
}

function CategorySettings({
  reveal,
  group,
  writeErrors,
  onSet,
  onReset,
}: {
  reveal: boolean;
  group?: PreferenceGroupPayload;
  writeErrors: Record<string, string>;
  onSet: (
    item: PreferenceItemPayload,
    value: boolean | string | number,
    allDevices?: boolean,
  ) => void;
  onReset: (item: PreferenceItemPayload) => void;
}) {
  if (!group || group.items.length === 0) {
    return (
      <StateView
        icon="settings"
        title={t("No preferences to show")}
        detail={t("Your server does not offer these settings for your profile.")}
      />
    );
  }
  // The card's accessible name is the section's own localized label, not the
  // server-composed English group title.
  const sectionLabel = settingsSections().find((section) => section.category === group.id);
  const groupLabel = sectionLabel ? t(sectionLabel.label) : group.title;
  const basic = group.items.filter((item) => !isAdvancedPreference(item));
  const advanced = group.items.filter(isAdvancedPreference);
  const row = (item: PreferenceItemPayload) => (
    <PreferenceRow
      key={item.key}
      item={item}
      writeError={writeErrors[item.key] ?? item.writeError}
      onSet={(value, allDevices) => onSet(item, value, allDevices)}
      onReset={() => onReset(item)}
    />
  );
  return (
    <div className="astrid-settings-tab">
      <section className="astrid-settings-card astrid-settings-card--list" aria-label={groupLabel}>
        <div className="astrid-pref-list astrid-pref-list--plain">
          {basic.map(row)}
          {advanced.length > 0 && (
            <SettingsDisclosure
              name={group.id}
              reveal={
                reveal || advanced.some((item) => !!(writeErrors[item.key] ?? item.writeError))
              }
            >
              {advanced.map(row)}
            </SettingsDisclosure>
          )}
        </div>
      </section>
    </div>
  );
}

function PreferenceRow({
  item,
  writeError,
  onSet,
  onReset,
}: {
  item: PreferenceItemPayload;
  writeError?: string;
  onSet: (value: boolean | string | number, allDevices?: boolean) => void;
  onReset: () => void;
}) {
  const busy = item.isWriting;
  const title = preferenceTitle(item);
  const detail = preferenceDetail(item);
  // The app-language setting names a stored tag this build does not ship:
  // the interface follows the device language instead (Silo's rule), and the
  // settings row says so rather than silently showing a different language.
  const unshippedLanguage =
    item.key === "ui.app_language" &&
    typeof item.value === "string" &&
    item.value &&
    !isShippedLocale(item.value)
      ? item.value
      : undefined;
  const enumOptions = [
    ...(item.key === "ui.card_quick_actions" ? [{ value: "", label: t("Server default") }] : []),
    ...item.options.map((option) => ({
      value: option.value,
      label: preferenceOptionLabel(item, option, option.label),
    })),
  ];
  const enumNumberOptions = item.options.map((option) => ({
    value: option.value,
    label: preferenceOptionLabel(item, option, option.label),
  }));
  const languageOptions = [
    { value: "", label: preferenceUnsetLabel(item, t("Default")) },
    ...item.options.map((option) => {
      // Silo's `app_languages` option set lists every language its clients
      // ship; for the interface language Astrid only offers the ones it
      // supports (media-language pickers keep the full set).
      const unsupportedAppLanguage =
        item.key === "ui.app_language" && !isShippedLocale(option.value);
      return {
        value: option.value,
        label: preferenceOptionLabel(item, option, option.label || languageName(option.value)),
        disabled: unsupportedAppLanguage,
      };
    }),
  ];
  return (
    <SettingsRow
      data-writing={busy || undefined}
      data-key={item.key}
      label={title}
      details={
        <>
          {detail ? <span className="astrid-pref-row__detail">{detail}</span> : null}
          {item.key === "ui.title_art" ? (
            <Checkbox
              className="astrid-pref-row__detail"
              checked={item.source === "profile"}
              disabled={busy}
              label={t("Apply to all devices")}
              onChange={(next) => onSet(item.value === true, next)}
            />
          ) : null}
          {item.key === "ui.theme_music_enabled" ? (
            <span className="astrid-pref-row__detail">
              {t(
                "Place your own theme.mp3 file inside a TV show or movie folder. Astrid cannot fetch any theme music on demand.",
              )}
            </span>
          ) : null}
          {unshippedLanguage ? (
            <span className="astrid-pref-row__detail" data-tone="warning">
              {t(
                "Sorry. Astrid doesn’t support {language} yet, so we've fallen back to English for now.",
                { language: languageName(unshippedLanguage) },
              )}
            </span>
          ) : null}
          {item.unit && item.kind !== "enum" && item.kind !== "enum_number" ? (
            <span className="astrid-pref-row__detail">{item.unit}</span>
          ) : null}
          {writeError ? (
            <span className="astrid-pref-row__error" role="alert">
              <Icon name="warningCircle" size={13} />
              {writeError}
            </span>
          ) : null}
        </>
      }
    >
      {item.kind === "boolean" ? (
        <Switch
          checked={item.value === true}
          disabled={busy}
          label={title}
          onChange={(next) => onSet(next)}
        />
      ) : item.kind === "nullable_boolean" ? (
        <Select
          className="astrid-pref-select--control"
          aria-label={title}
          disabled={busy}
          value={item.value === true ? "on" : item.value === false ? "off" : "unset"}
          onChange={(event) => {
            // "Unset" clears the stored value so the server-wide default
            // applies again; on/off store an explicit choice.
            if (event.target.value === "unset") onReset();
            else onSet(event.target.value === "on");
          }}
        >
          <option value="unset">{t("Server default")}</option>
          <option value="on">{t("On")}</option>
          <option value="off">{t("Off")}</option>
        </Select>
      ) : item.kind === "segmented" ? (
        <SegmentedControl
          ariaLabel={title}
          value={typeof item.value === "string" ? item.value : ""}
          options={enumOptions.map((option) => ({ ...option, disabled: busy }))}
          onChange={(next) => onSet(next)}
        />
      ) : item.kind === "enum" ? (
        enumOptions.length > SEARCHABLE_SELECT_THRESHOLD ? (
          <SearchableSelect
            className="astrid-pref-select--control"
            aria-label={title}
            disabled={busy}
            value={typeof item.value === "string" ? item.value : ""}
            options={enumOptions}
            onChange={(value) => (value === "" ? onReset() : onSet(value))}
          />
        ) : (
          <Select
            className="astrid-pref-select--control"
            aria-label={title}
            disabled={busy}
            value={typeof item.value === "string" ? item.value : ""}
            onChange={(event) =>
              event.target.value === "" ? onReset() : onSet(event.target.value)
            }
          >
            {item.key === "ui.card_quick_actions" ? (
              <option value="">{t("Server default")}</option>
            ) : null}
            {item.options.map((option) => (
              <option key={option.value} value={option.value}>
                {preferenceOptionLabel(item, option, option.label)}
              </option>
            ))}
          </Select>
        )
      ) : item.kind === "enum_number" ? (
        enumNumberOptions.length > SEARCHABLE_SELECT_THRESHOLD ? (
          <SearchableSelect
            className="astrid-pref-select--control"
            aria-label={item.title}
            disabled={busy}
            value={typeof item.value === "number" ? String(item.value) : ""}
            options={enumNumberOptions}
            onChange={(value) => onSet(Number(value))}
          />
        ) : (
          <Select
            className="astrid-pref-select--control"
            aria-label={item.title}
            disabled={busy}
            value={typeof item.value === "number" ? String(item.value) : ""}
            onChange={(event) => onSet(Number(event.target.value))}
          >
            {item.options.map((option) => (
              <option key={option.value} value={option.value}>
                {preferenceOptionLabel(item, option, option.label)}
              </option>
            ))}
          </Select>
        )
      ) : item.kind === "language" ? (
        <SearchableSelect
          className="astrid-pref-select--control"
          aria-label={title}
          disabled={busy}
          value={typeof item.value === "string" ? item.value : ""}
          options={languageOptions}
          searchLabel={t("Search languages")}
          onChange={(value) => {
            // The empty choice clears the stored value so the unset
            // behaviour (original language, none, device, …) applies again.
            if (value === "") onReset();
            else onSet(value);
          }}
        />
      ) : item.kind === "number" ? (
        <NumberControl item={item} disabled={busy} onSet={onSet} />
      ) : (
        <IntegerControl item={item} disabled={busy} onSet={onSet} />
      )}
    </SettingsRow>
  );
}

/** A bounded integer field for numeric settings: commits on blur/Enter. */
function IntegerControl({
  item,
  disabled,
  onSet,
}: {
  item: PreferenceItemPayload;
  disabled: boolean;
  onSet: (value: number) => void;
}) {
  const current =
    typeof item.value === "number"
      ? item.value
      : typeof item.value === "string"
        ? Number(item.value)
        : NaN;
  const [text, setText] = useState(Number.isFinite(current) ? String(current) : "");
  useEffect(() => {
    if (Number.isFinite(current)) setText(String(current));
  }, [current]);
  const commit = () => {
    let parsed = Number.parseInt(text, 10);
    if (!Number.isFinite(parsed) || parsed === current) {
      if (Number.isFinite(current)) setText(String(current));
      return;
    }
    if (item.minimum !== undefined) parsed = Math.max(parsed, Math.ceil(item.minimum));
    if (item.maximum !== undefined) parsed = Math.min(parsed, Math.floor(item.maximum));
    if (parsed !== current) onSet(parsed);
  };
  const fallback = typeof item.defaultValue === "number" ? item.defaultValue : undefined;
  return (
    <input
      className="astrid-input astrid-settings__integer"
      type="number"
      aria-label={item.title}
      disabled={disabled}
      value={text}
      min={item.minimum}
      max={item.maximum}
      placeholder={fallback !== undefined ? String(fallback) : undefined}
      onChange={(event) => setText(event.target.value)}
      onBlur={commit}
      onKeyDown={(event) => {
        if (event.key === "Enter") event.currentTarget.blur();
      }}
    />
  );
}

/** A bounded decimal field (e.g. playback speed): commits on blur/Enter,
 * snapped to the declared step. */
function NumberControl({
  item,
  disabled,
  onSet,
}: {
  item: PreferenceItemPayload;
  disabled: boolean;
  onSet: (value: number) => void;
}) {
  const current =
    typeof item.value === "number"
      ? item.value
      : typeof item.value === "string"
        ? Number(item.value)
        : NaN;
  const [text, setText] = useState(Number.isFinite(current) ? String(current) : "");
  useEffect(() => {
    if (Number.isFinite(current)) setText(String(current));
  }, [current]);
  const step = item.step && item.step > 0 ? item.step : 0.05;
  const commit = () => {
    let parsed = Number.parseFloat(text);
    if (!Number.isFinite(parsed) || parsed === current) {
      if (Number.isFinite(current)) setText(String(current));
      return;
    }
    if (item.minimum !== undefined) parsed = Math.max(parsed, item.minimum);
    if (item.maximum !== undefined) parsed = Math.min(parsed, item.maximum);
    parsed = Math.round(parsed / step) * step;
    parsed = Number(parsed.toFixed(4));
    if (parsed !== current) onSet(parsed);
    setText(String(parsed));
  };
  return (
    <input
      className="astrid-input astrid-settings__integer"
      type="number"
      aria-label={item.title}
      disabled={disabled}
      value={text}
      min={item.minimum}
      max={item.maximum}
      step={step}
      onChange={(event) => setText(event.target.value)}
      onBlur={commit}
      onKeyDown={(event) => {
        if (event.key === "Enter") event.currentTarget.blur();
      }}
    />
  );
}

/** Says when the server cannot serve theme music to this profile (its
 * capability is disabled, not configured, unsupported, or denied), so the
 * two Theme music switches above do not look like they do nothing. A server
 * that predates the capability read sends none, and theme music stays off. */
function ThemeMusicServerNote({ state }: { state: PreferencesState }) {
  const capability = state.themeSongsCapability;
  if (!capability) return null;
  if (capability.state === "available" && capability.allowed) return null;
  return (
    <section
      className="astrid-settings-card astrid-settings-card--list"
      aria-label={t("Theme music unavailable")}
    >
      <header className="astrid-settings-card__head">
        <h3>{t("Theme music unavailable")}</h3>
      </header>
      <p className="astrid-settings-card__hint">
        {t(
          "This server cannot serve theme music to this profile right now. The switches above are saved to the server and will apply when theme music becomes available.",
        )}
      </p>
    </section>
  );
}

function PlayerVolumeRow() {
  const bridge = useBridge();
  const [percent, setPercent] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const pending = useRef(0);
  const confirmed = useRef<number | null>(null);
  const label = t("Volume");

  useBridgeEvent<PlaybackStateSnapshot>(Events.playbackState, (state) => {
    if (state.mode !== "hidden" && !pending.current) {
      confirmed.current = state.isMuted ? 0 : Math.round(state.volume * 100);
      setPercent(confirmed.current);
    }
  });

  useEffect(() => {
    let cancelled = false;
    bridge
      .send<number>(Commands.playbackGetVolume, {})
      .then((level) => {
        if (cancelled || confirmed.current !== null) return;
        confirmed.current = Math.round(level * 100);
        setPercent(confirmed.current);
      })
      .catch((err) => {
        if (!cancelled) setError(err?.message ?? t("Could not sync from server"));
      });
    return () => {
      cancelled = true;
    };
  }, [bridge]);

  function change(value: number) {
    pending.current++;
    setPercent(value);
    setError(null);
    bridge
      .send(Commands.playbackSetVolume, { volume: value / 100 })
      .then(() => {
        confirmed.current = value;
      })
      .catch((err) => {
        if (pending.current === 1) {
          setPercent(confirmed.current);
          setError(err?.message ?? t("Could not sync from server"));
        }
      })
      .finally(() => {
        pending.current--;
      });
  }

  return (
    <SettingsRow
      label={label}
      details={
        error && (
          <span className="astrid-pref-row__error" role="alert">
            {error}
          </span>
        )
      }
    >
      <Slider
        className="astrid-settings-slider"
        aria-label={label}
        min={0}
        max={100}
        disabled={percent === null}
        value={percent ?? 0}
        aria-valuetext={percent === null ? undefined : `${percent}%`}
        onChange={(event) => change(event.target.valueAsNumber)}
      />
      <span className="astrid-settings-slider__value">
        {percent === null ? "—" : `${percent}%`}
      </span>
    </SettingsRow>
  );
}

function AudioClientSettings({ matches }: { matches?: { downmix: boolean; sources: boolean } }) {
  const bridge = useBridge();
  const [downmix, setDownmix] = useState<EnabledPreferencePayload | null>(null);
  const [sourceFilter, setSourceFilter] = useState<EnabledPreferencePayload | null>(null);
  const [error, setError] = useState<string | null>(null);

  const valid = (value: unknown): value is EnabledPreferencePayload =>
    typeof value === "object" &&
    value !== null &&
    typeof (value as { enabled?: unknown }).enabled === "boolean";

  useEffect(() => {
    let cancelled = false;
    Promise.all([
      bridge.send<unknown>(Commands.playbackGetDownmix, {}),
      bridge.send<unknown>(Commands.playbackGetAudioSourceFilter, {}),
    ])
      .then(([downmixResult, filterResult]) => {
        if (cancelled) return;
        if (valid(downmixResult)) setDownmix(downmixResult);
        if (valid(filterResult)) setSourceFilter(filterResult);
      })
      .catch((err) => {
        if (!cancelled) setError(err?.message ?? t("Could not sync from server"));
      });
    return () => {
      cancelled = true;
    };
    // The bridge is stable for the sheet's life; the commands are the only
    // dependencies that matter here.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bridge]);

  const writeDownmix = (enabled: boolean) => {
    setDownmix({ enabled });
    setError(null);
    bridge
      .send<unknown>(Commands.playbackSetDownmix, { enabled })
      .then((kept) => {
        if (valid(kept)) setDownmix(kept);
      })
      .catch((err) => {
        setError(err?.message ?? t("Could not sync from server"));
      });
  };

  const writeSourceFilter = (enabled: boolean) => {
    setSourceFilter({ enabled });
    setError(null);
    bridge
      .send<unknown>(Commands.playbackSetAudioSourceFilter, { enabled })
      .then((kept) => {
        if (valid(kept)) setSourceFilter(kept);
      })
      .catch((err) => {
        setError(err?.message ?? t("Could not sync from server"));
      });
  };

  return (
    <section
      className="astrid-settings-card astrid-settings-card--list"
      aria-label={t("Audio options")}
    >
      <header className="astrid-settings-card__head">
        <h3>{t("Audio options")}</h3>
        <p className="astrid-settings-card__hint">
          {t("These settings apply only to this Mac and are not synced with your server.")}
        </p>
      </header>
      <div className="astrid-pref-list astrid-pref-list--plain">
        {(!matches || matches.downmix || matches.sources) && (
          <SettingsDisclosure name="audio-output" reveal={!!matches}>
            {(!matches || matches.downmix) && (
              <ClientSwitchRow
                label={t("Downmix to stereo")}
                detail={t(
                  "Play multichannel audio as stereo on this Mac. Please be aware this only applies to new playback sessions.",
                )}
                checked={downmix?.enabled ?? false}
                disabled={!downmix}
                onChange={writeDownmix}
              />
            )}
            {(!matches || matches.sources) && (
              <ClientSwitchRow
                label={t("Audio source filter")}
                detail={t(
                  "Hide commentary and audio-description tracks from Astrid's players audio menu.",
                )}
                checked={sourceFilter?.enabled ?? false}
                disabled={!sourceFilter}
                onChange={writeSourceFilter}
              />
            )}
          </SettingsDisclosure>
        )}
      </div>
      {error ? (
        <span className="astrid-pref-row__error" role="alert">
          <Icon name="warningCircle" size={13} />
          {error}
        </span>
      ) : null}
    </section>
  );
}

function channelLogosDetail() {
  return t(
    "Use logos on Live TV cards and in programme details on this Mac. Channels without a logo keep their name.",
  );
}

function ChannelLogosCard() {
  const [logoLabels, setLogoLabels] = useLogoLabels();
  return (
    <div className="astrid-settings-card astrid-settings-card--list">
      <div className="astrid-pref-list astrid-pref-list--plain">
        <ClientSwitchRow
          label={t("Show logos instead of channel names")}
          detail={channelLogosDetail()}
          checked={logoLabels}
          disabled={false}
          onChange={setLogoLabels}
        />
      </div>
    </div>
  );
}

function dockProgressDetail() {
  return t("Show a playback or download progress bar on Astrid’s Dock icon on this Mac.");
}

function automaticUpdatesDetail() {
  return t(
    "Check for new stable Astrid releases when the app opens on this Mac. You choose whether to download and install an update.",
  );
}

function UpdatesCard() {
  const bridge = useBridge();
  const automaticChecks = useCommandState<EnabledPreferencePayload>(
    Commands.updatesGetAutomaticChecks,
    {},
  );
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);

  async function update(enabled: boolean) {
    setSaving(true);
    setFailed(false);
    try {
      automaticChecks.replace(
        await bridge.send<EnabledPreferencePayload>(Commands.updatesSetAutomaticChecks, {
          enabled,
        }),
      );
    } catch {
      setFailed(true);
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="astrid-settings-card astrid-settings-card--list">
      <div className="astrid-pref-list astrid-pref-list--plain">
        <ClientSwitchRow
          label={t("Automatically check for updates on launch")}
          detail={automaticUpdatesDetail()}
          checked={automaticChecks.data?.enabled ?? true}
          disabled={saving || !automaticChecks.data}
          writing={saving}
          onChange={(enabled) => void update(enabled)}
        />
      </div>
      {(failed || automaticChecks.error) && (
        <span className="astrid-pref-row__error" role="alert">
          {t("Couldn’t update automatic update checks.")}
        </span>
      )}
    </div>
  );
}

function DockProgressCard() {
  const bridge = useBridge();
  const progress = useCommandState<EnabledPreferencePayload>(Commands.playbackGetDockProgress, {});
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);

  async function update(enabled: boolean) {
    setSaving(true);
    setFailed(false);
    try {
      progress.replace(
        await bridge.send<EnabledPreferencePayload>(Commands.playbackSetDockProgress, { enabled }),
      );
    } catch {
      setFailed(true);
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="astrid-settings-card astrid-settings-card--list">
      <div className="astrid-pref-list astrid-pref-list--plain">
        <ClientSwitchRow
          label={t("Show progress in the Dock")}
          detail={dockProgressDetail()}
          checked={progress.data?.enabled ?? true}
          disabled={saving || !progress.data}
          writing={saving}
          onChange={(enabled) => void update(enabled)}
        />
      </div>
      {(failed || progress.error) && (
        <span className="astrid-pref-row__error" role="alert">
          {t("Couldn’t update Dock progress.")}
        </span>
      )}
    </div>
  );
}

function remoteDetail() {
  return t(
    "Let the Silo app on your phone control playback on this Mac. Nearby devices can see your server address during playback. Approve each connection on your Mac.",
  );
}

function PhoneRemoteCard() {
  const bridge = useBridge();
  const remote = useCommandState<PhoneRemoteSettings>(Commands.playbackGetPhoneRemote, {});
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  useBridgeEvent<PhoneRemoteSettings>(Events.phoneRemoteChanged, remote.replace);

  async function update(enabled?: boolean) {
    setSaving(true);
    setFailed(false);
    try {
      const state =
        enabled === undefined
          ? await bridge.send<PhoneRemoteSettings>(Commands.playbackDisconnectPhoneRemote, {})
          : await bridge.send<PhoneRemoteSettings>(Commands.playbackSetPhoneRemote, { enabled });
      remote.replace(state);
    } catch {
      setFailed(true);
    } finally {
      setSaving(false);
    }
  }

  return (
    <section
      className="astrid-settings-card astrid-settings-card--list"
      aria-label={t("Silo Remote")}
    >
      <div className="astrid-pref-list astrid-pref-list--plain">
        <ClientSwitchRow
          label={t("Silo Remote")}
          detail={remoteDetail()}
          checked={remote.data?.enabled ?? false}
          disabled={saving || !remote.data}
          writing={saving}
          onChange={(enabled) => void update(enabled)}
        />
        {remote.data?.connected && (
          <SettingsRow label={t("Phone connected")}>
            <Button type="button" disabled={saving} onClick={() => void update()}>
              {t("Disconnect phone")}
            </Button>
          </SettingsRow>
        )}
      </div>
      {(failed || remote.error) && (
        <span className="astrid-pref-row__error" role="alert">
          {t("Couldn’t update Silo Remote.")}
        </span>
      )}
    </section>
  );
}

/** A Mac-local switch row: a label and detail on the left, a toggle on the right. */
function ClientSwitchRow({
  label,
  detail,
  checked,
  disabled,
  writing = false,
  onChange,
}: {
  label: string;
  detail: string;
  checked: boolean;
  disabled: boolean;
  writing?: boolean;
  onChange: (enabled: boolean) => void;
}) {
  return (
    <SettingsRow
      label={label}
      details={<span className="astrid-pref-row__detail">{detail}</span>}
      data-writing={writing || undefined}
    >
      <Switch checked={checked} disabled={disabled} label={label} onChange={onChange} />
    </SettingsRow>
  );
}

function SettingsContentSkeleton() {
  return (
    <div
      className="astrid-settings-tab"
      role="status"
      aria-busy="true"
      aria-label={t("Loading preferences")}
    >
      {[0, 1].map((card) => (
        <div key={card} className="astrid-settings-card">
          <div className="astrid-settings-card__head">
            <Skeleton width={card === 0 ? 130 : 150} height={16} radius={4} />
          </div>
          <div className="astrid-pref-list astrid-pref-list--plain">
            {[0, 1, 2].map((row) => (
              <div key={row} className="astrid-pref-row">
                <div className="astrid-pref-row__text">
                  <Skeleton
                    width={row === 0 ? 170 : row === 1 ? 140 : 200}
                    height={14}
                    radius={4}
                  />
                  <Skeleton
                    width={row === 0 ? "70%" : row === 1 ? "60%" : "80%"}
                    height={12}
                    radius={4}
                  />
                </div>
                <Skeleton width={44} height={24} radius={12} />
              </div>
            ))}
          </div>
        </div>
      ))}
    </div>
  );
}

export { languageName };
