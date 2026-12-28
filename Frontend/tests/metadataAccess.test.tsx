import { afterEach, expect, it } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { AppShell } from "../src/app/AppShell";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { AppStateSnapshot } from "../src/bridge/types";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

const answers: Record<string, unknown> = {
  "home.layout": { schema: "home.state.v1", loading: "loaded", libraries: [], rows: [] },
  "metadata.capabilities": { canCurate: false },
  "admin.activity": {
    schema: "admin.activity.v1",
    available: true,
    streams: [],
    jobs: [],
    watchingCount: 0,
  },
};

function snapshot(account: Partial<AppStateSnapshot["account"]>): AppStateSnapshot {
  return {
    schema: "app.state.v1",
    stage: "home",
    server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
    account: {
      id: "a1",
      username: "laura",
      isAdministrator: false,
      canCurateMetadata: false,
      ...account,
    },
    profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
  };
}

// The edit actions follow a permission changed on the server mid-session.
it("reads metadata access again only when the account's authority changes", async () => {
  let reads = 0;
  const { receive, bridge } = createShim((request) => {
    if (request.command === "metadata.capabilities") reads += 1;
    const result = answers[request.command] ?? {};
    receive({ id: request.id, ok: true, result });
  });
  const client = new BridgeClient(bridge);
  const root = createRoot(document.body.appendChild(document.createElement("div")));
  const show = (next: AppStateSnapshot) =>
    act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <AppShell snapshot={next} />
        </BridgeProvider>,
      );
    });

  await show(snapshot({}));
  expect(reads).toBe(1);
  await show(snapshot({}));
  expect(reads).toBe(1);
  await show(snapshot({ canCurateMetadata: true }));
  expect(reads).toBe(2);
  await show(snapshot({ isAdministrator: true, canCurateMetadata: true }));
  expect(reads).toBe(3);
  await act(async () => root.unmount());
});
