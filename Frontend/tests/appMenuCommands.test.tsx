import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { BridgeProvider } from "../src/app/BridgeContext";
import { AppShell } from "../src/app/AppShell";
import { Events } from "../src/bridge/types";
import type { AppStateSnapshot, BridgeRequest } from "../src/bridge/types";

// Native macOS menu commands (Settings, Switch Profile, Sign Out) arrive over
// the bridge as `app.command` events. The shell decides what each one does:
// Settings / Switch Profile reach the home screen, Sign Out asks first.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function snapshot(stage: AppStateSnapshot["stage"]): AppStateSnapshot {
  const base: AppStateSnapshot = {
    schema: "app.state.v1",
    stage,
    server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
  };
  if (stage === "signIn" || stage === "profilePicker" || stage === "home") {
    base.account = {
      id: "a1",
      username: "laura",
      isAdministrator: false,
      canCurateMetadata: false,
    };
  }
  if (stage === "home") {
    base.profile = { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true };
  }
  return base;
}

function harness(stage: AppStateSnapshot["stage"]) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const mount = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <AppShell snapshot={snapshot(stage)} />
        </BridgeProvider>,
      );
    });
  };
  const command = async (name: "settings" | "switchProfile" | "signOut") => {
    await act(async () => {
      receive({
        event: Events.command,
        payload: { schema: "app.command.v1", command: name },
      });
    });
  };
  const cleanup = () => {
    act(() => root.unmount());
    document.body.innerHTML = "";
  };
  return { posts, receive, client, container, mount, command, cleanup };
}

describe("native menu commands", () => {
  it("asks for confirmation before signing out, and sends signOut on confirm", async () => {
    const h = harness("home");
    await h.mount();
    // The home screen loads its layout on mount; the menu command is what this
    // test watches for.
    expect(h.posts.some((request) => request.command === "signin.signOut")).toBe(false);
    expect(document.querySelector(".astrid-dialog")).toBeNull();

    await h.command("signOut");
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe("Sign out?");
    expect(h.posts.some((request) => request.command === "signin.signOut")).toBe(false);

    const confirm = document.querySelector(
      ".astrid-confirm__button[data-variant='destructive']",
    ) as HTMLButtonElement | null;
    expect(confirm).not.toBeNull();
    await act(async () => {
      confirm?.click();
    });
    // The dialog plays its exit transition before running the confirm action.
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(h.posts.some((request) => request.command === "signin.signOut")).toBe(true);
    h.cleanup();
  });

  it("opens Settings from the native menu command", async () => {
    const h = harness("home");
    await h.mount();
    expect(document.querySelector(".astrid-settings-overlay")).toBeNull();

    await h.command("settings");
    expect(document.querySelector(".astrid-settings-overlay")).not.toBeNull();
    h.cleanup();
  });

  it("sends profile.switch from the native menu command", async () => {
    const h = harness("home");
    await h.mount();
    expect(h.posts.some((request) => request.command === "profile.switch")).toBe(false);

    await h.command("switchProfile");
    expect(h.posts.some((request) => request.command === "profile.switch")).toBe(true);
    h.cleanup();
  });

  it("ignores home-screen commands on the connection screen", async () => {
    const h = harness("connection");
    await h.mount();
    await h.command("settings");
    await h.command("switchProfile");
    expect(document.querySelector(".astrid-settings-overlay")).toBeNull();
    expect(h.posts.some((request) => request.command === "profile.switch")).toBe(false);
    // Sign out has nothing to act on before a session exists.
    await h.command("signOut");
    expect(document.querySelector(".astrid-dialog")).toBeNull();
    h.cleanup();
  });
});
