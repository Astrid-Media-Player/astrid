import { act } from "react";
import { createRoot } from "react-dom/client";
import type { ReactNode } from "react";
import { afterEach, expect, it } from "vitest";
import { BridgeClient } from "../src/bridge/client";
import { Commands } from "../src/bridge/types";
import { BridgeProvider } from "../src/app/BridgeContext";
import { ConnectionScreen } from "../src/features/connection/ConnectionScreen";
import { SignInScreen } from "../src/features/signin/SignInScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let unmount = () => {};
afterEach(() => unmount());

async function render(screen: ReactNode, replies: Record<string, unknown> = {}) {
  const client = new BridgeClient({
    send: (command) => Promise.resolve(replies[command]),
    on: () => () => {},
  });
  const container = document.createElement("div");
  document.body.append(container);
  const root = createRoot(container);
  unmount = () => {
    act(() => root.unmount());
    container.remove();
  };
  await act(async () => root.render(<BridgeProvider bridge={client}>{screen}</BridgeProvider>));
  return container;
}

const buttons = (container: HTMLElement) =>
  [...container.querySelectorAll("button")].map((button) => button.textContent);

it("leads the connect screen with the brand and puts advanced options after Connect", async () => {
  const container = await render(<ConnectionScreen />);
  expect(container.querySelector("h1 img")?.getAttribute("alt")).toBe("Astrid");
  expect(container.querySelector("header")?.textContent).toBe("Your Silo library on Mac.");
  expect(buttons(container)).toEqual(["Connect", "Advanced options"]);
});

it("keeps advanced options before the action in the server manager", async () => {
  const container = await render(<ConnectionScreen embedded />);
  expect(container.querySelector("header")).toBeNull();
  expect(buttons(container)).toEqual(["Advanced options", "Connect"]);
});

it("names the server in the sign-in heading and still links to it", async () => {
  const container = await render(
    <SignInScreen server={{ baseURL: "https://silo.example.com" }} />,
    {
      [Commands.signInState]: {
        schema: "signin.state.v1",
        stage: "ready",
        providers: [],
        passwordLoginAvailable: true,
        nativeSignInServed: true,
        notes: [],
      },
    },
  );
  expect(container.querySelector("input[type=password]")).not.toBeNull();
  expect(container.querySelector("header p")?.textContent).toBe("Your Silo library on Mac.");
  expect(container.querySelector("h2")?.textContent).toContain("Sign in to silo.example.com");
  expect(container.querySelector("h2 a")?.getAttribute("href")).toBe("https://silo.example.com");
});

it("says why a server offers no way to sign in", async () => {
  const container = await render(
    <SignInScreen server={{ baseURL: "https://silo.example.com" }} />,
    {
      [Commands.signInState]: {
        schema: "signin.state.v1",
        stage: "ready",
        providers: [],
        passwordLoginAvailable: false,
        nativeSignInServed: false,
        notes: [
          { id: "no-native-handoff", text: "This server can only sign you in on its web page." },
        ],
      },
    },
  );
  expect(container.textContent).toContain("This server can only sign you in on its web page.");
});
