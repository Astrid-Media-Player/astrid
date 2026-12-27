import { afterEach, expect, it } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest, HomeLayoutRow } from "../src/bridge/types";
import { HomeLayoutDialog } from "../src/features/home/HomeLayoutDialog";
import { homeLayoutEdit, newRowID } from "../src/features/home/homeLayoutEdit";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

const row = (id: string, change: Partial<HomeLayoutRow> = {}): HomeLayoutRow => ({
  id,
  title: id,
  defaultTitle: id,
  own: false,
  hidden: false,
  hero: false,
  canBeHero: true,
  ...change,
});
const saved = [row("a", { hero: true }), row("b"), row("mine", { own: true, defaultTitle: "" })];

it("sends nothing for an unchanged page", () => {
  expect(homeLayoutEdit(saved, saved)).toBeUndefined();
});

it("sends only what changed", () => {
  const draft = [saved[0]!, { ...saved[1]!, hidden: true }, saved[2]!];
  expect(homeLayoutEdit(saved, draft)).toEqual({
    changes: { b: { hidden: true } },
    added: [],
    deleted: [],
  });
});

it("fixes the order only when a row was moved", () => {
  const added = { ...row("new", { own: true }), presetID: "random/random" };
  expect(homeLayoutEdit(saved, [...saved, added])?.order).toBeUndefined();
  expect(homeLayoutEdit(saved, [added, ...saved])?.order).toEqual(["new", "a", "b", "mine"]);
  expect(homeLayoutEdit(saved, saved.slice(0, 2))).toEqual({
    changes: {},
    added: [],
    deleted: ["mine"],
  });
});

it("goes back to the original name with an empty title", () => {
  const renamed = [row("a", { title: "Mine", defaultTitle: "Films" })];
  expect(homeLayoutEdit(renamed, [{ ...renamed[0]!, title: "Films" }])?.changes).toEqual({
    a: { title: "" },
  });
});

it("makes ids Silo and Swift accept", () => {
  expect(newRowID()).toMatch(/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/);
});

async function show(fails = false) {
  const posts: BridgeRequest[] = [];
  let closed = 0;
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    if (fails && request.command === "personal.homeLayoutSave")
      receive({ id: request.id, ok: false, error: { code: "internal_error", message: "Refused" } });
    else receive({ id: request.id, ok: true, result: { rows: saved, presets: [] } });
  });
  const root = createRoot(document.body.appendChild(document.createElement("div")));
  await act(async () =>
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <HomeLayoutDialog onClose={() => closed++} />
      </BridgeProvider>,
    ),
  );
  return { posts, closed: () => closed };
}
const button = (label: string) =>
  [...document.querySelectorAll<HTMLButtonElement>("button")].find(
    (element) => element.textContent === label || element.getAttribute("aria-label") === label,
  )!;
const press = (label: string) => act(async () => button(label).click());

it("hides, moves and features rows, then saves them in one go", async () => {
  const { posts, closed } = await show();
  expect(button("Save").disabled).toBe(true);
  expect(button("Delete a")).toBeUndefined();
  await press("Hide b from Home");
  await press("Show mine as the banner");
  await act(async () => {
    button("Reorder mine with the up and down arrow keys").dispatchEvent(
      new KeyboardEvent("keydown", { key: "ArrowUp", bubbles: true }),
    );
  });
  await press("Save");
  expect(posts[posts.length - 1]?.command).toBe("personal.homeLayoutSave");
  expect(posts[posts.length - 1]?.payload).toEqual({
    edit: {
      order: ["a", "mine", "b"],
      changes: { a: { hero: false }, b: { hidden: true }, mine: { hero: true } },
      added: [],
      deleted: [],
    },
  });
  expect(closed()).toBe(1);
});

it("keeps the draft and says why when Silo refuses", async () => {
  const { closed } = await show(true);
  await press("Hide b from Home");
  await press("Save");
  expect(document.body.textContent).toContain("Refused");
  expect(button("Show b on Home")).toBeDefined();
  expect(closed()).toBe(0);
});
