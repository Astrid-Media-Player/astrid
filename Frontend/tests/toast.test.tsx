import { BridgeClient } from "../src/bridge/client";
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ToastHost } from "../src/components/common/Toast";
import { reasonFrom, sentence, withReason } from "../src/components/common/toastMessages";
import {
  currentToasts,
  showToast,
  connectNativeToasts,
  subscribeToToasts,
  clearToasts,
} from "../src/components/common/toasts";
import { downloadRequestedToast } from "../src/features/downloads";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const messages = () => currentToasts().map((toast) => toast.message);

describe("showToast", () => {
  it("replaces the toast of the same operation instead of stacking", () => {
    showToast({ message: "Refreshing…", tone: "neutral", operation: "calendar" });
    showToast({ message: "Other.", tone: "success" });
    showToast({ message: "Refreshed.", tone: "success", operation: "calendar" });
    expect(messages()).toEqual(["Refreshed.", "Other."]);
  });

  it("only renders the settled native result of a synchronous burst", async () => {
    const send = vi.fn(async (_command, payload) => ({
      visible: [{ id: payload.id, durationMS: 5000 }],
      retained: [payload.id],
    }));
    const disconnect = connectNativeToasts(new BridgeClient({ send, on: () => () => {} }));
    const frames: string[][] = [];
    const unsubscribe = subscribeToToasts(() => frames.push(messages()));
    showToast({ message: "Refreshing…", tone: "progress", operation: "calendar" });
    showToast({ message: "Updated.", tone: "success", operation: "calendar" });
    await vi.waitFor(() => expect(frames).toEqual([["Updated."]]));
    expect(currentToasts()[0]?.durationMS).toBe(5000);
    unsubscribe();
    disconnect();
  });

  it("continues after a missing bridge reply", async () => {
    const send = vi
      .fn(async (_command, payload) => ({
        visible: [{ id: payload.id }],
        retained: [payload.id],
      }))
      .mockImplementationOnce(async () => Promise.reject(new Error("Missing reply")));
    const disconnect = connectNativeToasts(new BridgeClient({ send, on: () => () => {} }));
    showToast({ message: "First", tone: "neutral" });
    showToast({ message: "Second", tone: "error" });
    await vi.waitFor(() => expect(messages()).toEqual(["Second"]));
    disconnect();
  });

  it("serialises rapid updates and discards replies from a previous profile", async () => {
    const send = vi.fn().mockResolvedValue({ visible: [], retained: [] });
    const disconnect = connectNativeToasts(new BridgeClient({ send, on: () => () => {} }));
    showToast({ message: "Saving…", tone: "progress", operation: "save" });
    showToast({ message: "Saved.", tone: "success", operation: "save" });
    clearToasts();
    await vi.waitFor(() => expect(send).toHaveBeenCalledTimes(3));
    expect(send.mock.calls.map(([command, payload]) => [command, payload.kind])).toEqual([
      ["notifications.update", "show"],
      ["notifications.update", "show"],
      ["notifications.update", "reset"],
    ]);
    expect(messages()).toEqual([]);
    disconnect();
  });
});

describe("ToastHost", () => {
  let root: Root;
  const toasts = () => document.querySelectorAll<HTMLElement>(".astrid-toast");
  const wait = (ms: number) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));

  beforeEach(() => {
    vi.useFakeTimers();
    document.body.innerHTML = '<div id="app"></div>';
    root = createRoot(document.getElementById("app")!);
    act(() => root.render(<ToastHost />));
  });
  afterEach(() => {
    act(() => root.unmount());
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("draws on the body, outside any transformed page", () => {
    act(() => showToast({ message: "Saved.", tone: "success" }));
    expect(document.querySelector(".astrid-toast-region")?.parentElement).toBe(document.body);
    expect(document.querySelector("#app .astrid-toast")).toBeNull();
  });

  it("announces through live regions that were there first", () => {
    const status = document.querySelector('[role="status"]')!;
    const alert = document.querySelector('[role="alert"]')!;
    expect(status.textContent).toBe("");
    act(() => {
      showToast({ message: "Saved.", tone: "success" });
      showToast({ message: "Could not save.", tone: "error" });
    });
    expect(document.querySelector('[role="status"]')).toBe(status);
    expect(status.textContent).toBe("Saved.");
    expect(alert.textContent).toBe("Could not save.");
  });

  it("dismisses confirmations before failures", async () => {
    act(() => {
      showToast({ message: "Saved.", tone: "success" });
      showToast({ message: "Could not save.", tone: "error" });
    });
    await wait(4000);
    await wait(200);
    expect(messages()).toEqual(["Could not save."]);
    await wait(60_000);
    expect(messages()).toEqual(["Could not save."]);
    act(() => document.querySelector<HTMLButtonElement>(".astrid-toast__close")!.click());
    await wait(120);
    expect(messages()).toEqual([]);
  });

  it("keeps the dismiss button focusable and tooltip-free on repeated notifications", async () => {
    for (const message of ["First error.", "Second error."]) {
      act(() => showToast({ message, tone: "error" }));
      const close = document.querySelector<HTMLButtonElement>(".astrid-toast__close")!;
      expect(close.getAttribute("aria-label")).toBe(`Dismiss notification. ${message}`);
      expect(close.hasAttribute("title")).toBe(false);

      act(() => close.dispatchEvent(new MouseEvent("mouseover", { bubbles: true })));
      await wait(400);
      expect(document.querySelector('[role="tooltip"]')).toBeNull();
      act(() => close.dispatchEvent(new MouseEvent("mouseout", { bubbles: true })));

      act(() => close.focus());
      expect(document.activeElement).toBe(close);
      await wait(400);
      expect(document.querySelector('[role="tooltip"]')).toBeNull();
      act(() => close.click());
      await wait(120);
      expect(messages()).toEqual([]);
    }
  });

  it("waits while the pointer is over it", async () => {
    act(() => showToast({ message: "Saved.", tone: "success" }));
    act(() => {
      toasts()[0]!.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    await wait(20_000);
    expect(messages()).toEqual(["Saved."]);
    act(() => {
      toasts()[0]!.dispatchEvent(new MouseEvent("mouseout", { bubbles: true }));
    });
    await wait(4000);
    await wait(200);
    expect(messages()).toEqual([]);
  });

  it("keeps progress until the result and announces the reason once", async () => {
    act(() => showToast({ tone: "progress", message: "Refreshing…", operation: "calendar" }));
    await wait(60_000);
    expect(toasts()).toHaveLength(1);
    act(() =>
      showToast({
        tone: "error",
        message: "Could not refresh.",
        detail: "Connection lost.",
        operation: "calendar",
      }),
    );
    expect(toasts()).toHaveLength(1);
    expect(document.querySelector('[role="alert"]')?.textContent).toBe(
      "Could not refresh. Connection lost.",
    );
    expect(document.querySelector(".astrid-toast__close")?.getAttribute("aria-label")).toContain(
      "Could not refresh.",
    );
  });

  it("retains a repeated failure returned immediately by retry", () => {
    const fail = () =>
      showToast({
        message: "Failed.",
        tone: "error",
        operation: "refresh",
        action: { label: "Try again", onSelect: fail },
      });
    act(fail);
    const previous = currentToasts()[0]?.id;
    act(() => document.querySelector<HTMLButtonElement>(".astrid-toast__action")!.click());
    expect(messages()).toEqual(["Failed."]);
    expect(currentToasts()[0]?.id).not.toBe(previous);
  });

  it("runs its action and leaves", async () => {
    const onSelect = vi.fn();
    act(() =>
      showToast({ message: "Failed.", tone: "error", action: { label: "Try again", onSelect } }),
    );
    await wait(60_000);
    act(() => document.querySelector<HTMLButtonElement>(".astrid-toast__action")!.click());
    expect(onSelect).toHaveBeenCalledOnce();
    await wait(200);
    expect(toasts()).toHaveLength(0);
  });
});

describe("toast wording", () => {
  it("joins a reason as a sentence of its own", () => {
    expect(sentence("the disk is full")).toBe("The disk is full.");
    expect(sentence("Really?”")).toBe("Really?”");
    expect(withReason("Could not save “Heat”.", "try again")).toBe(
      "Could not save “Heat”. Try again.",
    );
    expect(withReason("Could not save “Heat”.", " ")).toBe("Could not save “Heat”.");
  });

  it("never shows a reason written for developers", () => {
    const reason = (code: string, message: string) => reasonFrom({ code, message });
    expect(reason("internal_error", "The disk is full.")).toBe("The disk is full.");
    expect(reason("internal_error", "unexpected error")).toBeUndefined();
    expect(reason("invalid_payload", "title not loaded")).toBeUndefined();
    expect(reasonFrom(new Error("boom"))).toBeUndefined();
  });

  it.each([
    [{ created: 1, skipped: 0 }, false, "“Heat” has been added to your downloads.", "success"],
    [
      { created: 1, skipped: 0 },
      true,
      "1 episode of “Heat” has been added to your downloads.",
      "success",
    ],
    [
      { created: 5, skipped: 1 },
      true,
      "5 episodes of “Heat” have been added to your downloads. 1 episode could not be added.",
      "warning",
    ],
    [
      { created: 0, skipped: 2 },
      true,
      "No episodes of “Heat” were added to your downloads. 2 episodes could not be added.",
      "warning",
    ],
    [
      { created: 0, skipped: 0, queued: true },
      false,
      "“Heat” is waiting for the server. You can manage it in Downloads.",
      "neutral",
    ],
  ])("counts what a download added: %j", (result, isBatch, message, tone) => {
    expect(downloadRequestedToast("Heat", result, isBatch)).toEqual({ message, tone });
  });
});
