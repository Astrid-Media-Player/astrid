import { afterEach, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands, type BridgeRequest, type CalendarEvent } from "../src/bridge/types";
import { UpcomingEpisodes, nextAiring } from "../src/features/detail/UpcomingEpisodes";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  vi.useRealTimers();
  document.body.innerHTML = "";
});

const premiere: CalendarEvent = {
  type: "episode",
  title: "Severance",
  content_id: "episode:severance-s02e01",
  series_id: "series:severance",
  season_number: 2,
  episode_number: 1,
  watched: false,
  badges: ["season_premiere"],
  air_at: "2026-01-10T02:00:00.000Z",
};

it("uses the earliest local calendar day including today and groups a double release", () => {
  const second = { ...premiere, content_id: "episode:severance-s02e02", episode_number: 2 };
  const today = { date: "2026-01-09", items: [premiere, second] };
  const events = [
    { date: "2026-01-16", items: [premiere] },
    today,
    { date: "2026-01-02", items: [premiere] },
  ];
  expect(nextAiring({ events }, "series:severance", today.date)).toEqual(today);
  expect(nextAiring({ events }, "series:severance", "2026-01-10")).toEqual(events[0]);
});

it("ignores invalid days, unrelated titles, movies, watched and past episodes", () => {
  const events = [
    { date: "2026-02-30", items: [premiere] },
    { date: "2026-01-08", items: [premiere] },
    {
      date: "2026-01-09",
      items: [
        { ...premiere, series_id: "series:other" },
        { ...premiere, type: "movie" },
        { ...premiere, watched: true },
      ],
    },
  ];
  expect(nextAiring({ events }, "series:severance", "2026-01-09")).toBeUndefined();
});

it("shows the next episode from the following month when the current month is empty", async () => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date(2026, 0, 9, 12));
  const requests: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    if (request.command !== Commands.calendarMonth) return;
    requests.push(request);
    const month = (request.payload as { month: string }).month;
    const result =
      month === "2026-01"
        ? { events: [] }
        : { events: [{ date: "2026-02-03", items: [premiere] }] };
    queueMicrotask(() => receive({ id: request.id, ok: true, result }));
  });
  const container = document.createElement("div");
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <UpcomingEpisodes seriesID="series:severance" />
      </BridgeProvider>,
    );
    await new Promise((resolve) => setTimeout(resolve, 0));
  });
  expect(requests.map((request) => (request.payload as { month: string }).month)).toEqual([
    "2026-01",
    "2026-02",
  ]);
  expect(container.textContent).toContain("New episode");
  expect(container.textContent).toContain("S2 E1");
  await act(async () => root.unmount());
});
