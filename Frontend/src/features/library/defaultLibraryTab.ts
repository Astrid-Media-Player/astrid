/**
 * Library entry tab resolution.
 *
 * The stored preference is a client-side browsing choice scoped to the
 * signed-in server, account and profile (see the native
 * `DefaultLibraryTabStore` and the app-state snapshot). Silo exposes no
 * per-library Collections switch: the documented `getCollectionCapabilities`
 * document is the source of truth for whether collections are supported and
 * allowed for the acting profile. Recommended and Library are always present
 * on a Silo library page; when Collections is unavailable, a Collections
 * preference falls back to Library rather than opening a tab the viewer cannot
 * use.
 */

export type LibraryTab = "recommended" | "library" | "collections";

export const DEFAULT_LIBRARY_TAB: LibraryTab = "recommended";

export const LIBRARY_TABS: readonly { id: LibraryTab; label: string }[] = [
  { id: "recommended", label: "Recommended" },
  { id: "library", label: "Library" },
  { id: "collections", label: "Collections" },
];

export function normalizeDefaultLibraryTab(value: unknown): LibraryTab {
  return value === "library" || value === "collections" || value === "recommended"
    ? value
    : DEFAULT_LIBRARY_TAB;
}

/** Resolve the stored preference to a tab this library actually supports. */
export function resolveDefaultLibraryTab(
  preference: unknown,
  collectionsAvailable: boolean,
): LibraryTab {
  const preferred = normalizeDefaultLibraryTab(preference);
  if (preferred === "collections" && !collectionsAvailable) return "library";
  return preferred;
}

/**
 * Resolve the tab a library entry opens on. Explicit navigation (a genre
 * link, a route restored from history) always takes precedence; otherwise the
 * viewer's default preference applies, with the Library fallback for an
 * unavailable Collections tab.
 */
export function resolveLibraryEntryTab({
  explicitTab,
  preference,
  collectionsAvailable,
}: {
  explicitTab?: LibraryTab;
  preference?: unknown;
  collectionsAvailable: boolean;
}): LibraryTab {
  if (explicitTab) {
    if (explicitTab === "collections" && !collectionsAvailable) return "library";
    return explicitTab;
  }
  return resolveDefaultLibraryTab(preference, collectionsAvailable);
}
