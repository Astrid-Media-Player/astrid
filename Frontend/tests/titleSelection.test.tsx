import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { clearToasts, currentToasts } from "../src/components/common/toasts";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type {
  BridgeRequest,
  BulkApplyRequest,
  BulkResult,
  BulkSupport,
  CatalogCardPayload,
} from "../src/bridge/types";
import { CardFlagsContext, UpdateCardFlagsContext } from "../src/components/media/CardFlags";
import { PosterGrid } from "../src/components/media/PosterCard";
import {
  followBulkRefresh,
  settleBulkRefresh,
  useItemMetadataRefresh,
} from "../src/features/metadata/useItemMetadataRefresh";
import { useTitleSelection } from "../src/features/selection/useTitleSelection";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function card(id: string, overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title: id,
    headline: id,
    overview: "",
    genres: [],
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...overrides,
  };
}

const FULL: BulkSupport = {
  schema: "bulk.support.v1",
  watched: true,
  favorites: true,
  watchlist: true,
  collections: true,
  watchedKinds: ["movie", "episode", "audiobook", "season", "series"],
  refreshLimit: 2,
};

type PageProps = Omit<Parameters<typeof useTitleSelection>[0], "scope"> & { scope?: string };

const onOpen = vi.fn();
const onPlay = vi.fn();
const updateFlags = vi.fn();

function Page(props: PageProps) {
  const titles = useTitleSelection({ scope: "all", ...props });
  return (
    <>
      {titles.toolbar(<div className="page-toolbar">Titles</div>)}
      <input aria-label="Search" />
      <PosterGrid items={props.items} onOpen={onOpen} onPlay={onPlay} selection={titles.cards} />
    </>
  );
}

let root: Root;
let container: HTMLElement;
let sent: BulkApplyRequest[];

function mount(
  options: {
    support?: BulkSupport;
    answer?: (request: BulkApplyRequest) => BulkResult | Promise<BulkResult>;
  } = {},
) {
  sent = [];
  const answer =
    options.answer ??
    ((request: BulkApplyRequest): BulkResult => ({
      schema: "bulk.result.v1",
      changedIDs: request.itemIDs,
      failedIDs: [],
    }));
  const { receive, bridge: channel } = createShim((request: BridgeRequest) => {
    void (async () => {
      let result: unknown = null;
      if (request.command === Commands.bulkSupport) result = options.support ?? FULL;
      if (request.command === Commands.bulkApply) {
        sent.push(request.payload as BulkApplyRequest);
        result = await answer(request.payload as BulkApplyRequest);
      }
      receive({ id: request.id, ok: true, result });
    })();
  });
  const bridge = new BridgeClient(channel);
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
  return async (props: PageProps) => {
    await act(async () =>
      root.render(
        <BridgeProvider bridge={bridge}>
          <CardFlagsContext.Provider value={{}}>
            <UpdateCardFlagsContext.Provider value={updateFlags}>
              <Page {...props} />
            </UpdateCardFlagsContext.Provider>
          </CardFlagsContext.Provider>
        </BridgeProvider>,
      ),
    );
  };
}

afterEach(async () => {
  clearToasts();
  await act(async () => root.unmount());
  document.body.innerHTML = "";
  vi.clearAllMocks();
});

const poster = (id: string) =>
  container.querySelector<HTMLButtonElement>(`[data-card-id="${id}"] .astrid-poster-card__open`)!;
const click = (element: Element, init: MouseEventInit = {}) =>
  act(async () => {
    element.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, ...init }));
  });
const key = (name: string, init: KeyboardEventInit = {}, target: EventTarget = document.body) =>
  act(async () => {
    target.dispatchEvent(
      new KeyboardEvent("keydown", { key: name, bubbles: true, cancelable: true, ...init }),
    );
  });
const button = (label: string) =>
  [...document.querySelectorAll<HTMLButtonElement>("button")].find(
    (element) => element.textContent === label || element.getAttribute("aria-label") === label,
  );
const selected = () =>
  [...container.querySelectorAll<HTMLElement>("[data-selected]")].map((el) => el.dataset.cardId);
const bar = () => container.querySelector(".astrid-selection-bar");
const count = () => container.querySelector(".astrid-selection-bar__count")?.textContent;

const five = ["a", "b", "c", "d", "e"].map((id) => card(id));

describe("selecting posters", () => {
  it("opens titles as usual until something is selected", async () => {
    await mount()({ items: five });
    await click(poster("a"));
    expect(onOpen).toHaveBeenCalledWith("a", "movie");
    expect(bar()).toBeNull();
  });

  it("shows bulk controls from the first checked poster until the last is cleared", async () => {
    await mount()({ items: five });
    const toolbar = container.querySelector(".astrid-selection-slot__page")!;
    expect(button("Select")).toBeUndefined();
    expect(bar()).toBeNull();
    expect(toolbar.hasAttribute("inert")).toBe(false);
    const checkbox = button("Select a")!;
    checkbox.focus();
    await click(checkbox);
    expect(count()).toBe("1 selected");
    expect(toolbar.hasAttribute("inert")).toBe(true);
    expect(document.activeElement).toBe(poster("a"));
    const first = container.querySelector('[data-card-id="a"]')!;
    expect(first.querySelector(".astrid-poster-card__play")).toBeNull();
    expect(first.querySelector(".astrid-quick-actions")).toBeNull();
    expect(poster("a").getAttribute("role")).toBe("checkbox");
    expect(poster("a").getAttribute("aria-checked")).toBe("true");
    await click(container.querySelector('[data-card-id="b"] .astrid-poster-card__title')!);
    expect(selected()).toEqual(["a", "b"]);
    await click(poster("b"));
    await click(poster("a"));
    expect(selected()).toEqual([]);
    expect(bar()).toBeNull();
    expect(toolbar.hasAttribute("inert")).toBe(false);
    expect(onOpen).not.toHaveBeenCalled();
    expect(onPlay).not.toHaveBeenCalled();
    await click(poster("a"));
    expect(onOpen).toHaveBeenCalledWith("a", "movie");
  });

  it("starts from a card's own square and from Command-click", async () => {
    const show = mount();
    await show({ items: five });
    await click(button("Select b")!);
    expect(selected()).toEqual(["b"]);
    await key("Escape");
    expect(bar()).toBeNull();
    await click(poster("d"), { metaKey: true });
    expect(selected()).toEqual(["d"]);
    expect(onOpen).not.toHaveBeenCalled();
  });

  it.each([
    ["Command", { metaKey: true }],
    ["Shift", { shiftKey: true }],
  ])("moves focus to the poster when its checkbox is %s-clicked", async (_, modifiers) => {
    await mount()({ items: five });
    const checkbox = button("Select a")!;
    checkbox.focus();
    await click(checkbox, modifiers);
    expect(selected()).toEqual(["a"]);
    expect(document.activeElement).toBe(poster("a"));
  });

  it("extends from the last title with Shift, in either direction", async () => {
    await mount()({ items: five });
    await click(poster("c"), { metaKey: true });
    await click(poster("e"), { shiftKey: true });
    expect(selected()).toEqual(["c", "d", "e"]);
    await click(poster("a"), { shiftKey: true });
    expect(selected()).toEqual(["a", "b", "c", "d", "e"]);
  });

  it("answers Command-A and Escape, but not while typing or behind a dialog", async () => {
    await mount()({ items: five });
    const input = container.querySelector("input")!;
    await key("a", { metaKey: true }, input);
    expect(bar()).toBeNull();
    await key("a", { metaKey: true });
    expect(count()).toBe("5 selected");
    for (const role of ["dialog", "alertdialog", "menu", "listbox"]) {
      const popup = document.createElement("div");
      popup.setAttribute("role", role);
      document.body.append(popup);
      await key("Escape");
      expect(count()).toBe("5 selected");
      popup.remove();
    }
    await key("Escape");
    expect(bar()).toBeNull();
  });

  it("keeps the selection through a new page and a jump, and drops it with the results", async () => {
    const show = mount();
    await show({ items: five });
    await click(poster("a"), { metaKey: true });
    await show({ items: [...five, card("f")] });
    expect(selected()).toEqual(["a"]);
    // A letter jump replaces the loaded window.
    await show({ items: [card("x"), card("y")] });
    expect(count()).toBe("1 selected");
    await show({ items: five });
    expect(selected()).toEqual(["a"]);
    await show({ items: five, scope: "comedies" });
    expect(bar()).toBeNull();
    await show({ items: five });
    expect(bar()).toBeNull();
    expect(selected()).toEqual([]);
  });
});

describe("changing the selection", () => {
  it("sends every selected title once and leaves selection mode", async () => {
    const onChanged = vi.fn();
    await mount()({ items: five, onChanged });
    await key("a", { metaKey: true });
    await click(button("Add to Favourites")!);
    expect(sent).toEqual([{ action: "favorite", value: true, itemIDs: ["a", "b", "c", "d", "e"] }]);
    expect(updateFlags).toHaveBeenCalledWith(["a", "b", "c", "d", "e"], { isFavorite: true });
    expect(onChanged).toHaveBeenCalledWith("favorite");
    expect(bar()).toBeNull();
    expect(currentToasts().map((toast) => toast.message)).toContain(
      "5 titles added to Favourites.",
    );
  });

  it("keeps what failed selected, says why, and tries only that again", async () => {
    let attempt = 0;
    await mount({
      answer: ({ itemIDs }) =>
        attempt++ === 0
          ? {
              schema: "bulk.result.v1",
              changedIDs: itemIDs.filter((id) => id !== "c"),
              failedIDs: ["c"],
              message: "No access.",
            }
          : { schema: "bulk.result.v1", changedIDs: itemIDs, failedIDs: [] },
    })({ items: five });
    await key("a", { metaKey: true });
    await click(button("Add to Watchlist")!);
    expect(selected()).toEqual(["c"]);
    const notice = container.querySelector(".astrid-notice")!;
    expect(notice.textContent).toContain(
      "4 titles added to Watchlist. 1 title wasn't changed. No access.",
    );
    expect(container.querySelector('[data-card-id="c"]')!.textContent).toContain("Not changed");
    await click(button("Try again")!);
    expect(sent[1]).toEqual({ action: "watchlist", value: true, itemIDs: ["c"] });
    expect(bar()).toBeNull();
  });

  it("offers to undo a state only when every title has it, and asks before clearing watched", async () => {
    const show = mount();
    await show({ items: [card("a", { isWatched: true }), card("b")] });
    await key("a", { metaKey: true });
    expect(button("Mark as watched")).toBeDefined();
    await click(poster("b"));
    await click(button("Mark as unwatched")!);
    expect(sent).toEqual([]);
    const dialog = document.querySelector('[role="alertdialog"]')!;
    expect(dialog.textContent).toContain("Mark 1 title as unwatched?");
  });

  it("shows an action that does not suit the selection, with the reason, and does not send it", async () => {
    await mount()({ items: [card("a"), card("book", { kind: "ebook" })] });
    await key("a", { metaKey: true });
    const watched = button("Mark as watched")!;
    expect(watched.getAttribute("aria-disabled")).toBe("true");
    await click(watched);
    expect(sent).toEqual([]);
    expect(button("Add to Favourites")!.getAttribute("aria-disabled")).toBeNull();
  });

  it("limits a metadata refresh and hides it without permission", async () => {
    const show = mount();
    await show({ items: five, canRefreshMetadata: true });
    await key("a", { metaKey: true });
    await click(button("More actions")!);
    const refresh = document.querySelector<HTMLButtonElement>('[data-item-id="refreshMetadata"]')!;
    expect(refresh.disabled).toBe(true);
    expect(refresh.textContent).toContain("Select up to 2 titles");
    await key("Escape");
    await show({ items: five, canRefreshMetadata: false });
    await click(button("More actions")!);
    expect(document.querySelector('[data-item-id="refreshMetadata"]')).toBeNull();
    expect(document.querySelector('[data-item-id="collection"]')).not.toBeNull();
  });

  it("offers nothing the server does not", async () => {
    await mount({
      support: { ...FULL, watched: false, favorites: false, watchlist: false, collections: false },
    })({ items: five });
    await key("a", { metaKey: true });
    expect(bar()!.textContent).toBe("5 selectedSelect allDone");
  });

  it.each([
    ["updated", true, "History updated."],
    ["notFound", true, "Silo couldn't find or access one or more titles."],
    ["unconfirmed", true, "Couldn't confirm the changes. Check History before trying again."],
    ["updated", false, "Couldn't confirm the changes. Check History before trying again."],
  ] as const)(
    "reconciles History before reporting %s (reload %s)",
    async (historyRemoval, loaded, message) => {
      const page = mount({
        answer: () => ({ schema: "bulk.result.v1", historyRemoval, changedIDs: [], failedIDs: [] }),
      });
      const refreshHistory = vi.fn(async () => {
        expect(currentToasts()).toHaveLength(0);
        return loaded;
      });
      await page({ items: five, refreshHistory });
      await click(poster("a"), { metaKey: true });
      await click(poster("b"), { metaKey: true });
      await page({ items: five.slice(1), refreshHistory });
      await click(button("More actions")!);
      await click(document.querySelector('[data-item-id="removeFromHistory"]')!);
      expect(document.querySelector('[role="alertdialog"]')!.textContent).toContain(
        "Remove 2 titles from History?",
      );
      await page({ items: five.slice(2), refreshHistory });
      vi.useFakeTimers();
      try {
        await click(button("Remove")!);
        await act(async () => vi.advanceTimersByTimeAsync(1000));
      } finally {
        vi.useRealTimers();
      }
      expect(sent).toEqual([{ action: "removeFromHistory", itemIDs: ["a", "b"] }]);
      expect(refreshHistory).toHaveBeenCalledOnce();
      expect(bar()).toBeNull();
      expect(currentToasts().map((toast) => toast.message)).toEqual([message]);
    },
  );

  it("removes titles from the collection the page shows, after asking", async () => {
    await mount()({ items: five, collection: { id: "col-1", name: "Rainy days" } });
    await click(poster("a"), { metaKey: true });
    await click(poster("b"), { metaKey: true });
    await click(button("More actions")!);
    await click(document.querySelector('[data-item-id="removeFromCollection"]')!);
    expect(document.querySelector('[role="alertdialog"]')!.textContent).toContain(
      "Remove 2 titles from “Rainy days”?",
    );
    vi.useFakeTimers();
    try {
      await click(button("Remove")!);
      await act(async () => vi.advanceTimersByTimeAsync(1000));
    } finally {
      vi.useRealTimers();
    }
    expect(sent).toEqual([
      { action: "collection", collectionID: "col-1", value: false, itemIDs: ["a", "b"] },
    ]);
  });
});

it("toasts a bulk refresh only for a title that started and then failed", async () => {
  let emit: (itemID: string, phase: string) => void = () => {};
  const { receive, bridge: channel } = createShim(() => {});
  emit = (itemID, phase) =>
    receive({
      event: "metadata.itemRefreshChanged",
      payload: { itemID, state: { phase, message: "No provider.", isBusy: false } },
    });
  function Shell() {
    useItemMetadataRefresh(true);
    return null;
  }
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
  await act(async () =>
    root.render(
      <BridgeProvider bridge={new BridgeClient(channel)}>
        <Shell />
      </BridgeProvider>,
    ),
  );
  followBulkRefresh([
    ["a", "Alpha"],
    ["b", "Beta"],
    ["c", "Gamma"],
  ]);
  await act(async () => emit("a", "failed"));
  settleBulkRefresh(["a", "b", "c"], ["b", "c"]);
  await act(async () => emit("b", "succeeded"));
  expect(currentToasts().map((toast) => toast.message)).toEqual([]);
  await act(async () => emit("c", "failed"));
  expect(currentToasts()).toMatchObject([
    { message: "Could not refresh the metadata for “Gamma”.", detail: "No provider." },
  ]);
});
