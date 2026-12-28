import { afterEach, expect, it } from "vitest";
import { act, type ReactElement } from "react";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest } from "../src/bridge/types";
import { InboxDialog, inboxLabel } from "../src/features/requests/InboxDialog";
import { RequestsDialog } from "../src/features/requests/RequestsDialog";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

async function show(element: ReactElement, results: Record<string, unknown>) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    receive({ id: request.id, ok: true, result: results[request.command] ?? null });
  });
  const root = createRoot(document.body.appendChild(document.createElement("div")));
  await act(async () =>
    root.render(<BridgeProvider bridge={new BridgeClient(bridge)}>{element}</BridgeProvider>),
  );
  return posts;
}
const press = (label: string) =>
  act(async () =>
    [...document.querySelectorAll<HTMLButtonElement>("button")]
      .find((button) => button.textContent === label)!
      .click(),
  );

it("finds a missing title, requests it and lists what was asked for", async () => {
  const posts = await show(<RequestsDialog onClose={() => {}} openTitle={() => {}} />, {
    "personal.requests": [{ id: "r1", title: "Ronin", year: 1998, state: "processing" }],
    "personal.requestsSearch": [
      {
        mediaType: "movie",
        tmdbID: 949,
        title: "Heat",
        year: 1995,
        overview: "",
        requestable: true,
        requested: false,
      },
    ],
  });
  expect(document.body.textContent).toContain("On its way");
  await act(async () => {
    const input = document.querySelector<HTMLInputElement>('input[type="search"]')!;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, "heat");
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await press("Search");
  await press("Request");
  expect(posts.find((post) => post.command === "personal.requestCreate")?.payload).toEqual({
    mediaType: "movie",
    tmdbID: 949,
    title: "Heat",
    year: 1995,
  });
});

it("marks only what the inbox showed as read", async () => {
  const posts = await show(<InboxDialog onClose={() => {}} openTitle={() => {}} />, {
    "personal.inbox": {
      cutoff: "cut",
      items: [
        {
          id: "n",
          type: "request.approved",
          createdAt: "2026-01-02T03:04:05.678Z",
          isRead: false,
          subject: "",
        },
      ],
    },
  });
  expect(document.body.textContent).toContain("Your request was approved");
  expect(posts.find((post) => post.command === "personal.inboxRead")?.payload).toEqual({
    cutoff: "cut",
  });
});

it.each([
  ["episode.available", "New episode"],
  ["request.approved", "Your request was approved"],
  ["request.declined", "Your request was declined"],
  ["request.fulfilled", "A requested title is available"],
  ["watchlist.available", "A title on your watchlist is available"],
  ["issue.reply", "New reply to your issue report"],
  ["issue.resolved", "Your issue report was resolved"],
  ["issue.dismissed", "Your issue report was dismissed"],
  ["something.new", "Notification from your server"],
])("names Silo's %s notification", (type, label) => {
  expect(inboxLabel(type)).toBe(label);
});
