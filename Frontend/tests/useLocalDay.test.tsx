import { afterEach, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { useLocalDay } from "../src/features/home/useLocalDay";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  document.body.innerHTML = "";
});

it("sleeps until local midnight instead of polling every minute", async () => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date(2026, 0, 9, 12));
  const setTimeoutSpy = vi.spyOn(window, "setTimeout");
  let renders = 0;
  function Probe() {
    renders += 1;
    const { day } = useLocalDay();
    return <span>{day}</span>;
  }
  const container = document.createElement("div");
  const root = createRoot(container);
  await act(async () => root.render(<Probe />));
  expect(container.textContent).toBe("2026-01-09");
  expect(renders).toBe(1);
  const delays = setTimeoutSpy.mock.calls
    .map((call) => call[1])
    .filter((delay): delay is number => typeof delay === "number");
  expect(delays).toEqual([12 * 60 * 60_000 + 50]);

  await act(async () => {
    vi.advanceTimersByTime(5 * 60_000);
  });
  expect(renders).toBe(1);
  await act(async () => root.unmount());
});

it("updates when the local day changes", async () => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date(2026, 0, 9, 23, 59, 59, 800));
  function Probe() {
    const { day } = useLocalDay();
    return <span>{day}</span>;
  }
  const container = document.createElement("div");
  const root = createRoot(container);
  await act(async () => root.render(<Probe />));
  expect(container.textContent).toBe("2026-01-09");
  await act(async () => {
    vi.advanceTimersByTime(1_000);
  });
  expect(container.textContent).toBe("2026-01-10");
  await act(async () => root.unmount());
});

it("rechecks the local day on focus after a system clock change", async () => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date(2026, 0, 9, 12));
  function Probe() {
    const { day } = useLocalDay();
    return <span>{day}</span>;
  }
  const container = document.createElement("div");
  const root = createRoot(container);
  await act(async () => root.render(<Probe />));
  expect(container.textContent).toBe("2026-01-09");
  await act(async () => {
    vi.setSystemTime(new Date(2026, 0, 10, 12));
    window.dispatchEvent(new Event("focus"));
  });
  expect(container.textContent).toBe("2026-01-10");
  await act(async () => root.unmount());
});
