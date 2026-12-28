import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ToastHost } from "../src/components/common/Toast";
import { reasonFrom, sentence, withReason } from "../src/components/common/toastMessages";
import { currentToasts, MAX_TOASTS, showToast } from "../src/components/common/toasts";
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

  it("does not stack a repeated message", () => {
    showToast({ message: "Saved.", tone: "success" });
    const first = currentToasts()[0]?.id;
    showToast({ message: "Saved.", tone: "success" });
    expect(messages()).toEqual(["Saved."]);
    // A new identity restarts its time on screen and announces it again.
    expect(currentToasts()[0]?.id).not.toBe(first);
  });

  it("caps the stack and gives up confirmations before failures", () => {
    showToast({ message: "Failed.", tone: "error" });
    for (const name of ["A", "B", "C"]) showToast({ message: `${name}.`, tone: "success" });
    expect(messages()).toEqual(["Failed.", "B.", "C."]);
    for (const name of ["X", "Y"]) showToast({ message: `${name}.`, tone: "error" });
    expect(messages()).toEqual(["Failed.", "X.", "Y."]);
    showToast({ message: "New.", tone: "success" });
    expect(messages()).toEqual(["X.", "Y.", "New."]);
    expect(currentToasts()).toHaveLength(MAX_TOASTS);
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
    await wait(3000);
    await wait(200);
    expect(messages()).toEqual([]);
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

  it("runs its action and leaves", async () => {
    const onSelect = vi.fn();
    act(() =>
      showToast({ message: "Failed.", tone: "error", action: { label: "Try again", onSelect } }),
    );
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
