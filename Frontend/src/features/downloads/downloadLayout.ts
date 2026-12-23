export type DownloadLayout = "list" | "grid";

export const DOWNLOADS_LAYOUT_STORAGE_KEY = "astrid.downloads.layout.v1";

/** Reads the persisted layout; missing, corrupt or unavailable storage defaults to the compact list. */
export function readDownloadsLayout(): DownloadLayout {
  if (typeof window === "undefined") return "list";
  try {
    return window.localStorage.getItem(DOWNLOADS_LAYOUT_STORAGE_KEY) === "grid" ? "grid" : "list";
  } catch {
    return "list";
  }
}

export function writeDownloadsLayout(layout: DownloadLayout): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(DOWNLOADS_LAYOUT_STORAGE_KEY, layout);
  } catch {
    // A restricted or full storage area still keeps the in-memory choice.
  }
}
