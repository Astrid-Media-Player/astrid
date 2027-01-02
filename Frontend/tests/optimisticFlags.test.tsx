import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it } from "vitest";
import { useOptimisticFlags } from "../src/hooks/useOptimisticFlags";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

it("shows a press at once, sends the last one and falls back when a write fails", async () => {
  let hook!: ReturnType<typeof useOptimisticFlags>;
  function Probe() {
    hook = useOptimisticFlags();
    return null;
  }
  const root = createRoot(document.createElement("div"));
  act(() => root.render(<Probe />));
  const sent: boolean[] = [];
  const answers: ((value: boolean | undefined) => void)[] = [];
  const write = (value: boolean) => {
    sent.push(value);
    return new Promise<boolean | undefined>((resolve) => answers.push(resolve));
  };
  const press = (value: boolean) => act(async () => void hook.setFlag("a", value, write));
  const answer = (value: boolean | undefined) =>
    act(async () => answers[answers.length - 1]!(value));

  await press(true);
  expect(hook.flags.a).toBe(true);
  await press(false);
  expect(hook.flags.a).toBe(false);
  expect(sent).toEqual([true]);
  await answer(true);
  expect(sent).toEqual([true, false]);
  expect(hook.flags.a).toBe(false);
  await answer(false);
  expect(hook.flags).toEqual({});

  await press(true);
  await answer(undefined);
  expect(hook.flags).toEqual({});
  expect(sent).toEqual([true, false, true]);
  act(() => root.unmount());
});
