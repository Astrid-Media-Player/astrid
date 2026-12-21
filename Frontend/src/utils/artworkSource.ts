/**
 * The source an `<img>` uses for remote artwork.
 *
 * In the app the native host registers `astrid-artwork://`, a WKURLSchemeHandler
 * backed by the shared Swift image pipeline: it resolves relative URLs, attaches
 * Silo credentials only to the acting server, follows redirects safely, caches
 * per server, validates/decodes the bytes and records diagnostics. React never
 * fetches artwork itself.
 *
 * The bridge is absent in unit tests and browser previews, so the original URL
 * is returned unchanged there. `data:` previews (the local artwork picker) and
 * local assets also pass through untouched.
 */
export function artworkSource(
  url: string | undefined,
  kind?: string,
  mediaID?: string,
): string | undefined {
  if (!url) return url;
  const trimmed = url.trim();
  if (!trimmed) return url;
  if (/^(?:data|blob|astrid-artwork):/i.test(trimmed)) return trimmed;
  if (!/^https?:\/\//i.test(trimmed)) return url;
  if (typeof window === "undefined" || !window.astridBridge) return url;
  const parts = [`url=${encodeURIComponent(trimmed)}`];
  if (kind) parts.push(`kind=${encodeURIComponent(kind)}`);
  if (mediaID) parts.push(`media=${encodeURIComponent(mediaID)}`);
  return `astrid-artwork://image?${parts.join("&")}`;
}
