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

async function openEditor(active: boolean, connected: boolean) {
  const send = vi.fn(async (_command: string, payload: { action: string }) => {
    if (payload.action === "list") return [{ address: "http://10.0.0.5:8090", active }];
    if (payload.action !== "edit") return null;
    return {
      attempts: [],
      errorMessage: connected ? null : "Not the same server",
      connectedServer: connected ? { baseURL: "http://10.0.0.6:8090", isEncrypted: false } : null,
    };
  });
  const onClose = vi.fn();
  const bridge = { send, on: () => () => {} } as unknown as BridgeClient;
  const container = document.body.appendChild(document.createElement("div"));
  root = createRoot(container);
  await act(async () =>
    root.render(
      <BridgeProvider bridge={bridge}>
        <ServerManager onClose={onClose} />
      </BridgeProvider>,
    ),
  );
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
    [...document.querySelectorAll("button")].find((b) => b.textContent === "Save")?.click(),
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

it("closes once the active server is changed, because its session restarts", async () => {
  const { onClose } = await openEditor(true, true);
  expect(onClose).toHaveBeenCalled();
});

it("keeps the editor open when the address is refused", async () => {
  await openEditor(true, false);
  expect(document.querySelector('[role="alert"]')?.textContent).toContain("Not the same server");
});
