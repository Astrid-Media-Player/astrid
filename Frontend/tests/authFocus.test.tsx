import { SLOW_WAIT_MS } from "../src/hooks/useSlowWait";
import { act } from "react";
import { createRoot } from "react-dom/client";
import type { ReactNode } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { Commands, Events } from "../src/bridge/types";
import { ConnectionScreen } from "../src/features/connection/ConnectionScreen";
import { ServerManager } from "../src/features/connection/ServerManager";
import { SignInScreen } from "../src/features/signin/SignInScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let unmount = () => {};
afterEach(() => {
  unmount();
  document.body.replaceChildren();
});

/** Renders a screen over a bridge whose replies and events the test controls. */
async function render(screen: ReactNode, replies: Record<string, unknown> = {}) {
  const handlers = new Map<string, Set<(payload: unknown) => void>>();
  const send = vi.fn(async (command: string, _payload?: unknown) => replies[command]);
  const client = new BridgeClient({
    send,
    on: (event: string, handler: (payload: unknown) => void) => {
      if (!handlers.has(event)) handlers.set(event, new Set());
      handlers.get(event)!.add(handler);
      return () => handlers.get(event)!.delete(handler);
    },
  } as ConstructorParameters<typeof BridgeClient>[0]);
  const container = document.body.appendChild(document.createElement("div"));
  const root = createRoot(container);
  unmount = () => act(() => root.unmount());
  await act(async () => root.render(<BridgeProvider bridge={client}>{screen}</BridgeProvider>));
  const emit = (event: string, payload: unknown) =>
    act(async () => handlers.get(event)?.forEach((handler) => handler(payload)));
  const sent = (command: string) => send.mock.calls.filter(([name]) => name === command);
  return { emit, sent, replies };
}

const field = (label: string) => {
  const match = [...document.querySelectorAll("label")].find((l) => l.textContent === label);
  return document.getElementById(match?.htmlFor ?? "") as HTMLInputElement;
};
const button = (text: string) =>
  [...document.querySelectorAll("button")].find((b) => b.textContent === text)!;
const describedBy = (input: HTMLElement) =>
  document.getElementById(input.getAttribute("aria-describedby") ?? "")?.textContent;

async function type(input: HTMLInputElement, value: string) {
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
}
/** Return in a text field submits its form, as the browser does. */
const pressReturn = (input: HTMLInputElement) => act(async () => input.form!.requestSubmit());
const pressEscape = () =>
  act(async () => {
    (document.activeElement ?? document.body).dispatchEvent(
      new KeyboardEvent("keydown", { key: "Escape", bubbles: true, cancelable: true }),
    );
  });

const connection = (fields: object = {}) => ({
  schema: "connection.state.v1",
  isConnecting: false,
  candidates: [],
  attempts: [],
  ...fields,
});
const signIn = (fields: object = {}) => ({
  schema: "signin.state.v1",
  stage: "ready",
  providers: [],
  passwordLoginAvailable: true,
  nativeSignInServed: true,
  notes: [],
  ...fields,
});

describe("connecting", () => {
  it("keeps the address and focus through a failed attempt, without sending it twice", async () => {
    const { emit, sent } = await render(<ConnectionScreen />, {
      [Commands.connect]: connection({ isConnecting: true }),
    });
    const address = field("Server address");
    expect(document.activeElement).toBe(address);
    await type(address, "silo.test");
    await pressReturn(address);
    await pressReturn(address);
    expect(sent(Commands.connect)).toHaveLength(1);
    expect(button("Connect").getAttribute("aria-busy")).toBe("true");

    // Cancel waits for the spinner and takes the closed disclosure's row.
    const labels = () =>
      [...document.querySelectorAll("form button")].map(
        (item) => item.getAttribute("aria-label") ?? item.textContent,
      );
    expect(labels()).toEqual(["Connecting…", "Advanced options"]);
    await act(() => new Promise((resolve) => setTimeout(resolve, SLOW_WAIT_MS + 20)));
    expect(labels()).toEqual(["Connecting…", "Cancel"]);
    act(() => button("Cancel").focus());
    await emit(Events.connectionChanged, connection({ errorMessage: "Nothing answered." }));
    expect(button("Connect").querySelector(".astrid-spin")).toBeNull();
    expect(document.activeElement).toBe(field("Server address"));
    expect(field("Server address").value).toBe("silo.test");
    expect(document.querySelector('[role="alert"]')?.textContent).toBe("Nothing answered.");
    expect(address.getAttribute("aria-invalid")).toBeNull();

    await type(address, "silo.example");
    expect(document.querySelector('[role="alert"]')).toBeNull();
  });

  it("shows an address Astrid cannot read on the field itself", async () => {
    await render(<ConnectionScreen />, {
      [Commands.connect]: connection({
        errorMessage: "Enter the address.",
        errorFields: ["address"],
      }),
    });
    await pressReturn(field("Server address"));
    expect(field("Server address").getAttribute("aria-invalid")).toBe("true");
    expect(describedBy(field("Server address"))).toBe("Enter the address.");
  });

  it("opens the advanced options for a refused port and keeps them open", async () => {
    await render(<ConnectionScreen />, {
      [Commands.connect]: connection({ errorMessage: "Not a port.", errorFields: ["port"] }),
    });
    await pressReturn(field("Server address"));
    expect(document.activeElement).toBe(field("Port"));
    expect(describedBy(field("Port"))).toBe("Not a port.");
    await type(field("Port"), "8090");
    expect(document.activeElement).toBe(field("Port"));
  });

  it("cancels with Escape", async () => {
    const { sent } = await render(<ConnectionScreen />, {
      [Commands.connect]: connection({ isConnecting: true }),
      [Commands.connectCancel]: connection(),
    });
    await pressReturn(field("Server address"));
    await pressEscape();
    expect(sent(Commands.connectCancel)).toHaveLength(1);
    expect(button("Connect").querySelector(".astrid-spin")).toBeNull();
    expect(button("Connect")).toBeTruthy();
    expect(document.activeElement).toBe(field("Server address"));
  });
});

describe("signing in", () => {
  it("starts at the username and moves on to an empty password", async () => {
    const { sent } = await render(<SignInScreen />, { [Commands.signInState]: signIn() });
    expect(document.activeElement).toBe(field("Username"));
    await pressReturn(field("Username"));
    expect(describedBy(field("Username"))).toBe("Enter your username.");

    await type(field("Username"), "laura");
    await pressReturn(field("Username"));
    expect(document.activeElement).toBe(field("Password"));
    expect(document.querySelector('[role="alert"]')).toBeNull();
    await pressReturn(field("Password"));
    expect(describedBy(field("Password"))).toBe("Enter your password.");
    expect(sent(Commands.signInStart)).toHaveLength(0);
  });

  it("starts at the password for someone whose session ended", async () => {
    await render(<SignInScreen />, {
      [Commands.signInState]: signIn({ previousUsername: "laura" }),
    });
    expect(field("Username").value).toBe("laura");
    expect(document.activeElement).toBe(field("Password"));
  });

  async function attempt() {
    const screen = await render(<SignInScreen />, {
      [Commands.signInState]: signIn(),
      [Commands.signInStart]: signIn({ stage: "waiting", activity: "password" }),
      [Commands.signInCancel]: signIn(),
    });
    await type(field("Username"), "laura");
    await type(field("Password"), "secret");
    act(() => field("Password").focus());
    await pressReturn(field("Password"));
    await pressReturn(field("Password"));
    expect(screen.sent(Commands.signInStart)).toHaveLength(1);
    expect(button("Sign in").getAttribute("aria-label")).toBe("Signing in…");
    expect(document.activeElement).toBe(field("Password"));
    return screen;
  }

  it.each([
    { row: "Sign in with a device code", deviceAvailable: true },
    { row: "Manage servers…", deviceAvailable: false },
  ])("puts Cancel in the place of $row", async ({ row, deviceAvailable }) => {
    await render(<SignInScreen />, {
      [Commands.signInState]: signIn({ deviceAvailable }),
      [Commands.signInStart]: signIn({ stage: "waiting", activity: "password", deviceAvailable }),
    });
    const labels = () => [...document.querySelectorAll("button")].map((item) => item.textContent);
    const at = labels().indexOf(row);
    const count = labels().length;
    await type(field("Username"), "laura");
    await type(field("Password"), "secret");
    await pressReturn(field("Password"));
    expect(labels()).not.toContain("Cancel");
    await act(() => new Promise((resolve) => setTimeout(resolve, SLOW_WAIT_MS + 20)));
    expect(labels()).toHaveLength(count);
    expect(labels()[at]).toBe("Cancel");
  });

  it("selects a refused password so that typing replaces it", async () => {
    const { emit } = await attempt();
    await emit(
      Events.signInChanged,
      signIn({ errorMessage: "Check your password.", errorFields: ["password"] }),
    );
    const password = field("Password");
    expect(document.activeElement).toBe(password);
    expect([password.selectionStart, password.selectionEnd]).toEqual([0, 6]);
    expect(describedBy(password)).toBe("Check your password.");
    expect(field("Username").value).toBe("laura");
  });

  it("keeps the password to send again when the server could not be reached", async () => {
    const { emit } = await attempt();
    await emit(Events.signInChanged, signIn({ errorMessage: "The server could not be reached." }));
    expect(field("Password").value).toBe("secret");
    expect(field("Password").getAttribute("aria-invalid")).toBeNull();
    expect(document.querySelector('.astrid-screen__error[role="alert"]')?.textContent).toBe(
      "The server could not be reached.",
    );
  });

  it("cancels with Escape and keeps what was typed", async () => {
    const { sent } = await attempt();
    await pressEscape();
    expect(sent(Commands.signInCancel)).toHaveLength(1);
    expect(field("Password").value).toBe("secret");
    expect(document.activeElement).toBe(field("Password"));
  });

  it("returns to the method that was cancelled", async () => {
    await render(<SignInScreen />, {
      [Commands.signInState]: signIn({ deviceAvailable: true }),
      [Commands.signInStart]: signIn({ stage: "waiting", activity: "device" }),
      [Commands.signInCancel]: signIn({ deviceAvailable: true }),
    });
    const device = button("Sign in with a device code");
    device.focus();
    await act(async () => device.click());
    expect(document.activeElement?.getAttribute("role")).toBe("group");
    await pressEscape();
    expect(document.activeElement).toBe(button("Sign in with a device code"));
  });

  it("does not take focus from a control in use when the state changes", async () => {
    const { emit } = await render(<SignInScreen />, { [Commands.signInState]: signIn() });
    button("Manage servers…").focus();
    await emit(Events.signInChanged, signIn({ passwordResetAvailable: true }));
    await emit(
      Events.signInChanged,
      signIn({ passwordLoginAvailable: false, deviceAvailable: true }),
    );
    expect(document.activeElement).toBe(button("Manage servers…"));
  });
});

it("keeps focus in the server manager after going back, so Escape still closes it", async () => {
  const onClose = vi.fn();
  await render(<ServerManager unavailable={false} onClose={onClose} />, {
    [Commands.manageServers]: [],
  });
  await act(async () => button("Add server").click());
  expect(document.activeElement).toBe(field("Server address"));
  await act(async () =>
    document.querySelector<HTMLElement>('[aria-label="Back to servers"]')!.click(),
  );
  await pressEscape();
  expect(onClose).toHaveBeenCalledOnce();
});
