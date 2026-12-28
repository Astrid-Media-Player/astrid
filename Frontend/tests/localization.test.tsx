import { App } from "../src/app/App";
import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import {
  applyResolvedLanguage,
  registerLocale,
  getLocale,
  matchLocaleTag,
  setLocale,
  shippedLocales,
  t,
} from "../src/i18n";
import { useLocale } from "../src/hooks/useLocale";
import { preferenceTitle } from "../src/features/settings/settingsText";
import { Events } from "../src/bridge/types";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

// The interface language comes from Silo: the acting profile's
// `ui.app_language` resolved by the native side and applied over the bridge.
describe("locale matching (Silo's documented client rules)", () => {
  it("matches regional tags to their language", () => {
    expect(matchLocaleTag("da-DK", ["da"])).toBe("da");
    expect(matchLocaleTag("ja-JP", ["ja"])).toBe("ja");
    expect(matchLocaleTag("ja_JP", ["ja"])).toBe("ja");
    expect(matchLocaleTag("en-GB", shippedLocales())).toBe("en");
  });

  it("does not match unsupported, private-use or pseudo tags", () => {
    expect(matchLocaleTag("xx", shippedLocales())).toBeUndefined();
    expect(matchLocaleTag("es-MX", shippedLocales())).toBeUndefined();
    expect(matchLocaleTag("x-private", shippedLocales())).toBeUndefined();
    expect(matchLocaleTag("en-XA", shippedLocales())).toBeUndefined();
    expect(matchLocaleTag("", shippedLocales())).toBeUndefined();
  });

  it("falls back to English for unsupported profile languages", () => {
    expect(shippedLocales()).toEqual(["en"]);
    expect(applyResolvedLanguage("ja")).toBe("en");
    expect(preferenceTitle({ key: "sample", title: "Example" })).toBe("Example");
  });
});

describe("live language change", () => {
  afterEach(() => setLocale("en"));

  it("re-renders subscribed components when the resolved language changes", async () => {
    registerLocale("da", { Cancel: "Annuller" });
    function Label() {
      const locale = useLocale();
      return (
        <span data-testid="label">
          {locale}:{t("Cancel")}
        </span>
      );
    }
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(<Label />);
    });
    expect(container.textContent).toBe("en:Cancel");
    await act(async () => {
      applyResolvedLanguage("da");
    });
    expect(container.textContent).toBe("da:Annuller");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("names the language-changed event in the bridge contract", () => {
    expect(Events.languageChanged).toBe("app.languageChanged");
  });

  it("applies the snapshot language and follows app.languageChanged from the bridge", async () => {
    registerLocale("da", { "Server address": "Serveradresse" });
    registerLocale("ja", { "Server address": "サーバーのアドレス" });
    const snapshot = {
      schema: "app.state.v1",
      stage: "connection",
      language: "da",
    };
    // Install a minimal bridge on window: the App root resolves it at mount.
    const listeners = new Map<string, Array<(payload: unknown) => void>>();
    const previous = (window as { astridBridge?: unknown }).astridBridge;
    (window as { astridBridge?: unknown }).astridBridge = {
      send: (command: string) => {
        if (command === "notifications.update")
          return Promise.resolve({ visible: [], retained: [] });
        if (command === "app.ready") return Promise.resolve(null);
        if (command === "app.getState") return Promise.resolve(snapshot);
        return Promise.resolve(null);
      },
      on: (event: string, handler: (payload: unknown) => void) => {
        const list = listeners.get(event) ?? [];
        list.push(handler);
        listeners.set(event, list);
        return () => {};
      },
    };
    const emit = (event: string, payload: unknown) => {
      for (const handler of listeners.get(event) ?? []) handler(payload);
    };
    const emitMessage = (event: string, payload: unknown) => emit(event, payload);

    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(<App />);
    });
    // Wait for the ready → getState round trip to apply the snapshot.
    await act(async () => {
      await Promise.resolve();
      await Promise.resolve();
    });
    expect(getLocale()).toBe("da");
    // The connection screen's Danish title is drawn.
    expect(container.textContent ?? "").toContain("Serveradresse");

    await act(async () => {
      emitMessage(Events.languageChanged, { schema: "app.language.v1", language: "ja" });
    });
    expect(getLocale()).toBe("ja");
    expect(container.textContent ?? "").toContain("サーバーのアドレス");

    act(() => root.unmount());
    document.body.innerHTML = "";
    (window as { astridBridge?: unknown }).astridBridge = previous;
  });
});
