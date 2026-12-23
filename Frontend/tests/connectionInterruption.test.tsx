import { describe, expect, it } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { BridgeProvider } from "../src/app/BridgeContext";
import { AppShell } from "../src/app/AppShell";
import { Events } from "../src/bridge/types";
import type { AppStateSnapshot, BridgeRequest } from "../src/bridge/types";
import { t } from "../src/i18n";

// The connection-interruption screen is a full-screen overlay over the
// preserved interface: the stage underneath is never unmounted, the overlay
// appears on `connection.interrupted`, sends `connection.retry` from its
// button (single-flight, with one loading status), stays up when the attempt
// fails, and dismisses itself on `connection.restored`.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const homeSnapshot: AppStateSnapshot = {
  schema: "app.state.v1",
  stage: "home",
  server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
  account: { id: "a1", username: "laura", isAdministrator: false },
  profile: { id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
};

function harness(respond?: (request: BridgeRequest) => Promise<unknown> | unknown) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    // The bridge answers every command through `receive`. Commands the test
    // does not answer itself (the shell's own reads on mount) get an immediate
    // empty success so the stage settles.
    if (request.command === "connection.retry") return;
    const result = respond?.(request);
    if (result !== undefined) return;
    if (request.command === "home.layout") {
      receive({
        id: request.id,
        ok: true,
        result: {
          schema: "home.state.v1",
          loading: "loaded",
          accountName: "laura",
          libraries: [{ id: "lib-movies", name: "Films", kind: "movies" }],
          rows: [],
        },
      } as never);
      return;
    }
    if (request.command === "metadata.capabilities") {
      receive({
        id: request.id,
        ok: true,
        result: {
          schema: "metadata.capabilities.v1",
          canCurate: false,
          offersReset: false,
          offersMatchHints: false,
        },
      } as never);
      return;
    }
    receive({ id: request.id, ok: true, result: null } as never);
  });
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const mount = async (snapshot: AppStateSnapshot = homeSnapshot) => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <AppShell snapshot={snapshot} />
        </BridgeProvider>,
      );
    });
  };
  const emit = async (event: string, payload: unknown) => {
    await act(async () => {
      receive({ event, payload } as never);
    });
  };
  const cleanup = () => {
    act(() => root.unmount());
    document.body.innerHTML = "";
  };
  return { posts, receive, client, container, mount, emit, cleanup };
}

function interruptedPayload(playbackPreserved = false) {
  return {
    schema: "connection.interrupted.v1" as const,
    serverAddress: "http://10.10.0.2:8090",
    playbackPreserved,
  };
}

describe("connection interruption screen", () => {
  it("recovers a missed interruption and restoration from snapshots alone", async () => {
    const h = harness();
    await h.mount({ ...homeSnapshot, interruption: interruptedPayload() });
    expect(h.container.querySelector(".astrid-interruption")).not.toBeNull();
    const stage = h.container.querySelector(".astrid-main");
    await h.mount(homeSnapshot);
    expect(h.container.querySelector(".astrid-interruption")).toBeNull();
    expect(h.container.querySelector(".astrid-main")).toBe(stage);
    h.cleanup();
  });

  it("is absent until native reports an interruption", async () => {
    const h = harness();
    await h.mount();
    expect(document.querySelector('[data-testid="connection-interruption"]')).toBeNull();
    h.cleanup();
  });

  it("appears over the still-mounted interface and keeps it mounted", async () => {
    const h = harness();
    await h.mount();
    const stageBefore = document.querySelector(".astrid-main");
    expect(stageBefore).not.toBeNull();

    await h.emit(Events.connectionInterrupted, interruptedPayload());
    expect(document.querySelector('[data-testid="connection-interruption"]')).not.toBeNull();
    // The browsing stage underneath was never replaced or unmounted.
    expect(document.querySelector(".astrid-main")).toBe(stageBefore);
    const text =
      document.querySelector('[data-testid="connection-interruption"]')?.textContent ?? "";
    expect(text).toContain(t("Connection interrupted"));
    expect(text).toContain(t("Try again"));
    h.cleanup();
  });

  it("mentions that playback is preserved when it is", async () => {
    const h = harness();
    await h.mount();
    await h.emit(Events.connectionInterrupted, interruptedPayload(true));
    expect(
      document.querySelector('[data-testid="connection-interruption"]')?.textContent,
    ).toContain(t("Playback will continue when the connection returns."));
    h.cleanup();
  });

  it("offers the offline Downloads page when local downloads exist", async () => {
    const h = harness();
    await h.mount();
    await h.emit(Events.connectionInterrupted, {
      ...interruptedPayload(),
      hasLocalDownloads: true,
    });
    const button = Array.from(document.querySelectorAll("button")).find(
      (node) => node.textContent?.trim() === t("Open Downloads"),
    ) as HTMLButtonElement | undefined;
    expect(button).not.toBeUndefined();
    await act(async () => {
      button?.click();
    });
    expect(document.querySelector('[data-testid="connection-interruption"]')).toBeNull();
    expect(h.container.textContent).toContain(t("Downloads"));
    expect(
      h.posts.some(
        (request) =>
          request.command === "connection.openDownloads" &&
          Object.keys(request.payload as Record<string, unknown>).length === 0,
      ),
    ).toBe(true);
    h.cleanup();
  });

  it("dismisses automatically on connection.restored", async () => {
    const h = harness();
    await h.mount();
    await h.emit(Events.connectionInterrupted, interruptedPayload());
    await h.emit(Events.connectionRestored, {
      schema: "connection.restored.v1",
      playbackReacquired: false,
    });
    expect(document.querySelector('[data-testid="connection-interruption"]')).toBeNull();
    h.cleanup();
  });

  it("sends connection.retry once per press and shows a loading state", async () => {
    const h = harness();
    await h.mount();
    await h.emit(Events.connectionInterrupted, interruptedPayload());

    const button = document.querySelector(
      '[data-testid="connection-interruption-retry"]',
    ) as HTMLButtonElement;
    expect(button).not.toBeNull();
    await act(async () => {
      button.click();
      button.click();
    });
    // The second press joined the first attempt: one command only.
    const retries = h.posts.filter((request) => request.command === "connection.retry");
    expect(retries).toHaveLength(1);
    expect(button.disabled).toBe(true);
    expect(button.getAttribute("aria-busy")).toBe("true");

    // While the attempt is in flight the screen shows one status line only:
    // a single spinner and "Connecting…", and the button keeps "Try again".
    const root = document.querySelector('[data-testid="connection-interruption"]') as HTMLElement;
    expect(root.querySelectorAll(".astrid-connection-interruption__spinner")).toHaveLength(1);
    expect(button.querySelector(".astrid-connection-interruption__spinner")).toBeNull();
    expect(button.textContent).toBe(t("Try again"));
    expect(root.textContent).toContain(t("Connecting…"));
    expect(root.textContent).not.toContain(t("Trying to reconnect…"));

    // The attempt fails: the screen stays up and re-enables retry quietly,
    // with no error notice.
    await act(async () => {
      h.receive({
        id: retries[0]!.id,
        ok: true,
        result: { schema: "connection.retry.v1", connected: false },
      } as never);
    });
    expect(document.querySelector('[data-testid="connection-interruption-notice"]')).toBeNull();
    expect(root.textContent).not.toContain(t("connectionInterruption.stillUnavailable"));
    expect(root.textContent).toContain(t("Trying to reconnect…"));
    expect(document.querySelector('[data-testid="connection-interruption"]')).not.toBeNull();
    expect(button.disabled).toBe(false);
    expect(button.textContent).toBe(t("Try again"));
    h.cleanup();
  });

  it("shows the app logo and the connection point as quiet metadata", async () => {
    const h = harness();
    await h.mount();
    await h.emit(Events.connectionInterrupted, interruptedPayload());
    const root = document.querySelector('[data-testid="connection-interruption"]') as HTMLElement;
    const logo = root.querySelector(".astrid-connection-interruption__logo") as HTMLImageElement;
    expect(logo).not.toBeNull();
    expect(logo.getAttribute("alt")).toBe("Astrid");
    const server = root.querySelector(".astrid-connection-interruption__server");
    expect(server?.textContent).toContain(t("Server details"));
    expect(server?.textContent).toContain("10.10.0.2:8090");
    expect(server?.textContent).toContain(t("Open Silo"));
    expect(server?.querySelector("a")?.getAttribute("href")).toBe("http://10.10.0.2:8090");
    // No card container and no warning-coloured badge icon.
    expect(root.querySelector(".astrid-connection-interruption__card")).toBeNull();
    expect(root.querySelector(".astrid-connection-interruption__badge")).toBeNull();
    h.cleanup();
  });

  it("keeps the preserved state after a failed retry and restores on the restored event", async () => {
    const h = harness();
    await h.mount();
    const stageBefore = document.querySelector(".astrid-main");
    await h.emit(Events.connectionInterrupted, interruptedPayload());

    const button = document.querySelector(
      '[data-testid="connection-interruption-retry"]',
    ) as HTMLButtonElement;
    await act(async () => {
      button.click();
    });
    const retry = h.posts.find((request) => request.command === "connection.retry")!;
    await act(async () => {
      h.receive({
        id: retry.id,
        ok: true,
        result: { schema: "connection.retry.v1", connected: false },
      } as never);
    });
    // Same stage instance still mounted underneath the interruption screen.
    expect(document.querySelector(".astrid-main")).toBe(stageBefore);

    // A later successful restoration dismisses the overlay and reveals the
    // very same preserved interface.
    await h.emit(Events.connectionRestored, {
      schema: "connection.restored.v1",
      playbackReacquired: true,
    });
    expect(document.querySelector('[data-testid="connection-interruption"]')).toBeNull();
    expect(document.querySelector(".astrid-main")).toBe(stageBefore);
    h.cleanup();
  });

  it("a second interruption replaces the first instead of stacking overlays", async () => {
    const h = harness();
    await h.mount();
    await h.emit(Events.connectionInterrupted, interruptedPayload());
    await h.emit(Events.connectionRestored, {
      schema: "connection.restored.v1",
      playbackReacquired: false,
    });
    await h.emit(Events.connectionInterrupted, interruptedPayload(true));
    expect(document.querySelectorAll('[data-testid="connection-interruption"]')).toHaveLength(1);
    expect(
      document.querySelector('[data-testid="connection-interruption"]')?.textContent,
    ).toContain(t("Playback will continue when the connection returns."));
    h.cleanup();
  });
});
