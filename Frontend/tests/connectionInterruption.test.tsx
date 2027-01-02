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
import layout from "../src/styles/layout.css?inline";
import screens from "../src/styles/screens.css?inline";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const homeSnapshot: AppStateSnapshot = {
  schema: "app.state.v1",
  stage: "home",
  server: { baseURL: "http://10.10.0.2:8090", serverID: "srv-1" },
  account: { id: "a1", username: "laura", isAdministrator: false, canCurateMetadata: false },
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
          rows: [
            {
              id: "recent",
              title: "Recently added",
              sectionType: "recently_added",
              collections: [],
              items: [{ id: "movie:heat", kind: "movie", headline: "Heat", isSeries: false }],
            },
          ],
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

describe("connection banner", () => {
  it("opens Settings offline with one plain message and a working connection check", async () => {
    const h = harness((request) => {
      if (request.command === "connection.check") return true;
      if (request.command !== "preferences.state") return undefined;
      h.receive({
        id: request.id,
        ok: true,
        result: {
          loading: "failed",
          failure: {
            kind: "unreachable",
            title: "No server",
            message: "Check it.",
            canRetry: true,
          },
          groups: [],
        },
      } as never);
      return true;
    });
    await h.mount({ ...homeSnapshot, interruption: interruptedPayload() });
    await h.emit(Events.command, { command: "settings" });
    const sheet = document.querySelector(".astrid-settings")!;
    expect(sheet.querySelectorAll(".astrid-connection-banner")).toHaveLength(1);
    const status = () => sheet.querySelector(".astrid-connection-banner [role=status]");
    expect(status()?.textContent).toContain(t("Connection lost"));
    expect(status()?.textContent).toContain(t("You can still change settings stored on this Mac."));
    expect(sheet.querySelector(".astrid-settings__section-title")?.textContent).toBe("Appearance");
    expect(sheet.textContent).not.toContain("No server");
    const check = sheet.querySelector<HTMLButtonElement>(".astrid-connection-banner button")!;
    check.focus();
    await act(async () => check.click());
    expect(document.activeElement).toBe(check);
    expect(check.getAttribute("aria-busy")).toBe("true");
    expect(check.getAttribute("aria-disabled")).toBe("true");
    const firstCheck = h.posts.find((request) => request.command === "connection.check")!;
    await act(async () => {
      h.receive({ id: firstCheck.id, ok: true, result: { connected: false } });
    });
    expect(status()?.textContent).toContain(t("Still offline"));
    expect(document.activeElement).toBe(check);

    const subtitles = Array.from(
      sheet.querySelectorAll<HTMLButtonElement>(".astrid-settings__nav-item"),
    ).find((button) => button.textContent?.trim() === t("Subtitles"))!;
    await act(async () => subtitles.click());
    expect(sheet.querySelectorAll(".astrid-connection-banner")).toHaveLength(1);
    expect(status()?.textContent).toBe(t("Connection lost"));
    expect(sheet.textContent).toContain(t("Settings will load when Silo reconnects."));
    const offlineCheck = sheet.querySelector<HTMLButtonElement>(
      ".astrid-connection-banner button",
    )!;
    await act(async () => offlineCheck.click());
    const offlineRequest = h.posts.filter((request) => request.command === "connection.check")[1]!;
    await act(async () => {
      h.receive({ id: offlineRequest.id, ok: true, result: { connected: false } });
    });
    expect(status()?.textContent).toContain(t("Still offline"));
    await act(async () => offlineCheck.click());
    expect(sheet.querySelector(".astrid-connection-banner button")).toBe(offlineCheck);
    expect(offlineCheck.getAttribute("aria-busy")).toBe("true");
    expect(offlineCheck.disabled).toBe(true);
    expect(status()?.textContent).toContain(t("Still offline"));

    await h.emit(Events.connectionRestored, {
      schema: "connection.restored.v1",
      playbackReacquired: false,
    });
    expect(status()).toBeNull();
    localStorage.removeItem("astrid.settings.section");
    h.cleanup();
  });

  it("recovers a missed interruption and restoration from snapshots alone", async () => {
    const h = harness();
    await h.mount({ ...homeSnapshot, interruption: interruptedPayload() });
    expect(h.container.querySelector(".astrid-connection-banner")).not.toBeNull();
    const stage = h.container.querySelector(".astrid-main");
    await h.mount(homeSnapshot);
    expect(h.container.querySelector(".astrid-connection-banner")?.hasAttribute("inert")).toBe(
      true,
    );
    expect(h.container.querySelector(".astrid-main")).toBe(stage);
    h.cleanup();
  });

  it("is absent until native reports an interruption", async () => {
    const h = harness();
    await h.mount();
    expect(h.container.querySelector(".astrid-connection-banner[data-interrupted]")).toBeNull();
    h.cleanup();
  });

  it("preserves the cached page and scroll position and disables server controls until restoration", async () => {
    const h = harness();
    await h.mount();
    const page = h.container.querySelector("main")!;
    const content = page.querySelector(".astrid-page__transition")!;
    page.scrollTop = 120;
    const library = () =>
      Array.from(h.container.querySelectorAll<HTMLButtonElement>("nav button")).find(
        (button) => button.textContent === "Films",
      )!;
    const row = library();
    const badge = row.querySelector(".astrid-sidebar__unavailable");
    const poster = content.querySelector<HTMLButtonElement>(".astrid-poster-card__open")!;
    const banner = h.container.querySelector(".astrid-connection-banner");
    const retry = banner?.querySelector("button");
    const announcement = h.container.querySelector('[data-testid="connection-announcement"]');
    expect(badge?.parentElement?.getAttribute("aria-hidden")).toBe("true");
    expect(announcement?.textContent).toBe("");
    expect(row.disabled).toBe(false);
    expect(poster.disabled).toBe(false);
    await h.emit(Events.connectionInterrupted, interruptedPayload(true));
    await h.emit(Events.connectionInterrupted, interruptedPayload(true));
    expect(h.container.querySelectorAll(".astrid-connection-banner")).toHaveLength(1);
    expect(h.container.querySelector(".astrid-connection-banner")?.textContent).toContain(
      t("Connection lost"),
    );
    expect(announcement?.textContent).toContain("Check Downloads for offline playback.");
    expect(content.hasAttribute("inert")).toBe(true);
    expect(page.getAttribute("aria-disabled")).toBe("true");
    expect(library()).toBe(row);
    expect(row.disabled).toBe(true);
    expect(poster.disabled).toBe(true);
    expect(banner?.hasAttribute("inert")).toBe(false);
    await act(async () => {
      poster.click();
      row.click();
      row.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true }));
      row.dispatchEvent(
        new KeyboardEvent("keydown", { key: "Enter", ctrlKey: true, bubbles: true }),
      );
    });
    expect(h.container.querySelector("main")).toBe(page);
    expect(document.querySelector(".astrid-context-menu")).toBeNull();
    expect(h.container.querySelector<HTMLInputElement>('input[type="search"]')?.disabled).toBe(
      true,
    );
    await h.emit(Events.connectionRestored, { playbackReacquired: false });
    expect(h.container.querySelector("main")).toBe(page);
    expect(page.querySelector(".astrid-page__transition")).toBe(content);
    expect(page.scrollTop).toBe(120);
    expect(content.hasAttribute("inert")).toBe(false);
    expect(page.hasAttribute("aria-disabled")).toBe(false);
    expect(library()).toBe(row);
    expect(row.querySelector(".astrid-sidebar__unavailable")).toBe(badge);
    expect(content.querySelector(".astrid-poster-card__open")).toBe(poster);
    expect(poster.disabled).toBe(false);
    expect(row.disabled).toBe(false);
    expect(banner?.hasAttribute("inert")).toBe(true);
    expect(retry?.disabled).toBe(true);
    expect(announcement?.textContent).toBe("");

    await act(async () => {
      row.dispatchEvent(
        new KeyboardEvent("keydown", { key: "Enter", ctrlKey: true, bubbles: true }),
      );
    });
    expect(document.querySelector(".astrid-context-menu")).not.toBeNull();
    await h.emit(Events.connectionInterrupted, interruptedPayload());
    expect(document.querySelector(".astrid-context-menu")).toBeNull();
    expect(library()).toBe(row);
    expect(row.disabled).toBe(true);
    expect(banner?.querySelector("button")).toBe(retry);
    h.cleanup();
  });

  it("removes the launch splash even when the Home read has not returned", async () => {
    const h = harness((request) => (request.command === "home.layout" ? true : undefined));
    await h.mount({ ...homeSnapshot, interruption: interruptedPayload() });
    expect(h.container.querySelector(".astrid-splash")).toBeNull();
    expect(h.container.querySelector("nav")?.textContent).toContain(t("Downloads"));
    h.cleanup();
  });

  it("keeps Downloads available during an outage and preserves it on restoration", async () => {
    const h = harness();
    await h.mount({ ...homeSnapshot, interruption: interruptedPayload() });
    const downloads = Array.from(
      h.container.querySelectorAll<HTMLButtonElement>("nav button"),
    ).find((button) => button.textContent === t("Downloads"))!;
    expect(downloads.disabled).toBe(false);
    expect(downloads.querySelector(".astrid-sidebar__unavailable")).toBeNull();
    await act(async () => downloads.click());
    const page = h.container.querySelector(".astrid-downloads");
    expect(page).not.toBeNull();
    expect(page?.closest("[inert]")).toBeNull();
    expect(h.container.querySelector(".astrid-connection-banner")).not.toBeNull();
    await h.mount(homeSnapshot);
    expect(h.container.querySelector(".astrid-downloads")).toBe(page);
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
    expect(h.container.querySelector(".astrid-connection-banner[data-interrupted]")).toBeNull();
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

    expect(button.getAttribute("aria-label")).toBe(t("Checking…"));
    expect(button.querySelector(".astrid-spin")).not.toBeNull();
    await act(async () => {
      h.receive({
        id: retries[0]!.id,
        ok: true,
        result: { schema: "connection.retry.v1", connected: false },
      } as never);
    });
    const status = h.container.querySelector('[data-testid="connection-announcement"]')!;
    expect(status.textContent).toContain(t("Still offline"));
    expect(button.disabled).toBe(false);
    expect(button.textContent).toBe(t("Check connection"));
    await act(async () => button.click());
    expect(h.container.querySelector('[data-testid="connection-interruption-retry"]')).toBe(button);
    expect(button.textContent).toBe(t("Check connection"));
    expect(status.textContent).toContain(t("Still offline"));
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
    // Same stage instance still mounted during the outage.
    expect(document.querySelector(".astrid-main")).toBe(stageBefore);

    // A later successful restoration removes the banner and keeps the
    // very same preserved interface.
    await h.emit(Events.connectionRestored, {
      schema: "connection.restored.v1",
      playbackReacquired: true,
    });
    expect(h.container.querySelector(".astrid-connection-banner[data-interrupted]")).toBeNull();
    expect(document.querySelector(".astrid-main")).toBe(stageBefore);
    h.cleanup();
  });

  it("ignores late replies from a previous outage", async () => {
    const h = harness();
    await h.mount();
    await h.emit(Events.connectionInterrupted, interruptedPayload());
    await act(async () =>
      h.container.querySelector<HTMLButtonElement>(".astrid-connection-banner button")!.click(),
    );
    const retry = h.posts.find((request) => request.command === "connection.retry")!;
    await act(async () => {
      h.receive({ event: Events.connectionRestored, payload: { playbackReacquired: false } });
      h.receive({ event: Events.connectionInterrupted, payload: interruptedPayload() });
    });
    const button = h.container.querySelector<HTMLButtonElement>(
      ".astrid-connection-banner button",
    )!;
    await act(async () => button.click());
    const requests = h.posts.filter((request) => request.command === "connection.retry");
    expect(requests).toHaveLength(2);
    await act(async () => {
      h.receive({ id: retry.id, ok: true, result: { connected: false } } as never);
    });
    expect(button.disabled).toBe(true);
    expect(h.container.querySelectorAll(".astrid-connection-banner")).toHaveLength(1);
    expect(
      h.container.querySelector(
        ".astrid-connection-banner__status .astrid-connection-check-slot > :not([aria-hidden])",
      )?.textContent,
    ).toBe(t("Connection lost"));
    h.cleanup();
  });
});

it("applies outage cursors independently of the optional recovery transitions", () => {
  const style = document.createElement("style");
  style.textContent = layout + screens;
  document.head.appendChild(style);
  try {
    const rules = Array.from(style.sheet!.cssRules);
    const normalMotion = rules
      .filter((rule) => rule instanceof CSSMediaRule)
      .filter((rule) => rule.conditionText === "(prefers-reduced-motion: no-preference)")
      .flatMap((rule) => Array.from(rule.cssRules));
    for (const selector of [
      '.astrid-page[aria-disabled="true"]',
      ".astrid-sidebar__row:disabled",
      ".astrid-poster-card__open:disabled",
      ".astrid-search-field:has(> .astrid-search-field__input:disabled)",
    ]) {
      const rule = rules.find(
        (rule) => rule instanceof CSSStyleRule && rule.selectorText === selector,
      );
      expect((rule as CSSStyleRule)?.style.getPropertyValue("cursor")).toBe("not-allowed");
    }
    for (const [selector, property] of [
      [".astrid-shell > .astrid-connection-banner", "opacity"],
      [".astrid-sidebar__glyph,\n  .astrid-sidebar__unavailable", "opacity"],
      [".astrid-poster-card__media", "filter"],
    ] as const) {
      const rule = normalMotion.find(
        (rule) =>
          rule instanceof CSSStyleRule &&
          rule.selectorText.replace(/\s+/g, " ") === selector.replace(/\s+/g, " "),
      );
      expect((rule as CSSStyleRule)?.style.getPropertyValue("transition")).toContain(
        `${property} var(--motion-slow)`,
      );
    }
  } finally {
    style.remove();
  }
});
