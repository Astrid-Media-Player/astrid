import { expect, it, vi } from "vitest";
import { createItemStore } from "../src/components/media/itemStore";

it("notifies only mounted copies of changed items and clears snapshots before reset callbacks", () => {
  const store = createItemStore<number>();
  const first = vi.fn();
  const second = vi.fn(() => store.get("a"));
  const other = vi.fn();
  const remove = store.subscribe("a", first);
  store.subscribe("a", second);
  store.subscribe("b", other);
  store.set("a", 1);
  store.set("a", 1);
  expect(first).toHaveBeenCalledTimes(1);
  expect(other).not.toHaveBeenCalled();
  remove();
  store.clear();
  expect(first).toHaveBeenCalledTimes(1);
  expect(second.mock.results.map(({ value }) => value)).toEqual([1, undefined]);
  expect(other).not.toHaveBeenCalled();
});
