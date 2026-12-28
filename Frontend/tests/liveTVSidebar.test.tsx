import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, expect, it } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { type AppStateSnapshot, Commands, Events } from "../src/bridge/types";
import { HomeShell } from "../src/features/home/HomeShell";
import { readSidebarLayout, writeSidebarLayout } from "../src/utils/sidebarLayout";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const snapshot: AppStateSnapshot = {
  schema: "app.state.v1",
  stage: "home",
  server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
  account: { id: "a1", username: "laura", isAdministrator: true, canCurateMetadata: false },
  profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
};
const scope = { server: "srv-1", account: "a1", profile: "p1" };

afterEach(() => {
  document.body.innerHTML = "";
  localStorage.clear();
});

it("shows Live TV only while the profile has channels, and keeps its place", async () => {
  writeSidebarLayout(scope, { pinned: ["liveTV"], order: null, hidden: [] });
  const results: Record<string, unknown> = {
    [Commands.homeLayout]: {
      schema: "home.state.v1",
      loading: "loaded",
      profile: snapshot.profile,
      accountName: "laura",
      libraries: [{ id: "lib-movies", name: "Films", kind: "movies" }],
      librariesLoaded: true,
      rows: [],
    },
    [Commands.liveTVState]: { availability: "notAllowed", playsLiveSources: false },
    [Commands.liveTVHomeRows]: { rows: [], clockOffsetMs: 0 },
    [Commands.getFullScreen]: false,
    "preferences.appearance": {},
  };
  const { receive, bridge } = createShim((request) => {
    const result = results[request.command];
    if (result !== undefined) {
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    }
  });
  const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <HomeShell snapshot={snapshot} />
      </BridgeProvider>,
    );
    await settle();
  });
  const rows = () =>
    Array.from(container.querySelectorAll(".astrid-sidebar__row")).map((row) =>
      row.textContent?.trim(),
    );
  const become = (availability: string) =>
    act(async () => {
      receive({
        event: Events.liveTVStateChanged,
        payload: { availability, playsLiveSources: false },
      });
      await settle();
    });

  expect(rows()).toContain("Films");
  expect(rows()).not.toContain("Live TV");
  await become("available");
  expect(rows()).toContain("Live TV");
  for (const lost of ["notAllowed", "disabled", "notConfigured", "unsupported"]) {
    await become(lost);
    expect(rows()).not.toContain("Live TV");
  }
  expect(readSidebarLayout(scope).pinned).toEqual(["liveTV"]);
  await become("available");
  expect(rows().indexOf("Live TV")).toBeLessThan(rows().indexOf("Films"));
  await act(async () => root.unmount());
});
