import { afterEach, describe, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest } from "../src/bridge/types";
import { PlaybackOverlay } from "../src/features/player/PlaybackOverlay";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  vi.useRealTimers();
  document.body.innerHTML = "";
});

const prompt = {
  schema: "playback.resume.v1",
  itemID: "episode:severance-s01e02",
  title: "Half Loop",
  positionSeconds: 312,
};

function mountOverlay() {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  return { posts, receive, client, root };
}

/** Waits one animation frame so the dialog flips from hidden to open. */
async function settleOpen() {
  await act(async () => {
    await new Promise((resolve) => window.requestAnimationFrame(() => resolve(undefined)));
  });
}

function backdrop(): HTMLElement | null {
  return document.querySelector<HTMLElement>(".astrid-dialog-backdrop");
}

function buttonWithText(text: string): HTMLButtonElement {
  const matches = Array.from(
    document.querySelectorAll<HTMLButtonElement>(".astrid-dialog button"),
  ).filter((button) => button.textContent === text);
  if (matches.length === 0) throw new Error(`no dialog button labelled "${text}"`);
  return matches[0]!;
}

// The resume prompt used to mount invisible: `.astrid-dialog-backdrop` is
// transparent unless `data-open` is set, yet it still covers the whole window
// and takes every click — clicking Play on an in-progress item (a Continue
// Watching episode) looked like the app had frozen.
describe("PlaybackOverlay resume prompt", () => {
  it("opens visible: mounts hidden then flips data-open on the next frame", async () => {
    const { receive, client, root } = mountOverlay();
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <PlaybackOverlay />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ event: "playback.resume", payload: prompt });
    });
    const dialog = backdrop();
    expect(dialog).not.toBeNull();
    await settleOpen();
    expect(backdrop()?.hasAttribute("data-open")).toBe(true);
    expect(backdrop()?.textContent).toContain("Half Loop");
    expect(backdrop()?.textContent).toContain(
      "You can resume from 5:12 or start over from the beginning?",
    );
    await act(async () => {
      receive({ event: "playback.resume", payload: { ...prompt, positionSeconds: 3723.9 } });
    });
    expect(backdrop()?.textContent).toContain(
      "You can resume from 1:02:03 or start over from the beginning?",
    );
    await act(async () => root.unmount());
  });

  it("answers resume after the exit transition", async () => {
    vi.useFakeTimers();
    const { posts, receive, client, root } = mountOverlay();
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <PlaybackOverlay />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ event: "playback.resume", payload: prompt });
    });
    await act(async () => {
      vi.advanceTimersByTime(20);
    });
    act(() => {
      buttonWithText("Resume").click();
    });
    expect(backdrop()?.hasAttribute("data-closing")).toBe(true);
    await act(async () => {
      vi.advanceTimersByTime(300);
    });
    const answer = posts.find((request) => request.command === "playback.answerResume");
    expect(answer?.payload).toEqual({ itemID: "episode:severance-s01e02", resume: true });
    expect(backdrop()).toBeNull();
    await act(async () => root.unmount());
  });

  it("answers start over", async () => {
    vi.useFakeTimers();
    const { posts, receive, client, root } = mountOverlay();
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <PlaybackOverlay />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ event: "playback.resume", payload: prompt });
    });
    await act(async () => {
      vi.advanceTimersByTime(20);
    });
    act(() => {
      buttonWithText("Start over").click();
    });
    await act(async () => {
      vi.advanceTimersByTime(300);
    });
    const answer = posts.find((request) => request.command === "playback.answerResume");
    expect(answer?.payload).toEqual({ itemID: "episode:severance-s01e02", resume: false });
    await act(async () => root.unmount());
  });

  it("dismisses on Escape and on a backdrop click", async () => {
    vi.useFakeTimers();
    const { posts, receive, client, root } = mountOverlay();
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <PlaybackOverlay />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ event: "playback.resume", payload: prompt });
    });
    await act(async () => {
      vi.advanceTimersByTime(20);
    });
    act(() => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    expect(backdrop()?.hasAttribute("data-closing")).toBe(true);
    await act(async () => {
      vi.advanceTimersByTime(300);
    });
    expect(posts.some((request) => request.command === "playback.dismissResume")).toBe(true);
    expect(backdrop()).toBeNull();

    // A second prompt: a click on the backdrop (not the dialog itself) dismisses too.
    await act(async () => {
      receive({ event: "playback.resume", payload: prompt });
    });
    await act(async () => {
      vi.advanceTimersByTime(20);
    });
    const click = document.querySelector(".astrid-dialog-backdrop")!;
    act(() => {
      click.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    });
    await act(async () => {
      vi.advanceTimersByTime(300);
    });
    expect(posts.filter((request) => request.command === "playback.dismissResume").length).toBe(2);
    await act(async () => root.unmount());
  });

  it("dismisses from the close button in the top-right corner", async () => {
    vi.useFakeTimers();
    const { posts, receive, client, root } = mountOverlay();
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <PlaybackOverlay />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ event: "playback.resume", payload: prompt });
    });
    await act(async () => {
      vi.advanceTimersByTime(20);
    });
    const close = document.querySelector<HTMLButtonElement>(".astrid-dialog__close");
    expect(close?.getAttribute("aria-label")).toBe("Close");
    act(() => {
      close?.click();
    });
    expect(backdrop()?.hasAttribute("data-closing")).toBe(true);
    await act(async () => {
      vi.advanceTimersByTime(300);
    });
    expect(posts.filter((request) => request.command === "playback.dismissResume").length).toBe(1);
    expect(posts.some((request) => request.command === "playback.answerResume")).toBe(false);
    expect(backdrop()).toBeNull();
    await act(async () => root.unmount());
  });
});
