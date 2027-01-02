import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import type { BridgeClient } from "../src/bridge/client";
import { ServerManager } from "../src/features/connection/ServerManager";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let root: Root;
afterEach(() => {
  act(() => root.unmount());
  document.body.replaceChildren();
});

async function renderManager(send: ReturnType<typeof vi.fn>, unavailable = false) {
  const onClose = vi.fn();
  const bridge = { send, on: () => () => {} } as unknown as BridgeClient;
  const container = document.body.appendChild(document.createElement("div"));
  root = createRoot(container);
  await act(async () =>
    root.render(
      <BridgeProvider bridge={bridge}>
        <ServerManager unavailable={unavailable} onClose={onClose} />
      </BridgeProvider>,
    ),
  );
  return onClose;
}

it("closes from its named, focusable button without a tooltip", async () => {
  const onClose = await renderManager(vi.fn(async () => []));
  const close = document.querySelector<HTMLButtonElement>('button[aria-label="Close"]')!;
  expect(close.hasAttribute("title")).toBe(false);
  vi.useFakeTimers();
  try {
    act(() => close.dispatchEvent(new MouseEvent("mouseover", { bubbles: true })));
    act(() => vi.advanceTimersByTime(400));
    expect(document.querySelector('[role="tooltip"]')).toBeNull();
    act(() => close.dispatchEvent(new MouseEvent("mouseout", { bubbles: true })));

    act(() => close.focus());
    expect(document.activeElement).toBe(close);
    act(() => vi.advanceTimersByTime(400));
    expect(document.querySelector('[role="tooltip"]')).toBeNull();
    act(() => close.click());
    expect(onClose).toHaveBeenCalledOnce();
  } finally {
    vi.useRealTimers();
  }
});

it("keeps addresses and HTTP warnings accessible independently of branding and availability", async () => {
  const http = "http://10.0.0.5:8090";
  const https = "https://archive.test/silo";
  await renderManager(
    vi.fn(async (_command: string, payload: { action: string; address?: string }) => {
      if (payload.action === "list")
        return [
          { address: http, active: true },
          { address: https, active: false },
        ];
      if (payload.action === "name" && payload.address === http) return "Home NAS";
      throw new Error("Branding unavailable");
    }),
    true,
  );
  const [active, other] = document.querySelectorAll(".astrid-servers__select");
  expect(active?.getAttribute("aria-current")).toBe("true");
  expect(active?.getAttribute("aria-label")).toContain("Home NAS, " + http);
  expect(active?.getAttribute("aria-description")).toContain("Unencrypted HTTP");
  expect(active?.textContent).toContain("Server unavailable");
  expect(other?.textContent).toBe(https);
  expect(other?.hasAttribute("aria-description")).toBe(false);
});

it("reveals the full address when the single-line label is clipped", async () => {
  const address = "https://archive.example.com/media/living-room";
  await renderManager(
    vi.fn(async (_command: string, payload: { action: string }) =>
      payload.action === "list" ? [{ address, active: false }] : null,
    ),
  );
  const text = document.querySelector(".astrid-servers__address > span")!;
  Object.defineProperties(text, {
    clientWidth: { value: 160 },
    scrollWidth: { value: 260 },
  });

  vi.useFakeTimers();
  try {
    act(() => text.dispatchEvent(new MouseEvent("mouseover", { bubbles: true })));
    act(() => vi.advanceTimersByTime(400));
    expect(document.querySelector('[role="tooltip"]')?.textContent).toBe(address);
  } finally {
    vi.useRealTimers();
  }
});

async function openEditor(active: boolean, connected: boolean) {
  const send = vi.fn(async (_command: string, payload: { action: string }) => {
    if (payload.action === "list") return [{ address: "http://10.0.0.5:8090", active }];
    if (payload.action !== "edit") return null;
    return {
      attempts: [],
      errorMessage: connected ? null : "Not the same server",
      connectedServer: connected
        ? { baseURL: "http://10.0.0.6:8090", isEncrypted: false, needsSetup: false }
        : null,
    };
  });
  const onClose = await renderManager(send);
  await act(async () =>
    document.querySelector<HTMLElement>('[aria-label^="Edit address of"]')?.click(),
  );
  const input = document.querySelector<HTMLInputElement>(".astrid-input")!;
  expect(input.value).toBe("http://10.0.0.5:8090");
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(
      input,
      "10.0.0.6",
    );
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await act(async () =>
    [...document.querySelectorAll("button")].find((b) => b.textContent === "Save address")?.click(),
  );
  return { send, onClose };
}

it("sends the edited server with its new address and returns to the list", async () => {
  const { send, onClose } = await openEditor(false, true);
  expect(send).toHaveBeenCalledWith("servers.manage", {
    action: "edit",
    server: "http://10.0.0.5:8090",
    address: "10.0.0.6",
    transport: "auto",
    port: "",
  });
  expect(onClose).not.toHaveBeenCalled();
  expect(document.querySelector("#servers-title")?.textContent).toBe("Servers");
});

it("holds the active editor in its busy state until the replacement session arrives", async () => {
  const { onClose } = await openEditor(true, true);
  expect(document.querySelector("#servers-title")?.textContent).toBe("Edit server address");
  expect(
    document.querySelector('button[aria-label="Checking address…"]')?.getAttribute("aria-busy"),
  ).toBe("true");
  expect(document.querySelector<HTMLButtonElement>('button[aria-label="Close"]')?.disabled).toBe(
    true,
  );
  expect(onClose).not.toHaveBeenCalled();
});

it("keeps the editor open when the address is refused", async () => {
  await openEditor(true, false);
  expect(document.querySelector('[role="alert"]')?.textContent).toContain("Not the same server");
});
