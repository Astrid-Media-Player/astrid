import { expect, it } from "vitest";
import { filterEvents, localDay, monthCells, monthOffset, monthStart, untilTomorrow } from "../src/features/home/calendar";
import type { CalendarEvent } from "../src/bridge/types";

const event = (title: string, episodeTitle?: string): CalendarEvent =>
  ({ title, episode_title: episodeTitle } as CalendarEvent);

it("keeps local dates in Monday-first weeks including six-row months", () => {
  const leap = monthCells("2024-02");
  expect(leap.slice(0, 4)).toEqual([null, null, null, "2024-02-01"]);
  expect(leap.filter(Boolean).pop()).toBe("2024-02-29");
  expect(monthCells("2021-02")).toHaveLength(28);
  expect(monthCells("2026-03")).toHaveLength(42);
});

it("moves across years and schedules the next local midnight", () => {
  expect(localDay(monthStart("2026-01", -1))).toBe("2025-12-01");
  expect(localDay(monthStart("2026-12", 1))).toBe("2027-01-01");
  expect(untilTomorrow(new Date(2026, 11, 31, 23, 59, 59, 900))).toBe(100);
});

it("filters events by title or episode title, case-insensitively", () => {
  const items = [event("Stranger Things"), event("The Last of Us", "Long, Long Time"), event("X")];
  expect(filterEvents(items, "stranger")).toEqual([items[0]]);
  expect(filterEvents(items, "long")).toEqual([items[1]]);
  expect(filterEvents(items, "us")).toEqual([items[1]]);
  expect(filterEvents(items, "STRANGER THINGS")).toEqual([items[0]]);
  expect(filterEvents(items, " ")).toEqual(items);
  expect(filterEvents(items, "")).toEqual(items);
  expect(filterEvents(items, "nothing")).toEqual([]);
});

it("shifts a year-month across month and year boundaries", () => {
  expect(monthOffset("2026-03", 1)).toBe("2026-04");
  expect(monthOffset("2026-12", 1)).toBe("2027-01");
  expect(monthOffset("2026-01", -1)).toBe("2025-12");
  expect(monthOffset("2026-03", 0)).toBe("2026-03");
  expect(monthOffset("2024-02", 12)).toBe("2025-02");
});
