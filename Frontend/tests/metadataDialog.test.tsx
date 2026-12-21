import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type { MetadataEditState, MetadataImagesPayload, MetadataItemPayload } from "../src/bridge/types";
import { MetadataEditDialog } from "../src/features/metadata/MetadataEditDialog";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function item(overrides: Partial<MetadataItemPayload> = {}): MetadataItemPayload {
  return {
    id: "movie:heat",
    kind: "movie",
    title: "Heat",
    year: 1995,
    status: "matched",
    lockedFields: [],
    seriesTitle: "",
    supportsSortTitle: true,
    supportsContentRating: true,
    supportsAirDates: false,
    supportsNumbering: false,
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
      status: "matched",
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
    if (script({ request: request as { id: string; command: string; payload?: unknown }, respond, fail })) return;
    if (request.command === "metadata.load") respond(editState());
    else respond(editState());
  });
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const onChanged = vi.fn();
  const onClose = vi.fn();
  const render = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <MetadataEditDialog itemID="movie:heat" onClose={onClose} onChanged={onChanged} />
        </BridgeProvider>,
      );
    });
    await flush();
  };
  return {
    requests,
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
  return Array.from(document.querySelectorAll("button")).find((node) => node.textContent?.trim() === label) as
    | HTMLButtonElement
    | undefined;
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("MetadataEditDialog", () => {
  it("offers Save changes and Save changes and close, and closes only with the latter", async () => {
    const harness = mountDialog(({ request, respond }) => {
      if (request.command === "metadata.load") respond(editState());
      else if (request.command === "metadata.edit" && request.payload && (request.payload as { draft?: { title?: string } }).draft?.title === "Heat Remastered") {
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
    const tabs = Array.from(document.querySelectorAll(".astrid-metadata-nav-item")).map((node) => node.textContent?.trim());
    expect(tabs).toEqual(["Details", "Classification", "IDs", "Images"]);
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
    const pending = button("Applying…");
    expect(pending).toBeTruthy();
    expect(pending?.disabled).toBe(true);
    expect(pending?.getAttribute("aria-busy")).toBe("true");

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
    const input = document.querySelector<HTMLInputElement>(".astrid-metadata-images input[type=file]");
    expect(input).not.toBeNull();
    const file = new File([new Uint8Array([0x89, 0x50, 0x4e, 0x47])], "pic.png", { type: "image/png" });
    Object.defineProperty(input!, "files", { value: [file], configurable: true });
    await act(async () => {
      input!.dispatchEvent(new Event("change", { bubbles: true }));
    });
    await flush();
    await flush();

    expect(document.body.textContent).toContain("Image uploaded.");
    expect(harness.requests.some((request) => request.command === "metadata.imagesUpload")).toBe(true);

    // Switch back to Details: the notice disappears and native is told.
    await act(async () => {
      document.querySelector<HTMLButtonElement>('[data-metadata-tab="details"]')?.click();
    });
    await flush();
    expect(document.body.textContent).not.toContain("Image uploaded.");
    expect(harness.requests.some((request) => request.command === "metadata.noticeClear")).toBe(true);
    harness.cleanup();
  });
});
