import { describe, expect, it } from "vitest";
import { analyzeBackdrop, relativeLuminance } from "../src/utils/backdropContrast";

function solid(width: number, height: number, rgb: [number, number, number]): Uint8ClampedArray {
  const data = new Uint8ClampedArray(width * height * 4);
  for (let i = 0; i < width * height; i += 1) {
    data[i * 4] = rgb[0];
    data[i * 4 + 1] = rgb[1];
    data[i * 4 + 2] = rgb[2];
    data[i * 4 + 3] = 255;
  }
  return data;
}

// The backdrop gets a dark scrim when its text region is bright enough to
// compete with the lettering; dim artwork needs none.
describe("analyzeBackdrop", () => {
  it("reports relative luminance matching the WCAG formula", () => {
    expect(relativeLuminance(0, 0, 0)).toBe(0);
    expect(relativeLuminance(255, 255, 255)).toBeCloseTo(1, 5);
    expect(relativeLuminance(128, 128, 128)).toBeGreaterThan(0.2);
    expect(relativeLuminance(128, 128, 128)).toBeLessThan(0.25);
  });

  it("leaves dark artwork without a scrim", () => {
    const result = analyzeBackdrop(solid(64, 48, [16, 16, 24]), 64, 48);
    expect(result.bright).toBe(false);
    expect(result.scrim).toBe(0);
  });

  it("adds a scrim for bright white artwork", () => {
    const result = analyzeBackdrop(solid(64, 48, [255, 255, 255]), 64, 48);
    expect(result.bright).toBe(true);
    expect(result.scrim).toBeGreaterThan(0);
    expect(result.scrim).toBeLessThanOrEqual(0.55);
  });

  it("adds a stronger or equal scrim for brighter artwork", () => {
    const mid = analyzeBackdrop(solid(64, 48, [140, 140, 140]), 64, 48);
    const white = analyzeBackdrop(solid(64, 48, [255, 255, 255]), 64, 48);
    expect(white.scrim).toBeGreaterThanOrEqual(mid.scrim);
  });

  it("only measures the central text band, ignoring bright edges", () => {
    // Dark everywhere, but bright at the very top and bottom edges (outside
    // the sampled band); the text region stays dim, so no scrim is needed.
    const width = 64;
    const height = 48;
    const data = solid(width, height, [16, 16, 24]);
    for (let y = 0; y < 4; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        data[offset] = 255;
        data[offset + 1] = 255;
        data[offset + 2] = 255;
      }
    }
    const result = analyzeBackdrop(data, width, height);
    expect(result.bright).toBe(false);
    expect(result.scrim).toBe(0);
  });
});
