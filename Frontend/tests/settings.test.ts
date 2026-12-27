import { restrictions } from "./restrictionsFixture";
import { describe, expect, it } from "vitest";
import { Commands } from "../src/bridge/types";
import type { PreferencesState } from "../src/bridge/types";
import { applyValueToState, settingsSections } from "../src/features/settings";
import { searchSettings } from "../src/features/settings/SettingsOverlay";
import { deviceSuccessMessages } from "../src/features/settings/SettingsAccountPanel";
import { t } from "../src/i18n";

it.each([
  [Commands.settingsRenameDevice, "Device has been renamed."],
  [Commands.settingsClearDeviceSettings, "Device settings have been cleared."],
  [Commands.settingsForgetDevice, "Device has been forgotten."],
] as const)("describes the completed %s action", (command, message) => {
  expect(t(deviceSuccessMessages[command])).toBe(message);
});

function state(): PreferencesState {
  return {
    schema: "settings.state.v1",
    loading: "loaded",
    accountName: "laura",
    accountEmail: "laura@example.com",
    role: "admin",
    account: {
      id: "a1",
      username: "laura",
      email: "laura@example.com",
      role: "admin",
      permissions: [],
      downloadAllowed: true,
      profileName: "Laura",
      profileID: "p1",
      profileHasPIN: false,
      profileIsChild: false,
    },
    server: {
      baseURL: "http://10.10.0.2:8090",
      serverID: "srv-1",
      version: "1.0.0",
      apiMajor: 2,
      manifestRevision: 12,
      definitionCount: 40,
    },
    groups: [
      {
        id: "appearance",
        title: "Appearance",
        items: [
          {
            key: "ui.theme",
            title: "Theme",
            detail: "Pick a theme",
            category: "appearance",
            kind: "enum",
            options: [
              { value: "dark", label: "Dark" },
              { value: "light", label: "Light" },
            ],
            value: "dark",
            defaultValue: "light",
            isSet: true,
            source: "profile",
            writeScope: "profile",
            isWriting: false,
          },
          {
            key: "ui.reduce_motion",
            title: "Reduce motion",
            detail: "",
            category: "appearance",
            kind: "boolean",
            options: [],
            value: false,
            defaultValue: false,
            isSet: false,
            source: "default",
            writeScope: "profile",
            isWriting: false,
          },
        ],
      },
    ],
    profile: {
      id: "p1",
      name: "Laura",
      hasPIN: false,
      isChild: false,
      isPrimary: true,
      avatar: "preset:farm-cow",
      avatarSource: "preset",
      restrictions: restrictions(),
      avatarURL: "/profile-avatars/farm-cow.png",
    },
    profilePhotoCategories: [
      {
        id: "animals",
        label: "Animals",
        presets: [
          {
            id: "farm-cow",
            label: "Cow",
            url: "http://10.10.0.2:8090/profile-avatars/farm-cow.png",
          },
        ],
      },
    ],
    profilePhotoUploadEnabled: true,
    farmProfilePhotosSupported: true,
    isUpdatingProfile: false,
    isSyncing: false,
  };
}

describe("settings screen", () => {
  it("names the settings bridge commands", () => {
    expect(Commands.preferencesState).toBe("preferences.state");
    expect(Commands.preferencesSync).toBe("preferences.sync");
    expect(Commands.preferencesSet).toBe("preferences.set");
    expect(Commands.preferencesReset).toBe("preferences.reset");
    expect(Commands.updatesGetAutomaticChecks).toBe("updates.getAutomaticChecks");
    expect(Commands.updatesSetAutomaticChecks).toBe("updates.setAutomaticChecks");
  });

  it.each(["admin", "user"])(
    "offers a server summary to non-primary profiles on %s accounts",
    (role) => {
      const account = state();
      const viewer = {
        ...account,
        role,
        profile: { ...account.profile!, isPrimary: false },
        server: { name: "Home" },
      };
      expect(settingsSections(viewer).find((section) => section.id === "server")?.description).toBe(
        "The Silo server you’re connected to.",
      );
    },
  );

  it("requires native server data and limits the full Server section to primary admins", () => {
    const admin = state();
    for (const viewer of [
      undefined,
      { ...admin, role: "user" },
      { ...admin, profile: undefined },
      { ...admin, server: undefined },
    ]) {
      expect(settingsSections(viewer).some((section) => section.id === "server")).toBe(false);
    }
  });

  it("has a sidebar split into account, profile and server sections", () => {
    const sections = settingsSections(state());
    expect(sections.map((section) => section.id)).toEqual([
      "profile",
      "appearance",
      "playback",
      "audio",
      "subtitles",
      "player",
      "tv",
      "downloads",
      "navigation",
      "catalog",
      "search",
      "devices",
      "updates",
      "account",
      "sessions",
      "server",
    ]);
    expect(sections.find((section) => section.id === "account")?.group).toBe("account");
    expect(sections.find((section) => section.id === "sessions")?.group).toBe("account");
    expect(sections.find((section) => section.id === "profile")?.group).toBe("profile");
    expect(sections.find((section) => section.id === "devices")?.group).toBe("profile");
    expect(sections.find((section) => section.id === "server")?.group).toBe("server");
    expect(sections.find((section) => section.id === "appearance")?.category).toBe("appearance");
    expect(sections.find((section) => section.id === "playback")?.category).toBe("playback");
    expect(sections.find((section) => section.id === "player")?.category).toBe("player");
    expect(sections.find((section) => section.id === "updates")?.group).toBe("profile");
    expect(sections.find((section) => section.id === "audio")?.category).toBe("audio");
    expect(sections.find((section) => section.id === "subtitles")?.category).toBe("subtitles");
    expect(sections.find((section) => section.id === "catalog")?.label).toBe("Content");
    expect(sections.find((section) => section.id === "catalog")?.category).toBe("catalog");
  });

  it("names the account settings bridge commands", () => {
    expect(Commands.settingsAccount).toBe("settings.account");
    expect(Commands.settingsChangePassword).toBe("settings.changePassword");
    expect(Commands.settingsAddPassword).toBe("settings.addPassword");
    expect(Commands.settingsRevokeSession).toBe("settings.revokeSession");
    expect(Commands.settingsUnlinkIdentity).toBe("settings.unlinkIdentity");
    expect(Commands.settingsRenameDevice).toBe("settings.renameDevice");
    expect(Commands.settingsForgetDevice).toBe("settings.forgetDevice");
    expect(Commands.settingsClearDeviceSettings).toBe("settings.clearDeviceSettings");
  });

  it("applies a changed value optimistically and marks it writing", () => {
    const next = applyValueToState(state(), "ui.reduce_motion", true);
    const item = next?.groups[0]?.items[1];
    expect(item?.value).toBe(true);
    expect(item?.isSet).toBe(true);
    expect(item?.isWriting).toBe(true);
    // Returning to the default marks it unset again.
    const reverted = applyValueToState(next, "ui.reduce_motion", false);
    expect(reverted?.groups[0]?.items[1]?.isSet).toBe(false);
  });

  it("returns null when there is no loaded state", () => {
    expect(applyValueToState(null, "ui.theme", "light")).toBeNull();
  });
});

describe("settings search", () => {
  function preferences() {
    const data = state();
    const example = data.groups[0]!.items[0]!;
    data.groups.push({
      id: "subtitles",
      title: "Subtitles",
      items: [
        {
          ...example,
          category: "subtitles",
          key: "playback.subtitle_language",
          title: "Preferred subtitle language",
          detail: "Choose which subtitle language Silo should prefer first.",
        },
        { ...example, category: "subtitles", key: "other", title: "Other", detail: "" },
      ],
    });
    return data;
  }

  it.each(["  PREFERRED  subtitle language ", "should prefer first", "playback.subtitle_language"])(
    "opens only the matching preference for %s",
    (query) => {
      const results = searchSettings(preferences(), query);
      expect(results.map((result) => result.id)).toEqual(["subtitles"]);
      expect(results[0]?.preferences?.items.map((item) => item.key)).toEqual([
        "playback.subtitle_language",
      ]);
      expect(results[0]?.local?.appearance).toBe(false);
    },
  );

  it("prioritizes an exact setting name over a description in an earlier section", () => {
    const data = preferences();
    data.groups[0]!.items.push({
      ...data.groups[0]!.items[0]!,
      key: "example",
      detail: "Preferred subtitle language",
    });
    expect(searchSettings(data, "Preferred subtitle language")[0]?.id).toBe("subtitles");
  });

  it("matches local audio descriptions and subtitle controls", () => {
    expect(searchSettings(state(), t("Volume"))[0]?.local).toMatchObject({
      volume: true,
      downmix: false,
      sources: false,
    });
    expect(
      searchSettings(
        state(),
        t(
          "Play multichannel audio as stereo on this Mac. Please be aware this only applies to new playback sessions.",
        ),
      )[0]?.local,
    ).toMatchObject({ downmix: true, sources: false });
    expect(searchSettings(state(), t("Font"))[0]?.local).toMatchObject({
      appearance: true,
      brightness: false,
    });
  });

  it("keeps full sections for section names and restores everything when cleared", () => {
    const data = preferences();
    expect(searchSettings(data, "Subtitles")[0]?.preferences?.items).toHaveLength(2);
    expect(searchSettings(data, "no-such-preference")).toEqual([]);
    expect(searchSettings(data, "live tv")[0]?.id).toBe("tv");
    expect(searchSettings(data, "  ").map((result) => result.id)).toEqual(
      settingsSections(data).map((spec) => spec.id),
    );
  });
});

it.each(["Silo Remote", "phone", "Disconnect phone"])(
  "finds the local remote control for %s without server settings",
  (query) => {
    const matches = searchSettings(null, query);
    expect(matches[0]).toMatchObject({ id: "player", local: { remote: true } });
    expect(matches[0]?.preferences).toBeUndefined();
    expect(searchSettings(null, "Volume").some((result) => result.local?.remote)).toBe(false);
  },
);

it.each(["Dock", "progress bar", "Show progress in the Dock"])(
  "finds the Dock preference for %s without server settings",
  (query) => {
    expect(searchSettings(null, query)[0]).toMatchObject({
      id: "player",
      local: { dockProgress: true, remote: false },
    });
    expect(searchSettings(null, "Silo Remote")[0]?.local?.dockProgress).toBe(false);
  },
);

it.each(["Automatically check for updates on launch", "stable Astrid releases"])(
  "finds the automatic update check for %s without server settings",
  (query) => {
    expect(searchSettings(null, query)[0]).toMatchObject({
      id: "updates",
      local: { updateChecks: true },
    });
  },
);
it.each(["storage", "disk space", "downloads"])(
  "finds the local downloads storage section for %s",
  (query) => {
    expect(searchSettings(null, query)[0]).toMatchObject({ id: "downloads" });
  },
);

it.each(["Show logos instead of channel names", "keep their name"])(
  "finds the channel logo option for %s without server settings",
  (query) => {
    expect(searchSettings(null, query)[0]).toMatchObject({
      id: "tv",
      local: { channelLogos: true, dockProgress: false },
    });
  },
);
