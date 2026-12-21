// Per-profile sidebar customisation: which items are pinned to the top, the
// order the sidebar shows them in, and which ones are hidden.
//
// Silo's documented settings contract has no per-profile sidebar arrangement
// for Astrid's destinations (see API-INTEGRATION.md §11h): `ui.sidebar_pins`
// is the web client's own legacy pin list (web-only; navbar sections and
// collections only), `nav.shortcuts` is a cross-client catalog of pinned
// libraries/sections/collections, and `nav.primary_menu` is an ordered
// primary-menu document for a client family. None of them model this
// sidebar's Home + libraries + For You/Collections/Watchlist/History/Downloads
// arrangement with a separate pinned group and hidden items. This is
// therefore a frontend-only preference kept in local storage, scoped to the
// signed-in server, account and profile.
//
// The server stays the source of truth for what exists: an item the server
// no longer offers is dropped from the sidebar whatever this preference says,
// and once it disappears here it is also forgotten from the saved preference
// so it does not come back if the server offers an item with the same id later.
// That pruning is only ever done against a *complete* destination list (Home
// loaded and its libraries read); a list that is still loading, failed to
// load, or whose library read failed does not prove an item is gone and must
// never be used to rewrite the saved arrangement.
import { useEffect, useSyncExternalStore } from "react";

/** The saved layout for one profile. A `null` order means "not customised:
 * the sidebar's default order"; an empty list means "none". */
export interface SidebarLayout {
  /** Items pinned to the top, below Home. */
  pinned: string[];
  /** Every movable item (pinned or not) in the order the sidebar shows them,
   * hidden items excluded; `null` follows the server's default order. */
  order: string[] | null;
  /** Items hidden from the sidebar. */
  hidden: string[];
}

export interface SidebarLayoutScope {
  /** The connected server's identity (its base URL or server id). */
  server?: string;
  /** The signed-in account's id or username, so two accounts on one server
   * do not share a layout. */
  account?: string;
  /** The acting profile's id. */
  profile?: string;
}

export const EMPTY_SIDEBAR_LAYOUT: SidebarLayout = { pinned: [], order: null, hidden: [] };

const STORAGE_PREFIX = "astrid.sidebar.layout.v1";
const LEGACY_COMPACT_KEY = "astrid.sidebar.compact";
const CHANGE_EVENT = "astrid:sidebar-layout-changed";

/** Prefix shared by every key written for one server + account. */
function accountKeyPrefix(server: string, account: string): string {
  return [STORAGE_PREFIX, encodeURIComponent(server), encodeURIComponent(account)].join(":");
}

/** The local-storage key for one profile's sidebar layout. Null when there is
 * no signed-in profile to scope it to. */
export function sidebarLayoutKey(scope: SidebarLayoutScope): string | null {
  if (!scope.server || !scope.account || !scope.profile) return null;
  return [accountKeyPrefix(scope.server, scope.account), encodeURIComponent(scope.profile)].join(
    ":",
  );
}

/** Forgets a profile's saved layout — called when the profile is deleted. A
 * profile the server re-creates later gets a new id and a fresh default
 * layout, so a deleted profile's arrangement can never be inherited. */
export function forgetSidebarLayout(scope: SidebarLayoutScope): void {
  const key = sidebarLayoutKey(scope);
  if (!key) return;
  try {
    snapshotCache.delete(key);
    window.localStorage.removeItem(key);
    window.dispatchEvent(new CustomEvent(CHANGE_EVENT, { detail: { key } }));
  } catch {
    // A failed cleanup only leaves an unused entry behind; it is unreachable
    // without a matching profile id.
  }
}

function sanitizeList(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  const seen = new Set<string>();
  const result: string[] = [];
  for (const entry of value) {
    if (typeof entry !== "string" || entry.length === 0 || seen.has(entry)) continue;
    seen.add(entry);
    result.push(entry);
  }
  return result;
}

function sanitizeLayout(value: unknown): SidebarLayout {
  if (!value || typeof value !== "object") return EMPTY_SIDEBAR_LAYOUT;
  const record = value as Record<string, unknown>;
  return {
    pinned: sanitizeList(record.pinned),
    order: Array.isArray(record.order) ? sanitizeList(record.order) : null,
    hidden: sanitizeList(record.hidden),
  };
}

/** Reads one profile's saved layout. Missing or corrupt storage is the default. */
export function readSidebarLayout(scope: SidebarLayoutScope): SidebarLayout {
  return readSnapshot(sidebarLayoutKey(scope)).layout;
}

function sameList(left: string[], right: string[]): boolean {
  return left.length === right.length && left.every((entry, index) => entry === right[index]);
}

export function layoutsEqual(a: SidebarLayout, b: SidebarLayout): boolean {
  const sameOrder =
    a.order === null || b.order === null ? a.order === b.order : sameList(a.order, b.order);
  return sameOrder && sameList(a.pinned, b.pinned) && sameList(a.hidden, b.hidden);
}

// Keep rarely used profiles indefinitely on ordinary installations. Bound
// abandoned accounts/servers without treating logout or an offline picker as
// evidence of deletion. Pre-timestamp layouts are the oldest until reopened.
const MAX_LAYOUTS = 64;

export function maintainSidebarLayouts(activeKey: string, touch = true): void {
  try {
    const storage = window.localStorage;
    const inactive: { key: string; lastUsed: number }[] = [];
    const keys = Object.keys(storage).filter((key) => key.startsWith(STORAGE_PREFIX + ":"));
    let active = false;
    for (const key of keys) {
      const raw = storage.getItem(key);
      if (raw === null) continue;
      let record;
      try {
        record = JSON.parse(raw);
      } catch {
        record = null;
      }
      const layout = sanitizeLayout(record);
      const compact = record?.compact === true;
      if (!compact && layoutsEqual(layout, EMPTY_SIDEBAR_LAYOUT)) {
        storage.removeItem(key);
        snapshotCache.delete(key);
      } else if (key === activeKey) {
        active = true;
        if (touch)
          storage.setItem(key, JSON.stringify({ ...layout, compact, lastUsed: Date.now() }));
      } else {
        inactive.push({ key, lastUsed: Number.isFinite(record.lastUsed) ? record.lastUsed : 0 });
      }
    }
    inactive.sort((a, b) => b.lastUsed - a.lastUsed);
    for (const { key } of inactive.slice(MAX_LAYOUTS - Number(active))) {
      storage.removeItem(key);
      snapshotCache.delete(key);
    }
  } catch {
    // Maintenance is best effort even when WebKit denies storage access.
  }
}

// Compact mode shares the profile record and retention policy. Arrangement
// changes (including Reset) and compact toggles update independent fields.
function saveSidebar(scope: SidebarLayoutScope, change: SidebarLayout | boolean): boolean {
  const key = sidebarLayoutKey(scope);
  if (!key) return false;
  try {
    const previous = readSnapshot(key);
    const clean = typeof change === "boolean" ? previous.layout : sanitizeLayout(change);
    const compact = typeof change === "boolean" ? change : previous.compact;
    if (!compact && layoutsEqual(clean, EMPTY_SIDEBAR_LAYOUT)) {
      snapshotCache.delete(key);
      window.localStorage.removeItem(key);
    } else {
      const isNew = previous.raw === null;
      window.localStorage.setItem(key, JSON.stringify({ ...clean, compact, lastUsed: Date.now() }));
      if (isNew) maintainSidebarLayouts(key, false);
    }
    window.dispatchEvent(new CustomEvent(CHANGE_EVENT, { detail: { key } }));
    return true;
  } catch {
    return false;
  }
}

export function writeSidebarLayout(scope: SidebarLayoutScope, layout: SidebarLayout): boolean {
  return saveSidebar(scope, layout);
}

export function writeSidebarCompact(scope: SidebarLayoutScope, compact: boolean): boolean {
  return saveSidebar(scope, compact);
}

export function readSidebarCompact(scope: SidebarLayoutScope): boolean {
  return readSnapshot(sidebarLayoutKey(scope)).compact;
}

// The old setting has no owner. Carry it forward once for the first signed-in
// profile, and only retire the key once the scoped preference is safe.
export function migrateSidebarCompact(scope: SidebarLayoutScope): void {
  if (!sidebarLayoutKey(scope)) return;
  try {
    const legacy = window.localStorage.getItem(LEGACY_COMPACT_KEY);
    if (legacy === null) return;
    if (legacy === "1" && !writeSidebarCompact(scope, true)) return;
    window.localStorage.removeItem(LEGACY_COMPACT_KEY);
  } catch {
    // Leave the old value available for a later attempt.
  }
}

/**
 * Whether a Home payload's destination list is complete enough to prune a
 * saved sidebar layout against: the page loaded (with no failure) and its
 * library list was actually read. Until that is true the list is merely
 * incomplete (still loading, a failed load, or a failed library read), and
 * the saved arrangement must be kept intact rather than cleaned.
 */
export function isSidebarItemListKnown(
  home:
    | {
        loading?: string;
        failure?: unknown;
        librariesLoaded?: boolean;
        libraries?: unknown[];
        profile?: { id: string };
      }
    | undefined,
  profileID?: string,
): boolean {
  return (
    home !== undefined &&
    home.loading === "loaded" &&
    home.failure === undefined &&
    Array.isArray(home.libraries) &&
    (!home.profile || home.profile.id === profileID) &&
    home.librariesLoaded !== false
  );
}

/** Turns a reconciled order back into the saved shape: `null` while it still
 * matches the default order of what is shown. */
function orderForStorage(order: string[], defaultOrder: string[]): string[] | null {
  return sameList(order, defaultOrder) ? null : order;
}

export interface SidebarReconcileOptions {
  /**
   * Whether saved ids that `serverItemIDs` does not mention are dropped (the
   * "the server no longer offers this item" cleanup). Only pass `true` when
   * `serverItemIDs` is the profile's complete destination list: Home has
   * loaded and its libraries were read. A list that is still loading, a page
   * whose load failed, or a library list whose read failed does not prove
   * that an item is gone — pruning against it would wipe the saved
   * arrangement (pins, hidden items and order) the moment the app starts. Defaults to `true`.
   */
  prune?: boolean;
}

/**
 * Reconciles a saved layout with the items the server currently offers, in
 * the sidebar's default order. Pure, so the sidebar and the inline editor
 * share the same rules:
 *
 * - items the server no longer offers are dropped from every list (the order
 *   keeps only ids the server still has, so a removed item never reappears at
 *   an old position if the server offers that id again) — only when `prune`
 *   is true (the default); with `prune: false` every saved entry is kept and
 *   the caller simply draws the items it knows;
 * - `order` lists every shown movable item: saved entries first, then any
 *   server items the order has not seen yet in default order;
 * - hidden items are never in the order; a hidden item cannot be pinned;
 * - Home is fixed first: never ordered away, pinned or hidden;
 * - an order that now matches the default is stored as `null` again.
 *
 * `changed` is true when the result differs from the input, so the caller can
 * persist the cleanup (removed items forgotten).
 */
export function reconcileSidebarLayout(
  layout: SidebarLayout,
  serverItemIDs: string[],
  fixedFirstID = "home",
  options: SidebarReconcileOptions = {},
): { layout: SidebarLayout; changed: boolean } {
  const movable = serverItemIDs.filter((id) => id !== fixedFirstID);
  const movableSet = new Set(movable);

  if (options.prune === false) {
    // The list is not (yet) authoritative: keep every saved entry the list
    // does not mention so an item that is merely not loaded yet (or a
    // library whose read failed) is never forgotten. Only the rules that do
    // not depend on the list apply here.
    const hidden = sanitizeList(layout.hidden).filter((id) => id !== fixedFirstID);
    const hiddenSet = new Set(hidden);
    const pinned = sanitizeList(layout.pinned).filter(
      (id) => id !== fixedFirstID && !hiddenSet.has(id),
    );
    const pinnedSet = new Set(pinned);
    const order =
      layout.order == null
        ? null
        : sanitizeList(layout.order).filter(
            (id) => id !== fixedFirstID && !hiddenSet.has(id) && !pinnedSet.has(id),
          );
    const next: SidebarLayout = { pinned, order, hidden };
    return { layout: next, changed: !layoutsEqual(next, layout) };
  }

  const hidden = layout.hidden.filter((id) => movableSet.has(id));
  const hiddenSet = new Set(hidden);

  // The sidebar order of the unpinned items. Pinned items are drawn first, in
  // the order they were pinned, so their place in `order` does not matter.
  const pinned = sanitizeList(layout.pinned).filter(
    (id) => movableSet.has(id) && !hiddenSet.has(id),
  );
  const pinnedSet = new Set(pinned);

  const order: string[] = [];
  const ordered = new Set<string>();
  for (const id of layout.order ?? []) {
    if (!movableSet.has(id) || ordered.has(id) || hiddenSet.has(id) || pinnedSet.has(id)) continue;
    ordered.add(id);
    order.push(id);
  }
  for (const id of movable) {
    if (pinnedSet.has(id) || hiddenSet.has(id) || ordered.has(id)) continue;
    order.push(id);
  }

  const defaultOrder = movable.filter((id) => !hiddenSet.has(id) && !pinnedSet.has(id));

  const next: SidebarLayout = { pinned, order: orderForStorage(order, defaultOrder), hidden };
  return { layout: next, changed: !layoutsEqual(next, layout) };
}

/** What the sidebar draws for a reconciled layout: `pinned` first (below
 * Home, in pin order), then the remaining visible items in sidebar order.
 * Never prunes: an item the list does not mention is simply not drawn, and
 * the caller only persists a pruned layout once the item list is known. */
export function arrangeSidebar(
  layout: SidebarLayout,
  serverItemIDs: string[],
  fixedFirstID = "home",
): { pinned: string[]; visible: string[] } {
  const { layout: clean } = reconcileSidebarLayout(layout, serverItemIDs, fixedFirstID, {
    prune: false,
  });
  const pinnedSet = new Set(clean.pinned);
  // A partial list can already contain new destinations. Show them now
  // without persisting a replacement for the unknown portions of the order.
  const order = new Set(clean.order ?? []);
  for (const id of serverItemIDs) {
    if (id !== fixedFirstID && !clean.hidden.includes(id) && !pinnedSet.has(id)) order.add(id);
  }
  return {
    pinned: clean.pinned,
    visible: [...order],
  };
}

/** Moves an item one step up (`-1`) or down (`+1`) in the sidebar order. A
 * no-op at either edge or for an item that is not shown. */
export function moveSidebarItem(
  layout: SidebarLayout,
  serverItemIDs: string[],
  id: string,
  direction: -1 | 1,
  fixedFirstID = "home",
): SidebarLayout {
  const { layout: clean } = reconcileSidebarLayout(layout, serverItemIDs, fixedFirstID, {
    prune: false,
  });
  const pinnedSet = new Set(clean.pinned);
  const defaultOrder = serverItemIDs.filter(
    (candidate) => candidate !== fixedFirstID && !clean.hidden.includes(candidate),
  );
  if (pinnedSet.has(id)) {
    // Reordering a pinned item moves it within the pinned group (pin order).
    const index = clean.pinned.indexOf(id);
    const target = index + direction;
    if (index < 0 || target < 0 || target >= clean.pinned.length) return clean;
    const next = [...clean.pinned];
    next[index] = next[target]!;
    next[target] = id;
    return { ...clean, pinned: next };
  }
  const order =
    clean.order ??
    serverItemIDs.filter(
      (candidate) =>
        candidate !== fixedFirstID &&
        !clean.hidden.includes(candidate) &&
        !pinnedSet.has(candidate),
    );
  const index = order.indexOf(id);
  const target = index + direction;
  if (index < 0 || target < 0 || target >= order.length) return clean;
  const next = [...order];
  const moved = next[index]!;
  next[index] = next[target]!;
  next[target] = moved;
  return { ...clean, order: orderForStorage(next, defaultOrder) };
}

/** Pins or unpins an item. A newly pinned item lands at the end of the pinned
 * group; unpinning leaves it where it is. Home cannot be pinned. */
export function toggleSidebarPin(
  layout: SidebarLayout,
  serverItemIDs: string[],
  id: string,
  fixedFirstID = "home",
): SidebarLayout {
  if (id === fixedFirstID || !serverItemIDs.includes(id)) return layout;
  // Lenient on purpose: an id the list does not mention (a library while Home
  // is still loading, or after a failed library read) must keep its place in
  // the saved layout; pruning is a separate, authoritative step.
  const { layout: clean } = reconcileSidebarLayout(layout, serverItemIDs, fixedFirstID, {
    prune: false,
  });
  if (clean.hidden.includes(id)) return clean;
  const pinnedSet = new Set(clean.pinned);
  const defaultOrder = serverItemIDs.filter(
    (candidate) =>
      candidate !== fixedFirstID && !clean.hidden.includes(candidate) && !pinnedSet.has(candidate),
  );
  if (clean.pinned.includes(id)) {
    // Unpinned: it joins the unpinned items after the last one it was ahead
    // of in the default order (so it returns to its default neighbourhood).
    const nextPinned = clean.pinned.filter((entry) => entry !== id);
    const current =
      clean.order ??
      serverItemIDs.filter(
        (candidate) =>
          candidate !== fixedFirstID &&
          !clean.hidden.includes(candidate) &&
          !pinnedSet.has(candidate),
      );
    const shownDefault = serverItemIDs.filter(
      (candidate) =>
        candidate !== fixedFirstID &&
        !clean.hidden.includes(candidate) &&
        !nextPinned.includes(candidate),
    );
    const defaultIndex = shownDefault.indexOf(id);
    let insertAt = current.length;
    for (const follower of shownDefault.slice(defaultIndex + 1)) {
      const at = current.indexOf(follower);
      if (at >= 0) {
        insertAt = at;
        break;
      }
    }
    const order = [...current.slice(0, insertAt), id, ...current.slice(insertAt)];
    return { ...clean, pinned: nextPinned, order: orderForStorage(order, shownDefault) };
  }
  // A newly pinned item lands at the end of the pinned group.
  return {
    ...clean,
    pinned: [...clean.pinned, id],
    order: orderForStorage(clean.order ?? defaultOrder, defaultOrder),
  };
}

/** Hides an item (dropping any pin) or shows it again. Unhiding puts the item
 * back in its place in the default order relative to the items shown around
 * it. Home stays visible. */
export function setSidebarHidden(
  layout: SidebarLayout,
  serverItemIDs: string[],
  id: string,
  hidden: boolean,
  fixedFirstID = "home",
): SidebarLayout {
  if (id === fixedFirstID || !serverItemIDs.includes(id)) return layout;
  // Lenient on purpose, as with toggleSidebarPin: never drop an id the list
  // does not mention.
  const { layout: clean } = reconcileSidebarLayout(layout, serverItemIDs, fixedFirstID, {
    prune: false,
  });
  if (hidden) {
    if (clean.hidden.includes(id)) return clean;
    return {
      pinned: clean.pinned.filter((entry) => entry !== id),
      order: clean.order === null ? null : clean.order.filter((entry) => entry !== id),
      hidden: [...clean.hidden, id],
    };
  }
  if (!clean.hidden.includes(id)) return clean;
  const remainingHidden = clean.hidden.filter((entry) => entry !== id);
  const pinnedSet = new Set(clean.pinned);
  const shownDefault = serverItemIDs.filter(
    (candidate) =>
      candidate !== fixedFirstID && !clean.hidden.includes(candidate) && !pinnedSet.has(candidate),
  );
  const defaultOrder = serverItemIDs.filter(
    (candidate) =>
      candidate !== fixedFirstID &&
      !remainingHidden.includes(candidate) &&
      !pinnedSet.has(candidate),
  );
  const current = clean.order ?? shownDefault;
  const defaultIndex = defaultOrder.indexOf(id);
  let insertAt = current.length;
  for (const follower of defaultOrder.slice(defaultIndex + 1)) {
    const at = current.indexOf(follower);
    if (at >= 0) {
      insertAt = at;
      break;
    }
  }
  const order = [...current.slice(0, insertAt), id, ...current.slice(insertAt)];
  return { ...clean, hidden: remainingHidden, order: orderForStorage(order, defaultOrder) };
}

/** Subscribe to changes in this window and other windows. */
export function subscribeSidebarLayout(listener: () => void): () => void {
  const onStorage = (event: StorageEvent) => {
    if (event.key === null || event.key.startsWith(STORAGE_PREFIX)) listener();
  };
  window.addEventListener("storage", onStorage);
  window.addEventListener(CHANGE_EVENT, listener);
  return () => {
    window.removeEventListener("storage", onStorage);
    window.removeEventListener(CHANGE_EVENT, listener);
  };
}

/** Stable snapshot readers, one per storage key, so `useSyncExternalStore`
 * sees the same object until the saved value actually changes. */
interface SidebarSnapshot {
  raw: string | null;
  layout: SidebarLayout;
  compact: boolean;
}

const emptySnapshot: SidebarSnapshot = { raw: null, layout: EMPTY_SIDEBAR_LAYOUT, compact: false };
const snapshotCache = new Map<string, SidebarSnapshot>();

function readSnapshot(key: string | null): SidebarSnapshot {
  if (!key) return emptySnapshot;
  try {
    const raw = window.localStorage.getItem(key);
    if (!raw) {
      snapshotCache.delete(key);
      return emptySnapshot;
    }
    const cached = snapshotCache.get(key);
    if (cached?.raw === raw) return cached;
    const record = JSON.parse(raw);
    const snapshot = { raw, layout: sanitizeLayout(record), compact: record?.compact === true };
    snapshotCache.set(key, snapshot);
    return snapshot;
  } catch {
    return emptySnapshot;
  }
}

/** React hook: the saved layout for a profile scope, kept in sync with edits
 * from anywhere in the window. */
export function useSidebarLayout(
  scope: SidebarLayoutScope,
  destinations: string[],
  complete: boolean,
): {
  layout: SidebarLayout;
  setLayout: (next: SidebarLayout) => boolean;
  compact: boolean;
  setCompact: (compact: boolean) => boolean;
} {
  const key = sidebarLayoutKey(scope);
  useEffect(() => {
    migrateSidebarCompact(scope);
    if (key) maintainSidebarLayouts(key);
  }, [key]);
  const { layout, compact } = useSyncExternalStore(
    subscribeSidebarLayout,
    () => readSnapshot(key),
    () => emptySnapshot,
  );
  const reconciled = reconcileSidebarLayout(layout, destinations, "home", { prune: complete });
  const owner: SidebarLayoutScope = {
    server: scope.server,
    account: scope.account,
    profile: scope.profile,
  };
  // A second subscriber or user edit may have saved a newer value since render.
  useEffect(() => {
    if (complete && reconciled.changed && layoutsEqual(readSidebarLayout(owner), layout)) {
      writeSidebarLayout(owner, reconciled.layout);
    }
  }, [complete, key, layout, reconciled.changed, JSON.stringify(reconciled.layout)]);
  return {
    layout: reconciled.layout,
    compact,
    setCompact: (next) => writeSidebarCompact(owner, next),
    setLayout: (next: SidebarLayout) => writeSidebarLayout(owner, next),
  };
}
