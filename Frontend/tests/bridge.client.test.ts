import { describe, expect, it } from "vitest";
import { createShim } from "../src/bridge/shim";
import { BridgeClient, errorMessage, isBridgeError } from "../src/bridge/client";
import { Commands, Events } from "../src/bridge/types";

/** Builds a shim + client pair, driving the native side by hand. */
function harness() {
  const posts: Array<{ id: string; command: string; payload?: unknown }> = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  return { posts, receive, client };
}

describe("bridge shim", () => {
  it("sends a request envelope with an id, command and payload", async () => {
    const { posts, receive, client } = harness();

    const pending = client.send(Commands.ready, { foo: 1 });
    expect(posts).toHaveLength(1);
    expect(posts[0]!.command).toBe("app.ready");
    expect(posts[0]!.payload).toEqual({ foo: 1 });
    expect(typeof posts[0]!.id).toBe("string");

    receive({ id: posts[0]!.id, ok: true, result: undefined });
    await expect(pending).resolves.toBeUndefined();
  });

  it("rejects with a typed error on ok:false", async () => {
    const { posts, receive, client } = harness();

    const pending = client.send(Commands.getState);
    receive({ id: posts[0]!.id, ok: false, error: { code: "unknown_command", message: "nope" } });

    await expect(pending).rejects.toMatchObject({ code: "unknown_command", message: "nope" });
  });

  it("routes events to subscribers and supports unsubscribe", () => {
    const { receive, client } = harness();
    const seen: unknown[] = [];

    const unsubscribe = client.on(Events.snapshot, (payload) => seen.push(payload));
    receive({ event: Events.snapshot, payload: { stage: "connection" } });
    unsubscribe();
    receive({ event: Events.snapshot, payload: { stage: "home" } });

    expect(seen).toEqual([{ stage: "connection" }]);
  });

  it("delivers an event to all existing listeners when a one-shot listener unsubscribes", async () => {
    const { client, receive } = harness();
    const once = client.once(Events.snapshot);
    const seen: unknown[] = [];
    const persistent = (value: unknown) => seen.push(value);
    client.on(Events.snapshot, persistent);
    receive({ event: Events.snapshot, payload: 1 });
    receive({ event: Events.snapshot, payload: 2 });
    await expect(once).resolves.toBe(1);
    expect(seen).toEqual([1, 2]);
  });

  it("routes reversed replies by id and ignores duplicate replies", async () => {
    const { client, receive, posts } = harness();
    const a = client.send(Commands.ready);
    const b = client.send(Commands.getState);
    receive({ id: posts[1]!.id, ok: true, result: "second" });
    receive({ id: posts[1]!.id, ok: true, result: "duplicate" });
    receive({ id: posts[0]!.id, ok: true, result: "first" });
    await expect(Promise.all([a, b])).resolves.toEqual(["first", "second"]);
  });

  it("ignores responses for unknown ids", () => {
    const { receive } = harness();
    expect(() => receive({ id: "missing", ok: true, result: 1 })).not.toThrow();
  });

  it("mints unique request ids across calls", async () => {
    const { posts, client } = harness();
    void client.send(Commands.ready);
    void client.send(Commands.getState);
    expect(posts[0]!.id).not.toBe(posts[1]!.id);
  });

  it("sends an empty object for payload-less commands", () => {
    const { posts, client } = harness();
    void client.send(Commands.homeLayout);

    expect(posts).toHaveLength(1);
    expect(posts[0]!.payload).toEqual({});
  });

  it("does not forward React synthetic events as payloads", () => {
    const { posts, client } = harness();
    const syntheticEvent = {
      nativeEvent: { type: "click" },
      _reactName: "onClick",
      _targetInst: null,
      altKey: false,
      bubbles: true,
      type: "click",
    };
    void client.send(Commands.homeLayout, syntheticEvent);

    expect(posts).toHaveLength(1);
    expect(posts[0]!.payload).toEqual({});
  });

  it("does not forward DOM event objects as payloads", () => {
    const { posts, client } = harness();
    const domEvent = new MouseEvent("click");
    void client.send(Commands.profileSwitch, domEvent);

    expect(posts).toHaveLength(1);
    expect(posts[0]!.payload).toEqual({});
  });

  it("scopes title track choices to the selected file", () => {
    const { posts, client } = harness();
    void client.send(Commands.titleTracks, { itemID: "movie", browseFileID: "42" });
    const selection = {
      itemID: "movie",
      target: "primary",
      fileID: "42",
      audio: "1",
      subtitle: "off",
    };
    void client.send(Commands.titlePlay, selection);
    expect(posts[0]).toMatchObject({
      command: "title.tracks",
      payload: { itemID: "movie", browseFileID: "42" },
    });
    expect(posts[1]!.payload).toEqual(selection);
  });

  it("keeps optional omitted fields out of the payload", () => {
    const { posts, client } = harness();
    void client.send(Commands.titlePlay, { itemID: "item-1", target: "primary" });

    expect(posts[0]!.payload).toEqual({ itemID: "item-1", target: "primary" });
  });
});

describe("BridgeClient", () => {
  it("isBridgeError narrows bridge errors", () => {
    expect(isBridgeError({ code: "invalid_payload", message: "x" })).toBe(true);
    expect(isBridgeError({})).toBe(false);
    expect(isBridgeError(null)).toBe(false);
    expect(isBridgeError("boom")).toBe(false);
  });

  it("errorMessage keeps the words native sent and falls back without any", () => {
    expect(errorMessage({ code: "internal_error", message: "Disk full." }, "Failed")).toBe(
      "Disk full.",
    );
    expect(errorMessage(new Error("Timed out."), "Failed")).toBe("Timed out.");
    for (const empty of [{ message: " " }, {}, null, "boom"]) {
      expect(errorMessage(empty, "Failed")).toBe("Failed");
    }
  });

  it("once resolves on the next matching event", async () => {
    const { receive, client } = harness();
    const promise = client.once(Events.snapshot);
    receive({ event: Events.snapshot, payload: { stage: "signIn" } });
    await expect(promise).resolves.toEqual({ stage: "signIn" });
  });

  it("keeps real object payloads intact", () => {
    const { posts, client } = harness();
    void client.send(Commands.libraryPage, { libraryID: "lib-1" });

    expect(posts[0]!.payload).toEqual({ libraryID: "lib-1" });
  });
});
