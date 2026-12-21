import { describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { Commands } from "../src/bridge/types";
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

  it("renders the tablist with the three tabs", () => {
    // The tab bar is a plain tablist with role=tab buttons; rendered through
    // the same i18n keys the screen uses.
    const html = renderToStaticMarkup(
      <div role="tablist">
        {["Recommended", "Library", "Collections"].map((key) => (
          <button key={key} type="button" role="tab">
            {t(key)}
          </button>
        ))}
      </div>,
    );
    expect(html).toContain('role="tab"');
    expect(html).toContain("Recommended");
    expect(html).toContain("Collections");
  });

  it("paints the sidebar's library name while the library page request is in flight", async () => {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
    const { createRoot } = await import("react-dom/client");
    const { act } = await import("react");
    const { BridgeClient } = await import("../src/bridge/client");
    const { BridgeProvider } = await import("../src/app/BridgeContext");
    const { LibraryScreen } = await import("../src/features/home/LibraryScreen");
    const { createShim } = await import("../src/bridge/shim");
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
});
