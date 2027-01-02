import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  ItemMetadataRefreshStatePayload,
  MetadataEditState,
  MetadataImagesPayload,
  MetadataItemPayload,
} from "../src/bridge/types";
import { MetadataEditDialog } from "../src/features/metadata/MetadataEditDialog";
import {
  recordItemRefreshState,
  resetItemRefreshStates,
} from "../src/features/metadata/useItemMetadataRefresh";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function item(overrides: Partial<MetadataItemPayload> = {}): MetadataItemPayload {
  return {
    id: "movie:heat",
    kind: "movie",
    title: "Heat",
    year: 1995,
    lockedFields: [],
    seriesTitle: "",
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
    ...overrides,
  };
}

function images(overrides: Partial<MetadataImagesPayload> = {}): MetadataImagesPayload {
  return {
    loading: "loaded",
    slots: ["poster", "backdrop", "logo"],
    slot: "poster",
    choices: [
      {
        providerID: "tmdb",
        url: "http://img/a.jpg",
        originalURL: "http://img/a-original.jpg",
        type: "poster",
        language: "en",
        width: 500,
        height: 750,
        rating: 1,
      },
    ],
    providers: [],
    textlessOnly: false,
    current: {},
    providerErrors: {},
    isApplying: false,
    ...overrides,
  };
}

function editState(overrides: Partial<MetadataEditState> = {}): MetadataEditState {
  return {
    schema: "metadata.edit.v1",
    itemID: "movie:heat",
    loading: "loaded",
    canCurate: true,
    offersReset: true,
    offersMatchHints: true,
    item: item(),
    draft: {
      title: "Heat",
      sortTitle: "Heat",
      originalTitle: "",
      overview: "",
      tagline: "",
      year: "1995",
      releaseDate: "",
      firstAirDate: "",
      lastAirDate: "",
      airDate: "",
      airTime: "",
      airTimezone: "",
      runtime: "",
      contentRating: "R",
      genres: "Crime",
      studios: "",
      networks: "",
      countries: "",
      ratingImdb: "",
      ratingTmdb: "",
      ratingRTCritic: "",
      ratingRTAudience: "",
      imdbID: "",
      tmdbID: "",
      tvdbID: "",
      seasonNumber: "",
      episodeNumber: "",
    },
    hasChanges: false,
    isSaving: false,
    matchPhase: "idle",
    matchQuery: "",
    matchYear: "",
    matchImdbID: "",
    matchTmdbID: "",
    matchTvdbID: "",
    matchProviderIDs: {},
    images: images(),
    ...overrides,
  };
}

const flush = () => act(async () => new Promise((resolve) => window.setTimeout(resolve, 0)));

function mountDialog(
  script: (options: {
    request: { id: string; command: string; payload?: unknown };
    respond: (result: unknown) => void;
    fail: (message: string) => void;
  }) => boolean | void,
) {
  const requests: { id: string; command: string; payload?: unknown }[] = [];
  const { receive, bridge } = createShim((request) => {
    requests.push(request as { id: string; command: string; payload?: unknown });
    const respond = (result: unknown) => receive({ id: request.id, ok: true, result });
    const fail = (message: string) =>
      receive({ id: request.id, ok: false, error: { code: "internal_error", message } });
    if (
      script({
        request: request as { id: string; command: string; payload?: unknown },
        respond,
        fail,
      })
    )
      return;
    if (request.command === "metadata.load") respond(editState());
    else respond(editState());
  });
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const onChanged = vi.fn();
  const onClose = vi.fn();
  const onRefresh = vi.fn();
  const onMoved = vi.fn();
  const render = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <MetadataEditDialog
            itemID="movie:heat"
            onClose={onClose}
            onChanged={onChanged}
            onRefresh={onRefresh}
            onMoved={onMoved}
          />
        </BridgeProvider>,
      );
    });
    await flush();
  };
  return {
    requests,
    receive,
    onRefresh,
    onMoved,
    onChanged,
    onClose,
    render,
    cleanup: () => {
      act(() => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

function button(label: string): HTMLButtonElement | undefined {
  return Array.from(document.querySelectorAll("button")).find(
    (node) => node.textContent?.trim() === label,
  ) as HTMLButtonElement | undefined;
}

async function type(field: string, value: string) {
  const input = document.querySelector<HTMLInputElement>(`#astrid-metadata-field-${field}`)!;
  await act(async () => {
    const proto = input.tagName === "TEXTAREA" ? HTMLTextAreaElement : HTMLInputElement;
    Object.getOwnPropertyDescriptor(proto.prototype, "value")!.set!.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
}

const valueOf = (field: string) =>
  document.querySelector<HTMLInputElement>(`#astrid-metadata-field-${field}`)?.value;

const lockOf = (label: string) =>
  document.querySelector<HTMLButtonElement>(`button[aria-label="Lock ${label}"]`);

async function click(target: Element | null | undefined) {
  expect(target).toBeTruthy();
  await act(async () => (target as HTMLElement).click());
  await flush();
}

const openTab = (id: string) => click(document.querySelector(`[data-metadata-tab="${id}"]`));

const refreshing = (state: Partial<ItemMetadataRefreshStatePayload>) =>
  act(async () =>
    recordItemRefreshState("movie:heat", { phase: "running", isBusy: true, ...state }),
  );

afterEach(() => {
  resetItemRefreshStates();
  document.body.innerHTML = "";
});

describe("MetadataEditDialog", () => {
  it("offers Save changes and Save changes and close, and closes only with the latter", async () => {
    const harness = mountDialog(({ request, respond }) => {
      if (request.command === "metadata.load") respond(editState());
      else if (
        request.command === "metadata.edit" &&
        request.payload &&
        (request.payload as { draft?: { title?: string } }).draft?.title === "Heat Remastered"
      ) {
        respond(editState({ draft: { ...editState().draft!, title: "Heat Remastered" } }));
      } else respond(editState());
      return true;
    });
    await harness.render();

    const footer = document.querySelector(".astrid-metadata-dialog__footer");
    expect(footer?.textContent).not.toContain("No changes");
    expect(button("Revert")).toBeUndefined();
    expect(button("Save changes")?.disabled).toBe(true);

    // Type into the title field to make the draft dirty.
    const titleInput = document.querySelector<HTMLInputElement>("#astrid-metadata-field-title");
    expect(titleInput).not.toBeNull();
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(titleInput!, "Heat Remastered");
      titleInput!.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await flush();

    expect(footer?.textContent).not.toContain("unsaved changes");
    expect(button("Revert")).toBeUndefined();
    expect(button("Save changes")?.disabled).toBe(false);
    expect(button("Save changes and close")).toBeTruthy();
    expect(button("Close")).toBeTruthy();

    // Save changes keeps the dialog open and notifies the shell.
    await act(async () => {
      button("Save changes")!.click();
    });
    await flush();
    expect(harness.onClose).not.toHaveBeenCalled();
    expect(harness.onChanged).toHaveBeenCalledTimes(1);

    // Make another edit and save with the close button.
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(titleInput!, "Heat Remastered 2");
      titleInput!.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await flush();
    await act(async () => {
      button("Save changes and close")!.click();
    });
    await flush();
    expect(harness.onClose).toHaveBeenCalledTimes(1);
    harness.cleanup();
  });

  it("has no Match tab (match repair lives in its own dialog)", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    const tabs = Array.from(document.querySelectorAll(".astrid-metadata-nav-item")).map((node) =>
      node.textContent?.trim(),
    );
    expect(tabs).toEqual(["Details", "Classification", "IDs", "Images", "Refresh"]);
    expect(document.body.textContent).not.toContain("Refresh & Match");
    harness.cleanup();
  });

  it("shows immediate feedback while an image is being applied", async () => {
    let pendingApply: (() => void) | undefined;
    const harness = mountDialog(({ request, respond }) => {
      if (request.command === "metadata.load") respond(editState());
      else if (request.command === "metadata.images") respond(editState({ images: images() }));
      else if (request.command === "metadata.imageSlot") {
        respond(
          editState({
            images: images({ selectedURL: "http://img/a-original.jpg" }),
          }),
        );
      } else if (request.command === "metadata.imagesApply") {
        pendingApply = () =>
          respond(
            editState({
              images: images({
                selectedURL: "http://img/a-original.jpg",
                appliedURL: "http://img/a-original.jpg",
                isApplying: false,
              }),
            }),
          );
      } else respond(editState());
      return true;
    });
    await harness.render();

    // Open the Images tab.
    await act(async () => {
      document.querySelector<HTMLButtonElement>('[data-metadata-tab="images"]')?.click();
    });
    await flush();

    // Pick a choice.
    await act(async () => {
      document.querySelector<HTMLButtonElement>(".astrid-metadata-images__cell")?.click();
    });
    await flush();

    const apply = button("Apply Poster");
    expect(apply).toBeTruthy();
    await act(async () => {
      apply!.click();
    });
    // While the apply is in flight, the button says so and is disabled.
    expect(typeof pendingApply).toBe("function");
    const pending = button("Apply Poster");
    expect(pending).toBeTruthy();
    expect(pending?.disabled).toBe(true);
    expect(pending?.getAttribute("aria-busy")).toBe("true");
    expect(pending?.getAttribute("aria-label")).toBe("Applying…");

    await act(async () => {
      pendingApply!();
    });
    await flush();
    // After it lands, the button returns to its normal label.
    expect(button("Apply Poster")).toBeTruthy();
    harness.cleanup();
  });

  it("clears the applied-image flash message when switching tabs", async () => {
    const harness = mountDialog(({ request, respond }) => {
      if (request.command === "metadata.load") respond(editState());
      else if (request.command === "metadata.images") respond(editState({ images: images() }));
      else if (request.command === "metadata.imagesUpload") {
        respond(editState({ notice: "Image uploaded.", images: images() }));
      } else if (request.command === "metadata.noticeClear") {
        respond(editState());
      } else respond(editState());
      return true;
    });
    await harness.render();

    await act(async () => {
      document.querySelector<HTMLButtonElement>('[data-metadata-tab="images"]')?.click();
    });
    await flush();

    // Upload a file (the hidden input's change handler).
    const input = document.querySelector<HTMLInputElement>(
      ".astrid-metadata-images input[type=file]",
    );
    expect(input).not.toBeNull();
    const file = new File([new Uint8Array([0x89, 0x50, 0x4e, 0x47])], "pic.png", {
      type: "image/png",
    });
    Object.defineProperty(input!, "files", { value: [file], configurable: true });
    await act(async () => {
      input!.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await flush();
    await flush();

    expect(document.body.textContent).toContain("Image uploaded.");
    expect(harness.requests.some((request) => request.command === "metadata.imagesUpload")).toBe(
      true,
    );

    // Switch back to Details: the notice disappears and native is told.
    await act(async () => {
      document.querySelector<HTMLButtonElement>('[data-metadata-tab="details"]')?.click();
    });
    await flush();
    expect(document.body.textContent).not.toContain("Image uploaded.");
    expect(harness.requests.some((request) => request.command === "metadata.noticeClear")).toBe(
      true,
    );
    harness.cleanup();
  });

  it("locks a field as it is edited, and lets the viewer decide otherwise", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    expect(lockOf("Title")?.getAttribute("aria-pressed")).toBe("false");
    await type("title", "My Heat");
    // Title, sort title and original title share one lock.
    expect(lockOf("Title")?.getAttribute("aria-pressed")).toBe("true");
    expect(lockOf("Sort title")?.getAttribute("aria-pressed")).toBe("true");
    expect(lockOf("Overview")?.getAttribute("aria-pressed")).toBe("false");

    await click(lockOf("Title"));
    await click(lockOf("Overview"));
    await click(button("Save changes"));
    const sent = harness.requests.find((request) => request.command === "metadata.edit");
    expect(sent?.payload).toMatchObject({ lock: [1], unlock: [0], draft: { title: "My Heat" } });
    harness.cleanup();
  });

  it("can save a lock on its own", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    expect(button("Save changes")?.disabled).toBe(true);
    await click(lockOf("Overview"));
    expect(button("Save changes")?.disabled).toBe(false);
    harness.cleanup();
  });

  it("offers no lock for a field nothing can lock", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    await openTab("ids");
    expect(valueOf("imdbID")).toBe("");
    expect(lockOf("IMDb ID")).toBeNull();
    harness.cleanup();
  });

  const emptyMessage = "No images available.";
  const skeletons = () => document.querySelectorAll(".astrid-metadata-images .astrid-skeleton");
  const unread = () => editState({ images: images({ loading: "idle", choices: [] }) });

  it("shows a fallback for image choices with unusable preview URLs", async () => {
    const choice = images().choices[0]!;
    const choices = ["", "  ", "file:///poster.jpg", "https://"].map((url, index) => ({
      ...choice,
      url,
      originalURL: `${choice.originalURL}?id=${index}`,
    }));
    const harness = mountDialog(({ respond }) => {
      respond(editState({ images: images({ choices }) }));
      return true;
    });
    await harness.render();
    await openTab("images");

    const tiles = document.querySelectorAll<HTMLButtonElement>(".astrid-metadata-images__cell");
    expect(tiles).toHaveLength(choices.length);
    for (const tile of tiles) {
      expect(tile.querySelector("img")).toBeNull();
      expect(tile.querySelector(".astrid-metadata-images__fallback")).not.toBeNull();
    }
    harness.cleanup();
  });

  it("keeps a failed preview selectable and loads a replacement URL independently", async () => {
    const choice = images().choices[0]!;
    let previewURL = choice.url;
    const harness = mountDialog(({ request, respond }) => {
      const selectedURL = (request.payload as { selectedURL?: string } | undefined)?.selectedURL;
      respond(
        editState({ images: images({ choices: [{ ...choice, url: previewURL }], selectedURL }) }),
      );
      return true;
    });
    await harness.render();
    await openTab("images");

    const tile = document.querySelector<HTMLButtonElement>(".astrid-metadata-images__cell")!;
    const failedImage = tile.querySelector("img")!;
    act(() => failedImage.dispatchEvent(new Event("error")));
    expect(tile.querySelector("img")).toBeNull();
    expect(tile.querySelector(".astrid-metadata-images__fallback")).not.toBeNull();

    await click(tile);
    expect(tile.getAttribute("aria-pressed")).toBe("true");
    expect(tile.querySelector("img")).toBeNull();
    expect(button("Apply Poster")?.disabled).toBe(false);

    previewURL = "https://img.test/replacement.jpg";
    await click(tile);
    const nextImage = tile.querySelector("img")!;
    const preview = nextImage.parentElement!;
    expect(nextImage.getAttribute("src")).toBe(previewURL);
    act(() => failedImage.dispatchEvent(new Event("load")));
    expect(preview.hasAttribute("data-loaded")).toBe(false);
    act(() => nextImage.dispatchEvent(new Event("load")));
    expect(preview.hasAttribute("data-loaded")).toBe(true);
    expect(tile.querySelector("img")).toBe(nextImage);
    expect(tile.querySelector(".astrid-metadata-images__lang")?.textContent).toBe("EN");
    harness.cleanup();
  });

  it("shows no empty message until the image read answers", async () => {
    let answer: ((result: unknown) => void) | undefined;
    const harness = mountDialog(({ request, respond }) => {
      if (request.command === "metadata.images") answer = respond;
      else respond(unread());
      return true;
    });
    await harness.render();
    await openTab("images");
    expect(skeletons().length).toBeGreaterThan(0);
    expect(document.body.textContent).not.toContain(emptyMessage);

    await act(async () => answer!(editState({ images: images({ choices: [] }) })));
    await flush();
    expect(skeletons()).toHaveLength(0);
    expect(document.body.textContent).toContain(emptyMessage);
    harness.cleanup();
  });

  it("reports a failed image read and retries it", async () => {
    let attempts = 0;
    const harness = mountDialog(({ request, respond, fail }) => {
      if (request.command !== "metadata.images") respond(unread());
      else if (++attempts === 1) fail("Silo is unavailable.");
      else respond(editState());
      return true;
    });
    await harness.render();
    await openTab("images");
    expect(document.body.textContent).toContain("Images could not be loaded.");
    expect(document.body.textContent).toContain("Silo is unavailable.");
    expect(document.body.textContent).not.toContain(emptyMessage);
    await click(button("Try again"));
    expect(document.querySelectorAll(".astrid-metadata-images__cell[aria-pressed]")).toHaveLength(
      1,
    );
    harness.cleanup();
  });

  it("shows progress only on the image button that was pressed", async () => {
    const selected = editState({
      images: images({ selectedURL: "http://img/a-original.jpg" }),
    });
    const harness = mountDialog(({ request, respond }) => {
      if (!/images(Apply|Upload)$/.test(request.command)) respond(selected);
      return true;
    });
    await harness.render();
    await openTab("images");
    await click(button("Apply Poster"));
    expect(button("Apply Poster")?.querySelector(".astrid-spin")).toBeTruthy();
    expect(button("Upload")?.disabled).toBe(true);
    expect(button("Upload")?.querySelector(".astrid-spin")).toBeNull();
    harness.cleanup();
  });

  it("keeps the apply button still while an image uploads", async () => {
    const selected = editState({
      images: images({ selectedURL: "http://img/a-original.jpg" }),
    });
    const harness = mountDialog(({ request, respond }) => {
      if (!/images(Apply|Upload)$/.test(request.command)) respond(selected);
      return true;
    });
    await harness.render();
    await openTab("images");
    const input = document.querySelector<HTMLInputElement>(
      ".astrid-metadata-images input[type=file]",
    )!;
    const file = new File([new Uint8Array([1])], "pic.png", { type: "image/png" });
    Object.defineProperty(input, "files", { value: [file], configurable: true });
    await act(async () => {
      input.dispatchEvent(new Event("change", { bubbles: true }));
    });
    expect(button("Upload")?.querySelector(".astrid-spin")).toBeTruthy();
    expect(button("Apply Poster")?.disabled).toBe(true);
    expect(button("Apply Poster")?.querySelector(".astrid-spin")).toBeNull();
    harness.cleanup();
  });

  it("keeps unsaved typing when the Images tab loads", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    await type("title", "My Heat");
    await openTab("images");
    await openTab("details");
    expect(valueOf("title")).toBe("My Heat");
    expect(button("Save changes")?.disabled).toBe(false);
    harness.cleanup();
  });

  it("asks before it loses an unsaved edit, and ignores the backdrop", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    const press = async (target: Element) => {
      await act(async () => {
        target.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
      });
    };
    const escape = async () => {
      await act(async () => {
        window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
      });
    };
    await type("title", "My Heat");
    await press(document.querySelector(".astrid-metadata-overlay")!);
    expect(harness.onClose).not.toHaveBeenCalled();
    expect(document.querySelector('[role="alertdialog"]')).toBeNull();

    await escape();
    expect(document.querySelector('[role="alertdialog"]')).toBeTruthy();
    expect(harness.onClose).not.toHaveBeenCalled();
    await click(button("Keep editing"));
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(document.querySelector('[role="alertdialog"]')).toBeNull();
    expect(valueOf("title")).toBe("My Heat");

    await click(document.querySelector('button[aria-label="Close"]'));
    await click(button("Discard"));
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(harness.onClose).toHaveBeenCalledTimes(1);
    harness.cleanup();
  });

  it("closes at once when nothing was edited", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    await click(document.querySelector('button[aria-label="Close"]'));
    expect(harness.onClose).toHaveBeenCalledTimes(1);
    harness.cleanup();
  });

  it("keeps the edit and lets it be saved again after a refused save", async () => {
    const harness = mountDialog(({ request, respond }) => {
      if (request.command !== "metadata.edit") return false;
      respond(editState({ errorMessage: "Not a number" }));
      return true;
    });
    await harness.render();
    await type("year", "soon");
    await click(button("Save changes"));
    expect(valueOf("year")).toBe("soon");
    expect(button("Save changes")?.disabled).toBe(false);
    expect(harness.onChanged).not.toHaveBeenCalled();
    harness.cleanup();
  });

  it("asks before resetting, and leaves the job to the shell", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    await openTab("refresh");
    await click(
      document.querySelector('.astrid-metadata-refresh button[aria-label="Refresh Metadata"]'),
    );
    expect(harness.onRefresh).toHaveBeenLastCalledWith("Heat", "quick");
    await click(button("Rebuild"));
    expect(harness.onRefresh).toHaveBeenLastCalledWith("Heat", "complete");
    await click(button("Reset…"));
    expect(harness.onRefresh).toHaveBeenCalledTimes(2);
    expect(document.body.textContent).toContain("replaces your edits");
    await click(button("Reset"));
    await act(async () => new Promise((resolve) => window.setTimeout(resolve, 250)));
    expect(harness.onRefresh).toHaveBeenLastCalledWith("Heat", "reset");
    harness.cleanup();
  });

  it("offers no reset where the server has none", async () => {
    const harness = mountDialog(({ request, respond }) => {
      respond(editState({ offersReset: false }));
      return request.command === "metadata.load";
    });
    await harness.render();
    await openTab("refresh");
    expect(button("Rebuild")).toBeTruthy();
    expect(button("Reset…")).toBeUndefined();
    harness.cleanup();
  });

  it("shows what a finished refresh wrote, under unsaved typing", async () => {
    let loads = 0;
    const harness = mountDialog(({ request, respond }) => {
      if (request.command !== "metadata.load") return false;
      loads += 1;
      const fresh = { ...editState().draft!, title: "Heat (new)", tagline: "New tagline" };
      respond(loads === 1 ? editState() : editState({ draft: fresh }));
      return true;
    });
    await harness.render();
    await type("title", "My Heat");
    await refreshing({ mode: "quick" });
    // A save during the job would race what it writes.
    expect(button("Save changes")?.disabled).toBe(true);
    await refreshing({ phase: "succeeded", isBusy: false, mode: "quick" });
    await flush();
    expect(valueOf("title")).toBe("My Heat");
    expect(valueOf("tagline")).toBe("New tagline");

    await refreshing({ mode: "reset" });
    await refreshing({ phase: "succeeded", isBusy: false, mode: "reset" });
    await flush();
    expect(valueOf("title")).toBe("Heat (new)");
    expect(button("Save changes")?.disabled).toBe(true);
    harness.cleanup();
  });

  it("does not reload after a refresh that failed", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    await refreshing({ mode: "reset" });
    await refreshing({ phase: "failed", isBusy: false, mode: "reset", message: "no" });
    await flush();
    expect(harness.requests.filter((r) => r.command === "metadata.load")).toHaveLength(1);
    harness.cleanup();
  });

  it("follows a title that a rebuild moved", async () => {
    const harness = mountDialog(() => false);
    await harness.render();
    const moved = (itemID: string, contentID?: string) =>
      act(async () =>
        harness.receive({
          event: "catalog.titleChanged",
          payload: { schema: "catalog.titleChanged.v1", itemID, contentID },
        }),
      );
    await moved("movie:other", "movie:x");
    await moved("movie:heat");
    expect(harness.onMoved).not.toHaveBeenCalled();
    await moved("movie:heat", "movie:tmdb-949");
    expect(harness.onMoved).toHaveBeenCalledWith("movie:tmdb-949");
    harness.cleanup();
  });
});
