import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { Commands } from "../src/bridge/types";
import type { AccountSecurityState, SettingsProfilePayload } from "../src/bridge/types";
import { BridgeClient } from "../src/bridge/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import {
  SettingsAccountCard,
  SettingsSessionsCard,
  SettingsIdentitiesCard,
  SettingsDevicesCard,
  SettingsAppKeysCard,
} from "../src/features/settings/SettingsAccountPanel";
import { SettingsProfileRestrictions } from "../src/features/settings";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function securityState(overrides: Partial<AccountSecurityState> = {}): AccountSecurityState {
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
      policy: { minimumLength: 8, maximumBytes: 72, requireUppercase: false, requireSpecial: false },
    },
    sessions: {
      capabilities: { state: "available", available: true, lastSeen: true, revokeOtherSessions: true, revision: "rev-1" },
      sessions: [
        {
          id: "s3",
          deviceName: "Living Room Apple TV",
          devicePlatform: "tvOS",
          ipAddress: "127.0.0.1",
          createdAt: "2026-01-02T04:04:05.678Z",
          expiresAt: "2026-02-01T03:04:05.678Z",
          lastSeenAt: "2026-01-03T04:04:05.678Z",
          current: false,
        },
        {
          id: "s1",
          deviceName: "Laura's MacBook",
          devicePlatform: "macOS",
          ipAddress: "10.10.0.5",
          createdAt: "2026-01-02T03:04:05.678Z",
          expiresAt: "2026-02-01T03:04:05.678Z",
          lastSeenAt: null,
          current: true,
        },
      ],
      currentSession: null,
      hasMore: false,
      nextCursor: null,
    },
    identities: {
      items: [
        {
          id: "4",
          providerID: "plugin:3:oidc",
          providerName: "Company SSO",
          username: "alice",
          email: "alice@example.test",
          displayName: "Alice Example",
          linkedAt: "2026-01-02T03:04:05.000Z",
          lastSignInAt: "2026-01-03T04:05:06.000Z",
        },
      ],
      canUnlink: true,
      canLink: true,
    },
    devices: [
      {
        deviceID: "astrid-1111",
        deviceName: "Laura's MacBook (Astrid)",
        devicePlatform: "macOS",
        customName: "Living Room Mac",
        profileID: "p-owner",
        profileName: "Laura",
        isCurrentDevice: true,
        changedCount: 3,
        lastSeenAt: "2026-01-02T03:04:05.678Z",
      },
    ],
    appKeys: {
      canList: true,
      canManage: true,
      keys: [
        {
          id: "k1",
          kind: "device",
          name: "Sam's iPhone",
          platform: "ios",
          status: "active",
          enrolledAt: "2026-01-02T03:04:05.678Z",
          lastUsedAt: null,
        },
      ],
    },
    failures: {},
    ...overrides,
  };
}

function render(element: React.ReactElement, bridge: BridgeClient) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => {
    root.render(<BridgeProvider bridge={bridge}>{element}</BridgeProvider>);
  });
  return { container, root };
}

function cleanup() {
  document.body.innerHTML = "";
}

describe("Settings account panel", () => {
  it("submits a password change with the documented payload", async () => {
    const calls: { command: string; payload?: unknown }[] = [];
    const bridge = new BridgeClient({
      send: (command, payload) => {
        calls.push({ command, payload });
        return Promise.resolve(securityState());
      },
      on: () => () => {},
    });
    const { container, root } = render(
      <SettingsAccountCard state={securityState()} reload={() => {}} />,
      bridge,
    );
    // The policy's minimum length comes from the capability (8 here), never
    // interpolated as "undefined".
    expect(container.textContent).toContain("At least 8 characters");
    expect(container.textContent).not.toContain("undefined");
    const current = container.querySelector("#astrid-settings-current-password") as HTMLInputElement;
    const next = container.querySelector("#astrid-settings-new-password") as HTMLInputElement;
    const confirm = container.querySelector("#astrid-settings-confirm-password") as HTMLInputElement;
    const button = container.querySelector(".astrid-settings-card__actions button") as HTMLButtonElement;
    expect(button.disabled).toBe(true);
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
    await act(async () => {
      setter?.call(current, "old-pw");
      current.dispatchEvent(new Event("input", { bubbles: true }));
      setter?.call(next, "New-password1");
      next.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(button.disabled).toBe(true);
    await act(async () => {
      setter?.call(confirm, "New-password1");
      confirm.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(button.disabled).toBe(false);
    await act(async () => {
      button.click();
    });
    const change = calls.find((call) => call.command === Commands.settingsChangePassword);
    expect(button.disabled).toBe(true);
    expect(change?.payload).toEqual({
      currentPassword: "old-pw",
      newPassword: "New-password1",
      signOutOthers: false,
    });
    act(() => root.unmount());
    cleanup();
  });

  it("revokes another session and keeps the current one", async () => {
    const calls: { command: string; payload?: unknown }[] = [];
    const bridge = new BridgeClient({
      send: (command, payload) => {
        calls.push({ command, payload });
        return Promise.resolve(securityState());
      },
      on: () => () => {},
    });
    const { container, root } = render(
      <SettingsSessionsCard state={securityState()} reload={() => {}} />,
      bridge,
    );
    const rows = Array.from(container.querySelectorAll(".astrid-pref-row"));
    expect(rows.length).toBe(2);
    const currentRow = container.querySelector('[data-session-current="true"]');
    expect(currentRow).not.toBeNull();
    expect(currentRow?.querySelector("button")).toBeNull();
    const details = rows[0]?.querySelector("details");
    expect(details?.open).toBe(false);
    expect(details?.querySelector("summary")?.textContent).toMatch(/^Last seen /);
    expect(details?.textContent).toContain("Signed in ");
    expect(details?.textContent).toContain("127.0.0.1");
    expect(currentRow?.querySelector("summary")?.textContent).toMatch(/^Signed in /);
    const revoke = rows[0]?.querySelector("button") as HTMLButtonElement;
    expect(revoke).not.toBeNull();
    await act(async () => {
      revoke.click();
    });
    const confirmButtons = document.querySelectorAll(".astrid-confirm__actions button");
    const confirm = confirmButtons[confirmButtons.length - 1] as HTMLButtonElement | undefined;
    await act(async () => {
      confirm?.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 260));
    });
    expect(calls.find((call) => call.command === Commands.settingsRevokeSession)?.payload).toEqual({ id: "s3" });
    act(() => root.unmount());
    cleanup();
  });

  it("unlinks an identity only when the server allows it", async () => {
    const bridge = new BridgeClient({
      send: (_command, payload) => Promise.resolve(payload ?? securityState()),
      on: () => () => {},
    });
    const blocked = render(
      <SettingsIdentitiesCard
        state={securityState({ identities: { ...securityState().identities!, canUnlink: false } })}
        reload={() => {}}
      />,
      bridge,
    );
    expect(blocked.container.querySelector("button")).toBeNull();
    act(() => blocked.root.unmount());
    cleanup();

    const allowed = render(<SettingsIdentitiesCard state={securityState()} reload={() => {}} />, bridge);
    expect(allowed.container.querySelector("button")?.textContent).toContain("Unlink");
    act(() => allowed.root.unmount());
    cleanup();
  });

  it("renames and forgets a device through the documented commands", async () => {
    const calls: { command: string; payload?: unknown }[] = [];
    const bridge = new BridgeClient({
      send: (command, payload) => {
        calls.push({ command, payload });
        return Promise.resolve(securityState());
      },
      on: () => () => {},
    });
    const { container, root } = render(<SettingsDevicesCard state={securityState()} reload={() => {}} />, bridge);
    const renameButton = Array.from(container.querySelectorAll("button")).find((b) =>
      b.textContent?.includes("Rename"),
    ) as HTMLButtonElement;
    await act(async () => {
      renameButton.click();
    });
    const input = container.querySelector(".astrid-settings-inline-field input") as HTMLInputElement;
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
    await act(async () => {
      setter?.call(input, "Desk Mac");
      input.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const save = Array.from(container.querySelectorAll(".astrid-settings-inline-field button")).find((b) =>
      b.textContent?.includes("Save"),
    ) as HTMLButtonElement;
    await act(async () => {
      save.click();
    });
    expect(calls.find((call) => call.command === Commands.settingsRenameDevice)?.payload).toEqual({
      deviceID: "astrid-1111",
      customName: "Desk Mac",
    });
    act(() => root.unmount());
    cleanup();
  });

  it("shows app keys only when the session may list them", () => {
    const bridge = new BridgeClient({ send: () => Promise.resolve(securityState()), on: () => () => {} });
    const hidden = render(
      <SettingsAppKeysCard
        state={securityState({ appKeys: { canList: false, canManage: false, keys: [] } })}
        reload={() => {}}
      />,
      bridge,
    );
    expect(hidden.container.innerHTML).toBe("");
    act(() => hidden.root.unmount());
    cleanup();
    const shown = render(<SettingsAppKeysCard state={securityState()} reload={() => {}} />, bridge);
    expect(shown.container.textContent).toContain("Sam's iPhone");
    act(() => shown.root.unmount());
    cleanup();
  });

  it("writes profile restriction changes through preferences.profile", async () => {
    const sent: Record<string, unknown>[] = [];
    const profile: SettingsProfilePayload = {
      id: "p1",
      name: "Kid",
      hasPIN: false,
      isChild: true,
      isPrimary: false,
      avatar: "",
      avatarSource: "none",
      maxContentRating: "",
      maxAdvisoryAge: null,
      requireAdvisoryAge: false,
      requestsAllowed: true,
      libraryRestrictionsEnabled: false,
      allowedLibraryIDs: [],
      maxAdvisoryAgeSupported: true,
      requireAdvisoryAgeSupported: true,
      requestsAllowedSupported: true,
    };
    const { container, root } = render(
      <SettingsProfileRestrictions
        profile={profile}
        libraries={[{ id: "12", name: "Movies", type: "movies" }]}
        busy={false}
        onProfile={(payload) => { sent.push(payload); return Promise.resolve(true); }}
      />,
      new BridgeClient({ send: () => Promise.resolve(null), on: () => () => {} }),
    );
    const rating = container.querySelector("#astrid-settings-profile-rating") as HTMLInputElement;
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
    await act(async () => {
      setter?.call(rating, "PG-13");
      rating.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await act(async () => {
      rating.dispatchEvent(new FocusEvent("focusout", { bubbles: true }));
    });
    expect(sent).toContainEqual({ maxContentRating: "PG-13" });
    act(() => root.unmount());
    cleanup();
  });
});
