import { act, type ReactNode } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { followSystemContrast, setProfileContrast } from "../src/appearance";
import type { BridgeClient } from "../src/bridge/client";
import { NearbyServers } from "../src/features/connection/NearbyServers";
import { DownloadOptionsCard } from "../src/features/settings/DownloadOptionsCard";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let root: Root;
beforeEach(() => {
  root = createRoot(document.body.appendChild(document.createElement("div")));
});
afterEach(() => {
  act(() => root.unmount());
  document.body.replaceChildren();
  vi.unstubAllGlobals();
});

function makeBridge(answer: (command: string, payload: Record<string, unknown>) => unknown) {
  const listeners = new Map<string, (payload: unknown) => void>();
  const send = vi.fn(async (command: string, payload: Record<string, unknown>) =>
    answer(command, payload),
  );
  const on = (event: string, listener: (payload: unknown) => void) => {
    listeners.set(event, listener);
    return () => listeners.delete(event);
  };
  return { bridge: { send, on } as unknown as BridgeClient, send, listeners };
}

const show = (bridge: BridgeClient, children: ReactNode) =>
  act(async () => root.render(<BridgeProvider bridge={bridge}>{children}</BridgeProvider>));

describe("nearby servers", () => {
  const server = { id: "s1", name: "Living room", address: "http://192.168.1.20:8090" };
  const found = (over = {}) => ({
    schema: "mac.servers.v1",
    servers: [],
    isDenied: false,
    ...over,
  });

  it("lists servers as they are found and fills in the one picked", async () => {
    const { bridge, send, listeners } = makeBridge(() => found());
    const onPick = vi.fn();
    await show(bridge, <NearbyServers disabled={false} onPick={onPick} />);
    expect(send).toHaveBeenCalledWith("mac.discoverServers", { active: true });
    expect(document.querySelector("button")).toBeNull();

    act(() => listeners.get("mac.serversFound")?.(found({ servers: [server] })));
    act(() => document.querySelector("button")?.click());
    expect(onPick).toHaveBeenCalledWith(server.address);
  });

  it("keeps looking until the last list closes", async () => {
    const { bridge, send } = makeBridge(() => found());
    const list = (key: string) => <NearbyServers key={key} disabled={false} onPick={() => {}} />;
    await show(bridge, [list("a"), list("b")]);
    await show(bridge, [list("a")]);
    expect(send).not.toHaveBeenCalledWith("mac.discoverServers", { active: false });
    await show(bridge, null);
    expect(send).toHaveBeenCalledWith("mac.discoverServers", { active: false });
  });

  it("says where to allow the local network", async () => {
    const { bridge } = makeBridge(() => found({ isDenied: true }));
    await show(bridge, <NearbyServers disabled={false} onPick={() => {}} />);
    expect(document.body.textContent).toContain("Local Network");
  });
});

it("turns alerts back off when macOS refuses them", async () => {
  const options = { sendsAlerts: false, usesLimitedNetworks: false, alertsDenied: false };
  const { bridge, send } = makeBridge((command) =>
    command === "mac.setDownloadOptions" ? { ...options, alertsDenied: true } : options,
  );
  await show(bridge, <DownloadOptionsCard />);
  const alerts = document.querySelector<HTMLElement>('[role="switch"]')!;
  await act(async () => alerts.click());
  expect(send).toHaveBeenCalledWith("mac.setDownloadOptions", { sendsAlerts: true });
  expect(alerts.getAttribute("aria-checked")).toBe("false");
  expect(document.querySelector('[role="alert"]')?.textContent).toContain("System Settings");
});

it("uses high contrast when either the profile or macOS asks for it", () => {
  const query = { matches: false, addEventListener: vi.fn(), removeEventListener: vi.fn() };
  vi.stubGlobal("matchMedia", () => query);
  const contrast = () => document.documentElement.dataset.contrast;
  const stop = followSystemContrast();
  expect(contrast()).toBe("normal");
  query.matches = true;
  query.addEventListener.mock.calls[0]![1]();
  expect(contrast()).toBe("high");
  setProfileContrast(true);
  query.matches = false;
  query.addEventListener.mock.calls[0]![1]();
  expect(contrast()).toBe("high");
  setProfileContrast(false);
  expect(contrast()).toBe("normal");
  stop();
  expect(query.removeEventListener).toHaveBeenCalled();
});
