import { expect, it } from "vitest";
import { scrollTarget } from "../src/utils/smoothScrolling";

it("accumulates ticks and responds immediately to a reversal", () => {
  expect(scrollTarget(30, 90, 40, 200)).toBe(130);
  expect(scrollTarget(30, 90, -10, 200)).toBe(20);
  expect(scrollTarget(30, 10, 5, 200)).toBe(35);
});

it("limits travel to the scrollable range", () => {
  expect(scrollTarget(30, 90, 40, 100)).toBe(100);
  expect(scrollTarget(30, 10, -40, 100)).toBe(0);
});
