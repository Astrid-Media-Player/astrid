import { restrictions } from "./restrictionsFixture";
import { searchWords, nextSettingsResult } from "../src/features/settings/settingsSearch";
import { describe, expect, it } from "vitest";
import { Commands } from "../src/bridge/types";
import type { PreferencesState } from "../src/bridge/types";
import { applyValueToState, settingsSections } from "../src/features/settings";
import { searchSettings } from "../src/features/settings/SettingsOverlay";
import { deviceChanged } from "../src/features/settings/SettingsAccountPanel";
import { t } from "../src/i18n";

const device = {
  deviceID: "d1",
  deviceName: "MacBook Pro",
  devicePlatform: "macos",
  customName: "Studio",
  profileID: "p1",
  profileName: "Alex",
  isCurrentDevice: false,
  changedCount: 0,
  lastSeenAt: "",
};

it.each([
  [Commands.settingsRenameDevice, "Den", "“Studio” has been renamed to “Den”."],
  [Commands.settingsRenameDevice, "", "“Studio” has been renamed to “MacBook Pro”."],
  [Commands.settingsClearDeviceSettings, undefined, "The settings for “Studio” have been cleared."],
  [Commands.settingsForgetDevice, undefined, "“Studio” has been forgotten."],
] as const)("names the device after %s with %j", (command, name, message) => {
  expect(deviceChanged(command, device, name)).toBe(message);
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

  it("lists each topic once before profile, account and server", () => {
    const sections = settingsSections(state());
    expect(sections.map((section) => section.id)).toEqual([
      "appearance",
      "navigation",
      "playback",
      "audio",
      "subtitles",
      "tv",
      "catalog",
      "downloads",
      "updates",
      "profile",
      "devices",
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
    expect(new Set(sections.map((section) => section.label)).size).toBe(sections.length);
    expect(sections.find((section) => section.id === "updates")?.group).toBe("settings");
    expect(sections.find((section) => section.id === "audio")?.category).toBe("audio");
    expect(sections.find((section) => section.id === "subtitles")?.category).toBe("subtitles");
    expect(sections.find((section) => section.id === "catalog")?.label).toBe("Content & Search");
    expect(sections.find((section) => section.id === "catalog")?.category).toBe("catalog");
  });

  it("shows each preference once according to where a change will apply", () => {
    const data = state();
    const example = data.groups[0]!.items[0]!;
    data.groups[0]!.items.push(
      { ...example, key: "astrid.posterGlow", title: "Poster glow", writeScope: "client_local" },
      { ...example, key: "ui.text_scale", title: "Text size", writeScope: "profile_device" },
    );
    data.groups.push(
      {
        id: "playback",
        title: "Playback",
        items: [{ ...example, key: "prompt", writeScope: "client_local" }],
      },
      { id: "player", title: "Player", items: [{ ...example, key: "skip" }] },
    );
    const results = searchSettings(data, "");
    expect(
      results.flatMap(
        (result) => result.preferences?.items.map((item) => [result.id, item.key]) ?? [],
      ),
    ).toEqual([
      ["appearance", "ui.theme"],
      ["appearance", "ui.reduce_motion"],
      ["appearance", "astrid.posterGlow"],
      ["appearance", "ui.text_scale"],
      ["playback", "prompt"],
      ["playback", "skip"],
    ]);
    expect(
      searchSettings(data, "Mac Appearance")[0]?.preferences?.items.map((item) => item.key),
    ).toEqual(["astrid.posterGlow", "ui.text_scale"]);
    expect(
      searchSettings(data, "Silo Profile Appearance")[0]?.preferences?.items.map(
        (item) => item.key,
      ),
    ).toEqual(["ui.theme", "ui.reduce_motion"]);
    expect(
      searchSettings(data, "Appearance").filter(
        (result) => !result.target && result.id === "appearance",
      ),
    ).toHaveLength(1);
    expect(searchSettings(data, "Text size")[0]).toMatchObject({ id: "appearance", scope: "mac" });
    expect(searchSettings(data, "Volume")[0]?.id).toBe("audio");
    expect(searchSettings(data, "This Mac").map((result) => result.id)).toEqual([
      "appearance",
      "navigation",
      "playback",
      "audio",
      "tv",
      "downloads",
      "updates",
    ]);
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
        t("Play multichannel audio as stereo. Applies the next time you start playback."),
      )[0]?.local,
    ).toMatchObject({ downmix: true, sources: false });
    expect(searchSettings(state(), t("Font"))[0]?.local).toMatchObject({
      appearance: true,
      brightness: false,
    });
  });

  it.each(["mac volume", "This Mac → Audio Output → Volume", "local mute", "voluem", "volúme"])(
    "finds the volume control for %s",
    (query) => {
      expect(searchSettings(null, query)[0]).toMatchObject({
        scope: "mac",
        title: "Volume",
        local: { volume: true },
      });
    },
  );

  it("matches words across group, section and setting in any order", () => {
    const results = searchSettings(preferences(), "profile language preferred subtitle");
    expect(results.map((result) => result.title)).toEqual(["Preferred subtitle language"]);
    expect(searchSettings(preferences(), "mac preferred subtitle language")).toEqual([]);
    expect(searchSettings(preferences(), "Silo Account").map((result) => result.id)).toEqual([
      "account",
      "sessions",
    ]);
    expect(
      searchSettings(preferences(), "Silo Profile → Subtitles")[0]?.preferences?.items,
    ).toHaveLength(2);
    expect(searchSettings(null, "account password")[0]?.id).toBe("account");
    expect(searchSettings(null, "profile avatar")[0]?.id).toBe("profile");
  });

  it("limits matches to the requested scope within a shared topic", () => {
    expect(searchSettings(state(), "profile volume")).toEqual([]);
    expect(searchSettings(state(), "mac theme music")).toEqual([]);
    expect(searchSettings(state(), "silo audio")[0]).toMatchObject({
      id: "audio",
      scope: "profile",
    });
    expect(searchSettings(state(), "profile")[0]?.id).toBe("profile");
  });

  it("keeps separate results for controls in the same section", () => {
    const results = searchSettings(null, "stereo");
    expect(results[0]?.title).toBe("Downmix to stereo");
    const matches = searchSettings(preferences(), "ui");
    expect(
      matches.filter((result) => result.id === "appearance").map((result) => result.title),
    ).toEqual(["Theme", "Reduce motion"]);
    expect(new Set(matches.map((result) => result.resultID)).size).toBe(matches.length);
  });

  it.each([
    ["change password", "password"],
    ["subtitle color", "appearance"],
    ["caption font", "appearance"],
    ["volume local", "volume"],
    ["profile photo", "photo"],
    ["download folder", "folder"],
    ["low data mode", "usesLimitedNetworks"],
    ["notify me", "sendsAlerts"],
    ["app keys", "keys"],
    ["sign out", "sessions"],
  ])("finds the destination for %s", (query, target) => {
    expect(searchSettings(preferences(), query)[0]?.target).toBe(target);
  });

  it("keeps title art in Mac Appearance when its write scope changes", () => {
    const data = preferences();
    const art = { ...data.groups[0]!.items[0]!, key: "ui.title_art", title: "Title art" };
    data.groups[0]!.items.push(art);
    for (const scope of ["profile_device", "profile"]) {
      art.writeScope = scope;
      expect(searchSettings(data, "title art").map((result) => result.id)).toEqual(["appearance"]);
    }
  });

  it("includes the matching option and treats Mac settings as a group", () => {
    expect(searchSettings(state(), "dark")[0]?.option).toBe("Dark");
    expect(searchSettings(state(), "mac settings")).toEqual(searchSettings(state(), "This Mac"));
    expect(searchSettings(state(), "audio").map((result) => result.title)).toContain(
      "Hide commentary tracks",
    );
  });

  it("wraps keyboard navigation in visible order and handles empty results", () => {
    const visible = ["volume", "audio", "subtitles"];
    expect(nextSettingsResult(visible, 0, "ArrowUp")).toBe("subtitles");
    expect(nextSettingsResult(visible, 2, "ArrowDown")).toBe("volume");
    expect(nextSettingsResult(visible, 0, "ArrowDown")).toBe("audio");
    expect(nextSettingsResult([], 0, "ArrowDown")).toBeUndefined();
  });
  it("hides unavailable app keys and groups matching audio controls", () => {
    expect(searchSettings(state(), "app keys", null)).toEqual([]);
    const results = searchSettings(state(), "audio");
    expect(
      results.filter((result) => result.scope === "mac").map((result) => result.title),
    ).toEqual(expect.arrayContaining(["Volume", "Downmix to stereo", "Hide commentary tracks"]));
  });

  it.each([
    ["customize colors", "customise colours"],
    ["favorite programs", "favourite programmes"],
    ["behavior", "behaviour"],
    ["center", "centre"],
    ["cancelled", "canceled"],
    ["organizing", "organising"],
  ])("matches both spellings of %s", (us, uk) => expect(searchWords(us)).toBe(searchWords(uk)));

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
    expect(matches[0]).toMatchObject({ id: "playback", local: { remote: true } });
    expect(matches[0]?.preferences).toBeUndefined();
    expect(searchSettings(null, "Volume").some((result) => result.local?.remote)).toBe(false);
  },
);

it.each(["Dock", "progress bar", "Show progress in the Dock"])(
  "finds the Dock preference for %s without server settings",
  (query) => {
    expect(searchSettings(null, query)[0]).toMatchObject({
      id: "playback",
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

it.each(["Use channel logos", "Show logos instead of channel names", "keep their name"])(
  "finds the channel logo option for %s without server settings",
  (query) => {
    expect(searchSettings(null, query)[0]).toMatchObject({
      id: "tv",
      local: { channelLogos: true, dockProgress: false },
    });
  },
);

it("finds both Mac timing choices from accessibility search", () => {
  const results = searchSettings(null, "accessibility");
  expect(results.some((result) => result.local?.controls)).toBe(true);
  expect(results.some((result) => result.local?.countdown)).toBe(true);
});
