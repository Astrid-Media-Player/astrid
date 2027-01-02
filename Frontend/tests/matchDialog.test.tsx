import { currentToasts } from "../src/components/common/toasts";
import { act, useRef } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient, isBridgeError } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  BridgeError,
  BridgeRequest,
  MetadataEditState,
  MatchCandidatePayload,
} from "../src/bridge/types";
import { MatchItemDialog } from "../src/features/metadata/MatchItemDialog";
import { useCommandState } from "../src/hooks/useCommandState";
import { useTitleChangeRefresh } from "../src/hooks/useTitleChangeRefresh";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

/** The first candidate, applied. */
const MATCHED = "“Local Heat” has been matched to “Heat (1995)”.";

function candidate(index: number): MatchCandidatePayload {
  return {
    id: `tmdb=${index}`,
    title: index === 0 ? "Heat" : `Heat Candidate ${index}`,
    year: 1995,
    contentType: "movie",
    providerIDs: { tmdb: String(949 + index) },
    sources: ["tmdb"],
    matchScore: index === 0 ? 110 : 98 - index,
    matchReasons: [],
    agreementHints: [],
  };
}

function editState(
  overrides: Partial<MetadataEditState> = {},
  folderPaths?: string[],
): MetadataEditState {
  return {
    schema: "metadata.edit.v1",
    itemID: "local-1",
    loading: "loaded",
    canCurate: true,
    offersReset: true,
    offersMatchHints: true,
    item: {
      id: "local-1",
      kind: "movie",
      title: "Local Heat",
      year: 1995,
      lockedFields: [],
      seriesTitle: "",
      ...(folderPaths ? { folderPaths } : {}),
      fields: [
        "title",
        "sortTitle",
        "originalTitle",
        "overview",
        "tagline",
        "year",
        "releaseDate",
        "runtime",
        "contentRating",
        "genres",
        "studios",
        "networks",
        "countries",
        "ratingImdb",
        "ratingTmdb",
        "ratingRTCritic",
        "ratingRTAudience",
        "imdbID",
        "tmdbID",
        "tvdbID",
      ],
      fieldLocks: { title: 0, sortTitle: 0, originalTitle: 0, overview: 1, tagline: 1, runtime: 7 },
    },
    hasChanges: false,
    isSaving: false,
    matchPhase: "idle",
    matchQuery: "Heat",
    matchYear: "1995",
    matchImdbID: "",
    matchTmdbID: "",
    matchTvdbID: "",
    matchProviderIDs: {},
    images: {
      loading: "idle",
      slots: ["poster", "backdrop", "logo"],
      slot: "poster",
      choices: [],
      providers: [],
      textlessOnly: false,
      current: {},
      providerErrors: {},
      isApplying: false,
    },
    ...overrides,
  };
}

interface HarnessOptions {
  load?: MetadataEditState;
  search?: MetadataEditState;
  apply?: MetadataEditState;
  /** Rejects the apply call with a bridge error. */
  applyFailure?: BridgeError;
}

function mountDialog(options: HarnessOptions = {}) {
  const posts: BridgeRequest[] = [];
  const matched: (string | undefined)[] = [];
  let closed = 0;
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    if (request.command === "metadata.load") {
      receive({
        id: request.id,
        ok: true,
        result:
          options.load ??
          editState({ matchResults: { candidates: [candidate(0)], truncated: false } }),
      });
    } else if (request.command === "metadata.matchSearch") {
      receive({
        id: request.id,
        ok: true,
        result:
          options.search ??
          editState({
            matchResults: {
              candidates: Array.from({ length: 40 }, (_, index) => candidate(index)),
              truncated: true,
            },
          }),
      });
    } else if (request.command === "metadata.matchApply") {
      if (options.applyFailure) {
        receive({ id: request.id, ok: false, error: options.applyFailure });
      } else {
        receive({
          id: request.id,
          ok: true,
          result:
            options.apply ??
            editState({ appliedContentID: "movie:tmdb-949", notice: "Match applied." }),
        });
      }
    }
  });
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const render = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <MatchItemDialog
            itemID="local-1"
            onClose={() => {
              closed += 1;
            }}
            onApplied={(newItemID) => matched.push(newItemID)}
          />
        </BridgeProvider>,
      );
    });
  };
  return {
    posts,
    matched,
    closedCount: () => closed,
    render,
    cleanup: () => {
      act(() => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

const flush = () => act(async () => new Promise((resolve) => window.setTimeout(resolve, 0)));

async function press(label: string) {
  const button = Array.from(document.querySelectorAll("button")).find(
    (node) => node.textContent?.trim() === label,
  );
  expect(button, `button ${label}`).toBeTruthy();
  await act(async () => {
    (button as HTMLButtonElement).click();
  });
  await flush();
}

afterEach(() => {
  delete (window as { astridBridge?: unknown }).astridBridge;
  document.body.innerHTML = "";
});

describe("MatchItemDialog", () => {
  it("keeps candidates selectable when poster references are missing, empty or invalid", async () => {
    const candidates = [undefined, "", "  ", "file:///poster.png", "https://"].map(
      (imageURL, index) => ({ ...candidate(index), imageURL }),
    );
    const harness = mountDialog({
      load: editState({ matchResults: { candidates, truncated: false } }),
    });
    await harness.render();
    await flush();

    const rows = document.querySelectorAll<HTMLButtonElement>(".astrid-match__candidate");
    expect(rows).toHaveLength(candidates.length);
    for (const row of rows) {
      expect(row.querySelector("img")).toBeNull();
      expect(row.querySelector(".astrid-poster-card__fallback")?.textContent).toBe("H");
    }

    act(() => rows[4]!.click());
    await press("Apply");
    expect(
      harness.posts.find((request) => request.command === "metadata.matchApply")?.payload,
    ).toMatchObject({ providerIDs: candidates[4]!.providerIDs });
    harness.cleanup();
  });

  it("shows the placeholder through failure and never retries the same candidate source on update", async () => {
    const choice = { ...candidate(0), imageURL: "https://artwork.test/unavailable.webp" };
    const results = { candidates: [choice], truncated: false };
    const harness = mountDialog({
      load: editState({ matchResults: results }),
      search: editState({ matchResults: { ...results, candidates: [{ ...choice }] } }),
    });
    await harness.render();
    await flush();

    const poster = document.querySelector(".astrid-match__poster")!;
    expect(poster.hasAttribute("data-loaded")).toBe(false);
    const image = document.querySelector<HTMLImageElement>(".astrid-match__candidate img")!;
    act(() => image.dispatchEvent(new Event("error")));
    expect(document.querySelector(".astrid-match__candidate img")).toBeNull();
    expect(poster.querySelector(".astrid-poster-card__fallback")).not.toBeNull();

    await press("Search");
    expect(document.querySelector(".astrid-match__poster")).toBe(poster);
    expect(poster.querySelector("img")).toBeNull();
    expect(poster.hasAttribute("data-loaded")).toBe(false);
    harness.cleanup();
  });

  it("loads a new poster after failure and ignores events from the old image", async () => {
    (window as { astridBridge?: unknown }).astridBridge = {};
    const choice = candidate(0);
    const oldURL = "https://artwork.test/old.webp";
    const newURL = "https://artwork.test/new.webp?sig=a%2Bb";
    const harness = mountDialog({
      load: editState({
        matchResults: { candidates: [{ ...choice, imageURL: oldURL }], truncated: false },
      }),
      search: editState({
        matchResults: { candidates: [{ ...choice, imageURL: newURL }], truncated: false },
      }),
    });
    await harness.render();
    await flush();

    const oldImage = document.querySelector<HTMLImageElement>(".astrid-match__poster img")!;
    act(() => oldImage.dispatchEvent(new Event("error")));
    await press("Search");

    const poster = document.querySelector(".astrid-match__poster")!;
    const newImage = poster.querySelector("img")!;
    const source = new URL(newImage.src);
    expect(source.protocol).toBe("astrid-artwork:");
    expect(source.searchParams.get("url")).toBe(newURL);
    expect(oldImage.isConnected).toBe(false);

    act(() => {
      oldImage.dispatchEvent(new Event("load"));
      oldImage.dispatchEvent(new Event("error"));
    });
    expect(poster.hasAttribute("data-loaded")).toBe(false);
    expect(poster.querySelector("img")).toBe(newImage);

    act(() => newImage.dispatchEvent(new Event("load")));
    expect(poster.hasAttribute("data-loaded")).toBe(true);
    expect(poster.querySelector("img")).toBe(newImage);
    harness.cleanup();
  });

  it("pins the form and footer outside the scrolling results region", async () => {
    const harness = mountDialog();
    await harness.render();
    await flush();
    // Search to fill the body with many candidates.
    await press("Search");

    const body = document.querySelector(".astrid-match__body");
    const results = document.querySelector(".astrid-match__results");
    const footer = document.querySelector(".astrid-match__footer");
    expect(body).not.toBeNull();
    expect(results).not.toBeNull();
    expect(footer).not.toBeNull();
    // The footer is a sibling of the scrolling body, not inside it, so a long
    // results list can never push Apply off the sheet.
    expect(body?.contains(footer!)).toBe(false);
    expect(results?.contains(footer!)).toBe(false);
    expect(document.querySelectorAll(".astrid-match__candidate").length).toBe(40);
    expect(results?.textContent).toContain("Match score 110");
    expect(results?.textContent).toContain("Match score 97");
    expect(results?.textContent).not.toContain("%");
    // The search form is pinned above the results inside the body.
    const form = document.querySelector(".astrid-match__body > .astrid-match__form");
    expect(form).not.toBeNull();
    expect(results?.contains(form!)).toBe(false);
    // Selecting a candidate enables the Apply button in the pinned footer.
    const first = document.querySelector<HTMLButtonElement>(".astrid-match__candidate");
    await act(async () => {
      first?.click();
    });
    const apply = Array.from(document.querySelectorAll(".astrid-match__footer button")).find(
      (node) => node.textContent?.trim() === "Apply",
    ) as HTMLButtonElement | undefined;
    expect(apply?.disabled).toBe(false);
    harness.cleanup();
  });

  it("shows the item's library folder path in full, wrapping rather than truncating", async () => {
    const path = "/Volumes/Media/Movies/Heat (1995) [1080p BluRay x264]";
    const harness = mountDialog({ load: editState({}, [path]) });
    await harness.render();
    await flush();

    const folders = document.querySelector(".astrid-match__folders");
    expect(folders).not.toBeNull();
    expect(folders?.textContent).toContain("Folder");
    // The whole path is rendered as text: no `title`-only tooltip, no
    // truncation attribute or ellipsis in the markup (the CSS wraps it).
    const pathNode = document.querySelector(".astrid-match__folder-path");
    expect(pathNode?.textContent).toBe(path);
    expect(pathNode?.hasAttribute("title")).toBe(false);
    expect(document.querySelector(".astrid-match__folder[data-truncated]")).toBeNull();
    harness.cleanup();
  });

  it("lists every folder when the item lives in more than one", async () => {
    const paths = ["/Volumes/Media/Movies/Heat (1995)", "/Volumes/Archive/Films/Heat"];
    const harness = mountDialog({ load: editState({}, paths) });
    await harness.render();
    await flush();

    expect(document.querySelector(".astrid-match__folders-label")?.textContent).toBe("Folders");
    const nodes = Array.from(document.querySelectorAll(".astrid-match__folder-path")).map(
      (node) => node.textContent,
    );
    expect(nodes).toEqual(paths);
    harness.cleanup();
  });

  it("says the folder is not visible rather than leaving a blank", async () => {
    const harness = mountDialog({ load: editState({}, []) });
    await harness.render();
    await flush();

    const folders = document.querySelector(".astrid-match__folders");
    expect(folders?.hasAttribute("data-empty")).toBe(true);
    expect(folders?.textContent).toContain("The folder can't be shown right now.");
    harness.cleanup();
  });

  it("reports a successful apply as a toast outcome and follows a moved identity", async () => {
    const harness = mountDialog();
    await harness.render();
    await flush();
    await press("Search");

    const first = document.querySelector<HTMLButtonElement>(".astrid-match__candidate");
    await act(async () => {
      first?.click();
    });
    await press("Apply");

    const applyPost = harness.posts.find((request) => request.command === "metadata.matchApply");
    expect(applyPost?.payload).toEqual({ itemID: "local-1", providerIDs: { tmdb: "949" } });
    expect(currentToasts()).toMatchObject([{ message: MATCHED, tone: "success" }]);
    expect(harness.matched).toEqual(["movie:tmdb-949"]);
    expect(harness.closedCount()).toBe(1);
    harness.cleanup();
  });

  it("a match that keeps the item's ID does not claim a new identity", async () => {
    const harness = mountDialog({
      apply: editState({ appliedContentID: "local-1", notice: "Match applied." }),
    });
    await harness.render();
    await flush();
    await press("Search");
    await act(async () => {
      document.querySelector<HTMLButtonElement>(".astrid-match__candidate")?.click();
    });
    await press("Apply");

    expect(currentToasts()).toMatchObject([{ message: MATCHED, tone: "success" }]);
    expect(harness.matched).toEqual([undefined]);
    harness.cleanup();
  });

  it("reports a refused apply once, in the dialog, and keeps it open", async () => {
    const harness = mountDialog({
      applyFailure: { code: "unknown_command", message: "The provider is unavailable." },
    });
    await harness.render();
    await flush();
    await press("Search");
    await act(async () => {
      document.querySelector<HTMLButtonElement>(".astrid-match__candidate")?.click();
    });
    await press("Apply");

    expect(currentToasts()).toEqual([]);
    expect(harness.matched).toEqual([]);
    expect(harness.closedCount()).toBe(0);
    expect(document.querySelector(".astrid-notice")?.textContent).toContain(
      "The provider is unavailable.",
    );
    harness.cleanup();
  });

  it("reports a server-side apply error (errorMessage) once, in the dialog", async () => {
    const harness = mountDialog({
      apply: editState({ errorMessage: "That provider ID is already in use." }),
    });
    await harness.render();
    await flush();
    await press("Search");
    await act(async () => {
      document.querySelector<HTMLButtonElement>(".astrid-match__candidate")?.click();
    });
    await press("Apply");

    expect(currentToasts()).toEqual([]);
    expect(document.querySelector(".astrid-notice")?.textContent).toContain(
      "That provider ID is already in use.",
    );
    expect(harness.closedCount()).toBe(0);
    harness.cleanup();
  });
});

describe("useCommandState.refresh", () => {
  it("re-reads quietly without replacing the current data until the answer lands", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const client = new BridgeClient(bridge);
    let api: ReturnType<typeof useCommandState<{ title: string }>> | null = null;
    function Probe() {
      api = useCommandState<{ title: string }>("title.detail", { itemID: "x" });
      return <div>{api.data?.title ?? "none"}</div>;
    }
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <Probe />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      receive({ id: posts[0]!.id, ok: true, result: { title: "Local Heat" } });
    });
    expect(container.textContent).toBe("Local Heat");

    let pending: Promise<{ title: string } | undefined> = Promise.resolve(undefined);
    await act(async () => {
      pending = api!.refresh();
    });
    // While the quiet re-read is in flight the screen keeps its data.
    expect(container.textContent).toBe("Local Heat");
    expect(api!.loading).toBe(false);
    await act(async () => {
      receive({ id: posts[1]!.id, ok: true, result: { title: "Heat" } });
      await pending;
    });
    expect(container.textContent).toBe("Heat");
    act(() => root.unmount());
  });
});

describe("useTitleChangeRefresh", () => {
  it("refreshes when the bridge announces a title changed or the window does", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const client = new BridgeClient(bridge);
    let refreshCalls = 0;
    function Probe() {
      const refreshRef = useRef(() => {
        refreshCalls += 1;
      });
      useTitleChangeRefresh(refreshRef.current);
      return null;
    }
    const container = document.createElement("div");
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <Probe />
        </BridgeProvider>,
      );
    });

    await act(async () => {
      receive({
        event: "catalog.titleChanged",
        payload: { schema: "catalog.titleChanged.v1", itemID: "x", contentID: "y" },
      });
    });
    expect(refreshCalls).toBe(1);

    await act(async () => {
      window.dispatchEvent(new CustomEvent("astrid:title-changed", { detail: { itemID: "x" } }));
    });
    expect(refreshCalls).toBe(2);
    act(() => root.unmount());
  });
});

// Keep the bridge error guard exercised in the failure test: the shim rejects
// with the raw error object the native host sends.
describe("bridge error shape", () => {
  it("recognises the native error object", () => {
    expect(isBridgeError({ code: "unknown_command", message: "nope" })).toBe(true);
    expect(isBridgeError(new Error("nope"))).toBe(false);
  });
});
