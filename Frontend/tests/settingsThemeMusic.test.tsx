import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import type { AccountSecurityState, PreferencesState } from "../src/bridge/types";
import { Commands, Events } from "../src/bridge/types";
import { BridgeClient } from "../src/bridge/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { SettingsOverlay } from "../src/features/settings";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function accountSecurity(): AccountSecurityState {
  return {
    devices: [],
    failures: {},
  };
}

function preferenceItem(key: string, title: string, detail: string, value: boolean) {
  return {
    key,
    title,
    detail,
    category: "playback",
    kind: "boolean",
    options: [],
    value,
    defaultValue: false,
    isSet: value,
    source: value ? "profile" : "default",
    writeScope: "profile",
    isWriting: false,
  };
}

function state(capability?: PreferencesState["themeSongsCapability"]): PreferencesState {
  return {
    schema: "settings.state.v1",
    loading: "loaded",
    accountName: "laura",
    accountEmail: "laura@example.com",
    role: "admin",
    groups: [
      {
        id: "audio",
        title: "Audio",
        items: [
          preferenceItem(
            "playback.audio_language",
            "Preferred audio language",
            "Choose which spoken language Silo plays first.",
            false,
          ),
        ],
      },
      {
        id: "playback",
        title: "Playback",
        items: [
          // The manifest declares both theme keys under `playback`; native
          // places them in the Audio section.
        ],
      },
    ],
    profilePhotoCategories: [],
    profilePhotoUploadEnabled: false,
    farmProfilePhotosSupported: true,
    isUpdatingProfile: false,
    themeSongsCapability: capability,
    isSyncing: false,
  };
}

/** The native state after the Audio section owns the theme-music keys. */
function stateWithThemeKeys(
  capability?: PreferencesState["themeSongsCapability"],
): PreferencesState {
  const base = state(capability);
  const themeKeys = [
    preferenceItem(
      "ui.theme_music_enabled",
      "Theme music",
      "Play local theme music while browsing movie and show detail pages.",
      false,
    ),
    preferenceItem(
      "ui.theme_music_loop",
      "Loop theme music",
      "Repeat theme music while the detail page stays open.",
      false,
    ),
  ];
  return {
    ...base,
    groups: base.groups.map((group) =>
      group.id === "audio" ? { ...group, items: [...group.items, ...themeKeys] } : group,
    ),
  };
}

afterEach(() => {
  document.body.innerHTML = "";
});

async function openAudio(initial: PreferencesState, section = "Audio") {
  let playbackState: ((payload: unknown) => void) | undefined;
  const volumes: unknown[] = [];
  const written: { key: string; value: unknown }[] = [];
  const bridge = new BridgeClient({
    send: (command, payload) => {
      if (command === Commands.playbackGetVolume) return Promise.resolve(0.42);
      if (command === Commands.playbackSetVolume) {
        volumes.push(payload);
        return Promise.resolve();
      }
      if (command === Commands.settingsAccount) return Promise.resolve(accountSecurity());
      if (command === Commands.preferencesSet) {
        const body = payload as { key: string; value: unknown };
        written.push(body);
        return Promise.resolve({
          ...initial,
          groups: initial.groups.map((group) => ({
            ...group,
            items: group.items.map((item) =>
              item.key === body.key
                ? { ...item, value: body.value, isSet: true, source: "profile" }
                : item,
            ),
          })),
        });
      }
      return Promise.resolve(initial);
    },
    on: (event, handler) => {
      if (event === Events.playbackState) playbackState = handler;
      return () => {
        if (playbackState === handler) playbackState = undefined;
      };
    },
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={bridge}>
        <SettingsOverlay onClose={() => {}} />
      </BridgeProvider>,
    );
  });
  const nav = Array.from(document.querySelectorAll(".astrid-settings__nav-item"));
  const audio = nav.find((item) => item.textContent === section) as HTMLButtonElement;
  await act(async () => {
    audio.click();
  });
  return { written, root, volumes, playbackState };
}

describe("Settings volume", () => {
  it("keeps volume first and follows mini player changes while preferences are unavailable", async () => {
    const { root, volumes, playbackState } = await openAudio(
      {
        ...state(),
        loading: "failed",
        failure: { kind: "unreachable", canRetry: true, title: "Offline", message: "Unavailable" },
      },
      "Audio",
    );
    const slider = document.querySelector<HTMLInputElement>('.astrid-pref-row input[type="range"]');
    expect(slider?.value).toBe("42");
    expect(slider?.style.getPropertyValue("--slider-fill")).toBe("42%");
    act(() => playbackState?.({ mode: "mini", volume: 0.7, isMuted: true }));
    expect(slider?.value).toBe("0");
    expect(slider?.style.getPropertyValue("--slider-fill")).toBe("0%");
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
      setter?.call(slider, "65");
      slider?.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(volumes).toEqual([{ volume: 0.65 }]);
    act(() => playbackState?.({ mode: "mini", volume: 0.8, isMuted: false }));
    expect(slider?.value).toBe("80");
    expect(slider?.style.getPropertyValue("--slider-fill")).toBe("80%");
    act(() => root.unmount());
  });
});

describe("Settings theme music", () => {
  it("shows the theme music switches in Audio and writes them to the server", async () => {
    const { written, root } = await openAudio(
      stateWithThemeKeys({
        state: "available",
        allowed: true,
        delivery: "routed",
        transcode: true,
        clusterRouting: true,
        grantLifetimeSeconds: 300,
        revision: "r1",
      }),
    );
    const text = document.body.textContent ?? "";
    expect(text).toContain("Theme music");
    expect(text).toContain("Loop theme music");
    expect(text).not.toContain("Theme music unavailable");
    const rows = Array.from(document.querySelectorAll(".astrid-pref-row"));
    expect(document.querySelector('input[type="range"][aria-label="Volume"]')).not.toBeNull();
    const themeRow = document.querySelector('[data-key="ui.theme_music_enabled"]');
    expect(themeRow?.textContent).toContain("Place your own theme.mp3");
    expect(themeRow?.textContent).toContain("inside a TV show or movie folder");
    const loopRow = rows.find((row) => row.textContent?.includes("Loop theme music")) as
      | HTMLElement
      | undefined;
    const toggle = loopRow?.querySelector("[role=switch]") as HTMLButtonElement | null;
    expect(toggle).not.toBeNull();
    await act(async () => {
      toggle?.click();
    });
    expect(written).toEqual([{ key: "ui.theme_music_loop", value: true }]);
    act(() => root.unmount());
  });

  it("says when the server cannot serve theme music to this profile", async () => {
    const { root } = await openAudio(
      stateWithThemeKeys({
        state: "disabled",
        allowed: true,
        delivery: "local_direct_play",
        transcode: false,
        clusterRouting: false,
        grantLifetimeSeconds: 300,
        revision: "r1",
      }),
    );
    expect(document.body.textContent ?? "").toContain("Theme music unavailable");
    act(() => root.unmount());
  });
});
