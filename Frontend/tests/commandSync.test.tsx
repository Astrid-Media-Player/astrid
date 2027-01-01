import { afterEach, describe, expect, it } from "vitest";
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Events, type BridgeRequest } from "../src/bridge/types";
import { useCommandState } from "../src/hooks/useCommandState";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

type Page = { items: string[] };

let root: Root | undefined;
afterEach(async () => {
  await act(async () => root?.unmount());
  root = undefined;
});

// `sync` is how a page on show follows the server's catalog: it must never
// blank the page, overtake or be overtaken by a scroll's next page, or leave
// a change that arrived mid-read unread.
async function harness() {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  let state!: ReturnType<typeof useCommandState<Page>>;
  function Probe({ id }: { id: string }) {
    state = useCommandState<Page>("library.browse", { libraryID: id }, id);
    return null;
  }
  root = createRoot(document.createElement("div"));
  const render = (id: string) =>
    act(async () =>
      root!.render(
        <BridgeProvider bridge={client}>
          <Probe id={id} />
        </BridgeProvider>,
      ),
    );
  const answer = (index: number, items: string[]) =>
    act(async () => receive({ id: posts[index]!.id, ok: true, result: { items } }));
  const refuse = (index: number) =>
    act(async () =>
      receive({
        id: posts[index]!.id,
        ok: false,
        error: { code: "internal_error", message: "no" },
      }),
    );
  await render("1");
  const restore = () =>
    act(async () => receive({ event: Events.connectionRestored, payload: {} } as never));
  return { posts, answer, refuse, restore, render, state: () => state };
}

const sync = (page: Awaited<ReturnType<typeof harness>>) =>
  act(async () => {
    void page.state().sync({ libraryID: "1", refresh: true });
  });

describe("useCommandState sync", () => {
  it("replaces the page in one step and advances the live revision", async () => {
    const page = await harness();
    await page.answer(0, ["a"]);
    await sync(page);
    expect(page.posts[1]!.payload).toEqual({ libraryID: "1", refresh: true });
    expect(page.state().data).toEqual({ items: ["a"] });
    expect(page.state().loading).toBe(false);
    await page.answer(1, ["new", "a"]);
    expect(page.state().data).toEqual({ items: ["new", "a"] });
    expect(page.state().liveRevision).toBe(1);
  });

  it("leaves the rendered data alone when nothing changed", async () => {
    const page = await harness();
    await page.answer(0, ["a"]);
    const before = page.state().data;
    await sync(page);
    await page.answer(1, ["a"]);
    expect(page.state().data).toBe(before);
    expect(page.state().liveRevision).toBe(0);
  });

  it("clears a reported refresh error when a sync returns the same data", async () => {
    const page = await harness();
    await page.answer(0, ["a"]);
    const before = page.state().data;
    await act(async () => {
      void page.state().refresh(undefined, { reportError: true });
    });
    await page.refuse(1);
    expect(page.state().error?.message).toBe("no");
    expect(page.state().data).toBe(before);

    await sync(page);
    await page.answer(2, ["a"]);
    expect(page.state().error).toBeUndefined();
    expect(page.state().data).toBe(before);
    expect(page.state().liveRevision).toBe(0);
  });

  it("keeps the page when the read fails", async () => {
    const page = await harness();
    await page.answer(0, ["a"]);
    await sync(page);
    await page.refuse(1);
    expect(page.state().data).toEqual({ items: ["a"] });
    expect(page.state().error).toBeUndefined();
  });

  it("folds changes during a read into one more read", async () => {
    const page = await harness();
    await page.answer(0, ["a"]);
    await sync(page);
    await sync(page);
    await sync(page);
    expect(page.posts).toHaveLength(2);
    await page.answer(1, ["b", "a"]);
    expect(page.state().data).toEqual({ items: ["b", "a"] });
    expect(page.posts).toHaveLength(3);
    await page.answer(2, ["c", "b", "a"]);
    expect(page.state().data).toEqual({ items: ["c", "b", "a"] });
    expect(page.posts).toHaveLength(3);
  });

  it("takes turns with a page the viewer is scrolling into", async () => {
    const page = await harness();
    await page.answer(0, ["a"]);
    let more: Promise<Page | undefined> | undefined;
    await act(async () => {
      more = page.state().continuePage("library.browse", { libraryID: "1" });
    });
    await sync(page);
    expect(page.posts).toHaveLength(2);
    await page.answer(1, ["a", "b"]);
    expect(await more).toEqual({ items: ["a", "b"] });
    expect(page.posts).toHaveLength(3);

    // And the other way round: the next page waits for the change to land.
    await act(async () => {
      void page.state().refresh();
    });
    expect(page.posts).toHaveLength(3);
    await page.answer(2, ["new", "a", "b"]);
    expect(page.state().data).toEqual({ items: ["new", "a", "b"] });
    expect(page.posts).toHaveLength(4);
  });

  it("reads a failed page again once the connection returns", async () => {
    const page = await harness();
    await page.refuse(0);
    expect(page.state().error).toBeDefined();
    await page.restore();
    expect(page.posts).toHaveLength(2);
    expect(page.posts[1]!.payload).toEqual({ libraryID: "1" });
    await page.answer(1, ["a"]);
    expect(page.state().error).toBeUndefined();
    expect(page.state().data).toEqual({ items: ["a"] });
    // A loaded page is not read again.
    await page.restore();
    expect(page.posts).toHaveLength(2);
  });

  it("replaces a read the outage left hanging", async () => {
    const page = await harness();
    await page.restore();
    await page.answer(1, ["a"]);
    await page.refuse(0);
    expect(page.state().error).toBeUndefined();
    expect(page.state().data).toEqual({ items: ["a"] });
  });

  it("drops an answer for a page the viewer has left", async () => {
    const page = await harness();
    await page.answer(0, ["a"]);
    await sync(page);
    await page.render("2");
    await page.answer(1, ["stale"]);
    expect(page.state().data).toBeUndefined();
    await page.answer(2, ["other"]);
    expect(page.state().data).toEqual({ items: ["other"] });
    expect(page.posts).toHaveLength(3);
  });
});
