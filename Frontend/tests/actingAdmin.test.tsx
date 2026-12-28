import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { AppShell } from "../src/app/AppShell";
import type { AppStateSnapshot, BridgeRequest } from "../src/bridge/types";
import { isActingAdmin } from "../src/utils/actingAdmin";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

// Silo's acting-admin policy, copied from its web client: admin powers belong
// to the admin account's primary (household parent) profile only. Every other
// profile on an admin's account is a regular viewer. Admin options (the server
// activity button, the link to the server's admin page) are hidden there so
// they never leak that admin-only information exists.
describe("isActingAdmin", () => {
  it("is true only for an administrator on the primary profile", () => {
    expect(isActingAdmin({ isAdministrator: true }, { isPrimary: true })).toBe(true);
    expect(isActingAdmin({ isAdministrator: true }, { isPrimary: false })).toBe(false);
    expect(isActingAdmin({ isAdministrator: false }, { isPrimary: true })).toBe(false);
    expect(isActingAdmin({ isAdministrator: false }, { isPrimary: false })).toBe(false);
  });

  it("keeps admin powers with no profile selected, as the server does", () => {
    expect(isActingAdmin({ isAdministrator: true }, null)).toBe(true);
    expect(isActingAdmin({ isAdministrator: true }, undefined)).toBe(true);
    expect(isActingAdmin({ isAdministrator: false }, undefined)).toBe(false);
  });
});

function homeSnapshot(isAdministrator: boolean, isPrimary: boolean): AppStateSnapshot {
  return {
    schema: "app.state.v1",
    stage: "home",
    server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
    account: { id: "a1", username: "laura", isAdministrator, canCurateMetadata: false },
    profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary },
  };
}

const HOME_STATE = {
  schema: "home.state.v1",
  loading: "loaded",
  libraries: [],
  rows: [],
  featured: [],
};

async function mountShell(snapshot: AppStateSnapshot) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    if (request.command === "app.getState") {
      receive({ id: request.id, ok: true, result: snapshot });
    } else if (request.command === "window.getFullScreen") {
      receive({ id: request.id, ok: true, result: true });
    } else if (request.command === "admin.activity") {
      receive({
        id: request.id,
        ok: true,
        result: {
          schema: "admin.activity.v1",
          available: true,
          streams: [
            {
              mediaTitle: "Half Loop",
              mediaType: "episode",
              seriesTitle: "Severance",
              seasonNumber: 1,
              episodeNumber: 2,
              isPaused: false,
              detail: "Severance · S1 E2",
            },
          ],
          jobs: [],
          watchingCount: 1,
        },
      });
    } else if (request.command === "home.layout") {
      receive({ id: request.id, ok: true, result: HOME_STATE });
    } else if (request.command === "metadata.capabilities") {
      receive({ id: request.id, ok: true, result: { canCurate: false } });
    } else {
      receive({ id: request.id, ok: true, result: {} });
    }
  });
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={client}>
        <AppShell snapshot={snapshot} />
      </BridgeProvider>,
    );
  });
  return {
    container,
    receive,
    posts,
    cleanup: () => {
      act(() => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

it("keeps branding, search and profile controls together above the sidebar", async () => {
  const shell = await mountShell(homeSnapshot(false, false));
  try {
    const bar = shell.container.querySelector(".astrid-main > header");
    expect(bar?.querySelector('img[alt="Astrid"]')).toBeTruthy();
    expect(bar?.querySelector(".astrid-global-search")).toBeTruthy();
    expect(bar?.querySelector(".astrid-toolbar__account")).toBeTruthy();
    expect(bar?.querySelector(".astrid-toolbar__toggle")).toBeTruthy();
    expect(bar?.nextElementSibling?.matches("nav.astrid-sidebar")).toBe(true);
  } finally {
    shell.cleanup();
  }
});

describe("server activity and admin options follow the acting-admin policy", () => {
  it("follows the host window on ordinary profiles too", async () => {
    const shell = await mountShell(homeSnapshot(false, false));
    const button = shell.container.querySelector(".astrid-toolbar__fullscreen");
    expect(button?.getAttribute("aria-label")).toBe("Exit Full Screen");
    act(() => shell.receive({ event: "window.fullScreenChanged", payload: false }));
    expect(button?.getAttribute("aria-label")).toBe("Enter Full Screen");
    shell.cleanup();
  });

  it("shows the activity button only for an admin on the primary profile", async () => {
    const acting = await mountShell(homeSnapshot(true, true));
    expect(acting.container.querySelector(".astrid-activity")).not.toBeNull();
    // The live stream is listed by the button's count pill.
    expect(acting.container.querySelector(".astrid-activity-button__pill")?.textContent).toBe("1");
    acting.cleanup();

    const nonPrimary = await mountShell(homeSnapshot(true, false));
    expect(nonPrimary.container.querySelector(".astrid-activity")).toBeNull();
    expect(nonPrimary.posts.some((request) => request.command === "admin.activity")).toBe(false);
    nonPrimary.cleanup();

    const regular = await mountShell(homeSnapshot(false, true));
    expect(regular.container.querySelector(".astrid-activity")).toBeNull();
    expect(regular.posts.some((request) => request.command === "admin.activity")).toBe(false);
    regular.cleanup();
  });

  it("hides the activity button when the server refuses the acting-admin read", async () => {
    const snapshot = homeSnapshot(true, true);
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => {
      posts.push(request);
      if (request.command === "admin.activity") {
        receive({
          id: request.id,
          ok: true,
          result: {
            schema: "admin.activity.v1",
            available: false,
            streams: [],
            jobs: [],
            watchingCount: 0,
          },
        });
      } else if (request.command === "home.layout") {
        receive({ id: request.id, ok: true, result: HOME_STATE });
      } else {
        receive({ id: request.id, ok: true, result: {} });
      }
    });
    const client = new BridgeClient(bridge);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <AppShell snapshot={snapshot} />
        </BridgeProvider>,
      );
    });
    expect(container.querySelector(".astrid-activity")).toBeNull();
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("offers the admin console only while acting as administrator", async () => {
    const acting = await mountShell(homeSnapshot(true, true));
    const actingTrigger = acting.container.querySelector(
      ".astrid-toolbar__account",
    ) as HTMLButtonElement | null;
    await act(async () => actingTrigger?.click());
    expect(document.body.textContent).toContain("Manage admin");
    acting.cleanup();

    const nonPrimary = await mountShell(homeSnapshot(true, false));
    const trigger = nonPrimary.container.querySelector(
      ".astrid-toolbar__account",
    ) as HTMLButtonElement | null;
    await act(async () => trigger?.click());
    expect(document.body.textContent).not.toContain("Manage admin");
    nonPrimary.cleanup();
  });
});
