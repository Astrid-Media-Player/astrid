import { act } from "react";
import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type { DownloadsCapabilityState } from "../src/bridge/types";
import { DownloadsScreen, qualityLabel, unavailableDetail } from "../src/features/downloads";
import { t } from "../src/i18n";
import { Icon } from "../src/components/common/Icon";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

// The Downloads destination is always in the sidebar; the page itself reports
// whether the server enables downloads for this profile. These tests lock the
// bridge command name, the payload shape, and the friendly reason strings.

describe("downloads bridge contract", () => {
  it("names the capability command", () => {
    expect(Commands.downloadsCapability).toBe("downloads.capability");
  });

  it("locks the payload shape the native side sends", () => {
    const state: DownloadsCapabilityState = {
      schema: "downloads.capability.v1",
      availability: "available",
      serverState: "available",
      qualityPresets: ["original", "10mbps", "2mbps"],
      seasonDownload: false,
      seriesMonitoring: false,
      fileDelivery: false,
      boundedCreation: true,
      boundedManifests: true,
      revision: "rev-1",
    };
    expect(JSON.parse(JSON.stringify(state))).toEqual(state);
    expect(Object.keys(state).sort()).toEqual([
      "availability",
      "boundedCreation",
      "boundedManifests",
      "fileDelivery",
      "qualityPresets",
      "revision",
      "schema",
      "seasonDownload",
      "seriesMonitoring",
      "serverState",
    ]);
  });

  it("carries a friendly reason when downloads are not available", () => {
    const disabled: DownloadsCapabilityState = {
      schema: "downloads.capability.v1",
      availability: "disabled",
      reason: "serverDisabled",
      serverState: "disabled",
      qualityPresets: [],
      seasonDownload: false,
      seriesMonitoring: false,
      fileDelivery: false,
      boundedCreation: false,
      boundedManifests: false,
    };
    expect(disabled.availability).toBe("disabled");
    expect(disabled.reason).toBe("serverDisabled");
    const unavailable: DownloadsCapabilityState = {
      ...disabled,
      availability: "unavailable",
      reason: "unsupported",
      serverState: undefined,
    };
    expect(unavailable.availability).toBe("unavailable");
    expect(unavailable.reason).toBe("unsupported");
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

  it("labels the documented quality presets and never exposes remux", () => {
    expect(qualityLabel("original")).toBe("Original");
    expect(qualityLabel("20mbps")).toBe("20 Mbps · up to 2160p");
    expect(qualityLabel("10mbps")).toBe("10 Mbps · up to 1080p");
    expect(qualityLabel("5mbps")).toBe("5 Mbps · up to 1080p");
    expect(qualityLabel("2mbps")).toBe("2 Mbps · up to 720p");
    expect(qualityLabel("1mbps")).toBe("1 Mbps · up to 480p");
    expect(qualityLabel("remux")).toBe("remux");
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
    schema: "downloads.capability.v1",
    availability: "disabled",
    reason: "serverDisabled",
    serverState: "disabled",
    qualityPresets: [],
    seasonDownload: false,
    seriesMonitoring: false,
    fileDelivery: false,
    boundedCreation: false,
    boundedManifests: false,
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
    const { container, unmount } = await renderWith({
      ...disabledState,
      availability: "available",
      reason: undefined,
      serverState: "available",
      qualityPresets: ["original", "10mbps", "2mbps"],
      seasonDownload: true,
      boundedCreation: true,
      boundedManifests: true,
    });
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
      serverState: undefined,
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
});
