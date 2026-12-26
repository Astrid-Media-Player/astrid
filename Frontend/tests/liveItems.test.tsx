import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, useRef } from "react";
import { createRoot, type Root } from "react-dom/client";
import { LiveItems } from "../src/components/media/LiveItems";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

// A list of 100px-tall items in a 300px-tall page. jsdom has no layout, so the
// geometry is computed from the item order and the scroll offset.
const ITEM = 100;
const VIEW = 300;
let root: Root;
let host: HTMLElement;
let moved: { id: string; from: string }[];

function List({ ids, revision }: { ids: string[]; revision: number }) {
  const ref = useRef<HTMLDivElement>(null);
  return (
    <div className="astrid-page">
      <div className="list" ref={ref}>
        <LiveItems container={ref} ids={ids} revision={revision} axis="y">
          {ids.map((id) => (
            <div key={id} className="astrid-poster-card" data-id={id} />
          ))}
        </LiveItems>
      </div>
    </div>
  );
}

const page = () => host.querySelector<HTMLElement>(".astrid-page")!;
const show = (ids: string[], revision: number) =>
  act(async () => root.render(<List ids={ids} revision={revision} />));
const arrived = () =>
  [...host.querySelectorAll<HTMLElement>("[data-arrived]")].map((node) => node.dataset.id);

beforeEach(() => {
  moved = [];
  host = document.createElement("div");
  document.body.append(host);
  root = createRoot(host);
  vi.stubGlobal(
    "DOMRect",
    class {
      constructor(
        public x: number,
        public y: number,
        public width: number,
        public height: number,
      ) {}
      get left() {
        return this.x;
      }
      get top() {
        return this.y;
      }
      get right() {
        return this.x + this.width;
      }
      get bottom() {
        return this.y + this.height;
      }
    },
  );
  vi.spyOn(HTMLElement.prototype, "getBoundingClientRect").mockImplementation(function (
    this: HTMLElement,
  ) {
    if (this.classList.contains("astrid-page")) return new DOMRect(0, 0, ITEM, VIEW);
    const top = -page().scrollTop;
    if (this.classList.contains("list")) {
      return new DOMRect(0, top, ITEM, ITEM * this.children.length);
    }
    const index = [...this.parentElement!.children].indexOf(this);
    return new DOMRect(0, top + index * ITEM, ITEM, ITEM);
  });
  HTMLElement.prototype.animate = function (this: HTMLElement, frames: Keyframe[]) {
    moved.push({ id: this.dataset.id!, from: String(frames[0]!.transform) });
    return {} as Animation;
  } as typeof HTMLElement.prototype.animate;
});

afterEach(async () => {
  await act(async () => root.unmount());
  host.remove();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  delete (HTMLElement.prototype as { animate?: unknown }).animate;
});

describe("LiveItems", () => {
  it("pops a new item in at the start and glides the items it displaces", async () => {
    await show(["a", "b", "c", "d"], 0);
    await show(["new", "a", "b", "c", "d"], 1);
    expect(page().scrollTop).toBe(0);
    expect(arrived()).toEqual(["new"]);
    // `d` was and stays below the page, so it does not animate.
    expect(moved.map((move) => move.id)).toEqual(["a", "b", "c"]);
    expect(moved[0]!.from).toBe("translate(0px, -100px)");
  });

  it("holds what the viewer is looking at when an item lands above it", async () => {
    await show(["a", "b", "c", "d", "e", "f", "g", "h"], 0);
    page().scrollTop = 250;
    await show(["new", "a", "b", "c", "d", "e", "f", "g", "h"], 1);
    expect(page().scrollTop).toBe(350);
    expect(moved).toEqual([]);
    expect(arrived()).toEqual([]);
  });

  it("holds the next item when the one being looked at is removed", async () => {
    await show(["a", "b", "c", "d", "e", "f", "g", "h"], 0);
    page().scrollTop = 200;
    await show(["a", "b", "d", "e", "f", "g", "h"], 1);
    // `d` keeps its place on screen, 100px down.
    expect(page().scrollTop).toBe(100);
    expect(moved.map((move) => move.id)).toEqual(["b"]);
  });

  it("does nothing for a change that is not live", async () => {
    await show(["a", "b", "c", "d", "e"], 0);
    page().scrollTop = 150;
    await show(["new", "a", "b", "c", "d", "e"], 0);
    expect(page().scrollTop).toBe(150);
    expect(moved).toEqual([]);
    expect(arrived()).toEqual([]);
  });

  it("does not measure when the items are the same", async () => {
    await show(["a", "b"], 0);
    const measured = vi.mocked(HTMLElement.prototype.getBoundingClientRect);
    measured.mockClear();
    await show(["a", "b"], 1);
    expect(measured).not.toHaveBeenCalled();
  });

  it("keeps the place but skips the movement under reduced motion", async () => {
    vi.stubGlobal("matchMedia", () => ({ matches: true }));
    await show(["a", "b", "c", "d"], 0);
    await show(["b", "a", "c", "d"], 1);
    expect(moved).toEqual([]);
  });

  it("clears the arrival mark once its animation ends", async () => {
    await show(["a"], 0);
    await show(["new", "a"], 1);
    const card = host.querySelector<HTMLElement>('[data-id="new"]')!;
    card.dispatchEvent(new Event("animationend", { bubbles: true }));
    expect(arrived()).toEqual([]);
  });
});
