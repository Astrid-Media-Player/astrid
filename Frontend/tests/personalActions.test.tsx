import { afterEach, describe, expect, it } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { BridgeRequest, CatalogCardPayload } from "../src/bridge/types";
import { personalMenuItems } from "../src/features/detail/personalMenuItems";
import { BrowseScreen, type BrowsePageKind } from "../src/features/home/BrowseScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

const episode: CatalogCardPayload = {
  id: "e1",
  kind: "episode",
  title: "Pilot",
  overview: "",
  genres: [],
  headline: "Severance",
  isDirectlyPlayable: true,
  isSeries: false,
  isPlayable: true,
  isWatched: false,
  isInWatchlist: false,
};

async function openMenu(kind: BrowsePageKind, card: CatalogCardPayload) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const results: Record<string, unknown> = {
      "browse.grid": { kind, loading: "loaded", items: [card], hasMore: false },
      "personal.support": { ratings: true, notInterested: true },
    };
    receive({ id: request.id, ok: true, result: results[request.command] ?? {} });
  });
  const root = createRoot(document.body.appendChild(document.createElement("div")));
  await act(async () =>
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <BrowseScreen kind={kind} openTitle={() => {}} playCard={() => {}} />
      </BridgeProvider>,
    ),
  );
  await act(async () => {
    document
      .querySelector(".astrid-poster-card__title")!
      .dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, clientX: 5, clientY: 5 }));
  });
  const choose = (label: string) =>
    act(async () => {
      [...document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu__item")]
        .find((item) => item.textContent === label)!
        .click();
    });
  return { posts, choose };
}

describe("personal card actions", () => {
  it("removes a whole show from History only after confirmation", async () => {
    const { posts, choose } = await openMenu("history", episode);
    await choose("Remove Whole Series from History");
    const sent = () => posts.find((post) => post.command === "personal.removeHistory");
    expect(sent()).toBeUndefined();
    await act(async () => {
      [...document.querySelectorAll<HTMLButtonElement>(".astrid-confirm button")]
        .find((button) => button.textContent === "Remove")!
        .click();
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(sent()?.payload).toEqual({ itemID: "e1", wholeShow: true });
  });

  it("marks a recommendation Not Interested", async () => {
    const { posts, choose } = await openMenu("forYou", { ...episode, id: "m1", kind: "movie" });
    await choose("Not Interested");
    expect(posts.find((post) => post.command === "personal.notInterested")?.payload).toEqual({
      itemID: "m1",
    });
  });
});

describe("a title's personal menu", () => {
  const flags = { played: false, isFavorite: false, inWatchlist: false };
  const all = { ratings: true, notInterested: true };

  it("offers half stars, and removal once rated", () => {
    const [rate] = personalMenuItems({ kind: "movie", viewerState: { ...flags, rating: 7 } }, all);
    expect(rate?.label).toBe("Your Rating: 3.5 out of 5");
    expect(rate?.submenu?.items.map((item) => item.id)).toContain("rate:0");
    expect(rate?.submenu?.items).toHaveLength(11);
  });

  it("offers only what the server and the kind of title allow", () => {
    expect(personalMenuItems({ kind: "movie", viewerState: flags }, undefined)).toEqual([]);
    const episodeItems = personalMenuItems({ kind: "episode", viewerState: flags }, all);
    expect(episodeItems.map((item) => item.id)).toEqual(["rate"]);
  });
});
