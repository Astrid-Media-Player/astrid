import { act, useState } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { DialogPresence } from "../src/components/common/DialogPresence";
import { DIALOG_CLOSE_MS, useDialogTransition } from "../src/hooks/useDialogTransition";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let root: Root;
let container: HTMLElement;

beforeEach(() => {
  vi.useFakeTimers();
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
});

afterEach(() => {
  act(() => root.unmount());
  container.remove();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function Dialog({ name, onClosed }: { name: string; onClosed?: () => void }) {
  const { transition, requestClose } = useDialogTransition();
  const [first] = useState(name);
  return (
    <div id="dialog" {...transition}>
      <button type="button" onClick={() => requestClose(() => onClosed?.())}>
        {first}
      </button>
    </div>
  );
}

const show = (name?: string) =>
  act(() => root.render(<DialogPresence>{name ? <Dialog name={name} /> : null}</DialogPresence>));
const dialog = () => container.querySelector("#dialog");
const pass = (ms: number) => act(() => vi.advanceTimersByTime(ms));

it("opens on the frame after it mounts", () => {
  show("One");
  expect(dialog()!.hasAttribute("data-open")).toBe(false);
  pass(20);
  expect(dialog()!.hasAttribute("data-open")).toBe(true);
});

it.each([false, true])("unmounts after the fade with Reduce Motion %s", (reduced) => {
  vi.stubGlobal("matchMedia", () => ({ matches: reduced }));
  show("One");
  pass(20);
  show();
  expect(dialog()!.hasAttribute("data-closing")).toBe(true);
  expect(dialog()!.hasAttribute("data-open")).toBe(false);
  expect(dialog()!.hasAttribute("inert")).toBe(true);
  pass(reduced ? 119 : 149);
  expect(dialog()).not.toBeNull();
  pass(1);
  expect(dialog()).toBeNull();
});

it("starts afresh when it opens again before the last one has gone", () => {
  show("One");
  pass(20);
  show();
  pass(DIALOG_CLOSE_MS / 2);
  show("Two");
  expect(dialog()!.textContent).toBe("Two");
  expect(dialog()!.hasAttribute("data-closing")).toBe(false);
  pass(DIALOG_CLOSE_MS);
  expect(dialog()!.textContent).toBe("Two");
});

it.each([false, true])("closes once after the fade with Reduce Motion %s", (reduced) => {
  vi.stubGlobal("matchMedia", () => ({ matches: reduced }));
  const onClosed = vi.fn();
  act(() => root.render(<Dialog name="One" onClosed={onClosed} />));
  const button = container.querySelector("button")!;
  act(() => button.click());
  act(() => button.click());
  pass(reduced ? 119 : 149);
  expect(onClosed).not.toHaveBeenCalled();
  pass(1);
  expect(onClosed).toHaveBeenCalledTimes(1);
});
