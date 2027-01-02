import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import type { BridgeClient } from "../src/bridge/client";
import { Commands } from "../src/bridge/types";
import type { AccountSecurityState, ConnectionState, SignInState } from "../src/bridge/types";
import { Input } from "../src/components/forms/Input";
import { commandFailure, formMessage } from "../src/components/forms/inputFailure";
import { ConnectionScreen } from "../src/features/connection/ConnectionScreen";
import { SettingsAccountCard } from "../src/features/settings/SettingsAccountPanel";
import { SettingsProfileCard } from "../src/features/settings/SettingsProfileCard";
import { SignInScreen } from "../src/features/signin/SignInScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let root: Root | undefined;
afterEach(() => {
  act(() => root?.unmount());
  root = undefined;
  document.body.replaceChildren();
});

type Send = (command: string, payload?: unknown) => Promise<unknown>;

/** Mounts the element, or updates it when the test has already rendered one. */
async function render(element: React.ReactElement, send: Send = async () => undefined) {
  const bridge = { send, on: () => () => {} } as unknown as BridgeClient;
  root ??= createRoot(document.body.appendChild(document.createElement("div")));
  await act(async () => root!.render(<BridgeProvider bridge={bridge}>{element}</BridgeProvider>));
}

async function type(input: HTMLInputElement, value: string) {
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
}

const field = (label: string) => {
  const found = [...document.querySelectorAll("label")].find(
    (entry) => entry.textContent === label,
  );
  return document.getElementById(found!.htmlFor) as HTMLInputElement;
};
const click = (label: string) =>
  act(async () =>
    [...document.querySelectorAll("button")].find((b) => b.textContent === label)!.click(),
  );
/** The message a screen reader reads with the field. */
const errorOf = (input: HTMLInputElement) =>
  input.getAttribute("aria-invalid") === "true"
    ? document.getElementById(input.getAttribute("aria-describedby")!)?.textContent
    : undefined;

it("ties an error to its field, keeps the hint and announces it once", async () => {
  await render(<Input id="n" label="Name" hint="Up to 64" error="Enter a name." />);
  const input = document.querySelector("input")!;
  expect(input.getAttribute("aria-describedby")).toBe("n-hint n-error");
  expect(document.querySelectorAll('[role="alert"]')).toHaveLength(1);
  expect(document.querySelector("#n-error svg")).not.toBeNull();
});

it("folds a cleared error away without announcing or remounting the field", async () => {
  vi.useFakeTimers();
  try {
    await render(<Input id="n" error="Enter a name." />);
    const input = document.querySelector("input");
    await render(<Input id="n" error={undefined} />);
    expect(document.querySelector("#n-error")?.getAttribute("aria-hidden")).toBe("true");
    expect(document.querySelector('[role="alert"]')).toBeNull();
    expect(document.querySelector("input")).toBe(input);
    act(() => vi.advanceTimersByTime(200));
    expect(document.querySelector("#n-error")).toBeNull();
  } finally {
    vi.useRealTimers();
  }
});

it("shows a failure at form level when none of its fields are on screen", () => {
  const failure = commandFailure({ message: "Refused", fields: ["pin"] }, "Try again.");
  expect(formMessage(failure, ["pin"])).toBeUndefined();
  expect(formMessage(failure, ["name"])).toBe("Refused");
  expect(commandFailure(undefined, "Try again.")).toEqual({ message: "Try again.", fields: [] });
});

const signIn = (overrides: Partial<SignInState> = {}): SignInState => ({
  schema: "signin.state.v1",
  stage: "ready",
  providers: [],
  passwordLoginAvailable: true,
  nativeSignInServed: true,
  notes: [],
  ...overrides,
});

it("marks both credentials under one message, focuses the password and clears on typing", async () => {
  await render(<SignInScreen />, async () =>
    signIn({
      previousUsername: "laura",
      errorMessage: "Incorrect username or password. Please try again.",
      errorFields: ["username", "password"],
    }),
  );
  const username = field("Username");
  const password = field("Password");
  expect(errorOf(password)).toBe("Incorrect username or password. Please try again.");
  expect(errorOf(username)).toBe(errorOf(password));
  expect(document.querySelectorAll('[role="alert"]')).toHaveLength(1);
  expect(document.activeElement).toBe(password);

  await type(password, "s");
  expect(errorOf(username)).toBeUndefined();
  expect(errorOf(password)).toBeUndefined();
});

it("keeps a connection failure off the credentials", async () => {
  await render(<SignInScreen />, async () =>
    signIn({ errorMessage: "The server could not be reached.", errorFields: [] }),
  );
  expect(document.querySelector('[role="alert"] strong')?.textContent).toBe("Couldn’t sign in");
  expect(document.querySelector('[role="alert"]')?.textContent).toContain(
    "The server could not be reached.",
  );
  expect(document.querySelector("[aria-invalid]")).toBeNull();
});

it("opens Advanced options for a refused port and keeps the address", async () => {
  const state: ConnectionState = {
    schema: "connection.state.v1",
    address: "",
    transport: "auto",
    port: "",
    isConnecting: false,
    candidates: [],
    attempts: [],
  };
  await render(<ConnectionScreen />, async (command) =>
    command === Commands.connect
      ? {
          ...state,
          errorMessage: "The port must be a number from 1 to 65535.",
          errorFields: ["port"],
        }
      : state,
  );
  await type(field("Server address"), "10.0.0.5");
  await click("Connect");
  expect(errorOf(field("Port"))).toBe("The port must be a number from 1 to 65535.");
  expect(errorOf(field("Server address"))).toBeUndefined();
  expect(field("Server address").value).toBe("10.0.0.5");
  await type(field("Port"), "8090");
  expect(errorOf(field("Port"))).toBeUndefined();
});

const account = {
  password: {
    capability: {
      state: "available",
      allowed: true,
      addPassword: false,
      minimumPasswordLength: 8,
      signOutOtherSessions: false,
    },
  },
  failures: {},
} as unknown as AccountSecurityState;

async function changePassword(confirm: string, send: Send) {
  await render(<SettingsAccountCard state={account} reload={() => {}} />, send);
  await type(field("Current password"), "old");
  await type(field("New password"), "New-password1");
  await type(field("Confirm new password"), confirm);
  await click("Change password");
}

it("puts a wrong current password beneath that field and keeps the new one", async () => {
  await changePassword("New-password1", () =>
    Promise.reject({
      code: "internal_error",
      message: "Incorrect password. Please try again.",
      fields: ["currentPassword"],
    }),
  );
  expect(errorOf(field("Current password"))).toBe("Incorrect password. Please try again.");
  expect(errorOf(field("New password"))).toBeUndefined();
  expect(field("New password").value).toBe("New-password1");
  await type(field("Current password"), "older");
  expect(errorOf(field("Current password"))).toBeUndefined();
});

it("reports a mismatch beneath the repeated password without asking the server", async () => {
  const send = vi.fn(async () => undefined);
  await changePassword("different", send);
  expect(send).not.toHaveBeenCalled();
  expect(errorOf(field("Confirm new password"))).toContain("don't match");
});

it("keeps a refused PIN, and asks for a name only once the field is left empty", async () => {
  const onProfile = vi.fn(async () => false);
  await render(
    <SettingsProfileCard
      profile={
        {
          id: "p",
          name: "Laura",
          hasPIN: false,
          isChild: false,
          isPrimary: true,
          avatarSource: "none",
        } as never
      }
      categories={[]}
      uploadEnabled={false}
      busy={false}
      error={{ message: "Use a PIN of 4 digits.", fields: ["pin"] }}
      handlers={{ onProfile, onUploadPhoto: () => {}, onRemovePhoto: () => {} }}
    />,
  );
  expect(errorOf(field("PIN"))).toBe("Use a PIN of 4 digits.");
  await type(field("PIN"), "1234");
  expect(errorOf(field("PIN"))).toBeUndefined();
  await click("Save PIN");
  expect(field("PIN").value).toBe("1234");

  const name = field("Display name");
  await type(name, "");
  expect(errorOf(name)).toBeUndefined();
  await act(async () => {
    name.focus();
    name.blur();
  });
  expect(errorOf(name)).toBe("Enter a name for the profile.");
  expect(onProfile).toHaveBeenCalledTimes(1);
});
