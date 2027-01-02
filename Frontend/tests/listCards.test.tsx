import { afterEach, describe, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { PosterGrid, PosterRow } from "../src/components/media/PosterCard";
import type { CatalogCardPayload } from "../src/bridge/types";
import { applyResolvedLanguage } from "../src/i18n";
import { sameValue } from "../src/utils/sameValue";

const rendered = vi.fn();
vi.mock("../src/components/media/ArtworkImage", () => ({
  ArtworkImage: ({ mediaID }: { mediaID?: string }) => {
    rendered(mediaID);
    return null;
  },
}));

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function card(id: string, overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title: id,
    overview: "",
    genres: ["Drama"],
    posterURL: `http://silo.test/${id}`,
    headline: id,
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...overrides,
  };
}

let root: Root;
let container: HTMLElement;
const mount = () => {
  rendered.mockClear();
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
};
const show = (node: React.ReactNode) => act(() => root.render(node));
afterEach(() => {
  act(() => root.unmount());
  container.remove();
});

// The shell renders again several times a second during a download, and every
// page read answers new objects. Neither may render a library's cards again.
describe.each([
  ["grid", (props: Parameters<typeof PosterGrid>[0]) => <PosterGrid {...props} />],
  ["row", (props: Parameters<typeof PosterGrid>[0]) => <PosterRow title="Row" {...props} />],
])("cards in a %s", (_, list) => {
  it("skip renders that change nothing they show", () => {
    mount();
    show(list({ items: [card("a"), card("b")], onOpen: () => {} }));
    expect(rendered.mock.calls).toEqual([["a"], ["b"]]);
    show(list({ items: [card("a"), card("b")], onOpen: () => {} }));
    expect(rendered).toHaveBeenCalledTimes(2);
    show(list({ items: [card("a"), card("b", { isWatched: true }), card("c")], onOpen: () => {} }));
    expect(rendered.mock.calls.slice(2)).toEqual([["b"], ["c"]]);
  });

  it("call the newest handler", () => {
    mount();
    const first = vi.fn();
    const second = vi.fn();
    show(list({ items: [card("a")], onOpen: first }));
    show(list({ items: [card("a")], onOpen: second }));
    act(() => container.querySelector<HTMLButtonElement>('button[aria-label="a"]')!.click());
    expect(first).not.toHaveBeenCalled();
    expect(second).toHaveBeenCalledWith("a", "movie");
  });

  it("offer an action as soon as the list has it", () => {
    mount();
    const onPlay = vi.fn();
    const play = () => container.querySelector<HTMLButtonElement>('button[aria-label="Play a"]');
    show(list({ items: [card("a")], onOpen: () => {} }));
    expect(play()).toBeNull();
    show(list({ items: [card("a")], onOpen: () => {}, onPlay }));
    act(() => play()!.click());
    expect(onPlay).toHaveBeenCalledWith(card("a"));
    show(list({ items: [card("a")], onOpen: () => {} }));
    expect(play()).toBeNull();
  });

  it("render again for a new language", () => {
    mount();
    show(list({ items: [card("a")], onOpen: () => {} }));
    rendered.mockClear();
    act(() => applyResolvedLanguage("en-GB"));
    const changed = rendered.mock.calls.length;
    act(() => applyResolvedLanguage("en"));
    expect(changed + rendered.mock.calls.length).toBeGreaterThan(0);
  });
});

describe("sameValue", () => {
  it("compares JSON by value, whatever the key order", () => {
    expect(sameValue({ a: 1, b: [1, { c: null }] }, { b: [1, { c: null }], a: 1 })).toBe(true);
    expect(sameValue({ a: 1 }, { a: 1, b: undefined })).toBe(false);
    expect(sameValue({ a: undefined }, { b: undefined })).toBe(false);
    expect(sameValue([1, 2], [2, 1])).toBe(false);
    expect(sameValue([], {})).toBe(false);
    expect(sameValue(null, {})).toBe(false);
    expect(sameValue("1", 1)).toBe(false);
  });
});
