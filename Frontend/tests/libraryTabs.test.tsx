import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeClient } from "../src/bridge/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { LibraryScreen } from "../src/features/home/LibraryScreen";
import { createShim } from "../src/bridge/shim";
import { describe, expect, it } from "vitest";
import { Commands, type CatalogGridState } from "../src/bridge/types";
import { t } from "../src/i18n";

// The library page's tabs beside Recommended: Library (the library's whole
// catalog as a grid) and Collections (the library's curated collections).
describe("library tabs", () => {
  it("names the bridge commands the tabs use", () => {
    expect(Commands.libraryCollections).toBe("library.collections");
    expect(Commands.libraryBrowse).toBe("library.browse");
    expect(Commands.collectionItems).toBe("collection.items");
  });

  it("labels the three library tabs", () => {
    expect(t("Recommended")).toBe("Recommended");
    expect(t("Library")).toBe("Library");
    expect(t("Collections")).toBe("Collections");
    expect(t("{count} titles", { count: "3" })).toBe("3 titles");
    expect(t("1 title")).toBe("1 title");
  });

  it("paints the sidebar's library name while the library page request is in flight", async () => {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    const shim = createShim(() => {});
    const client = new BridgeClient(shim.bridge);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <LibraryScreen
            libraryID="1"
            libraryName="Movies"
            openTitle={() => {}}
            openSection={() => {}}
            playCard={() => {}}
          />
        </BridgeProvider>,
      );
    });
    expect(container.querySelector(".astrid-page__title")?.textContent).toBe("Movies");
    await act(async () => root.unmount());
    container.remove();
  });

  it("keeps the tab strip mounted and enters each newly selected panel", async () => {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    const emptyGrid: CatalogGridState = {
      schema: "catalog.grid.v1",
      loading: "loaded",
      items: [],
      total: 0,
      totalExact: true,
      hasMore: false,
      isLoadingMore: false,
    };
    const { bridge, receive } = createShim((request) => {
      const result = request.command === Commands.libraryBrowse ? emptyGrid : undefined;
      queueMicrotask(() => receive({ id: request.id, ok: true, result }));
    });
    const client = new BridgeClient(bridge);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const render = async (
      tab: "recommended" | "library" | "collections",
      libraryName = "Movies",
    ) => {
      await act(async () => {
        root.render(
          <BridgeProvider bridge={client}>
            <LibraryScreen
              libraryID="1"
              libraryName={libraryName}
              tab={tab}
              openTitle={() => {}}
              openSection={() => {}}
              playCard={() => {}}
            />
          </BridgeProvider>,
        );
      });
    };
    const panel = () => container.querySelector('[role="tabpanel"]');
    try {
      await render("recommended");
      const strip = container.querySelector('[role="tablist"]');
      const indicator = strip?.querySelector(".astrid-segmented__indicator");
      expect(indicator).toBeTruthy();
      expect(
        Array.from(strip?.querySelectorAll('[role="tab"]') ?? [], (tab) => tab.textContent),
      ).toEqual(["Recommended", "Library", "Collections"]);
      expect(panel()?.classList.contains("astrid-page__transition")).toBe(false);

      for (const tab of ["library", "collections", "recommended"] as const) {
        const oldPanel = panel();
        await render(tab);
        expect(container.querySelector('[role="tablist"]')).toBe(strip);
        expect(strip?.querySelector(".astrid-segmented__indicator")).toBe(indicator);
        expect(container.querySelectorAll('[role="tabpanel"]')).toHaveLength(1);
        expect(panel()).not.toBe(oldPanel);
        expect(panel()?.classList.contains("astrid-page__transition")).toBe(true);
        const selected = strip?.querySelector('[aria-selected="true"]');
        expect(panel()?.getAttribute("aria-labelledby")).toBe(selected?.id);
        expect(selected?.getAttribute("aria-controls")).toBe(panel()?.id);
        expect(container.querySelector(".astrid-library__count")?.textContent).toBe(
          tab === "library" ? "0 titles" : undefined,
        );
      }

      const currentPanel = panel();
      await render("recommended", "Films");
      expect(panel()).toBe(currentPanel);
    } finally {
      await act(async () => root.unmount());
      container.remove();
    }
  });
});
