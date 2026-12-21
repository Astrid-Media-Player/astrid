import { describe, expect, it, beforeEach } from "vitest";
import {
  EMPTY_SIDEBAR_LAYOUT,
  arrangeSidebar,
  isSidebarItemListKnown,
  maintainSidebarLayouts,
  migrateSidebarCompact,
  readSidebarCompact,
  writeSidebarCompact,
  moveSidebarItem,
  forgetSidebarLayout,
  readSidebarLayout,
  reconcileSidebarLayout,
  setSidebarHidden,
  sidebarLayoutKey,
  toggleSidebarPin,
  writeSidebarLayout,
  type SidebarLayout,
} from "../src/utils/sidebarLayout";

// Per-profile sidebar customisation: pins, order and hidden items are saved
// locally per server/account/profile, and the server's item list is the
// source of truth — an item the server no longer offers disappears from the
// sidebar and from the saved preference.

const SERVER = [
  "home",
  "library:films",
  "library:tv",
  "forYou",
  "collections",
  "watchlist",
  "history",
  "downloads",
];
const SCOPE = { server: "srv-1", account: "a1", profile: "p1" };

function layout(partial: Partial<SidebarLayout>): SidebarLayout {
  return { ...EMPTY_SIDEBAR_LAYOUT, ...partial };
}

describe("sidebar layout reconciliation", () => {
  it("keeps the default arrangement as the server's order", () => {
    const { layout: next, changed } = reconcileSidebarLayout(EMPTY_SIDEBAR_LAYOUT, SERVER);
    expect(changed).toBe(false);
    expect(next.order).toBeNull();
    expect(arrangeSidebar(next, SERVER)).toEqual({
      pinned: [],
      visible: [
        "library:films",
        "library:tv",
        "forYou",
        "collections",
        "watchlist",
        "history",
        "downloads",
      ],
    });
  });

  it("puts pinned items at the top in the order they were pinned", () => {
    let state = toggleSidebarPin(EMPTY_SIDEBAR_LAYOUT, SERVER, "watchlist");
    state = toggleSidebarPin(state, SERVER, "library:films");
    expect(state.pinned).toEqual(["watchlist", "library:films"]);
    const arranged = arrangeSidebar(state, SERVER);
    expect(arranged.pinned).toEqual(["watchlist", "library:films"]);
    expect(arranged.visible).toEqual([
      "library:tv",
      "forYou",
      "collections",
      "history",
      "downloads",
    ]);
  });

  it("unpins without losing the item's place", () => {
    // Pinning removes the item from the unpinned order; unpinning puts it
    // back in its default place among the items shown around it.
    let state = toggleSidebarPin(EMPTY_SIDEBAR_LAYOUT, SERVER, "collections");
    expect(arrangeSidebar(state, SERVER).pinned).toEqual(["collections"]);
    expect(arrangeSidebar(state, SERVER).visible).not.toContain("collections");
    state = toggleSidebarPin(state, SERVER, "collections");
    expect(state.pinned).toEqual([]);
    expect(state.order).toBeNull();
    const arranged = arrangeSidebar(state, SERVER);
    expect(arranged.pinned).toEqual([]);
    expect(arranged.visible.indexOf("collections")).toBe(arranged.visible.indexOf("forYou") + 1);
    expect(arranged.visible.indexOf("watchlist")).toBe(arranged.visible.indexOf("collections") + 1);
  });

  it("reorders pinned items within the pinned group", () => {
    let state = toggleSidebarPin(EMPTY_SIDEBAR_LAYOUT, SERVER, "watchlist");
    state = toggleSidebarPin(state, SERVER, "library:films");
    state = moveSidebarItem(state, SERVER, "library:films", -1);
    expect(state.pinned).toEqual(["library:films", "watchlist"]);
    expect(arrangeSidebar(state, SERVER).pinned).toEqual(["library:films", "watchlist"]);
    // Moving up at the top of the pinned group is a no-op.
    expect(moveSidebarItem(state, SERVER, "library:films", -1)).toEqual(state);
  });

  it("moves items up and down, stopping at the edges", () => {
    let state = moveSidebarItem(EMPTY_SIDEBAR_LAYOUT, SERVER, "history", -1);
    expect(arrangeSidebar(state, SERVER).visible.slice(-3)).toEqual([
      "history",
      "watchlist",
      "downloads",
    ]);
    state = moveSidebarItem(state, SERVER, "history", 1);
    // Back in default order: stored as null again.
    expect(state.order).toBeNull();
    // Moving the first movable item up is a no-op, and Home never moves.
    expect(moveSidebarItem(state, SERVER, "library:films", -1)).toEqual(state);
    expect(moveSidebarItem(state, SERVER, "home", 1)).toEqual(state);
  });

  it("never pins, hides or reorders Home", () => {
    expect(toggleSidebarPin(EMPTY_SIDEBAR_LAYOUT, SERVER, "home")).toEqual(EMPTY_SIDEBAR_LAYOUT);
    expect(setSidebarHidden(EMPTY_SIDEBAR_LAYOUT, SERVER, "home", true)).toEqual(
      EMPTY_SIDEBAR_LAYOUT,
    );
    expect(moveSidebarItem(EMPTY_SIDEBAR_LAYOUT, SERVER, "home", 1)).toEqual(EMPTY_SIDEBAR_LAYOUT);
  });

  it("hides an item (dropping its pin) and shows it again in its default place", () => {
    let state = toggleSidebarPin(EMPTY_SIDEBAR_LAYOUT, SERVER, "collections");
    state = setSidebarHidden(state, SERVER, "collections", true);
    expect(state.hidden).toEqual(["collections"]);
    expect(state.pinned).toEqual([]);
    expect(arrangeSidebar(state, SERVER).visible).not.toContain("collections");
    expect(arrangeSidebar(state, SERVER).pinned).not.toContain("collections");
    state = setSidebarHidden(state, SERVER, "collections", false);
    expect(state.hidden).toEqual([]);
    const arranged = arrangeSidebar(state, SERVER);
    expect(arranged.visible.indexOf("collections")).toBe(arranged.visible.indexOf("forYou") + 1);
  });

  it("drops an item the server has taken away from the sidebar and the saved layout", () => {
    let state = toggleSidebarPin(EMPTY_SIDEBAR_LAYOUT, SERVER, "library:tv");
    state = moveSidebarItem(state, SERVER, "forYou", -1);
    state = setSidebarHidden(state, SERVER, "history", true);
    expect(state.order).not.toBeNull();
    // The server removes the TV library.
    const reduced = SERVER.filter((id) => id !== "library:tv");
    // The custom order of what remains (forYou before library:films) is kept.
    const { layout: next, changed } = reconcileSidebarLayout(state, reduced);
    expect(changed).toBe(true);
    expect(next.pinned).toEqual([]);
    expect(next.order === null || !next.order.includes("library:tv")).toBe(true);
    expect(arrangeSidebar(next, reduced).visible).not.toContain("library:tv");
    // It stays forgotten even if the server later offers the same id again:
    // the old position is not remembered, the item simply follows the default.
    // (The TV library sits at its default spot, not pinned.)
    const back = reconcileSidebarLayout(next, SERVER);
    expect(arrangeSidebar(back.layout, SERVER).pinned).toEqual([]);
    // (The reduced order matched the default, so it is stored as default
    // again and the TV library follows the server's default position.)
  });

  it("drops hidden items the server no longer offers", () => {
    const state = setSidebarHidden(EMPTY_SIDEBAR_LAYOUT, SERVER, "library:tv", true);
    const reduced = SERVER.filter((id) => id !== "library:tv");
    // The custom order of what remains (forYou before library:films) is kept.
    const { layout: next, changed } = reconcileSidebarLayout(state, reduced);
    expect(changed).toBe(true);
    expect(next.hidden).toEqual([]);
    expect(next).toEqual(EMPTY_SIDEBAR_LAYOUT);
  });

  it("adds newly offered server items to the end of the custom order", () => {
    let state = moveSidebarItem(EMPTY_SIDEBAR_LAYOUT, SERVER, "downloads", -1);
    const extended = [...SERVER, "library:music"];
    state = reconcileSidebarLayout(state, extended).layout;
    const arranged = arrangeSidebar(state, extended);
    expect(arranged.visible[arranged.visible.length - 1]).toBe("library:music");
  });

  // The bug this guards: the sidebar reconciles the saved arrangement so an
  // item the server no longer offers is forgotten. While Home is still
  // loading (app launch, profile switch) its list
  // holds only the fixed destinations — no libraries — and that must never be
  // read as "the libraries are gone", which wiped saved library pins/order/
  // hidden entries the moment the shell mounted.
  it("keeps saved library entries against a list that does not know them yet", () => {
    const saved = layout({
      pinned: ["library:films"],
      order: ["library:tv", "watchlist"],
      hidden: ["history"],
    });
    // Home's list before the libraries arrive: only the fixed destinations.
    const fixedOnly = ["home", "forYou", "collections", "watchlist", "history", "downloads"];
    const lenient = reconcileSidebarLayout(saved, fixedOnly, "home", { prune: false });
    expect(lenient.layout.pinned).toEqual(["library:films"]);
    expect(lenient.layout.order).toEqual(["library:tv", "watchlist"]);
    expect(lenient.layout.hidden).toEqual(["history"]);
    // The arrangement still carries the unknown ids; the caller draws only
    // the destinations it can resolve (the sidebar drops the others).
    const arranged = arrangeSidebar(lenient.layout, fixedOnly);
    expect(arranged.pinned).toEqual(["library:films"]);
    expect(arranged.visible).toContain("library:tv");
    expect(arranged.visible).toContain("downloads");
    expect(arranged.visible).not.toContain("library:films");
    // Once the libraries arrive the entry is drawn in place and still pinned.
    const complete = reconcileSidebarLayout(lenient.layout, SERVER, "home", { prune: true });
    expect(complete.layout.pinned).toEqual(["library:films"]);
    expect(complete.layout.hidden).toEqual(["history"]);
    expect(arrangeSidebar(complete.layout, SERVER).pinned).toEqual(["library:films"]);
    // The custom order keeps its saved head and gains the items it had not
    // seen yet.
    expect(complete.layout.order?.slice(0, 2)).toEqual(["library:tv", "watchlist"]);
  });

  it("only prunes items the server no longer offers against a complete list", () => {
    const saved = layout({ pinned: ["library:films", "watchlist"], hidden: ["library:tv"] });
    const withoutShows = SERVER.filter((id) => id !== "library:tv");
    // prune: true (the default) is the authoritative cleanup.
    const pruned = reconcileSidebarLayout(saved, withoutShows);
    expect(pruned.changed).toBe(true);
    expect(pruned.layout.hidden).toEqual([]);
    expect(pruned.layout.pinned).toEqual(["library:films", "watchlist"]);
  });

  it("pins and hides a fixed item without forgetting a saved library pin", () => {
    const saved = layout({ pinned: ["library:films"] });
    const fixedOnly = ["home", "forYou", "collections", "watchlist", "history", "downloads"];
    const afterPin = toggleSidebarPin(saved, fixedOnly, "watchlist");
    expect(afterPin.pinned).toEqual(["library:films", "watchlist"]);
    const afterHide = setSidebarHidden(afterPin, fixedOnly, "history", true);
    expect(afterHide.pinned).toEqual(["library:films", "watchlist"]);
    expect(afterHide.hidden).toEqual(["history"]);
  });

  it("knows when a home payload's item list is authoritative", () => {
    expect(isSidebarItemListKnown(undefined)).toBe(false);
    expect(isSidebarItemListKnown({ loading: "loading" })).toBe(false);
    expect(isSidebarItemListKnown({ loading: "idle" })).toBe(false);
    expect(isSidebarItemListKnown({ loading: "failed", failure: { title: "x" } })).toBe(false);
    expect(isSidebarItemListKnown({ loading: "loaded", failure: { title: "x" } })).toBe(false);
    expect(
      isSidebarItemListKnown({ loading: "loaded", libraries: [], librariesLoaded: false }),
    ).toBe(false);
    expect(isSidebarItemListKnown({ loading: "loaded" })).toBe(false);
    expect(isSidebarItemListKnown({ loading: "loaded", libraries: [] })).toBe(true);
    expect(
      isSidebarItemListKnown({ loading: "loaded", libraries: [], profile: { id: "p2" } }, "p1"),
    ).toBe(false);
    expect(
      isSidebarItemListKnown({ loading: "loaded", libraries: [], librariesLoaded: true }),
    ).toBe(true);
  });
});

describe("sidebar layout storage", () => {
  beforeEach(() => window.localStorage.clear());

  it("scopes the key by server, account and profile", () => {
    const a = sidebarLayoutKey({ server: "srv-1", account: "a1", profile: "p1" });
    const b = sidebarLayoutKey({ server: "srv-1", account: "a1", profile: "p2" });
    const c = sidebarLayoutKey({ server: "srv-2", account: "a1", profile: "p1" });
    const d = sidebarLayoutKey({ server: "srv-1", account: "a2", profile: "p1" });
    expect(new Set([a, b, c, d]).size).toBe(4);
    expect(sidebarLayoutKey({ server: "srv-1" })).toBeNull();
  });

  it("requires a complete account scope", () => {
    expect(sidebarLayoutKey({ server: "srv-1", profile: "p1" })).toBeNull();
  });

  it("migrates the Mac-wide compact choice once, after sign-in, preserving the arrangement", () => {
    const saved = layout({ pinned: ["watchlist"], hidden: ["history"] });
    writeSidebarLayout(SCOPE, saved);
    localStorage.setItem("astrid.sidebar.compact", "1");
    migrateSidebarCompact({});
    expect(localStorage.getItem("astrid.sidebar.compact")).toBe("1");
    migrateSidebarCompact(SCOPE);
    expect(localStorage.getItem("astrid.sidebar.compact")).toBeNull();
    expect(readSidebarCompact(SCOPE)).toBe(true);
    expect(readSidebarLayout(SCOPE)).toEqual(saved);
    for (const change of [{ profile: "p2" }, { account: "a2" }, { server: "srv-2" }]) {
      const other = { ...SCOPE, ...change };
      migrateSidebarCompact(other);
      expect(readSidebarCompact(other)).toBe(false);
    }
  });

  it("retains compact mode independently through arrangement changes, cleanup and reset", () => {
    expect(writeSidebarCompact({}, true)).toBe(false);
    expect(writeSidebarCompact(SCOPE, true)).toBe(true);
    writeSidebarLayout(SCOPE, layout({ pinned: ["watchlist"] }));
    writeSidebarLayout(SCOPE, EMPTY_SIDEBAR_LAYOUT);
    maintainSidebarLayouts(sidebarLayoutKey(SCOPE)!);
    expect(readSidebarCompact(SCOPE)).toBe(true);
    expect(localStorage.length).toBe(1);
    writeSidebarCompact(SCOPE, false);
    expect(localStorage.length).toBe(0);
    writeSidebarCompact(SCOPE, true);
    forgetSidebarLayout(SCOPE);
    expect(readSidebarCompact(SCOPE)).toBe(false);
    expect(localStorage.length).toBe(0);
  });

  it("retains a reopened legacy layout and evicts the oldest inactive layouts only", () => {
    const key = (profile: string) => sidebarLayoutKey({ ...SCOPE, profile })!;
    const saved = layout({ pinned: ["watchlist"] });
    localStorage.setItem(key("p1"), JSON.stringify(saved));
    localStorage.setItem("astrid.sidebar.compact", "1");
    localStorage.setItem(key("bad"), "{");
    for (let i = 0; i < 65; i++) {
      localStorage.setItem(key(String(i)), JSON.stringify({ ...saved, lastUsed: i }));
    }
    maintainSidebarLayouts(key("p1"));
    expect(readSidebarLayout(SCOPE)).toEqual(saved);
    expect(localStorage.getItem(key("bad"))).toBeNull();
    expect(localStorage.getItem(key("1"))).toBeNull();
    expect(localStorage.getItem(key("2"))).not.toBeNull();
    expect(localStorage.getItem("astrid.sidebar.compact")).toBe("1");
    expect(localStorage.length).toBe(65);
  });

  it("recovers the full layout after sign-out and switching accounts with the same profile id", () => {
    const saved = layout({
      pinned: ["library:films"],
      order: ["history", "library:tv"],
      hidden: ["downloads"],
    });
    const other = { ...SCOPE, account: "a2" };
    writeSidebarLayout(SCOPE, saved);
    expect(readSidebarLayout({})).toEqual(EMPTY_SIDEBAR_LAYOUT);
    expect(writeSidebarLayout({}, EMPTY_SIDEBAR_LAYOUT)).toBe(false);
    writeSidebarLayout(other, layout({ hidden: ["library:films"] }));
    maintainSidebarLayouts(sidebarLayoutKey(other)!);
    expect(readSidebarLayout(SCOPE)).toEqual(saved);
    expect(readSidebarLayout(other).hidden).toEqual(["library:films"]);
  });

  it("round-trips a layout per profile", () => {
    const saved = layout({
      pinned: ["watchlist"],
      hidden: ["history"],
      order: ["watchlist", "library:films"],
    });
    expect(writeSidebarLayout(SCOPE, saved)).toBe(true);
    expect(readSidebarLayout(SCOPE)).toEqual(saved);
    // Another profile on the same account is untouched.
    expect(readSidebarLayout({ ...SCOPE, profile: "p2" })).toEqual(EMPTY_SIDEBAR_LAYOUT);
    // Writing the default removes the stored preference.
    writeSidebarLayout(SCOPE, EMPTY_SIDEBAR_LAYOUT);
    expect(window.localStorage.getItem(sidebarLayoutKey(SCOPE)!)).toBeNull();
  });

  it("forgets a deleted profile's layout without touching other profiles", () => {
    const saved = layout({
      pinned: ["watchlist"],
      hidden: ["history"],
      order: ["watchlist", "library:films"],
    });
    writeSidebarLayout(SCOPE, saved);
    writeSidebarLayout({ ...SCOPE, profile: "p2" }, saved);
    forgetSidebarLayout(SCOPE);
    expect(window.localStorage.getItem(sidebarLayoutKey(SCOPE)!)).toBeNull();
    expect(readSidebarLayout(SCOPE)).toEqual(EMPTY_SIDEBAR_LAYOUT);
    // Another profile on the same account keeps its own arrangement.
    expect(readSidebarLayout({ ...SCOPE, profile: "p2" })).toEqual(saved);
  });

  it("treats a re-created profile (new id) as a fresh default layout", () => {
    const saved = layout({ pinned: ["watchlist"], hidden: ["history"] });
    writeSidebarLayout({ ...SCOPE, profile: "p1-old" }, saved);
    // The server re-creates a profile with the same name under a new id.
    expect(readSidebarLayout({ ...SCOPE, profile: "p1-new" })).toEqual(EMPTY_SIDEBAR_LAYOUT);
    // Even if the deleted id were somehow reused after forgetting, the key is gone.
    forgetSidebarLayout({ ...SCOPE, profile: "p1-old" });
    expect(readSidebarLayout({ ...SCOPE, profile: "p1-old" })).toEqual(EMPTY_SIDEBAR_LAYOUT);
  });

  it("falls back to the default on corrupt storage", () => {
    window.localStorage.setItem(sidebarLayoutKey(SCOPE)!, "{not json");
    expect(readSidebarLayout(SCOPE)).toEqual(EMPTY_SIDEBAR_LAYOUT);
    window.localStorage.setItem(
      sidebarLayoutKey(SCOPE)!,
      JSON.stringify({
        pinned: ["watchlist", "watchlist", 7],
        hidden: "nope",
        order: ["a", "a", ""],
      }),
    );
    expect(readSidebarLayout(SCOPE)).toEqual({ pinned: ["watchlist"], hidden: [], order: ["a"] });
  });
});
