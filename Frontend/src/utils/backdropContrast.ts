/**
 * Detects whether a title's backdrop image is bright enough behind the text
 * area to make foreground text hard to read, and how much scrim (if any) is
 * needed.
 *
 * Pure pixel math, so it can be unit-tested with generated pixels. The returned
 * scrim is an alpha value for a dark wash over the backdrop: 0 when the image
 * is already dim behind the text, rising as the bright area grows or becomes
 * brighter. The readability test is the same in both themes: the brighter the
 * artwork behind the lettering, the more it competes with the text, so a dark
 * wash is added in either appearance.
 */
import { artworkSource } from "./artworkSource";

/** Relative luminance (0–1) of an sRGB pixel, per WCAG 2.x. */
export function relativeLuminance(red: number, green: number, blue: number): number {
  const lin = (channel: number) => {
    const c = channel / 255;
    return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue);
}

export interface BackdropContrast {
  /** True when the backdrop needs a scrim to keep text readable. */
  bright: boolean;
  /** Alpha (0–1) of a dark scrim to paint over the backdrop behind text. */
  scrim: number;
  /** Average luminance (0–1) of the sampled text region. */
  luminance: number;
}

/**
 * Measures the backdrop pixels in the text region (the central band of the
 * image, where the title, actions and overview sit) and returns the scrim
 * needed to keep the text readable over it.
 */
export function analyzeBackdrop(
  pixels: Uint8ClampedArray,
  width: number,
  height: number,
): BackdropContrast {
  const step = Math.max(1, Math.floor(Math.min(width, height) / 24));
  let sum = 0;
  let brightCount = 0;
  let count = 0;
  // The text lives in the middle band of the header; sample the central 70%
  // horizontally and the middle 80% vertically (the mask fades the top/bottom
  // edges of the wash anyway).
  const xStart = Math.floor(width * 0.15);
  const xEnd = Math.floor(width * 0.85);
  const yStart = Math.floor(height * 0.1);
  const yEnd = Math.floor(height * 0.9);
  for (let y = yStart; y < yEnd; y += step) {
    for (let x = xStart; x < xEnd; x += step) {
      const offset = (y * width + x) * 4;
      const luminance = relativeLuminance(
        pixels[offset] ?? 0,
        pixels[offset + 1] ?? 0,
        pixels[offset + 2] ?? 0,
      );
      sum += luminance;
      if (luminance > 0.45) brightCount += 1;
      count += 1;
    }
  }
  const average = count > 0 ? sum / count : 0;
  const brightFraction = count > 0 ? brightCount / count : 0;

  // A large bright patch is more disruptive than a bright average: weigh the
  // share of bright pixels in as well as the overall luminance.
  const exposure = average * 0.6 + brightFraction * 0.4;
  const scrim = Math.min(0.55, Math.max(0, (exposure - 0.32) * 1.5));
  return {
    bright: exposure > 0.4,
    scrim: Math.round(scrim * 100) / 100,
    luminance: average,
  };
}

/** Decodes an image and samples its pixels through an offscreen canvas.
 * Resolves to null when the image cannot be drawn (a load error or a canvas
 * the server's CORS policy refuses to expose), so the caller keeps its default
 * styling. */
export function analyzeBackdropImage(url: string): Promise<BackdropContrast | null> {
  if (typeof document === "undefined" || typeof Image === "undefined") {
    return Promise.resolve(null);
  }
  return new Promise((resolve) => {
    const image = new Image();
    // Ask for CORS so the canvas stays readable when the server allows it. If
    // it does not, the read fails gracefully and the default styling applies.
    image.crossOrigin = "anonymous";
    image.decoding = "async";
    image.onload = () => {
      try {
        const canvas = document.createElement("canvas");
        canvas.width = 64;
        canvas.height = 48;
        const context = canvas.getContext("2d", { willReadFrequently: true });
        if (!context) {
          resolve(null);
          return;
        }
        context.drawImage(image, 0, 0, canvas.width, canvas.height);
        const data = context.getImageData(0, 0, canvas.width, canvas.height).data;
        resolve(analyzeBackdrop(data, canvas.width, canvas.height));
      } catch {
        resolve(null);
      }
    };
    image.onerror = () => resolve(null);
    image.src = artworkSource(url, "backdrop") ?? url;
  });
}
