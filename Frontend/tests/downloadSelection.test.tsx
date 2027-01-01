import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type { DownloadRecord, DownloadsLibraryState } from "../src/bridge/types";
import { DownloadsScreen } from "../src/features/downloads";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const record = (id: string): DownloadRecord => ({
  downloadID: `dl-${id}`,
  contentID: `movie:${id}`,
  title: id,
  kind: "movie",
  quality: "original",
  effectiveQuality: "original",
  deliveryFormat: "original",
  serverStatus: "ready",
  phase: "ready",
  fileSize: 1000,
  bytesDownloaded: 1000,
  createdAt: "2026-01-01T00:00:00Z",
  updatedAt: "2026-01-01T00:00:00Z",
  isPlayable: true,
  pendingDelete: false,
  retrying: false,
});

let root: Root;
let entries: DownloadRecord[];
let deleted: string[];
const refused = new Set<string>();
const openTitle = vi.fn();
const library = (): DownloadsLibraryState => ({
  schema: "downloads.library.v1",
  entries,
  subscriptions: [],
  totalBytes: 0,
  profileBytes: 0,
  pendingProgressCount: 0,
  isSyncing: false,
});

beforeEach(async () => {
  entries = ["a", "b", "c"].map(record);
  deleted = [];
  refused.clear();
  const { receive, bridge } = createShim((request) => {
    queueMicrotask(() => {
      if (request.command === Commands.downloadsDelete) {
        const { downloadID } = request.payload as { downloadID: string };
        deleted.push(downloadID);
        if (refused.has(downloadID)) {
          receive({
            id: request.id,
            ok: false,
            error: { code: "internal_error", message: "The file is in use." },
          });
          return;
        }
        entries = entries.filter((entry) => entry.downloadID !== downloadID);
      }
      const result =
        request.command === Commands.downloadsCapability
          ? { schema: "downloads.capability.v2", availability: "available", qualities: [] }
          : request.command === Commands.downloadsArtwork
            ? null
            : library();
      receive({ id: request.id, ok: true, result });
    });
  });
  const container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
  await act(async () =>
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <DownloadsScreen openTitle={openTitle} />
      </BridgeProvider>,
    ),
  );
});

afterEach(async () => {
  await act(async () => root.unmount());
  document.body.innerHTML = "";
  window.localStorage.clear();
  vi.clearAllMocks();
});

const click = (element: Element, init: MouseEventInit = {}) =>
  act(async () => {
    element.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, ...init }));
  });
const open = (id: string) =>
  document.querySelector(`[data-card-id="movie:${id}"] .astrid-poster-card__open`)!;
const button = (label: string) =>
  [...document.querySelectorAll<HTMLButtonElement>("button")].find(
    (element) => element.textContent === label || element.getAttribute("aria-label") === label,
  )!;
const selected = () =>
  [...document.querySelectorAll<HTMLElement>("[data-selected][data-card-id]")].map(
    (element) => element.dataset.cardId,
  );
const layout = () =>
  document.querySelector(".astrid-download-library")?.getAttribute("data-layout");
const confirmRemoval = async () => {
  await click(button("Remove downloads"));
  const dialog = document.querySelector('[role="alertdialog"], [role="dialog"]')!;
  const buttons = dialog.querySelectorAll("button");
  const confirm = buttons[buttons.length - 1]!;
  await click(confirm);
  await act(async () => new Promise((resolve) => setTimeout(resolve, 400)));
};

it("shows bulk controls only while a download poster is selected", async () => {
  expect(button("Select")).toBeUndefined();
  expect(button("Select all")).toBeUndefined();
  const checkbox = document.querySelector('[data-card-id="movie:a"] .astrid-poster-card__select')!;
  await click(checkbox);
  expect(selected()).toEqual(["movie:a"]);
  expect(button("Select all")).toBeDefined();
  await click(open("a"));
  expect(selected()).toEqual([]);
  expect(button("Select all")).toBeUndefined();
  expect(button("Select")).toBeUndefined();
});

it("keeps the same titles selected when the layout changes", async () => {
  expect(layout()).toBe("list");
  await click(open("a"), { metaKey: true });
  await click(open("c"), { metaKey: true });
  const toolbar = document.querySelector(".astrid-selection-bar")!;
  await click(toolbar.querySelector('[aria-label="Grid view"]')!);
  expect(layout()).toBe("grid");
  expect(selected()).toEqual(["movie:a", "movie:c"]);
  await click(open("b"));
  expect(selected()).toEqual(["movie:a", "movie:b", "movie:c"]);
  expect(openTitle).not.toHaveBeenCalled();
});

it("removes every selected download after asking", async () => {
  await click(open("a"), { metaKey: true });
  await click(open("b"), { metaKey: true });
  await confirmRemoval();
  expect(deleted).toEqual(["dl-a", "dl-b"]);
  expect(document.querySelector(".astrid-selection-bar")).toBeNull();
  expect(document.querySelectorAll("[data-card-id]")).toHaveLength(1);
});

it("carries on past a download it can't remove and leaves that one selected", async () => {
  refused.add("dl-a");
  await click(open("a"), { metaKey: true });
  await click(open("b"), { metaKey: true });
  await confirmRemoval();
  expect(deleted).toEqual(["dl-a", "dl-b"]);
  expect(selected()).toEqual(["movie:a"]);
  expect(document.body.textContent).toContain("1 download wasn't removed. The file is in use.");
});
