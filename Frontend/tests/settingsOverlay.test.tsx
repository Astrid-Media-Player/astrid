import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import type { AccountSecurityState, PreferencesState } from "../src/bridge/types";
import { Commands } from "../src/bridge/types";
import { BridgeClient } from "../src/bridge/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { SettingsOverlay, SettingsPanel } from "../src/features/settings";

// The full-screen Settings sheet: portalled over the window, a fixed dark
// sidebar, and an independently scrolling
// content pane whose section follows the selected navigation item.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

/** Waits past the close transition timer the overlay runs before unmounting. */
function waitForClose(): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, 300));
}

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

function accountSecurity(): AccountSecurityState {
  return {
    password: {
      capability: {
        state: "available",
        allowed: true,
        requiresCurrentPassword: true,
        minimumPasswordLength: 8,
        maximumPasswordBytes: 72,
        signOutOtherSessions: true,
        addPassword: false,
        revision: "rev-1",
      },
      policy: {
        minimumLength: 8,
        maximumBytes: 72,
        requireUppercase: false,
        requireSpecial: false,
      },
    },
    sessions: {
      capabilities: {
        state: "available",
        available: true,
        lastSeen: true,
        revokeOtherSessions: true,
        revision: "rev-1",
      },
      sessions: [
        {
          id: "s1",
          deviceName: "Laura's MacBook",
          devicePlatform: "macOS",
          ipAddress: "10.10.0.5",
          createdAt: "2026-01-02T03:04:05.000Z",
          expiresAt: "2026-02-01T03:04:05.000Z",
          lastSeenAt: null,
          current: true,
        },
      ],
      currentSession: null,
      hasMore: false,
      nextCursor: null,
    },
    identities: { items: [], canUnlink: false, canLink: true },
    devices: [],
    failures: {},
  };
}

function stubBridge() {
  return new BridgeClient({
    send: (command) => {
      if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
      return Promise.resolve(state());
    },
    on: () => () => {},
  });
}

describe("SettingsOverlay", () => {
  it("renders a full-screen dialog on the body", () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <BridgeProvider bridge={stubBridge()}>
          <SettingsOverlay onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const dialog = document.querySelector(".astrid-settings-overlay");
    expect(dialog).not.toBeNull();
    expect(dialog?.parentElement).toBe(document.body);
    expect(dialog?.getAttribute("role")).toBe("dialog");
    expect(dialog?.getAttribute("aria-modal")).toBe("true");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("closes on Escape after the close animation", async () => {
    let closed = false;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <BridgeProvider bridge={stubBridge()}>
          <SettingsOverlay
            onClose={() => {
              closed = true;
            }}
          />
        </BridgeProvider>,
      );
    });
    act(() => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    // The sheet plays its close transition before unmounting.
    const overlay = document.querySelector(".astrid-settings-overlay");
    expect(overlay?.hasAttribute("data-closing")).toBe(true);
    expect(overlay?.hasAttribute("data-open")).toBe(false);
    expect(closed).toBe(false);
    await waitForClose();
    expect(closed).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("closes when the backdrop is clicked, but not when the dialog is clicked", async () => {
    let closed = false;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <BridgeProvider bridge={stubBridge()}>
          <SettingsOverlay
            onClose={() => {
              closed = true;
            }}
          />
        </BridgeProvider>,
      );
    });
    const overlay = document.querySelector(".astrid-settings-overlay") as HTMLDivElement;
    const dialog = document.querySelector(".astrid-settings") as HTMLDivElement;
    // A press inside the dialog does not close it.
    act(() => {
      dialog.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(overlay.hasAttribute("data-closing")).toBe(false);
    expect(closed).toBe(false);
    // A press on the dimmed backdrop starts the close.
    act(() => {
      overlay.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(overlay.hasAttribute("data-closing")).toBe(true);
    expect(closed).toBe(false);
    await waitForClose();
    expect(closed).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("does not close while a write is pending, then closes once it settles", async () => {
    let closed = false;
    let releaseWrite: (() => void) | undefined;
    const bridge = new BridgeClient({
      send: (command) => {
        if (command === "preferences.set") {
          return new Promise((resolve) => {
            releaseWrite = () => resolve(state());
          });
        }
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(state());
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsOverlay
            onClose={() => {
              closed = true;
            }}
          />
        </BridgeProvider>,
      );
    });
    // Switch to Appearance and toggle its boolean setting (the first switch).
    const nav = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    const appearance = nav.find((item) => item.textContent === "Appearance") as HTMLButtonElement;
    await act(async () => {
      appearance.click();
    });
    const toggle = document.querySelector(
      ".astrid-pref-row [role=switch]",
    ) as HTMLButtonElement | null;
    expect(toggle).not.toBeNull();
    await act(async () => {
      toggle?.click();
    });
    // While the write is in flight the backdrop press is ignored.
    const overlay = document.querySelector(".astrid-settings-overlay") as HTMLDivElement;
    act(() => {
      overlay.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(overlay.hasAttribute("data-closing")).toBe(false);
    expect(closed).toBe(false);
    // Once the write answers, a backdrop press closes it.
    await act(async () => {
      releaseWrite?.();
    });
    act(() => {
      overlay.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    expect(overlay.hasAttribute("data-closing")).toBe(true);
    await waitForClose();
    expect(closed).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("shows the sidebar sections and switches the content when a section is selected", async () => {
    const commands: string[] = [];
    const bridge = new BridgeClient({
      send: (command) => {
        commands.push(command);
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(state());
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    // The sidebar entries, the first (Profile) selected. Profile comes first;
    // the account sections follow it.
    const items = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    expect(items).toHaveLength(14);
    expect(items.map((item) => item.textContent)).not.toContain("Sidebar");
    expect(items[0]?.getAttribute("data-selected")).toBe("true");
    expect(items[0]?.getAttribute("aria-current")).toBe("page");
    expect(document.querySelector(".astrid-settings__section-title")?.textContent).toBe("Profile");
    const accountIndex = items.findIndex((item) => item.textContent === "Account");
    expect(accountIndex).toBeGreaterThan(items.findIndex((item) => item.textContent === "Devices"));

    // Selecting Appearance moves the selection and changes the content.
    const appearanceIndex = items.findIndex((item) => item.textContent === "Appearance");
    await act(async () => {
      (items[appearanceIndex] as HTMLButtonElement).click();
    });
    const after = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    expect(after[appearanceIndex]?.getAttribute("data-selected")).toBe("true");
    expect(after[appearanceIndex]?.getAttribute("aria-current")).toBe("page");
    expect(after[0]?.hasAttribute("aria-current")).toBe(false);
    expect(after[0]?.getAttribute("data-selected")).toBeNull();
    expect(document.querySelector(".astrid-settings__section-title")?.textContent).toBe(
      "Appearance",
    );
    const theme = document.querySelector('[data-key="ui.theme"]');
    expect(theme?.querySelector("select")?.value).toBe("dark");
    expect(theme?.querySelector('[aria-label="Reset to default"]')).toBeNull();
    // The content is inside the scrolling region; the sidebar is outside it.
    const region = document.querySelector(".astrid-settings__content");
    expect(region?.querySelector(".astrid-settings__section-title")).not.toBeNull();
    expect(region?.querySelector(".astrid-settings__sidebar")).toBeNull();
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("loads and saves the automatic update check toggle", async () => {
    const writes: unknown[] = [];
    let enabled = true;
    const bridge = new BridgeClient({
      send: (command, payload) => {
        if (command === Commands.updatesGetAutomaticChecks) return Promise.resolve({ enabled });
        if (command === Commands.updatesSetAutomaticChecks) {
          writes.push(payload);
          enabled = (payload as { enabled: boolean }).enabled;
          return Promise.resolve({ enabled });
        }
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(state());
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const nav = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    const updatesNav = nav.find((item) => item.textContent === "Updates") as HTMLButtonElement;
    await act(async () => {
      updatesNav.click();
    });
    const toggle = document.querySelector(
      '[aria-label="Automatically check for updates on launch"]',
    ) as HTMLButtonElement | null;
    expect(toggle).not.toBeNull();
    expect(toggle?.getAttribute("aria-checked")).toBe("true");
    await act(async () => {
      toggle?.click();
    });
    expect(writes).toEqual([{ enabled: false }]);
    expect(toggle?.getAttribute("aria-checked")).toBe("false");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("has a search box that filters the sidebar sections", async () => {
    const bridge = new BridgeClient({
      send: (command) =>
        command === Commands.settingsAccount
          ? Promise.resolve(accountSecurity())
          : Promise.resolve(state()),
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const search = document.querySelector(".astrid-settings__search-input") as HTMLInputElement;
    expect(search).not.toBeNull();
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
      setter?.call(search, "theme");
      search.dispatchEvent(new Event("input", { bubbles: true }));
    });
    // "Theme" is a setting inside Appearance, so Appearance matches (the
    // search box's own label mentions "settings", so only count section rows).
    const items = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    expect(items.length).toBe(1);
    expect(items[0]?.textContent).toBe("Appearance");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("clears the search from the field and from the no-settings-match state", async () => {
    const bridge = new BridgeClient({
      send: (command) =>
        command === Commands.settingsAccount
          ? Promise.resolve(accountSecurity())
          : Promise.resolve(state()),
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const search = document.querySelector(".astrid-settings__search-input") as HTMLInputElement;
    const setQuery = async (value: string) => {
      await act(async () => {
        const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
        setter?.call(search, value);
        search.dispatchEvent(new Event("input", { bubbles: true }));
      });
    };

    await setQuery("no-such-setting");
    expect(document.querySelector(".astrid-settings__search-clear")).not.toBeNull();
    const clearState = Array.from(document.querySelectorAll("button")).find(
      (button) => button.textContent === "Clear search",
    ) as HTMLButtonElement | undefined;
    expect(clearState).not.toBeUndefined();
    act(() => clearState?.click());
    expect(search.value).toBe("");
    expect(document.activeElement).toBe(search);
    const sectionCount = document.querySelectorAll(".astrid-settings__nav-item").length;
    expect(sectionCount).toBeGreaterThan(0);
    expect(document.querySelector(".astrid-state__title")?.textContent).not.toBe(
      "No settings match.",
    );

    await setQuery("theme");
    const clearField = document.querySelector(
      ".astrid-settings__search-clear",
    ) as HTMLButtonElement | null;
    expect(clearField).not.toBeNull();
    act(() => clearField?.click());
    expect(search.value).toBe("");
    expect(document.activeElement).toBe(search);
    expect(document.querySelectorAll(".astrid-settings__nav-item")).toHaveLength(sectionCount);

    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("groups the sidebar under Profile, Account and Server headings", async () => {
    const bridge = new BridgeClient({
      send: (command) =>
        command === Commands.settingsAccount
          ? Promise.resolve(accountSecurity())
          : Promise.resolve(state()),
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const headings = Array.from(document.querySelectorAll(".astrid-settings__nav-heading")).map(
      (h) => h.textContent,
    );
    expect(headings).toEqual(["Profile", "Account", "Server"]);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("reads and writes subtitle appearance in the Subtitles tab", async () => {
    const posts: { command: string; payload?: unknown }[] = [];
    let saved = {
      appearance: {
        fontSize: "xlarge",
        fontFamily: "sans-serif",
        fontColor: "#ffffff",
        textOpacity: 80,
        backgroundColor: "#000000",
        backgroundStyle: "box",
        backgroundOpacity: 75,
        textOutline: false,
        textOutlineColor: "#000000",
        position: "bottom",
      },
      brightness: { sdr: 100, hdr: 90, dolbyVision: 80 },
      appearanceScope: "profile",
      brightnessScope: "profile_device",
    };
    const bridge = new BridgeClient({
      send: (command, payload) => {
        posts.push({ command, payload });
        if (command === Commands.playbackGetSubtitleAppearance) {
          return Promise.resolve(saved);
        }
        if (command === Commands.playbackSetSubtitleAppearance) {
          const { setting, value } = payload as { setting: string; value: unknown };
          saved = { ...saved, [setting]: value };
          return Promise.resolve(saved);
        }
        if (command === Commands.playbackResetSubtitleAppearance) {
          return Promise.resolve({
            ...saved,
            appearanceScope: "default",
            appearance: { ...saved.appearance, fontSize: "large", textOpacity: 100 },
          });
        }
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(state());
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    // The Subtitles tab is where the appearance card lives.
    const nav = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    const subtitlesNav = nav.find((item) => item.textContent === "Subtitles") as HTMLButtonElement;
    await act(async () => {
      subtitlesNav.click();
    });
    const sliders = Array.from(
      document.querySelectorAll(".astrid-settings-slider"),
    ) as HTMLInputElement[];
    expect(sliders.length).toBe(5);
    expect(sliders[0]?.value).toBe("80");
    expect(sliders[1]?.value).toBe("75");
    const preview = document.querySelector(
      ".astrid-subtitle-appearance-preview__cue",
    ) as HTMLElement;
    expect(preview.style.fontSize).toBe("34px");
    const text = preview.firstElementChild as HTMLElement;
    expect(text.style.opacity).toBe("0.8");
    expect(preview.style.opacity).toBe("");
    expect(posts.some((p) => p.command === Commands.playbackGetSubtitleAppearance)).toBe(true);

    // An appearance change must never overwrite a device's brightness.
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
      setter?.call(sliders[0], "60");
      sliders[0]?.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const writes = posts.filter((p) => p.command === Commands.playbackSetSubtitleAppearance);
    expect(writes.length).toBeGreaterThan(0);
    expect(writes[0]?.payload).toEqual({
      setting: "appearance",
      value: { ...saved.appearance, textOpacity: 60 },
    });
    expect(text.style.opacity).toBe("0.6");
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
      setter?.call(sliders[3], "55");
      sliders[3]?.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(posts[posts.length - 1]?.payload).toEqual({
      setting: "brightness",
      value: { sdr: 100, hdr: 55, dolbyVision: 80 },
    });
    expect(preview.style.filter).toBe("brightness(55%)");
    const reset = Array.from(document.querySelectorAll("button")).find(
      (button) => button.textContent === "Reset to default",
    );
    expect(reset).toBeDefined();
    await act(async () => reset?.click());
    const confirmation = document.querySelector('[role="alertdialog"]');
    expect(confirmation?.textContent).toContain("Reset subtitle appearance?");
    const confirm = Array.from(confirmation?.querySelectorAll("button") ?? []).find(
      (button) => button.textContent === "Reset to default",
    );
    await act(async () => confirm?.click());
    await act(async () => new Promise((resolve) => setTimeout(resolve, 200)));
    expect(posts[posts.length - 1]).toEqual({
      command: Commands.playbackResetSubtitleAppearance,
      payload: { setting: "appearance" },
    });
    expect(preview.style.fontSize).toBe("28px");
    expect(sliders[3]?.value).toBe("55");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("disables languages Astrid does not support in the app-language picker", async () => {
    const withLanguage = state();
    const appearance = withLanguage.groups.find((group) => group.id === "appearance");
    appearance?.items.push({
      key: "ui.app_language",
      title: "App language",
      detail: "Language of the app's menus, buttons and messages.",
      category: "appearance",
      kind: "language",
      options: [
        { value: "en", label: "English" },
        { value: "da", label: "Dansk" },
        { value: "ja", label: "日本語" },
        { value: "es", label: "Español" },
      ],
      value: "es",
      defaultValue: null,
      isSet: true,
      source: "profile",
      writeScope: "profile",
      isWriting: false,
    } as never);
    const bridge = new BridgeClient({
      send: (command) => {
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(withLanguage);
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const items = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    const appearanceIndex = items.findIndex((item) => item.textContent === "Appearance");
    await act(async () => {
      (items[appearanceIndex] as HTMLButtonElement).click();
    });
    const row = document.querySelector('[data-key="ui.app_language"]');
    expect(row).not.toBeNull();
    const trigger = row!.querySelector<HTMLButtonElement>(".astrid-searchable-select__trigger");
    expect(trigger).not.toBeNull();
    await act(async () => trigger?.click());
    const options = Array.from(
      document.querySelectorAll<HTMLElement>(".astrid-searchable-select-menu [role=option]"),
    );
    const byValue = Object.fromEntries(options.map((option) => [option.dataset.value, option]));
    expect(byValue.en?.getAttribute("aria-disabled")).toBeNull();
    expect(byValue.da?.getAttribute("aria-disabled")).toBe("true");
    expect(byValue.ja?.getAttribute("aria-disabled")).toBe("true");
    expect(byValue.es?.getAttribute("aria-disabled")).toBe("true");
    // The dropdown's search filters the long language list and its x clears it.
    const search = document.querySelector<HTMLInputElement>(
      ".astrid-searchable-select__search-input",
    );
    expect(search).not.toBeNull();
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(search!, "日本語");
      search!.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(
      Array.from(
        document.querySelectorAll<HTMLElement>(".astrid-searchable-select-menu [role=option]"),
        (option) => option.dataset.value,
      ),
    ).toEqual(["ja"]);
    const clear = document.querySelector<HTMLButtonElement>(".astrid-searchable-select__clear");
    expect(clear).not.toBeNull();
    await act(async () => clear?.click());
    expect(search?.value).toBe("");
    // The stored unsupported value explains that English is shown instead.
    expect(row?.textContent ?? "").toContain("fallen back to English for now");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("uses the Astrid checkbox for Title art's Apply to all devices choice", async () => {
    const withTitleArt = state();
    const appearance = withTitleArt.groups.find((group) => group.id === "appearance");
    appearance?.items.push({
      key: "ui.title_art",
      title: "Title art",
      detail: "Show title artwork in place of the title text.",
      category: "appearance",
      kind: "boolean",
      options: [],
      value: true,
      defaultValue: true,
      isSet: true,
      source: "profile",
      writeScope: "profile",
      isWriting: false,
    });
    const posts: { command: string; payload?: unknown }[] = [];
    const bridge = new BridgeClient({
      send: (command, payload) => {
        posts.push({ command, payload });
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(withTitleArt);
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const items = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    const appearanceIndex = items.findIndex((item) => item.textContent === "Appearance");
    await act(async () => {
      (items[appearanceIndex] as HTMLButtonElement).click();
    });
    const row = document.querySelector('[data-key="ui.title_art"]');
    const label = row?.querySelector<HTMLLabelElement>(".astrid-checkbox");
    const input = row?.querySelector<HTMLInputElement>('input[type="checkbox"]');
    expect(label?.textContent).toBe("Apply to all devices");
    expect(input?.checked).toBe(true);
    expect(input?.closest(".astrid-pref-row__detail")).not.toBeNull();
    await act(async () => {
      input?.click();
    });
    expect(
      posts.some(
        (entry) =>
          entry.command === Commands.preferencesSet &&
          (entry.payload as { key?: string; value?: unknown; allDevices?: unknown })?.key ===
            "ui.title_art" &&
          (entry.payload as { value?: unknown })?.value === true &&
          (entry.payload as { allDevices?: unknown })?.allDevices === false,
      ),
    ).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("uses the searchable dropdown for long server option lists", async () => {
    const withLongEnum = state();
    const appearance = withLongEnum.groups.find((group) => group.id === "appearance");
    appearance?.items.push({
      key: "ui.long_option",
      title: "Long option",
      detail: "",
      category: "appearance",
      kind: "enum",
      options: Array.from({ length: 10 }, (_, index) => ({
        value: `v${index}`,
        label: `Choice ${index}`,
      })),
      value: "v0",
      defaultValue: "v0",
      isSet: false,
      source: "default",
      writeScope: "profile",
      isWriting: false,
    } as never);
    const posts: { command: string; payload?: unknown }[] = [];
    const bridge = new BridgeClient({
      send: (command, payload) => {
        posts.push({ command, payload });
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(withLongEnum);
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      );
    });
    const items = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    const appearanceIndex = items.findIndex((item) => item.textContent === "Appearance");
    await act(async () => {
      (items[appearanceIndex] as HTMLButtonElement).click();
    });
    const row = document.querySelector('[data-key="ui.long_option"]');
    expect(row).not.toBeNull();
    const trigger = row!.querySelector<HTMLButtonElement>(".astrid-searchable-select__trigger");
    expect(trigger).not.toBeNull();
    await act(async () => trigger?.click());
    const search = document.querySelector<HTMLInputElement>(
      ".astrid-searchable-select__search-input",
    )!;
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(search, "choice 9");
      search.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const option = document.querySelector<HTMLElement>(
      '.astrid-searchable-select-menu [role=option][data-value="v9"]',
    );
    expect(option).not.toBeNull();
    await act(async () => option?.click());
    expect(
      posts.some(
        (entry) =>
          entry.command === Commands.preferencesSet &&
          (entry.payload as { key?: string; value?: string })?.key === "ui.long_option" &&
          (entry.payload as { value?: string })?.value === "v9",
      ),
    ).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
