import { restrictions } from "./restrictionsFixture";
import { describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { Commands } from "../src/bridge/types";
import type { SettingsProfilePayload } from "../src/bridge/types";
import {
  ProfilePhotoCropDialog,
  SettingsProfileCard,
  clampCropState,
  coverScale,
  cropMetrics,
  frameRect,
  languageName,
  panBy,
  validateProfilePhotoFile,
  zoomAtPoint,
  zoomTo,
} from "../src/features/settings";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function profile(overrides: Partial<SettingsProfilePayload> = {}): SettingsProfilePayload {
  return {
    id: "p1",
    name: "Laura",
    hasPIN: false,
    isChild: false,
    isPrimary: true,
    avatar: "preset:farm-cow",
    avatarSource: "preset",
    restrictions: restrictions(),
    avatarURL: "/profile-avatars/farm-cow.png",
    ...overrides,
  };
}

const noopHandlers = {
  onProfile: () => Promise.resolve(true),
  onUploadPhoto: () => Promise.resolve(true),
  onRemovePhoto: () => Promise.resolve(true),
};

function render(element: React.ReactElement): HTMLDivElement {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => {
    root.render(element);
  });
  return container;
}

function cleanup() {
  document.body.innerHTML = "";
}

// The Account section's editable profile card: display name, profile photo
// preset picker, upload with crop, remove and PIN, plus the crop geometry
// helpers.
describe("Settings profile", () => {
  it("names the profile bridge commands", () => {
    expect(Commands.preferencesProfile).toBe("preferences.profile");
    expect(Commands.preferencesUploadProfilePhoto).toBe("preferences.uploadProfilePhoto");
    expect(Commands.preferencesRemoveProfilePhoto).toBe("preferences.removeProfilePhoto");
  });

  it("shows the profile's name, profile photo and one tidy action row", () => {
    render(
      <SettingsProfileCard
        profile={profile()}
        categories={[
          {
            id: "animals",
            label: "Animals",
            presets: [
              {
                id: "farm-cow",
                label: "Cow",
                url: "http://10.10.0.2:8090/profile-avatars/farm-cow.png",
              },
            ],
          },
        ]}
        uploadEnabled
        busy={false}
        handlers={noopHandlers}
      />,
    );
    const html = document.body.innerHTML;
    expect(html).toContain('value="Laura"');
    expect(html).toContain("astrid-settings-photo__image");
    expect(html).toContain("Change photo…");
    expect(html).toContain("Choose preset photo");
    expect(html).toContain("Remove photo");
    expect(html).toContain("Profile photo");
    // One Remove button, not one per profile photo source.
    expect(html.match(/Remove photo/g)?.length).toBe(1);
    expect(html).not.toContain("Remove uploaded photo");
    expect(html).toContain("Preset photo");
    cleanup();
  });

  it("offers upload instead of change photo when there is no picture, and hides Remove", () => {
    render(
      <SettingsProfileCard
        profile={profile({ avatar: "", avatarSource: "none", avatarURL: undefined })}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={noopHandlers}
      />,
    );
    const html = document.body.innerHTML;
    expect(html).toContain("Upload photo…");
    expect(html).not.toContain("Change photo…");
    expect(html).not.toContain("Remove photo");
    expect(html).not.toContain("Choose preset photo");
    expect(html).toContain("No photo");
    cleanup();
  });

  it("asks for confirmation before removing a photo, then removes an uploaded photo through removePhoto and a preset through the profile", async () => {
    const clickRemove = async () => {
      const remove = Array.from(document.querySelectorAll("button")).find(
        (button) =>
          button.textContent?.includes("Remove photo") &&
          !button.classList.contains("astrid-confirm__button"),
      ) as HTMLButtonElement;
      expect(remove).toBeDefined();
      // The first press only asks: nothing is removed until confirmed.
      await act(async () => {
        remove.click();
      });
      expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe("Remove photo?");
      return remove;
    };
    const onRemovePhoto = vi.fn();
    const onProfile = vi.fn();
    render(
      <SettingsProfileCard
        profile={profile({ avatarSource: "upload", avatarURL: "/avatars/p1/256.jpg" })}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onRemovePhoto, onProfile }}
      />,
    );
    await clickRemove();
    expect(onRemovePhoto).not.toHaveBeenCalled();
    expect(onProfile).not.toHaveBeenCalled();
    const confirmUploaded = document.querySelector<HTMLButtonElement>(
      ".astrid-confirm__button[data-variant='destructive']",
    )!;
    expect(confirmUploaded.textContent).toBe("Remove photo");
    await act(async () => {
      confirmUploaded.click();
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(onRemovePhoto).toHaveBeenCalledTimes(1);
    expect(onProfile).not.toHaveBeenCalled();
    cleanup();

    const onRemovePreset = vi.fn();
    const onPresetProfile = vi.fn();
    render(
      <SettingsProfileCard
        profile={profile()}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onRemovePhoto: onRemovePreset, onProfile: onPresetProfile }}
      />,
    );
    await clickRemove();
    expect(onRemovePreset).not.toHaveBeenCalled();
    expect(onPresetProfile).not.toHaveBeenCalled();
    const confirmPreset = document.querySelector<HTMLButtonElement>(
      ".astrid-confirm__button[data-variant='destructive']",
    )!;
    await act(async () => {
      confirmPreset.click();
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(onRemovePreset).not.toHaveBeenCalled();
    expect(onPresetProfile).toHaveBeenCalledWith({ profilePhotoPreset: null });
    cleanup();
  });

  it("cancels removing a photo without calling any handler", async () => {
    const onRemovePhoto = vi.fn();
    const onProfile = vi.fn();
    render(
      <SettingsProfileCard
        profile={profile()}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onRemovePhoto, onProfile }}
      />,
    );
    const remove = Array.from(document.querySelectorAll("button")).find((button) =>
      button.textContent?.includes("Remove photo"),
    ) as HTMLButtonElement;
    await act(async () => {
      remove.click();
    });
    const cancel = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button"),
    ).find((button) => button.textContent === "Cancel")!;
    await act(async () => {
      cancel.click();
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(onRemovePhoto).not.toHaveBeenCalled();
    expect(onProfile).not.toHaveBeenCalled();
    cleanup();
  });

  it("opens the preset picker with category tabs and selects a preset", () => {
    const onProfile = vi.fn();
    render(
      <SettingsProfileCard
        profile={profile()}
        categories={[
          {
            id: "animals",
            label: "Animals",
            presets: [
              { id: "farm-cow", label: "Cow", url: "/a/cow.png" },
              { id: "farm-pig", label: "Pig", url: "/a/pig.png" },
            ],
          },
          {
            id: "faces",
            label: "Faces",
            presets: [{ id: "face-1", label: "Face one", url: "/a/face1.png" }],
          },
        ]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onProfile }}
      />,
    );
    const choose = Array.from(document.querySelectorAll("button")).find((button) =>
      button.textContent?.includes("Choose preset photo"),
    ) as HTMLButtonElement;
    act(() => choose.click());
    expect(document.querySelector(".astrid-settings-photo-picker")).not.toBeNull();
    expect(document.body.textContent).toContain("Faces");
    const pig = document.querySelector('button[aria-label="Pig"]') as HTMLButtonElement;
    expect(pig).not.toBeNull();
    act(() => pig.click());
    expect(onProfile).toHaveBeenCalledWith({ profilePhotoPreset: "farm-pig" });
    // Selecting closes the picker.
    expect(document.querySelector(".astrid-settings-photo-picker")).toBeNull();
    cleanup();
  });

  it("uses the app's outlined icons: no bold weight and no check badge on presets", () => {
    render(
      <SettingsProfileCard
        profile={profile()}
        categories={[
          {
            id: "animals",
            label: "Animals",
            presets: [{ id: "farm-cow", label: "Cow", url: "/a/cow.png" }],
          },
        ]}
        uploadEnabled
        busy={false}
        handlers={noopHandlers}
      />,
    );
    const choose = Array.from(document.querySelectorAll("button")).find((button) =>
      button.textContent?.includes("Choose preset photo"),
    ) as HTMLButtonElement;
    act(() => choose.click());
    const html = document.body.innerHTML;
    // The selected preset is marked by its accent ring, not a glyph badge.
    expect(
      document.querySelector(".astrid-settings-photo-picker__preset[data-selected]"),
    ).not.toBeNull();
    expect(document.querySelector(".astrid-settings-photo-picker__check")).toBeNull();
    expect(html).not.toContain('weight="bold"');
    cleanup();
  });

  it("offers removing the PIN when set, and asks for confirmation first", async () => {
    const onProfile = vi.fn(() => Promise.resolve(true));
    render(
      <SettingsProfileCard
        profile={profile({ avatarSource: "upload", hasPIN: true })}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onProfile }}
      />,
    );
    const html = document.body.innerHTML;
    expect(html).toContain("Remove PIN");
    expect(html).toContain("New 4-digit PIN");
    const remove = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (button) => button.textContent === "Remove PIN",
    )!;
    // One press only asks; the PIN stays set until confirmed.
    await act(async () => {
      remove.click();
    });
    expect(onProfile).not.toHaveBeenCalled();
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe("Remove PIN?");
    const confirm = document.querySelector<HTMLButtonElement>(
      ".astrid-confirm__button[data-variant='destructive']",
    )!;
    expect(confirm.textContent).toBe("Remove PIN");
    await act(async () => {
      confirm.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(onProfile).toHaveBeenCalledWith({ pin: null });
    cleanup();
  });

  it("only takes and saves a four-digit PIN", async () => {
    const onProfile = vi.fn(() => Promise.resolve(true));
    render(
      <SettingsProfileCard
        profile={profile({ hasPIN: false })}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onProfile }}
      />,
    );
    const input = document.querySelector<HTMLInputElement>("#astrid-settings-profile-pin")!;
    const type = (value: string) =>
      act(async () => {
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(
          input,
          value,
        );
        input.dispatchEvent(new Event("input", { bubbles: true }));
      });
    const save = () =>
      [...document.querySelectorAll("button")].find((node) => node.textContent === "Save PIN");
    await type("12a3");
    expect(input.value).toBe("123");
    expect(save()?.disabled).toBe(true);
    await type("123456");
    expect(input.value).toBe("1234");
    await act(async () => save()?.click());
    expect(onProfile).toHaveBeenCalledWith({ pin: "1234" });
    cleanup();
  });

  it("does not let a child profile remove or replace its own PIN", () => {
    const onProfile = vi.fn(() => Promise.resolve(true));
    render(
      <SettingsProfileCard
        profile={profile({ isChild: true, hasPIN: true })}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onProfile }}
      />,
    );
    // No PIN input and no Remove PIN control: the primary profile manages it.
    expect(document.querySelector("#astrid-settings-profile-pin")).toBeNull();
    expect(
      Array.from(document.querySelectorAll("button")).some((b) =>
        b.textContent?.includes("Remove PIN"),
      ),
    ).toBe(false);
    const locked = document.querySelector('[data-testid="child-pin-locked"]');
    expect(locked?.textContent).toContain("PIN is set");
    expect(locked?.textContent).toContain("primary profile");
    expect(onProfile).not.toHaveBeenCalled();
    cleanup();
  });

  it("rejects an unsupported or too-large picture before opening the cropper", () => {
    const onUploadPhoto = vi.fn();
    render(
      <SettingsProfileCard
        profile={profile()}
        categories={[]}
        uploadEnabled
        busy={false}
        handlers={{ ...noopHandlers, onUploadPhoto }}
      />,
    );
    const input = document.querySelector('input[type="file"]') as HTMLInputElement;
    expect(input).not.toBeNull();
    const text = new File(["hello"], "notes.txt", { type: "text/plain" });
    Object.defineProperty(input, "files", { value: [text], configurable: true });
    act(() => {
      input.dispatchEvent(new Event("change", { bubbles: true }));
    });
    expect(document.body.textContent).toContain("not a JPEG, PNG or WebP");
    expect(document.querySelector(".astrid-crop")).toBeNull();
    expect(onUploadPhoto).not.toHaveBeenCalled();
    cleanup();
  });

  it("names language tags for the language setting pickers", () => {
    expect(languageName("en")).toBe("English");
    expect(languageName("pt-BR")).toBe("Brazilian Portuguese");
    expect(languageName("")).toBe("");
  });
});

describe("Profile photo crop geometry", () => {
  it("covers the square frame at zoom 1 and centres the image", () => {
    expect(coverScale(400, 200, 200)).toBe(1);
    expect(coverScale(200, 400, 200)).toBe(1);
    // A 4:3 landscape covers a square frame by its shorter side: 200/600.
    expect(coverScale(800, 600, 200)).toBeCloseTo(1 / 3, 6);
    const rect = frameRect({ zoom: 1, offsetX: 0, offsetY: 0 }, 800, 600, 200);
    expect(rect.width).toBeCloseTo(800 / 3, 5);
    expect(rect.height).toBeCloseTo(200, 5);
    expect(rect.x).toBeCloseTo((200 - 800 / 3) / 2, 5);
    expect(rect.y).toBeCloseTo(0, 5);
  });

  it("clamps pan offsets so the picture always covers the frame", () => {
    const clamped = clampCropState({ zoom: 1, offsetX: 500, offsetY: -500 }, 800, 600, 200);
    // Horizontal slack is (800/3 − 200) / 2 = 200/6; vertical has none.
    expect(clamped.offsetX).toBeCloseTo(200 / 6, 5);
    expect(clamped.offsetY).toBeCloseTo(0, 5);
    const zoomed = panBy({ zoom: 2, offsetX: 0, offsetY: 0 }, 1000, 1000, 800, 600, 200);
    // At zoom 2 the scaled image is 1600/3 × 400: horizontal slack is 166.67
    // and vertical slack is 100.
    expect(zoomed.offsetX).toBeCloseTo((1600 / 3 - 200) / 2, 5);
    expect(zoomed.offsetY).toBeCloseTo(100, 5);
  });

  it("maps the crop frame to the source rectangle", () => {
    const metrics = cropMetrics({ zoom: 2, offsetX: 0, offsetY: 0 }, 800, 600, 200);
    // scale = cover(1/3) * 2 = 2/3; a 200px frame is 300 source pixels.
    expect(metrics.scale).toBeCloseTo(2 / 3, 6);
    expect(metrics.sourceSize).toBeCloseTo(300, 5);
    expect(metrics.sourceX).toBeCloseTo(250, 5);
    expect(metrics.sourceY).toBeCloseTo(150, 5);
    // Moving the picture right shows more of its left side: source X decreases.
    const moved = cropMetrics(
      panBy({ zoom: 2, offsetX: 0, offsetY: 0 }, 20, 0, 800, 600, 200),
      800,
      600,
      200,
    );
    expect(moved.sourceX).toBeCloseTo(250 - 30, 5);
  });

  it("zooms around a point keeping the source under it fixed", () => {
    const before = cropMetrics({ zoom: 1, offsetX: 0, offsetY: 0 }, 800, 600, 200);
    const state = zoomAtPoint({ zoom: 1, offsetX: 0, offsetY: 0 }, 2, 50, 100, 800, 600, 200);
    const after = cropMetrics(state, 800, 600, 200);
    // The source point under (50, 100) before the zoom is still under it.
    const sourceBefore = before.sourceX + (50 / 200) * before.sourceSize;
    const sourceAfter = after.sourceX + (50 / 200) * after.sourceSize;
    expect(sourceAfter).toBeCloseTo(sourceBefore, 4);
    const verticalBefore = before.sourceY + (100 / 200) * before.sourceSize;
    const verticalAfter = after.sourceY + (100 / 200) * after.sourceSize;
    expect(verticalAfter).toBeCloseTo(verticalBefore, 4);
    // Zoom is clamped to the allowed range.
    expect(zoomTo({ zoom: 1, offsetX: 0, offsetY: 0 }, 99, 800, 600, 200).zoom).toBe(3);
    expect(zoomTo({ zoom: 1, offsetX: 0, offsetY: 0 }, 0, 800, 600, 200).zoom).toBe(1);
  });
});

describe("Profile photo file validation", () => {
  it("accepts JPEG, PNG and WebP within the size limit", () => {
    expect(validateProfilePhotoFile({ name: "a.jpg", size: 1024, type: "image/jpeg" })).toEqual({
      ok: true,
    });
    expect(validateProfilePhotoFile({ name: "a.png", size: 1024, type: "image/png" })).toEqual({
      ok: true,
    });
    expect(validateProfilePhotoFile({ name: "a.webp", size: 1024, type: "image/webp" })).toEqual({
      ok: true,
    });
  });

  it("refuses other types and files over 10 MB", () => {
    expect(validateProfilePhotoFile({ name: "a.gif", size: 1024, type: "image/gif" })).toEqual({
      ok: false,
      reason: "type",
    });
    expect(
      validateProfilePhotoFile({ name: "a.jpg", size: 10 * 1024 * 1024 + 1, type: "image/jpeg" }),
    ).toEqual({
      ok: false,
      reason: "size",
    });
  });
});

describe("ProfilePhotoCropDialog", () => {
  it("shows the crop frame, zoom controls and actions", () => {
    const image = {
      element: {} as unknown as HTMLImageElement,
      src: "data:image/png;base64,AAAA",
      width: 800,
      height: 600,
    };
    render(<ProfilePhotoCropDialog image={image} onCancel={() => {}} onConfirm={() => {}} />);
    const dialog = document.querySelector(".astrid-crop");
    expect(dialog).not.toBeNull();
    expect(dialog?.getAttribute("aria-modal")).toBe("true");
    expect(document.body.textContent).toContain("Crop profile photo");
    expect(document.body.textContent).toContain("Use photo");
    expect(document.querySelector(".astrid-crop__slider")).not.toBeNull();
    expect(document.querySelector(".astrid-crop__preview-window")).not.toBeNull();
    cleanup();
  });

  it("closes on Escape through the cancel handler after the transition", async () => {
    vi.useFakeTimers();
    let cancelled = false;
    const image = {
      element: {} as unknown as HTMLImageElement,
      src: "data:image/png;base64,AAAA",
      width: 800,
      height: 600,
    };
    render(
      <ProfilePhotoCropDialog
        image={image}
        onCancel={() => {
          cancelled = true;
        }}
        onConfirm={() => {}}
      />,
    );
    act(() => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    expect(cancelled).toBe(false);
    act(() => {
      vi.advanceTimersByTime(250);
    });
    expect(cancelled).toBe(true);
    vi.useRealTimers();
    cleanup();
  });
});
