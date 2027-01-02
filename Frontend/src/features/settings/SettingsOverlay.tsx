// The Settings experience: a large centred modal window over the application
// (a dark, blurred backdrop dims what is underneath), with a dark sidebar of
// grouped sections — including a settings search — and an independently
// scrolling dark content pane.
//
// Settings are saved as soon as they change (no save button);
// a refused write reverts the control and says why.
import { errorMessage } from "../../bridge/client";
import { Notice } from "../../components/common/Notice";
import { Button } from "../../components/common/Button";
import { SheetHeader } from "../../components/common/SheetHeader";
import { commandFailure, stateFailure } from "../../components/forms/inputFailure";
import { Slider } from "../../components/forms/Slider";
import { useStoredChoice } from "../../hooks/useStoredChoice";
import { BadgePreview, displaySummary, ShortcutReference } from "./AccessibilitySettings";
import { SettingsSidebar } from "./SettingsSidebar";
import { legacySections, preferenceScope, settingsSections } from "./settingsSections";
import { localSettings, searchSettings, type SettingsResult } from "./settingsIndex";
export { searchSettings } from "./settingsIndex";
export { groupedSections, settingsSections, type SettingsSection } from "./settingsSections";
import { Tooltip } from "../../components/common/Tooltip";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { useConnectionCheck } from "../../hooks/useConnectionCheck";
import { useServerUnavailable } from "../../hooks/useServerUnavailable";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { Commands, Events, type PlaybackStateSnapshot } from "../../bridge/types";
import type {
  PlayerTiming,
  EnabledPreferencePayload,
  PhoneRemoteSettings,
  PreferenceGroupPayload,
  PreferenceItemPayload,
  PreferencesState,
  SettingsServerPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useCommandState } from "../../hooks/useCommandState";
import { LibraryPlaybackSettings } from "./LibraryPlaybackSettings";
import { Icon } from "../../components/common/Icon";
import { SubtitleAppearanceSettings } from "./SubtitleAppearanceSettings";
import { Skeleton } from "../../components/common/Skeleton";
import { Select } from "../../components/forms/Input";
import {
  SEARCHABLE_SELECT_THRESHOLD,
  SearchableSelect,
} from "../../components/forms/SearchableSelect";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useDialogTransition } from "../../hooks/useDialogTransition";
import { useFocusTrap } from "../../hooks/useFocusTrap";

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
import { ConnectionBanner, ConnectionCheckBanner } from "../connection";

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
import { DownloadOptionsCard } from "./DownloadOptionsCard";
import {
  ClientSwitchRow,
  SavingStatus,
  SettingsFact,
  SettingsLabel,
  SettingsRow,
} from "./SettingsRow";
import type { SettingsSection } from "./settingsSections";

/** Settings rendered as a full-screen sheet over the window. Escape, the
 * Close button or a click outside the dialog closes it (unless a write is in
 * flight); the browsing screen underneath is preserved. */
export function SettingsOverlay({
  onClose,
  serverUnavailable,
  initialSection,
}: {
  onClose: () => void;
  serverUnavailable?: boolean;
  /** Opens here instead of the section that was open last. */
  initialSection?: SettingsSection;
}) {
  const { requestClose: leave, transition } = useDialogTransition();
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);
  // Writes in flight (set/reset/profile/profile photo); while any is pending a
  // click-away or Escape is ignored so a change is not abandoned mid-save.
  const pendingWrites = useRef(0);

  const requestClose = useCallback(() => {
    if (pendingWrites.current === 0) leave(onClose);
  }, [leave, onClose]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (
        event.target instanceof HTMLSelectElement &&
        event.target.getAttribute("aria-expanded") === "true"
      )
        return;
      if (event.isComposing) return;
      if (event.key !== "Escape" && !(event.metaKey && event.key.toLowerCase() === "f")) return;
      // A dialog raised on top of Settings (the profile photo cropper, a confirmation)
      // owns Escape: it closes that dialog, not the whole sheet.
      if (document.querySelector(".astrid-dialog-backdrop")) return;
      const search = dialogRef.current?.querySelector<HTMLInputElement>(
        ".astrid-settings__search-input",
      );
      if (event.key !== "Escape") {
        event.preventDefault();
        event.stopPropagation();
        search?.focus();
        search?.select();
        return;
      }
      if (search?.value && event.target === search) return;
      // A field being edited in place closes itself first.
      if (event.target instanceof Element && event.target.closest("[data-owns-escape]")) return;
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
      {...transition}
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
        initialSection={initialSection}
      />
    </div>
  );
  if (typeof document === "undefined" || !document.body) return sheet;
  return createPortal(sheet, document.body);
}

// Store only presentation identifiers, never account or profile information.
const macSectionChoices: [string, ...string[]] = [
  "appearance",
  ...Object.keys(legacySections),
  ...settingsSections()
    .filter((section) => section.scopes.includes("mac") && section.id !== "appearance")
    .map((section) => section.id),
];
const sectionChoices: [string, ...string[]] = [
  "profile",
  "server",
  ...Object.keys(legacySections),
  ...settingsSections()
    .filter((section) => section.id !== "profile")
    .map((section) => section.id),
];

/** The inner two-panel surface: sidebar + scrolling content. Exported so the
 * sidebar/list structure can be rendered on its own in tests. */
export function SettingsPanel({
  onClose,
  trackWrite,
  serverUnavailable,
  initialSection,
}: {
  onClose: () => void;
  serverUnavailable?: boolean;
  initialSection?: SettingsSection;
  /** Counts a write as pending while it runs (absent when rendered alone). */
  trackWrite?: <T>(run: () => Promise<T>) => Promise<T>;
}) {
  const bridge = useBridge();
  const track = trackWrite ?? (<T,>(run: () => Promise<T>) => run());
  const cached = useCommandState<PreferencesState>(Commands.preferencesState, { cachedOnly: true });
  const preferences = useCommandState<PreferencesState>(Commands.preferencesState, {});
  const accountSecurity = useAccountSecurityState();
  const [section, setSection] = useStoredChoice(
    "astrid.settings.section",
    serverUnavailable ? macSectionChoices : sectionChoices,
    initialSection,
  );
  const [searchSelection, setSearchSelection] = useState<string>();
  const [query, setQuery] = useState("");
  const [synced, setSynced] = useState<PreferencesState | null>(null);
  const [writeErrors, setWriteErrors] = useState<Record<string, string>>({});
  // A profile or profile photo write is in flight: its controls disable until the
  // server answers, so a click never looks dead while the request runs.
  const [pendingProfile, setPendingProfile] = useState(false);

  // A local write can finish before the initial server read. Its partial snapshot
  // must not hide the full response when that arrives.
  const partial = synced?.loading === "idle" || synced?.loading === "loading";
  // Switches moved again while their last change was still saving. They show
  // where the viewer left them, whatever snapshots arrive in between.
  const latestSwitch = useRef(new Map<string, boolean>());
  const [switches, setSwitches] = useState<Record<string, boolean>>({});
  const state = Object.entries(switches).reduce<PreferencesState | undefined>(
    (current, [key, value]) => applyValueToState(current ?? null, key, value) ?? undefined,
    (partial ? (preferences.data ?? synced) : (synced ?? preferences.data)) ?? cached.data,
  );
  const offline = useServerUnavailable(serverUnavailable);
  useBridgeEvent<PreferencesState>(Events.preferencesChanged, setSynced);
  useBridgeEvent(Events.connectionRestored, () => {
    accountSecurity.reload();
    if (!state?.syncError && state?.loading !== "failed") return;
    bridge.send<PreferencesState>(Commands.preferencesSync, {}).then(setSynced, () => {});
  });

  // Keep pending resets visible too, even when another write refreshes the snapshot.
  const [pendingKeys, setPendingKeys] = useState<Set<string>>(() => new Set());
  const writePreference = async (
    item: PreferenceItemPayload,
    value?: boolean | string | number | null,
    allDevices?: boolean,
  ) => {
    const key = item.key;
    if (pendingKeys.has(key)) {
      // Native takes one write per setting at a time. A switch stays live
      // meanwhile, and its latest position is sent once this write is done.
      if (item.kind === "boolean" && typeof value === "boolean") {
        latestSwitch.current.set(key, value);
        setSwitches((current) => ({ ...current, [key]: value }));
      }
      return;
    }
    setPendingKeys((current) => new Set(current).add(key));
    setWriteErrors((current) => {
      const next = { ...current };
      delete next[key];
      return next;
    });
    if (value !== undefined) setSynced(applyValueToState(state ?? null, key, value));
    let sending = value;
    let saved = item;
    for (;;) {
      const sent = sending;
      try {
        const next = await track(() =>
          sent === undefined
            ? bridge.send<PreferencesState>(Commands.preferencesReset, { key })
            : bridge.send<PreferencesState>(Commands.preferencesSet, {
                key,
                value: sent,
                ...(allDevices === undefined ? {} : { allDevices }),
              }),
        );
        setSynced(next);
        saved = next.groups.flatMap((group) => group.items).find((entry) => entry.key === key) ?? {
          ...saved,
          value: sent ?? null,
        };
      } catch (error) {
        const before = saved;
        // A newer choice is about to replace the one that failed.
        if (!latestSwitch.current.has(key)) {
          setWriteErrors((current) => ({
            ...current,
            [key]: errorMessage(error, t("Could not save this setting. Try again.")),
          }));
        }
        if (sent !== undefined && state) {
          setSynced(
            (current) =>
              current && {
                ...current,
                groups: current.groups.map((group) => ({
                  ...group,
                  items: group.items.map((entry) => (entry.key === key ? before : entry)),
                })),
              },
          );
        }
      }
      const wanted = latestSwitch.current.get(key);
      // A choice made before the last attempt has had its turn, even if it failed.
      latestSwitch.current.delete(key);
      if (wanted === undefined || wanted === saved.value) break;
      sending = wanted;
    }
    setSwitches(({ [key]: _, ...rest }) => rest);
    setPendingKeys((current) => {
      const next = new Set(current);
      next.delete(key);
      return next;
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
          profileErrorFields: commandFailure(error, "").fields,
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
          profileError: t("That photo could not be prepared. Try another one."),
          profileErrorFields: [],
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

  const [jump, setJump] = useState<Pick<SettingsResult, "id" | "target">>();
  const results = useMemo(
    () => searchSettings(state, query, accountSecurity.state ?? null),
    [state, query, accountSecurity.state],
  );
  const selection = query.trim() ? searchSelection : (legacySections[section] ?? section);
  const active = results.find((result) => result.resultID === selection) ?? results[0];
  const items = active?.preferences?.items ?? [];
  const display =
    active?.id === "playback" && state
      ? displaySummary(state.groups.flatMap((group) => group.items))
      : "";
  const localItems = items.filter((item) => item.writeScope === "client_local");
  const savedItems = items.filter(
    (item) => item.writeScope !== "client_local" && preferenceScope(item) === "mac",
  );
  const profileItems = items.filter((item) => preferenceScope(item) === "profile");
  const group =
    active && profileItems.length
      ? { id: active.id, title: t("Silo Profile"), items: profileItems }
      : undefined;
  const showMac = active?.scope === "mac" || (!active?.scope && active?.scopes.includes("mac"));
  const mixed = showMac && active?.scopes.includes("profile");
  const target = jump?.id === active?.id && !query.trim() ? jump?.target : undefined;
  const local = active?.local;
  const content = useRef<HTMLDivElement>(null);
  const searchInput = useRef<HTMLInputElement>(null);
  useLayoutEffect(() => {
    if (content.current) content.current.scrollTop = 0;
  }, [active?.resultID, query]);
  useLayoutEffect(() => {
    const root = content.current;
    if (!root || !target) return;
    // Account and subtitle controls can mount after their bridge response.
    const locate = () => {
      const row = Array.from(root.querySelectorAll<HTMLElement>("[data-key], [data-setting]")).find(
        (el) => el.dataset.key === target || el.dataset.setting === target,
      );
      if (!row) return false;
      const control = row.matches("button:enabled")
        ? row
        : (row.querySelector<HTMLElement>(
            ".astrid-pref-row__control :is(input,button,select):enabled",
          ) ?? row.querySelector<HTMLElement>("input:enabled,button:enabled,select:enabled"));
      if (!control) row.tabIndex = -1;
      (control ?? row).focus({ preventScroll: true });
      row.scrollIntoView?.({ block: "center" });
      row.classList.add("astrid-settings__located");
      observer.disconnect();
      return true;
    };
    const observer = new MutationObserver(locate);
    if (!locate()) observer.observe(root, { childList: true, subtree: true });
    // Never move focus back to a delayed result after the user has moved on.
    const cancel = () => observer.disconnect();
    root.ownerDocument.addEventListener("focusin", cancel);
    return () => {
      root.ownerDocument.removeEventListener("focusin", cancel);
      observer.disconnect();
      root.querySelector(".astrid-settings__located")?.classList.remove("astrid-settings__located");
    };
  }, [target, jump]);
  const goToSetting = (id: SettingsSection, target?: string) => {
    setSection(id);
    setJump(target ? { id, target } : undefined);
    if (query.trim() || target) {
      setQuery("");
      setSearchSelection(undefined);
      content.current?.focus();
    }
  };
  const clearSearch = () => {
    setSearchSelection(undefined);
    setQuery("");
    searchInput.current?.focus();
  };

  const categoryFor = (group?: PreferenceGroupPayload, extra?: React.ReactNode) => (
    <CategorySettings
      extra={extra}
      reveal={!!local || !!target}
      group={group}
      subtitleItems={
        active?.id === "subtitles"
          ? state?.groups.find((candidate) => candidate.id === "subtitles")?.items
          : undefined
      }
      writeErrors={writeErrors}
      pendingKeys={pendingKeys}
      onSet={writePreference}
      onReset={writePreference}
    />
  );
  const category = categoryFor(group);
  const failed = state?.loading !== "loaded" && preferences.error;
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
      <button
        type="button"
        className="astrid-settings__close"
        aria-label={t("Close")}
        onClick={onClose}
      >
        <Icon name="close" size={15} />
      </button>
      <SettingsSidebar
        state={state}
        sections={results}
        activeID={active?.resultID ?? section}
        onPreview={setSearchSelection}
        onSelect={(result) => goToSetting(result.id, query.trim() ? result.target : undefined)}
        query={query}
        inputRef={searchInput}
        onQueryChange={(value) => {
          setJump(undefined);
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
            <SheetHeader
              heading="h2"
              title={t(active.label)}
              description={active.description && t(active.description)}
            />
          )}

          {offline && mixed && !local && (
            <ConnectionCheckBanner
              command={Commands.connectionCheck}
              description={t("You can still change settings stored on this Mac.")}
            />
          )}

          {active &&
            showMac &&
            (localItems.length > 0 ||
              ["audio", "playback", "tv", "downloads", "updates"].includes(active.id)) && (
              <>
                <h3 className="astrid-settings__subheading">
                  <Icon name="mac" size={15} />
                  {t("On this Mac")}
                </h3>
                {active.id === "audio" && (
                  <>
                    {(!local || local.volume) && (
                      <div className="astrid-settings-card">
                        <PlayerVolumeRow />
                      </div>
                    )}
                    {(!local || local.downmix || local.sources) && (
                      <AudioClientSettings matches={local} />
                    )}
                  </>
                )}
                {(localItems.length > 0 || active.id === "tv") &&
                  categoryFor(
                    { id: active.id + "-mac", title: t("On this Mac"), items: localItems },
                    active.id === "tv" && (!local || local.channelLogos) && <ChannelLogosRow />,
                  )}
                {active.id === "playback" &&
                  (!local || local.controls || local.countdown || local.shortcuts) && (
                    <SettingsCard title={t("Accessibility")}>
                      {(!local || local.controls || local.countdown) && (
                        <TimingRows matches={local} />
                      )}
                      {(!local || local.shortcuts) && (
                        <div className="astrid-settings-links astrid-accessibility-links">
                          {!local && (
                            <>
                              <button
                                type="button"
                                className="astrid-settings-link"
                                onClick={() => goToSetting("appearance", "ui.text_scale")}
                              >
                                <span className="astrid-display-summary">
                                  {t("Text and display")}
                                  {display && <small>{display}</small>}
                                </span>
                                <Icon name="chevronRight" size={14} />
                              </button>
                              <button
                                type="button"
                                className="astrid-settings-link"
                                disabled={offline}
                                onClick={() => goToSetting("subtitles", "appearance")}
                              >
                                {t("Subtitle appearance")}
                                <Icon name="chevronRight" size={14} />
                              </button>
                            </>
                          )}
                          <ShortcutReference
                            key={active.resultID}
                            expanded={!!local?.shortcuts || target === "shortcuts"}
                          />
                        </div>
                      )}
                    </SettingsCard>
                  )}
                {active.id === "playback" && (!local || local.badges) && (
                  <SettingsCard title={localSettings.badges().label}>
                    <BadgePreview />
                  </SettingsCard>
                )}
                {active.id === "playback" && (!local || local.dockProgress) && <DockProgressCard />}
                {active.id === "playback" && (!local || local.remote) && <PhoneRemoteCard />}
              </>
            )}
          {savedItems.length > 0 && (
            <>
              <h3 className="astrid-settings__subheading">
                <Icon name="servers" size={15} />
                {offline ? t("Saved by Silo · Offline") : t("Saved by Silo")}
              </h3>
              {remote(categoryFor({ id: "display", title: t("Saved by Silo"), items: savedItems }))}
            </>
          )}

          {!active ? (
            <StateView
              icon="search"
              title={t("No settings match.")}
              detail={t("Try a shorter search, such as “volume”, “subtitles” or “Mac”.")}
              action={{ label: t("Clear search"), onClick: clearSearch }}
            />
          ) : active.id === "downloads" ? (
            <>
              <DownloadsStorageSettings />
              <DownloadOptionsCard />
            </>
          ) : active.id === "updates" ? (
            <UpdatesCard />
          ) : active.scope === "mac" || (mixed && offline && unavailable) ? null : unavailable ? (
            offline ? (
              <div>
                <ConnectionCheckBanner command={Commands.connectionCheck} />
                <p className="astrid-settings__connection-detail">
                  {t("Settings will load when Silo reconnects.")}
                </p>
              </div>
            ) : (
              <StateView
                icon="warningCircle"
                title={loadFailure?.title ?? t("Unable to load settings")}
                detail={loadFailure?.message ?? preferences.error?.message}
                retry={loadFailure?.canRetry === false ? undefined : preferences.reload}
              />
            )
          ) : !state || state.loading === "idle" || state.loading === "loading" ? (
            <SettingsContentSkeleton />
          ) : (
            <>
              {offline ? (
                active?.id === "server" || mixed ? null : (
                  <div>
                    <ConnectionBanner />
                    <p className="astrid-settings__connection-detail">
                      {t("Server settings are read-only.")}
                    </p>
                  </div>
                )
              ) : state.syncError ? (
                <Notice tone="error">{state.syncError}</Notice>
              ) : null}

              {active.group === "settings" && (group || active.id === "subtitles") && (
                <h3 className="astrid-settings__subheading">
                  <Icon name="profile" size={15} />
                  {t("Silo Profile")}
                </h3>
              )}
              {active.id === "account" ? (
                remote(<AccountSection state={state} accountSecurity={accountSecurity} />)
              ) : (active.id === "sessions" || active.id === "devices") &&
                !accountSecurity.state ? (
                accountSecurity.loading ? (
                  <SettingsContentSkeleton />
                ) : (
                  <StateView
                    icon="warningCircle"
                    title={t("Account details are unavailable.")}
                    detail={accountSecurity.error ?? undefined}
                    retry={accountSecurity.reload}
                  />
                )
              ) : active.id === "sessions" ? (
                remote(
                  <div className="astrid-settings-tab">
                    <SettingsSessionsCard
                      state={accountSecurity.state}
                      reload={accountSecurity.reload}
                    />
                    <SettingsIdentitiesCard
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
              ) : active.id === "subtitles" ? (
                remote(
                  <>
                    {(!local || group) && category}
                    {(!local || local.appearance || local.brightness) && (
                      <SubtitleAppearanceSettings reveal={!!target} track={track} matches={local} />
                    )}
                    {!local && state ? (
                      <LibraryPlaybackSettings
                        libraries={state.libraries ?? []}
                        groups={state.groups}
                      />
                    ) : null}
                  </>,
                )
              ) : (
                <>
                  {(!mixed || group) && remote(category)}
                  {active.id === "audio" && !local && <ThemeMusicServerNote state={state} />}
                </>
              )}
            </>
          )}
        </div>
      </div>
    </div>
  );
}

/** Replaces one item's value in a settings state, without a server round-trip. */
export function applyValueToState(
  state: PreferencesState | null,
  key: string,
  value: boolean | string | number | null,
): PreferencesState | null {
  if (!state) return null;
  return {
    ...state,
    groups: state.groups.map((group) => ({
      ...group,
      items: group.items.map((item) => {
        if (item.key !== key) return item;
        const isSet = value === null || value !== item.defaultValue;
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
        detail={t("Close Settings and open it again to retry.")}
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
      <SettingsCard title={t("Account")} hint={t("Your server admin manages these details.")}>
        <dl data-setting="account" className="astrid-settings-facts">
          {rows.map((row) => (
            <SettingsFact key={row.label} label={row.label}>
              {row.value}
            </SettingsFact>
          ))}
        </dl>
      </SettingsCard>
      {accountSecurity.loading && !accountSecurity.state ? <SettingsContentSkeleton /> : null}
      {accountSecurity.error ? <Notice tone="error">{accountSecurity.error}</Notice> : null}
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
  const profileFailure = useMemo(
    () => stateFailure({ errorMessage: state.profileError, errorFields: state.profileErrorFields }),
    [state],
  );
  if (!state.profile) {
    return (
      <StateView
        icon="profile"
        title={t("Profile details are currently unavailable.")}
        detail={t("Close Settings and open it again to retry.")}
      />
    );
  }
  return (
    <div className="astrid-settings-tab" data-writing={isUpdatingProfile || undefined}>
      {isUpdatingProfile && <SavingStatus />}
      <SettingsProfileCard
        profile={state.profile}
        categories={state.profilePhotoCategories}
        uploadEnabled={state.profilePhotoUploadEnabled}
        busy={isUpdatingProfile}
        error={profileFailure}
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

function ServerConnectionCheck() {
  const { status, checking, checkConnection } = useConnectionCheck(Commands.connectionCheck);
  const failure = t("Couldn’t connect to Silo. Try again.");

  return (
    <div className="astrid-server-check">
      <Button
        type="button"
        size="sm"
        className="astrid-connection-check-button"
        disabled={checking}
        busyLabel={checking ? t("Checking…") : undefined}
        onClick={checkConnection}
      >
        {t("Check connection")}
      </Button>
      <span className="astrid-connection-check-slot" role="status">
        {status !== "idle" && (
          <span className="astrid-server-check__result" data-status={status}>
            <Icon name={status === "success" ? "checkCircle" : "xCircle"} size={16} />
            <span>{status === "success" ? t("Connected to Silo.") : failure}</span>
          </span>
        )}
        <span
          className="astrid-server-check__result astrid-connection-check-slot__space"
          aria-hidden="true"
        >
          <Icon name="xCircle" size={16} />
          <span>{failure}</span>
        </span>
      </span>
    </div>
  );
}

function ServerDetails({ server }: { server?: SettingsServerPayload }) {
  const bridge = useBridge();
  const [linkFailed, setLinkFailed] = useState(false);
  if (!server || !server.baseURL) {
    return (
      <StateView
        icon="servers"
        title={t("Server details are unavailable.")}
        detail={t("Close Settings and open it again to retry.")}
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
      ? [{ label: t("Settings revision"), value: String(server.manifestRevision) }]
      : []),
    ...(server.definitionCount !== undefined
      ? [{ label: t("Settings available"), value: formatCount(server.definitionCount) }]
      : []),
    ...(server.contractDigest
      ? [{ label: t("Settings digest"), value: server.contractDigest, mono: true }]
      : []),
  ];
  const links: { label: string; url: string }[] = [
    ...(server.openAPIURL ? [{ label: t("OpenAPI document"), url: server.openAPIURL }] : []),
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
    <div data-setting="server" className="astrid-settings-tab">
      <SettingsCard title={t("Server")}>
        <ServerConnectionCheck />
        {facts(rows)}
      </SettingsCard>

      <SettingsCard title={t("Links")}>
        <div className="astrid-settings-links">
          <button
            type="button"
            className="astrid-settings-link"
            onClick={() => {
              setLinkFailed(false);
              bridge.send(Commands.openAdmin, {}).catch(() => setLinkFailed(true));
            }}
          >
            <SettingsLabel>{t("Admin panel")}</SettingsLabel>
            <Icon name="externalLink" size={13} />
          </button>
          <span className="astrid-settings-link__hint astrid-pref-row__detail">
            {t("Opens in your web browser.")}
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
                onClick={() => {
                  setLinkFailed(false);
                  bridge
                    .send(Commands.openExternal, { url: link.url })
                    .catch(() => setLinkFailed(true));
                }}
              >
                <SettingsLabel>{link.label}</SettingsLabel>
                <Icon name="externalLink" size={13} />
              </button>
            ))}
          </div>
        </SettingsDisclosure>
      )}
      {linkFailed ? (
        <Notice tone="error">{t("That page couldn't be opened in your web browser.")}</Notice>
      ) : null}
    </div>
  );
}

function CategorySettings({
  extra,
  reveal,
  group,
  subtitleItems = [],
  writeErrors,
  pendingKeys,
  onSet,
  onReset,
}: {
  extra?: React.ReactNode;
  reveal: boolean;
  group?: PreferenceGroupPayload;
  subtitleItems?: PreferenceItemPayload[];
  writeErrors: Record<string, string>;
  pendingKeys: Set<string>;
  onSet: (
    item: PreferenceItemPayload,
    value: boolean | string | number | null,
    allDevices?: boolean,
  ) => void;
  onReset: (item: PreferenceItemPayload) => void;
}) {
  const [needsSubtitleLanguage, setNeedsSubtitleLanguage] = useState(false);
  if (!group || (!group.items.length && !extra)) {
    return (
      <StateView
        icon="settings"
        title={t("No preferences to show")}
        detail={t("Your server does not offer these settings for your profile.")}
      />
    );
  }
  const basic = group.items.filter((item) => !isAdvancedPreference(item));
  const advanced = group.items.filter(isAdvancedPreference);
  const subtitleMode = subtitleItems.find((item) => item.key === "playback.subtitle_mode")?.value;
  const preferred = subtitleItems.find((item) => item.key === "playback.subtitle_language")?.value;
  const hasFallback = subtitleItems.some(
    (item) => item.key === "playback.subtitle_fallback_language",
  );
  const row = (item: PreferenceItemPayload) => (
    <PreferenceRow
      key={item.key}
      item={item}
      pending={pendingKeys.has(item.key)}
      disabled={
        hasFallback &&
        ((item.key === "playback.subtitle_language" && subtitleMode === "off") ||
          (item.key === "playback.subtitle_fallback_language" &&
            (subtitleMode === "off" || !preferred)))
      }
      writeError={writeErrors[item.key] ?? item.writeError}
      onSet={(value, allDevices) => {
        if (
          hasFallback &&
          item.key === "playback.subtitle_mode" &&
          value === "always" &&
          !preferred
        ) {
          setNeedsSubtitleLanguage(true);
          return;
        }
        if (item.key === "playback.subtitle_mode" || item.key === "playback.subtitle_language") {
          setNeedsSubtitleLanguage(false);
        }
        onSet(item, value, allDevices);
      }}
      onReset={() => {
        if (hasFallback && item.key === "playback.subtitle_language" && subtitleMode === "always") {
          setNeedsSubtitleLanguage(true);
          return;
        }
        if (item.key === "playback.subtitle_mode") setNeedsSubtitleLanguage(false);
        onReset(item);
      }}
    />
  );
  return (
    <div className="astrid-settings-tab">
      <section className="astrid-settings-card" aria-label={group.title}>
        <div className="astrid-pref-list">
          {basic.map(row)}
          {hasFallback && needsSubtitleLanguage && (
            <Notice tone="neutral">
              {t("Choose a preferred subtitle language to use Always on.")}
            </Notice>
          )}
          {extra}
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
  pending,
  disabled = false,
  writeError,
  onSet,
  onReset,
}: {
  item: PreferenceItemPayload;
  pending: boolean;
  disabled?: boolean;
  writeError?: string;
  onSet: (value: boolean | string | number | null, allDevices?: boolean) => void;
  onReset: () => void;
}) {
  const busy = pending || item.isWriting;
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
    ...(item.key === "ui.card_quick_actions" ? [{ value: "", label: t("Server Default") }] : []),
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
      label={
        <>
          {title}
          {busy && item.writeScope !== "client_local" && <SavingStatus />}
        </>
      }
      details={
        <>
          {detail ? <span className="astrid-pref-row__detail">{detail}</span> : null}
          {item.key === "ui.title_art" ? (
            <div>
              {item.writeScope === "profile" && (
                <p className="astrid-pref-row__detail">
                  {t("Choosing This Mac clears the choice saved for your other devices.")}
                </p>
              )}
              <SegmentedControl
                className="astrid-settings__scope"
                ariaLabel={t("Apply title art to")}
                value={item.writeScope}
                options={[
                  {
                    value: "profile_device",
                    label: (
                      <span className="astrid-settings__scope-label">
                        <Icon name="mac" size={14} />
                        {t("This Mac")}
                      </span>
                    ),
                    disabled: busy,
                  },
                  {
                    value: "profile",
                    label: (
                      <span className="astrid-settings__scope-label">
                        <Icon name="devices" size={14} />
                        {t("All devices")}
                      </span>
                    ),
                    disabled: busy,
                  },
                ]}
                onChange={(next) => onSet(item.value === true, next === "profile")}
              />
            </div>
          ) : null}
          {item.key === "ui.theme_music_enabled" ? (
            <span className="astrid-pref-row__detail">
              {t("Plays the theme.mp3 file kept in a title's folder on your server.")}
            </span>
          ) : null}
          {unshippedLanguage ? (
            <span className="astrid-pref-row__detail" data-tone="warning">
              {t("Astrid doesn’t support {language} yet, so it uses English.", {
                language: languageName(unshippedLanguage),
              })}
            </span>
          ) : null}
          {item.unit && item.kind !== "enum" && item.kind !== "enum_number" ? (
            <span className="astrid-pref-row__detail">{item.unit}</span>
          ) : null}
          {!busy && writeError ? (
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
          disabled={item.isWriting && !pending}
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
          <option value="unset">{t("Server Default")}</option>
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
              <option value="">{t("Server Default")}</option>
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
            aria-label={preferenceTitle(item)}
            disabled={busy}
            value={typeof item.value === "number" ? String(item.value) : ""}
            options={enumNumberOptions}
            onChange={(value) => onSet(Number(value))}
          />
        ) : (
          <Select
            className="astrid-pref-select--control"
            aria-label={preferenceTitle(item)}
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
          disabled={busy || disabled}
          value={typeof item.value === "string" ? item.value : ""}
          options={languageOptions}
          searchLabel={t("Search languages")}
          onChange={(value) => {
            // Fallback None is a stored choice. The reset button restores inheritance.
            if (value === "" && item.key === "playback.subtitle_fallback_language") onSet(null);
            else if (value === "") onReset();
            else onSet(value);
          }}
        />
      ) : item.kind === "number" ? (
        <NumberControl item={item} disabled={busy} onSet={onSet} />
      ) : (
        <IntegerControl item={item} disabled={busy} onSet={onSet} />
      )}
      {item.isSet && (
        <Tooltip
          label={
            item.writeScope === "profile_device" ? t("Use profile default") : t("Reset to default")
          }
        >
          <button
            className="astrid-settings__reset"
            type="button"
            disabled={busy || disabled}
            onClick={onReset}
            aria-label={
              item.writeScope === "profile"
                ? t("Reset {setting} for this profile", { setting: title })
                : t("Reset {setting} on this Mac", { setting: title })
            }
          >
            <Icon name="retry" size={15} />
          </button>
        </Tooltip>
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
      aria-label={preferenceTitle(item)}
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
      aria-label={preferenceTitle(item)}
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
    <section className="astrid-settings-card" aria-label={t("Theme music unavailable")}>
      <header className="astrid-settings-card__head">
        <h3>{t("Theme music unavailable")}</h3>
      </header>
      <p className="astrid-settings-card__hint">
        {t(
          "Your server can't play theme music for this profile right now. Your choices above are kept for when it can.",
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
  const label = localSettings.volume().label;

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
        if (!cancelled) setError(err?.message ?? t("The volume couldn't be read. Try again."));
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
          setError(err?.message ?? t("The volume couldn't be changed. Try again."));
        }
      })
      .finally(() => {
        pending.current--;
      });
  }

  return (
    <SettingsRow
      data-setting="volume"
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
        if (!cancelled) setError(err?.message ?? t("These settings couldn't be read. Try again."));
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
        setError(err?.message ?? t("Could not save this setting. Try again."));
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
        setError(err?.message ?? t("Could not save this setting. Try again."));
      });
  };

  return (
    <section className="astrid-settings-card" aria-label={t("Audio options")}>
      <div className="astrid-pref-list">
        {(!matches || matches.downmix) && (
          <ClientSwitchRow
            data-setting="downmix"
            {...localSettings.downmix()}
            checked={downmix?.enabled ?? false}
            disabled={!downmix}
            onChange={writeDownmix}
          />
        )}
        {(!matches || matches.sources) && (
          <ClientSwitchRow
            data-setting="sources"
            {...localSettings.sources()}
            checked={sourceFilter?.enabled ?? false}
            disabled={!sourceFilter}
            onChange={writeSourceFilter}
          />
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

function ChannelLogosRow() {
  const [logoLabels, setLogoLabels] = useLogoLabels();
  return (
    <ClientSwitchRow
      data-setting="channelLogos"
      {...localSettings.channelLogos()}
      checked={logoLabels}
      disabled={false}
      onChange={setLogoLabels}
    />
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
    <div className="astrid-settings-card">
      <div className="astrid-pref-list">
        <ClientSwitchRow
          data-setting="updateChecks"
          {...localSettings.updateChecks()}
          checked={automaticChecks.data?.enabled ?? true}
          disabled={saving || !automaticChecks.data}
          writing={saving}
          onChange={(enabled) => void update(enabled)}
        />
      </div>
      {(failed || automaticChecks.error) && (
        <span className="astrid-pref-row__error" role="alert">
          {t("Couldn’t change this setting. Try again.")}
        </span>
      )}
    </div>
  );
}

function TimingRows({ matches }: { matches?: SettingsResult["local"] }) {
  const bridge = useBridge();
  const timing = useCommandState<PlayerTiming>(Commands.playbackGetTiming, {});
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  const options = {
    controls: { normal: t("Normal"), extended: t("Extended"), always: t("Always Visible") },
    countdown: {
      standard: t("10 seconds"),
      extended: t("30 seconds"),
      manual: t("Wait for Play Now"),
    },
  } satisfies { [K in keyof PlayerTiming]: Record<PlayerTiming[K], string> };
  const help = {
    normal: t(
      "Controls hide after 0.5 seconds over video and stay while the pointer is over them.",
    ),
    extended: t(
      "Controls hide after 8 seconds over video and stay while the pointer is over them.",
    ),
    always: t("Controls stay on screen during playback."),
  };
  async function update(key: keyof PlayerTiming, value: string) {
    if (!timing.data || saving || !Object.keys(options[key]).includes(value)) return;
    setSaving(true);
    setFailed(false);
    try {
      timing.replace(
        await bridge.send<PlayerTiming>(Commands.playbackSetTiming, {
          ...timing.data,
          [key]: value,
        }),
      );
    } catch {
      setFailed(true);
    } finally {
      setSaving(false);
    }
  }
  return (
    <>
      <div className="astrid-pref-list">
        {(["controls", "countdown"] as const).map((key) => {
          if (matches && !matches[key]) return null;
          const { label, detail } = localSettings[key]();
          return (
            <SettingsRow
              key={key}
              data-setting={key}
              label={label}
              details={
                <span className="astrid-pref-row__detail">
                  {key === "controls" && timing.data && <>{help[timing.data.controls]} </>}
                  {detail}
                </span>
              }
            >
              <Select
                className="astrid-pref-select--control"
                aria-label={label}
                disabled={saving || !timing.data}
                value={timing.data?.[key] ?? ""}
                onChange={(event) => void update(key, event.target.value)}
              >
                {!timing.data && <option value="">—</option>}
                {Object.entries(options[key]).map(([value, text]) => (
                  <option key={value} value={value}>
                    {text}
                  </option>
                ))}
              </Select>
            </SettingsRow>
          );
        })}
      </div>
      {(failed || timing.error) && (
        <span role="alert" className="astrid-pref-row__error">
          {t("Couldn’t change this setting. Try again.")}
        </span>
      )}
    </>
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
    <div className="astrid-settings-card">
      <div className="astrid-pref-list">
        <ClientSwitchRow
          data-setting="dockProgress"
          {...localSettings.dockProgress()}
          checked={progress.data?.enabled ?? true}
          disabled={saving || !progress.data}
          writing={saving}
          onChange={(enabled) => void update(enabled)}
        />
      </div>
      {(failed || progress.error) && (
        <span className="astrid-pref-row__error" role="alert">
          {t("Couldn’t change this setting. Try again.")}
        </span>
      )}
    </div>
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
    <section className="astrid-settings-card" aria-label={t("Silo Remote")}>
      <div className="astrid-pref-list">
        <ClientSwitchRow
          data-setting="remote"
          {...localSettings.remote()}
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
          {t("Couldn’t change this setting. Try again.")}
        </span>
      )}
    </section>
  );
}

/** A Mac-local switch row: a label and detail on the left, a toggle on the right. */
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
          <div className="astrid-pref-list">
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
