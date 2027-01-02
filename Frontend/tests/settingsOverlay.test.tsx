import { restrictions } from "./restrictionsFixture";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import type { AccountSecurityState, BridgeRequest, PreferencesState } from "../src/bridge/types";
import { Commands, Events } from "../src/bridge/types";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { BridgeProvider } from "../src/app/BridgeContext";
import { SettingsOverlay, SettingsPanel } from "../src/features/settings";

// The full-screen Settings sheet: portalled over the window, a fixed dark
// sidebar, and an independently scrolling
// content pane whose section follows the selected navigation item.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  localStorage.removeItem("astrid.settings.section");
  localStorage.removeItem("astrid.settings.group.account");
  vi.useRealTimers();
});

/** Advances past the close transition before the caller unmounts the overlay. */
async function finishClose() {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(300);
  });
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
    vi.useFakeTimers();
    let closed = false;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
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
    await finishClose();
    expect(closed).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("closes when the backdrop is clicked, but not when the dialog is clicked", async () => {
    vi.useFakeTimers();
    let closed = false;
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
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
    await finishClose();
    expect(closed).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("does not close while a write is pending, then closes once it settles", async () => {
    vi.useFakeTimers();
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
    // Switch to Interface and toggle its boolean setting (the first switch).
    const nav = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    const appearance = nav.find(
      (item) => item.textContent === "Appearance" && item.closest('[aria-label="Settings"]'),
    ) as HTMLButtonElement;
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
    expect(document.querySelector(".astrid-settings__saving")?.textContent).toBe("Saving…");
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
    await finishClose();
    expect(closed).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it.each([
    { name: "sends a switch's latest position once the running write is done", fails: false },
    { name: "drops a failed write the viewer has already reversed", fails: true },
  ])("$name", async ({ fails }) => {
    localStorage.setItem("astrid.settings.section", "appearance");
    const sent: unknown[] = [];
    const answers: (() => void)[] = [];
    const answer = (value: boolean) => {
      const next = state();
      next.groups[0]!.items[1]!.value = value;
      return next;
    };
    const bridge = new BridgeClient({
      send: (command, payload) => {
        if (command !== Commands.preferencesSet)
          return Promise.resolve(
            command === Commands.settingsAccount ? accountSecurity() : state(),
          );
        const { value } = payload as { value: boolean };
        sent.push(value);
        return new Promise((resolve, reject) =>
          answers.push(() => (fails ? reject({ message: "No." }) : resolve(answer(value)))),
        );
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () =>
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      ),
    );
    const row = container.querySelector('[data-key="ui.reduce_motion"]')!;
    const toggle = row.querySelector<HTMLButtonElement>('[role="switch"]')!;
    const press = () => act(async () => toggle.click());
    await press();
    expect(toggle.disabled).toBe(false);
    await press();
    expect(toggle.getAttribute("aria-checked")).toBe("false");
    expect(sent).toEqual([true]);

    await act(async () => answers[0]!());
    expect(toggle.getAttribute("aria-checked")).toBe("false");
    expect(sent).toEqual(fails ? [true] : [true, false]);
    if (!fails) await act(async () => answers[1]!());
    expect(toggle.getAttribute("aria-checked")).toBe("false");
    expect(row.querySelector('[role="alert"]')).toBeNull();
    expect(row.querySelector(".astrid-settings__saving")).toBeNull();
    await act(async () => root.unmount());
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
    // Keep the current profile selected when the sheet opens.
    const items = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    expect(items).toHaveLength(14);
    const glyphs = items.map((item) => item.querySelector("svg")?.innerHTML);
    expect(glyphs.every(Boolean)).toBe(true);
    expect(new Set(glyphs).size).toBe(items.length);
    expect(items.map((item) => item.textContent)).not.toContain("Sidebar");
    const profileIndex = items.findIndex((item) => item.textContent === "Profile");
    expect(items[profileIndex]?.getAttribute("data-selected")).toBe("true");
    expect(items[profileIndex]?.getAttribute("aria-current")).toBe("page");
    expect(document.querySelector(".astrid-settings__section-title")?.textContent).toBe("Profile");
    const accountIndex = items.findIndex((item) => item.textContent === "Account & Security");
    expect(accountIndex).toBeGreaterThan(items.findIndex((item) => item.textContent === "Devices"));

    // Selecting Appearance moves the selection and changes the content.
    const appearanceIndex = items.findIndex(
      (item) => item.textContent === "Appearance" && item.closest('[aria-label="Settings"]'),
    );
    await act(async () => {
      (items[appearanceIndex] as HTMLButtonElement).click();
    });
    const after = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    expect(after[appearanceIndex]?.getAttribute("data-selected")).toBe("true");
    expect(after[appearanceIndex]?.getAttribute("aria-current")).toBe("page");
    expect(after[profileIndex]?.hasAttribute("aria-current")).toBe(false);
    expect(after[profileIndex]?.getAttribute("data-selected")).toBeNull();
    expect(document.querySelector(".astrid-settings__section-title")?.textContent).toBe(
      "Appearance",
    );
    const theme = document.querySelector('[data-key="ui.theme"]');
    expect(theme?.querySelector("select")?.value).toBe("dark");
    expect(theme?.querySelector('[aria-label="Reset Theme for this profile"]')).not.toBeNull();
    expect(localStorage.getItem("astrid.settings.section")).toBe("appearance");
    // The content is inside the scrolling region; the sidebar is outside it.
    const region = document.querySelector(".astrid-settings__content");
    expect(region?.querySelector(".astrid-settings__section-title")).not.toBeNull();
    expect(region?.querySelector(".astrid-settings__sidebar")).toBeNull();
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("restores the last selected section and collapsed groups without storing profile details", async () => {
    localStorage.setItem("astrid.settings.section", "interface");
    localStorage.setItem("astrid.settings.group.account", "closed");
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () =>
      root.render(
        <BridgeProvider bridge={stubBridge()}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      ),
    );
    expect(container.querySelector('[data-key="ui.theme"]')).not.toBeNull();
    expect(container.querySelector('[aria-label="Account"] .astrid-settings__nav-item')).toBeNull();
    expect(container.querySelector("kbd")?.textContent).toBe("⌘F");
    act(() => root.unmount());
  });

  it("shows a rejected preference inline and keeps the control enabled for retry", async () => {
    localStorage.setItem("astrid.settings.section", "interface");
    const data = state();
    data.groups[0]!.items[1]!.writeError = "Unable to save the preference.";
    const bridge = new BridgeClient({
      send: (command) =>
        Promise.resolve(command === Commands.settingsAccount ? accountSecurity() : data),
      on: () => () => {},
    });
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () =>
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} />
        </BridgeProvider>,
      ),
    );
    const row = container.querySelector('[data-key="ui.reduce_motion"]');
    expect(row?.querySelector('[role="alert"]')?.textContent).toContain(
      "Unable to save the preference.",
    );
    expect(row?.querySelector<HTMLButtonElement>('[role="switch"]')?.disabled).toBe(false);
    act(() => root.unmount());
  });

  it("renders Mac controls from the cached snapshot while Silo is still loading", async () => {
    localStorage.setItem("astrid.settings.section", "account");
    const cached = state();
    cached.loading = "idle";
    const item = cached.groups[0]!.items[1]!;
    cached.groups[0]!.items = [{ ...item, key: "astrid.posterGlow", writeScope: "client_local" }];
    const bridge = new BridgeClient({
      send: (command, payload) => {
        if (command === Commands.preferencesState) {
          return (payload as { cachedOnly?: boolean }).cachedOnly
            ? Promise.resolve(cached)
            : new Promise(() => {});
        }
        return Promise.resolve(accountSecurity());
      },
      on: () => () => {},
    });
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () =>
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} serverUnavailable />
        </BridgeProvider>,
      ),
    );
    const row = container.querySelector('[data-key="astrid.posterGlow"]');
    expect(row?.textContent).toContain("Poster glow");
    expect(row?.closest("[inert]")).toBeNull();
    act(() => root.unmount());
  });

  it("keeps Mac controls editable beside locked profile controls in the same topic", async () => {
    localStorage.setItem("astrid.settings.section", "appearance");
    const data = state();
    const items = data.groups[0]!.items;
    items.push({ ...items[1]!, key: "astrid.posterGlow", writeScope: "client_local" });
    const bridge = new BridgeClient({
      send: (command) =>
        Promise.resolve(command === Commands.settingsAccount ? accountSecurity() : data),
      on: () => () => {},
    });
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () =>
      root.render(
        <BridgeProvider bridge={bridge}>
          <SettingsPanel onClose={() => {}} serverUnavailable />
        </BridgeProvider>,
      ),
    );
    expect(
      Array.from(
        container.querySelectorAll(".astrid-settings__subheading"),
        (heading) => heading.textContent,
      ),
    ).toEqual(["On this Mac", "Silo Profile"]);
    expect(container.querySelector(".astrid-settings__subheading svg")).not.toBeNull();
    expect(
      container.querySelector('[data-key="astrid.posterGlow"]')?.closest("[inert]"),
    ).toBeNull();
    expect(container.querySelector('[data-key="ui.theme"]')?.closest("[inert]")).not.toBeNull();
    act(() => root.unmount());
  });

  it("retains the last connection result through a pending check and follows newer native events", async () => {
    const checks: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => {
      if (request.command === Commands.connectionCheck) {
        checks.push(request);
        if (checks.length === 1) {
          receive({ id: request.id, ok: true, result: { connected: true } });
        }
        return;
      }
      receive({
        id: request.id,
        ok: true,
        result: request.command === Commands.settingsAccount ? accountSecurity() : state(),
      });
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    try {
      await act(async () =>
        root.render(
          <BridgeProvider bridge={new BridgeClient(bridge)}>
            <SettingsPanel onClose={() => {}} initialSection="server" />
          </BridgeProvider>,
        ),
      );
      const button = container.querySelector<HTMLButtonElement>(".astrid-server-check button")!;
      const result = (status: string) =>
        container.querySelector(`.astrid-server-check [data-status="${status}"]`);

      await act(async () => button.click());
      const success = result("success");
      expect(success?.textContent).toBe("Connected to Silo.");
      expect(button.hasAttribute("aria-busy")).toBe(false);

      button.focus();
      await act(async () => {
        button.click();
        button.click();
      });
      expect(checks).toHaveLength(2);
      expect(result("success")).toBe(success);
      expect(document.activeElement).toBe(button);
      expect(button.getAttribute("aria-disabled")).toBe("true");
      await act(async () =>
        receive({
          id: checks[1]!.id,
          ok: false,
          error: { code: "internal_error", message: "Bridge error" },
        }),
      );
      const failure = result("failed");
      expect(failure?.textContent).toBe("Couldn’t connect to Silo. Try again.");

      await act(async () => button.click());
      expect(result("failed")).toBe(failure);
      await act(async () =>
        receive({
          event: Events.connectionRestored,
          payload: { playbackReacquired: false },
        }),
      );
      expect(result("success")).not.toBeNull();
      await act(async () => receive({ id: checks[2]!.id, ok: true, result: { connected: false } }));
      expect(result("success")).not.toBeNull();
      expect(button.hasAttribute("aria-busy")).toBe(false);
      expect(container.querySelector(".astrid-server-check button")).toBe(button);
    } finally {
      act(() => root.unmount());
      container.remove();
    }
  });

  it("keeps loaded server settings readable but locked while offline", async () => {
    const bridge = new BridgeClient({
      send: (command) =>
        Promise.resolve(command === Commands.settingsAccount ? accountSecurity() : state()),
      on: () => () => {},
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const render = (serverUnavailable: boolean) =>
      act(async () =>
        root.render(
          <BridgeProvider bridge={bridge}>
            <SettingsPanel onClose={() => {}} serverUnavailable={serverUnavailable} />
          </BridgeProvider>,
        ),
      );
    await render(false);
    await render(true);
    const card = document.querySelector(".astrid-settings-profile-card, .astrid-settings-card")!;
    expect(card.closest("[inert]")).not.toBeNull();
    const banner = document.querySelector(".astrid-connection-banner")!;
    expect(banner.querySelector("[role=status]")?.textContent).toBe("Connection lost");
    expect(banner.querySelector("button")).toBeNull();
    expect(document.querySelector(".astrid-settings__connection-detail")?.textContent).toBe(
      "Server settings are read-only.",
    );
    await render(false);
    expect(document.querySelector(".astrid-settings__remote[inert]")).toBeNull();
    expect(document.querySelector(".astrid-connection-banner")).toBeNull();
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("shows ranked setting names with their section and accessible keyboard selection", async () => {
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
    const search = document.querySelector(".astrid-settings__search input") as HTMLInputElement;
    expect(search).not.toBeNull();
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
      setter?.call(search, "theme");
      search.dispatchEvent(new Event("input", { bubbles: true }));
    });
    // The exact preference ranks above the theme music description.
    const items = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
    expect(items.map((item) => item.textContent)).toEqual(["ThemeAppearance", "Audio"]);
    expect(items[0]?.querySelector("small")?.textContent).toBe("Appearance");
    expect(search.getAttribute("aria-activedescendant")).toBe(items[0]?.id);
    expect(items[0]?.getAttribute("aria-selected")).toBe("true");
    expect(document.querySelector('[data-key="ui.reduce_motion"]')).toBeNull();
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
    const search = document.querySelector(".astrid-settings__search input") as HTMLInputElement;
    const setQuery = async (value: string) => {
      await act(async () => {
        const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
        setter?.call(search, value);
        search.dispatchEvent(new Event("input", { bubbles: true }));
      });
    };

    await setQuery("no-such-setting");
    expect(document.querySelector(".astrid-settings__search button")).not.toBeNull();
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
      ".astrid-settings__search button",
    ) as HTMLButtonElement | null;
    expect(clearField).not.toBeNull();
    act(() => clearField?.click());
    expect(search.value).toBe("");
    expect(document.activeElement).toBe(search);
    expect(document.querySelectorAll(".astrid-settings__nav-item")).toHaveLength(sectionCount);

    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("groups the sidebar by topic, profile, account and server", async () => {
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
    expect(headings).toEqual(["Settings", "Laura · Profile", "Account", "Server"]);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("keeps the preferred language in Always on and saves device fallback None explicitly", async () => {
    const preferences = state();
    const preferred = {
      key: "playback.subtitle_language",
      title: "Preferred subtitle language",
      detail: "",
      category: "subtitles",
      kind: "language",
      options: [{ value: "en", label: "English" }],
      value: "en",
      defaultValue: null,
      unsetLabel: "None",
      isSet: true,
      source: "profile",
      writeScope: "profile",
      isWriting: false,
    };
    const fallback = {
      ...preferred,
      key: "playback.subtitle_fallback_language",
      title: "Fallback subtitle language",
      source: "profile_device",
      writeScope: "profile_device",
    };
    preferences.groups.push({
      id: "subtitles",
      title: "Subtitles",
      items: [
        {
          ...preferred,
          key: "playback.subtitle_mode",
          title: "Subtitle mode",
          kind: "enum",
          options: [{ value: "always", label: "Always on" }],
          value: "always",
        },
        preferred,
        fallback,
      ],
    });
    const posts: { command: string; payload?: unknown }[] = [];
    const bridge = new BridgeClient({
      send: (command, payload) => {
        if (command === Commands.preferencesSet || command === Commands.preferencesReset) {
          posts.push({ command, payload });
        }
        if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
        return Promise.resolve(preferences);
      },
      on: () => () => {},
    });
    const container = document.body.appendChild(document.createElement("div"));
    const root = createRoot(container);
    try {
      await act(async () =>
        root.render(
          <BridgeProvider bridge={bridge}>
            <SettingsPanel onClose={() => {}} />
          </BridgeProvider>,
        ),
      );
      const nav = Array.from(
        document.querySelectorAll<HTMLButtonElement>(".astrid-settings__nav-item"),
      );
      await act(async () => nav.find((item) => item.textContent === "Subtitles")?.click());
      const chooseNone = async (key: string) => {
        const picker = document.querySelector<HTMLButtonElement>(
          `[data-key="${key}"] button[aria-haspopup="dialog"]`,
        );
        await act(async () => picker?.click());
        const options = Array.from(document.querySelectorAll<HTMLElement>('[role="option"]'));
        const none = options.find((option) => option.textContent === "None");
        expect(none).toBeDefined();
        await act(async () => none?.click());
      };
      await chooseNone(preferred.key);
      const preferredReset = document.querySelector<HTMLButtonElement>(
        `[data-key="${preferred.key}"] .astrid-settings__reset`,
      );
      expect(preferredReset).toBeDefined();
      await act(async () => preferredReset?.click());
      expect(posts).toEqual([]);
      expect(document.body.textContent).toContain(
        "Choose a preferred subtitle language to use Always on.",
      );
      await chooseNone(fallback.key);
      expect(posts).toEqual([
        { command: Commands.preferencesSet, payload: { key: fallback.key, value: null } },
      ]);
      const fallbackReset = document.querySelector<HTMLButtonElement>(
        `[data-key="${fallback.key}"] .astrid-settings__reset`,
      );
      expect(fallbackReset).toBeDefined();
      await act(async () => fallbackReset?.click());
      expect(posts).toEqual([
        { command: Commands.preferencesSet, payload: { key: fallback.key, value: null } },
        { command: Commands.preferencesReset, payload: { key: fallback.key } },
      ]);
    } finally {
      act(() => root.unmount());
      container.remove();
    }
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
    const appearanceIndex = items.findIndex(
      (item) => item.textContent === "Appearance" && item.closest('[aria-label="Settings"]'),
    );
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
      ".astrid-searchable-select__search input",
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
    const clear = document.querySelector<HTMLButtonElement>(
      ".astrid-searchable-select__search button",
    );
    expect(clear).not.toBeNull();
    await act(async () => clear?.click());
    expect(search?.value).toBe("");
    // The stored unsupported value explains that English is shown instead.
    expect(row?.textContent ?? "").toContain("so it uses English");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("keeps Title art in Mac Appearance with an explicit device scope", async () => {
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
    const mac = items.find(
      (item) => item.textContent === "Appearance" && item.closest('[aria-label="Settings"]'),
    ) as HTMLButtonElement;
    await act(async () => mac.click());
    const row = document.querySelector('[data-key="ui.title_art"]');
    expect(row?.closest("section")?.getAttribute("aria-label")).toBe("Saved by Silo");
    expect(row?.querySelectorAll(".astrid-settings__scope-label svg")).toHaveLength(2);
    const choices = row?.querySelectorAll<HTMLButtonElement>(".astrid-segmented__option");
    expect(choices?.[1]?.getAttribute("aria-pressed")).toBe("true");
    await act(async () => choices?.[0]?.click());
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
    expect(document.querySelector('[data-setting="channelLogos"]')).toBeNull();
    const tv = items.find((item) => item.textContent === "Live TV") as HTMLButtonElement;
    await act(async () => tv.click());
    const logos = document.querySelector('[data-setting="channelLogos"]');
    expect(logos?.closest("section")?.getAttribute("aria-label")).toBe("On this Mac");
    expect(logos?.textContent).toContain("Use channel logos");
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
    const appearanceIndex = items.findIndex(
      (item) => item.textContent === "Appearance" && item.closest('[aria-label="Settings"]'),
    );
    await act(async () => {
      (items[appearanceIndex] as HTMLButtonElement).click();
    });
    const row = document.querySelector('[data-key="ui.long_option"]');
    expect(row).not.toBeNull();
    const trigger = row!.querySelector<HTMLButtonElement>(".astrid-searchable-select__trigger");
    expect(trigger).not.toBeNull();
    await act(async () => trigger?.click());
    const search = document.querySelector<HTMLInputElement>(
      ".astrid-searchable-select__search input",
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
