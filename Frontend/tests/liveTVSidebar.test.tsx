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

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mountShell(availability: string) {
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
    [Commands.liveTVState]: { availability, playsLiveSources: false },
    [Commands.liveTVHomeRows]: { rows: [], clockOffsetMs: 0 },
    [Commands.getFullScreen]: false,
    "preferences.appearance": {},
  };
  let lineupRequests = 0;
  let resolveLineup: (() => void) | undefined;
  const { receive, bridge } = createShim((request) => {
    if (request.command === Commands.liveTVLineup) {
      lineupRequests += 1;
      resolveLineup = () =>
        receive({
          id: request.id,
          ok: true,
          result: { collections: [], groups: [], clockOffsetMs: 0, timeZone: "UTC" },
        });
      return;
    }
    const result = results[request.command];
    if (result !== undefined) {
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    }
  });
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
  const become = (availability: string) =>
    act(async () => {
      receive({
        event: Events.liveTVStateChanged,
        payload: { availability, playsLiveSources: false },
      });
      await settle();
    });
  const lineupChanged = () =>
    act(async () => {
      receive({ event: Events.liveTVChanged, payload: { lineupChanged: true } });
      await settle();
    });
  return {
    container,
    root,
    become,
    lineupChanged,
    lineupRequests: () => lineupRequests,
    resolveLineup: () => resolveLineup,
  };
}

it("shows Live TV only while the profile has channels, and keeps its place", async () => {
  writeSidebarLayout(scope, { pinned: ["liveTV"], order: null, hidden: [] });
  const { container, root, become } = await mountShell("notAllowed");
  const rows = () =>
    Array.from(container.querySelectorAll(".astrid-sidebar__row")).map((row) =>
      row.textContent?.trim(),
    );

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

it("loads the Live TV lineup while the sidebar menu or customisation sheet is open", async () => {
  const { container, root, lineupChanged, lineupRequests, resolveLineup } =
    await mountShell("available");
  try {
    const liveTVRow = Array.from(
      container.querySelectorAll<HTMLButtonElement>(".astrid-sidebar__row"),
    ).find((row) => row.textContent?.trim() === "Live TV")!;
    const menuItem = () =>
      document.querySelector<HTMLButtonElement>(
        '[role="menuitem"][data-item-id="customiseLiveTV"]',
      );
    expect(lineupRequests()).toBe(0);

    const openMenu = () =>
      act(async () => {
        liveTVRow.focus();
        liveTVRow.dispatchEvent(
          new KeyboardEvent("keydown", { key: "Enter", ctrlKey: true, bubbles: true }),
        );
      });
    const finishLineup = () =>
      act(async () => {
        resolveLineup()?.();
        await settle();
      });

    await openMenu();
    expect(menuItem()?.textContent).toBe("Customise Live TV");
    expect(menuItem()?.disabled).toBe(true);
    await finishLineup();
    expect(menuItem()?.disabled).toBe(false);

    await act(async () => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    expect(menuItem()).toBeNull();
    await lineupChanged();
    expect(lineupRequests()).toBe(1);

    await openMenu();
    expect(lineupRequests()).toBe(2);
    await finishLineup();
    expect(menuItem()?.disabled).toBe(false);
    await act(async () => menuItem()?.click());
    expect(document.querySelector(".astrid-collection-sheet h2")?.textContent).toBe(
      "Customise Live TV",
    );
    expect(container.querySelector('[aria-current="page"]')?.textContent?.trim()).toBe("Home");
    expect(lineupRequests()).toBe(2);
    await lineupChanged();
    expect(lineupRequests()).toBe(3);
    await finishLineup();

    await act(async () => {
      document
        .querySelector<HTMLButtonElement>('.astrid-collection-sheet [aria-label="Close"]')
        ?.click();
    });
    await lineupChanged();
    expect(lineupRequests()).toBe(3);
  } finally {
    await act(async () => root.unmount());
  }
});
