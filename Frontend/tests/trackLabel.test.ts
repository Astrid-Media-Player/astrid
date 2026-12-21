import { describe, expect, it } from "vitest";
import { trackLabel } from "../src/features/detail/trackLabel";

describe("title track labels", () => {
  it("preserves short labels and the exact cutoff", () => {
    expect(trackLabel("English · SDH")).toBe("English · SDH");
    expect(trackLabel("a".repeat(52))).toBe("a".repeat(52));
  });

  it("keeps the language and release ending of long subtitles", () => {
    const name = "日本語 · " + "🎬".repeat(80) + " · SDH · SRT";
    const result = trackLabel(name);
    expect(Array.from(result)).toHaveLength(52);
    expect(result.startsWith("日本語 · ")).toBe(true);
    expect(result).toContain("🎬…🎬");
    expect(result.endsWith(" · SDH · SRT")).toBe(true);
  });
});
