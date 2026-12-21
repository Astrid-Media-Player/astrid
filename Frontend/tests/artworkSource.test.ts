import { afterEach, describe, expect, it } from "vitest";
import { artworkSource } from "../src/utils/artworkSource";

afterEach(() => {
  delete (window as { astridBridge?: unknown }).astridBridge;
});

describe("artworkSource", () => {
  it("leaves URLs unchanged when the native bridge is absent", () => {
    expect(artworkSource("https://example.test/poster.webp?exp=1&sig=x", "poster")).toBe(
      "https://example.test/poster.webp?exp=1&sig=x",
    );
  });

  it("routes remote artwork through the native image scheme when the bridge exists", () => {
    (window as { astridBridge?: unknown }).astridBridge = {};
    const raw = "https://example.test/api/v2/artwork/local/a.webp?exp=1&sig=a%2Bb";
    const source = artworkSource(raw, "poster", "movie:heat");
    expect(source).toMatch(/^astrid-artwork:\/\/image\?/);
    const parsed = new URL(source!);
    expect(parsed.searchParams.get("url")).toBe(raw);
    expect(parsed.searchParams.get("kind")).toBe("poster");
    expect(parsed.searchParams.get("media")).toBe("movie:heat");
  });

  it("passes data previews, local assets and existing scheme URLs through", () => {
    (window as { astridBridge?: unknown }).astridBridge = {};
    const data = "data:image/webp;base64,UklGRg==";
    expect(artworkSource(data, "poster")).toBe(data);
    expect(artworkSource("./assets/logo.svg")).toBe("./assets/logo.svg");
    const scheme = "astrid-artwork://image?url=https%3A%2F%2Fexample.test%2Fa.webp";
    expect(artworkSource(scheme)).toBe(scheme);
    expect(artworkSource(undefined)).toBeUndefined();
  });
});
