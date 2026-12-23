import { act } from "react";
import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands, Events } from "../src/bridge/types";
import type { DownloadEligibility, DownloadsCapabilityState } from "../src/bridge/types";
import { DownloadsScreen, qualityLabel, unavailableDetail } from "../src/features/downloads";
import { t } from "../src/i18n";
import { Icon } from "../src/components/common/Icon";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

// The Downloads destination is always in the sidebar; the page itself reports
// whether the server enables downloads for this profile. These tests lock the
// bridge command name, the payload shape, and the friendly reason strings.

describe("downloads bridge contract", () => {
  it("names the commands and the change event", () => {
    expect(Commands.downloadsCapability).toBe("downloads.capability");
    expect(Commands.downloadsEligibility).toBe("downloads.eligibility");
    expect(Events.downloadsCapabilityChanged).toBe("downloads.capabilityChanged");
  });

  it("locks the capability shape the native side sends", () => {
    const state: DownloadsCapabilityState = {
      schema: "downloads.capability.v2",
      availability: "available",
      qualities: [{ preset: "original" }, { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720 }],
      canDownload: true,
      canDownloadSeasons: true,
      canMonitorSeries: false,
    };
    expect(Object.keys(state).sort()).toEqual([
      "availability",
      "canDownload",
      "canDownloadSeasons",
      "canMonitorSeries",
      "qualities",
      "schema",
    ]);
  });

  it("locks the eligibility shape the native side sends", () => {
    const refused: DownloadEligibility = {
      schema: "downloads.eligibility.v1",
      itemID: "series:1",
      episodeID: "episode:1",
      eligible: false,
      reason: "noFile",
      qualities: [],
      acceptsVersion: false,
    };
    expect(Object.keys(refused).sort()).toEqual([
      "acceptsVersion",
      "eligible",
      "episodeID",
      "itemID",
      "qualities",
      "reason",
      "schema",
    ]);
  });
});

describe("downloads page strings", () => {
  it("labels the sidebar destination", () => {
    expect(t("Downloads")).toBe("Downloads");
  });

  it("gives every unavailable reason its own friendly explanation", () => {
    const reasons = ["serverDisabled", "accountNotAllowed", "unsupported", "error"] as const;
    const details = reasons.map((reason) => unavailableDetail(reason));
    for (const detail of details) {
      expect(detail.length).toBeGreaterThan(20);
      expect(detail.startsWith("downloads.")).toBe(false);
    }
    expect(new Set(details).size).toBe(reasons.length);
    expect(unavailableDetail("serverDisabled")).toBe(
      t(
        "Downloads are turned off on this server. If you'd expect to download, ask your server admin to enable this for you.",
      ),
    );
    expect(unavailableDetail("accountNotAllowed")).toBe(
      t("Downloads are turned on for this server, but this profile isn't allowed to download."),
    );
    expect(unavailableDetail("unsupported")).toBe(
      t(
        "This server doesn't offer downloads. Update your server to download titles for offline viewing.",
      ),
    );
    expect(unavailableDetail(undefined)).toBe(
      t(
        "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
      ),
    );
  });

  it("labels presets with the limits the server reports, not assumed ones", () => {
    expect(qualityLabel({ preset: "original" })).toBe("Original");
    expect(qualityLabel({ preset: "20mbps", bitrateKbps: 20000, maxHeight: 1080 })).toBe(
      "20 Mbps · up to 1080p",
    );
    expect(qualityLabel({ preset: "2mbps", bitrateKbps: 2000 })).toBe("2 Mbps");
    expect(qualityLabel({ preset: "2mbps" })).toBe("2mbps");
  });

  it("draws the downloads icon from the shared Phosphor map", () => {
    const markup = renderToStaticMarkup(<Icon name="download" />);
    expect(markup).toContain("<svg");
  });
});

// The page is always reachable; when downloads are unavailable it shows the
// heading and the friendly reason (and a retry for a failed read).
describe("DownloadsScreen", () => {
  const disabledState: DownloadsCapabilityState = {
    schema: "downloads.capability.v2",
    availability: "disabled",
    reason: "serverDisabled",
    qualities: [],
    canDownload: false,
    canDownloadSeasons: false,
    canMonitorSeries: false,
  };
  const availableState: DownloadsCapabilityState = {
    ...disabledState,
    availability: "available",
    reason: undefined,
    qualities: [
      { preset: "original" },
      { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 },
      { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720 },
    ],
    canDownload: true,
    canDownloadSeasons: true,
  };

  async function renderWith(result: DownloadsCapabilityState) {
    const container = document.createElement("div");
    const root = createRoot(container);
    const { receive, bridge } = createShim((request) => {
      // Answer the capability read immediately with the scripted state.
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <DownloadsScreen />
        </BridgeProvider>,
      );
    });
    return {
      container,
      announce: async (payload: DownloadsCapabilityState) => {
        await act(async () => receive({ event: Events.downloadsCapabilityChanged, payload }));
      },
      unmount: async () => {
        await act(async () => root.unmount());
      },
    };
  }

  it("shows the friendly message when the server has downloads switched off", async () => {
    const { container, unmount } = await renderWith(disabledState);
    expect(container.textContent).toContain("Downloads");
    expect(container.textContent).toContain(t("Downloads aren't available right now"));
    expect(container.textContent).toContain(
      t(
        "Downloads are turned off on this server. If you'd expect to download, ask your server admin to enable this for you.",
      ),
    );
    expect(container.textContent).not.toContain("Try again");
    await unmount();
  });

  it("shows the available quality presets in server order when downloads are on", async () => {
    const { container, unmount } = await renderWith(availableState);
    const items = Array.from(container.querySelectorAll(".astrid-downloads__item")).map((node) =>
      node.textContent?.trim(),
    );
    expect(items.slice(0, 3)).toEqual(["Original", "10 Mbps · up to 1080p", "2 Mbps · up to 720p"]);
    expect(container.textContent).toContain(t("Download whole seasons"));
    await unmount();
  });

  it("offers a retry when the capability could not be read", async () => {
    const { container, unmount } = await renderWith({
      ...disabledState,
      availability: "unavailable",
      reason: "error",
      failure: {
        kind: "unreachable",
        title: "Unable to connect",
        message: "Check the server.",
        canRetry: true,
      },
    });
    expect(container.textContent).toContain(
      t(
        "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
      ),
    );
    expect(container.textContent).toContain("Try again");
    await unmount();
  });

  it("withdraws the offer when the native capability changes", async () => {
    const { container, announce, unmount } = await renderWith(availableState);
    expect(container.textContent).toContain("10 Mbps · up to 1080p");
    await announce({ ...disabledState, availability: "unavailable", reason: "unknown" });
    expect(container.querySelector('[aria-busy="true"]')).not.toBeNull();
    expect(container.textContent).not.toContain("10 Mbps");
    await announce({ ...disabledState, reason: "accountNotAllowed" });
    expect(container.textContent).toContain(unavailableDetail("accountNotAllowed"));
    await unmount();
  });
});
