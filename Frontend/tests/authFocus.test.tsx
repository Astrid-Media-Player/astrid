import { SLOW_WAIT_MS } from "../src/hooks/useSlowWait";
import { act } from "react";
import { createRoot } from "react-dom/client";
import type { ReactNode } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { AppShell } from "../src/app/AppShell";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { Commands, Events } from "../src/bridge/types";
import type { AppStateSnapshot } from "../src/bridge/types";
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
  const send = vi.fn(async (command: string, payload?: unknown) => {
    const reply = replies[command];
    return typeof reply === "function" ? reply(payload) : reply;
  });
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
  const update = async (next: ReactNode) =>
    act(async () => root.render(<BridgeProvider bridge={client}>{next}</BridgeProvider>));
  await update(screen);
  const emit = (event: string, payload: unknown) =>
    act(async () => handlers.get(event)?.forEach((handler) => handler(payload)));
  const sent = (command: string) => send.mock.calls.filter(([name]) => name === command);
  return { emit, sent, replies, update, container };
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

    // Cancel waits for the spinner while the disclosure remains available.
    const labels = () =>
      [...document.querySelectorAll("form button")].map(
        (item) => item.getAttribute("aria-label") ?? item.textContent,
      );
    expect(labels()).toEqual(["Advanced options", "Connecting…"]);
    await act(() => new Promise((resolve) => setTimeout(resolve, SLOW_WAIT_MS + 20)));
    expect(labels()).toEqual(["Advanced options", "Connecting…", "Cancel"]);
    act(() => button("Cancel").focus());
    await emit(Events.connectionChanged, connection({ errorMessage: "Nothing answered." }));
    expect(button("Connect").querySelector(".astrid-spin")).toBeNull();
    expect(document.activeElement).toBe(field("Server address"));
    expect(field("Server address").value).toBe("silo.test");
    expect(document.querySelector('[role="alert"]')?.textContent).toContain("Nothing answered.");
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
    expect(document.querySelector('.astrid-notice[role="alert"]')?.textContent).toContain(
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
  const addServer = button("Add server");
  const dialog = document.querySelector('[role="dialog"]');
  await act(async () => addServer.click());
  expect(document.activeElement).toBe(field("Server address"));
  await act(async () =>
    document.querySelector<HTMLElement>('[aria-label="Back to servers"]')!.click(),
  );
  expect(document.querySelector('[role="dialog"]')).toBe(dialog);
  expect(document.activeElement).toBe(addServer);
  await pressEscape();
  expect(onClose).toHaveBeenCalledOnce();
});

it("keeps the branded shell mounted through connection, sign-in loading, and a new server session", async () => {
  const initial = { schema: "app.state.v1", stage: "connection" } as const;
  const selected = {
    ...initial,
    stage: "signIn",
    server: { baseURL: "https://silo.test" },
  } as const;
  const { container, update, emit, replies } = await render(<AppShell snapshot={initial} />, {
    [Commands.signInState]: signIn({ stage: "loading" }),
  });
  const shell = container.querySelector(".astrid-auth");
  const brand = shell?.querySelector("header");
  await update(<AppShell snapshot={selected} />);
  expect(container.querySelector(".astrid-auth")).toBe(shell);
  expect(container.querySelector(".astrid-auth header")).toBe(brand);
  expect(container.textContent).toContain("Checking sign-in methods…");

  await emit(Events.signInChanged, signIn());
  expect(document.activeElement).toBe(field("Username"));
  await type(field("Username"), "laura");

  replies[Commands.signInState] = signIn({ stage: "loading" });
  await update(<AppShell snapshot={selected} session={1} />);
  expect(container.querySelector(".astrid-auth header")).toBe(brand);
  expect(container.querySelector("input")).toBeNull();
  await emit(Events.signInChanged, signIn());
  expect(field("Username").value).toBe("");
});

it("discloses connection attempts only when requested", async () => {
  const { emit, container } = await render(<ConnectionScreen />);
  await emit(
    Events.connectionChanged,
    connection({
      transportNotice: "automaticHTTP",
      errorMessage: "Nothing answered.",
      attempts: [{ address: "https://silo.test", outcome: "failed", summary: "Nothing answered" }],
    }),
  );
  expect(container.querySelector("[data-tone=neutral]")?.textContent).toContain(
    "may try unencrypted HTTP",
  );
  const disclosure = container.querySelector<HTMLDetailsElement>("details");
  expect(disclosure?.open).toBe(false);
  expect(disclosure?.querySelector("summary")?.textContent).toBe("Connection details");
});

it("holds the setup guidance on the connection screen and verifies again on request", async () => {
  const connectedServer = { baseURL: "https://silo.test", needsSetup: true, isEncrypted: true };
  const { emit, sent, container } = await render(<ConnectionScreen />, {
    [Commands.connect]: connection({ isConnecting: true }),
  });
  await type(field("Server address"), "silo.test");
  await pressReturn(field("Server address"));
  await emit(Events.connectionChanged, connection({ connectedServer }));
  expect(container.textContent).toContain("Finish setting up Silo");
  expect(button("Try again")).toBeTruthy();
  await act(async () => button("Try again").click());
  expect(sent(Commands.connect)).toHaveLength(2);
  expect(container.textContent).toContain("Finish setting up Silo");
});

it("keeps server management in front until the replacement session is ready", async () => {
  const initial = {
    schema: "app.state.v1",
    stage: "signIn",
    server: { baseURL: "https://old.test" },
  } as const;
  const next = { ...initial, server: { baseURL: "https://new.test" } };
  const { update, container } = await render(<AppShell snapshot={initial} />, {
    [Commands.signInState]: signIn(),
    [Commands.manageServers]: ({ action }: { action: string }) =>
      action === "list" ? [{ address: next.server.baseURL, active: false }] : null,
  });
  await act(async () => button("Manage servers…").click());
  const dialog = document.querySelector('[role="dialog"]');
  const target = dialog?.querySelector<HTMLButtonElement>(
    '[aria-label="Switch to https://new.test"]',
  );
  expect(target).toBeTruthy();
  await act(async () => target?.click());
  expect(dialog?.closest("[data-closing]")).toBeNull();
  expect(container.querySelector(".astrid-shell")?.hasAttribute("inert")).toBe(true);

  await update(<AppShell snapshot={next} session={1} />);
  expect(dialog?.closest("[data-closing]")).toBeTruthy();
  expect(container.querySelector(".astrid-shell")?.hasAttribute("inert")).toBe(false);
  expect(container.querySelector(".astrid-server-link")?.textContent).toContain("new.test");
});

it("keeps seasonal effects available while disconnected and preserves the focused control and form", async () => {
  const initial: AppStateSnapshot = {
    schema: "app.state.v1",
    stage: "connection",
    seasonalEffects: { decoration: "christmas", enabled: true, canDraw: true },
  };
  const { update, container, emit, sent } = await render(<AppShell snapshot={initial} />);
  const toggle = container.querySelector<HTMLButtonElement>(
    'button[role="switch"][aria-label="Seasonal decorations"]',
  )!;
  const address = field("Server address");
  await type(address, "silo.test");
  await emit(Events.connectionChanged, connection({ errorMessage: "Try again." }));
  const layer = container.querySelector(".astrid-seasonal");
  expect(toggle.type).toBe("button");
  expect(toggle.form).toBeNull();
  expect(toggle.tabIndex).toBe(0);
  expect(toggle.getAttribute("aria-checked")).toBe("true");
  expect(toggle.disabled).toBe(false);

  await act(async () => {
    toggle.focus();
    toggle.click();
  });
  expect(sent(Commands.setSeasonalDecorations)).toEqual([
    [Commands.setSeasonalDecorations, { value: false }],
  ]);
  expect(sent(Commands.connect)).toHaveLength(0);
  const off: AppStateSnapshot = {
    ...initial,
    seasonalEffects: { decoration: "christmas", enabled: false, canDraw: true },
  };
  await update(<AppShell snapshot={off} />);
  expect(container.querySelector("[role=switch]")).toBe(toggle);
  expect(toggle.getAttribute("aria-checked")).toBe("false");
  expect(document.activeElement).toBe(toggle);
  expect(field("Server address")).toBe(address);
  expect(address.value).toBe("silo.test");
  expect(container.textContent).toContain("Try again.");
  expect(container.querySelector(".astrid-seasonal")).toBe(layer);
  expect(layer?.hasAttribute("data-disabled")).toBe(true);

  const signInSnapshot: AppStateSnapshot = {
    ...off,
    stage: "signIn",
    server: { baseURL: "https://other.test" },
  };
  await update(<AppShell snapshot={signInSnapshot} session={1} />);
  expect(container.querySelector("[role=switch]")).toBe(toggle);
  expect(container.textContent).toContain("Sign in to your server");
  expect(toggle.disabled).toBe(false);
  await act(async () => toggle.click());
  expect(sent(Commands.setSeasonalDecorations)).toEqual([
    [Commands.setSeasonalDecorations, { value: false }],
    [Commands.setSeasonalDecorations, { value: true }],
  ]);
  await update(
    <AppShell snapshot={{ ...signInSnapshot, seasonalEffects: undefined }} session={1} />,
  );
  expect(container.querySelector("[role=switch]")).toBeNull();
  expect(container.querySelector(".astrid-seasonal")).toBeNull();
});

it("sends a rapid seasonal effects reversal after the first write settles", async () => {
  const initial: AppStateSnapshot = {
    schema: "app.state.v1",
    stage: "connection",
    seasonalEffects: { decoration: "christmas", enabled: true, canDraw: true },
  };
  let finishFirstWrite!: () => void;
  const firstWrite = new Promise<void>((resolve) => {
    finishFirstWrite = resolve;
  });
  const { update, container, sent } = await render(<AppShell snapshot={initial} />, {
    [Commands.setSeasonalDecorations]: ({ value }: { value: boolean }) =>
      value ? undefined : firstWrite,
  });
  const toggle = container.querySelector<HTMLButtonElement>(
    'button[role="switch"][aria-label="Seasonal decorations"]',
  )!;
  await act(async () => toggle.click());
  await act(async () => toggle.click());
  expect(sent(Commands.setSeasonalDecorations)).toEqual([
    [Commands.setSeasonalDecorations, { value: false }],
  ]);

  await update(
    <AppShell
      snapshot={{
        ...initial,
        seasonalEffects: { decoration: "christmas", enabled: false, canDraw: true },
      }}
    />,
  );
  await act(async () => finishFirstWrite());
  expect(sent(Commands.setSeasonalDecorations)).toEqual([
    [Commands.setSeasonalDecorations, { value: false }],
    [Commands.setSeasonalDecorations, { value: true }],
  ]);
  await update(<AppShell snapshot={initial} />);
  expect(toggle.getAttribute("aria-checked")).toBe("true");
});
