import { ToastHost } from "../src/components/common/Toast";
import { afterEach, describe, expect, it } from "vitest";
import { DIALOG_CLOSE_MS } from "../src/hooks/useDialogTransition";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { BridgeProvider } from "../src/app/BridgeContext";
import { Commands } from "../src/bridge/types";
import type { BridgeRequest, ProfilePickerState } from "../src/bridge/types";
import {
  ProfilePickerScreen,
  EditProfileDialog,
  profileSecondary,
} from "../src/features/profiles/ProfilePickerScreen";

// The profile switcher: a Netflix-style lineup of household faces with the
// PIN prompt on its own line beneath, and per-profile management (edit and,
// for non-primary profiles, delete) behind a quiet ⋯ control or right-click.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function pickerState(overrides: Partial<ProfilePickerState> = {}): ProfilePickerState {
  return {
    schema: "profiles.state.v1",
    stage: "choosing",
    accountName: "laura",
    profiles: [
      { id: "p-owner", name: "Laura", hasPIN: false, isChild: false, isPrimary: true },
      { id: "p-sam", name: "Sam", hasPIN: true, isChild: true, isPrimary: false },
      { id: "p-alex", name: "Alex", hasPIN: false, isChild: false, isPrimary: false },
    ],
    canCreateProfile: true,
    isCreatingProfile: false,
    isUpdatingProfile: false,
    profilePhotoCategories: [],
    managerPINRejected: false,
    isCheckingManagerPIN: false,
    pinLength: 4,
    pinRejected: false,
    isCheckingPIN: false,
    isSigningOut: false,
    ...overrides,
  };
}

function mount(initial: ProfilePickerState = pickerState()) {
  const posts: BridgeRequest[] = [];
  // The shim's post records the request and lets the test answer it.
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const render = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          <ProfilePickerScreen />
          <ToastHost />
        </BridgeProvider>,
      );
    });
  };
  /** Answers the latest unanswered request with `result`. */
  const answer = async (result: unknown, command?: string) => {
    const pending = [...posts]
      .reverse()
      .find(
        (request) =>
          !(request as { answered?: boolean }).answered &&
          (!command || request.command === command),
      );
    if (!pending) throw new Error("no pending request");
    (pending as { answered?: boolean }).answered = true;
    await act(async () => {
      receive({ id: pending.id, ok: true, result });
    });
  };
  const cleanup = () => {
    act(() => root.unmount());
    document.body.innerHTML = "";
  };
  return { posts, answer, receive, render, container, cleanup, initial };
}

describe("profile switcher", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("draws each profile as a face with its name, a lock for PIN profiles and no card around them", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    const tiles = document.querySelectorAll(".astrid-profile-tile");
    expect(tiles.length).toBe(4); // three profiles + Add profile
    expect(document.querySelector(".astrid-profile-grid")).toBeTruthy();
    // No card/wrapper element around the grid.
    expect(document.querySelector(".astrid-profile-grid")?.parentElement?.className).toContain(
      "astrid-screen__inner",
    );
    expect(document.body.textContent).toContain("Laura");
    expect(document.body.textContent).toContain("Sam");
    expect(document.body.textContent).toContain("Child profile · PIN protected");
    expect(document.body.textContent).toContain("Add profile");
    const sam = document.querySelector('[aria-label="Sam, needs a PIN"]');
    expect(sam).toBeTruthy();
    h.cleanup();
  });

  it("marks the chosen profile at once and sends profile.select", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    const alexTile = document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile")[2]!;
    await act(async () => {
      alexTile.click();
    });
    expect(document.querySelectorAll(".astrid-profile-tile")[2]!.getAttribute("data-active")).toBe(
      "true",
    );
    const select = h.posts.find((request) => request.command === Commands.profileSelect);
    expect(select?.payload).toEqual({ profileID: "p-alex" });
    h.cleanup();
  });

  it("opens the PIN prompt beneath the row for a locked profile and submits it", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    await act(async () => {
      document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile")[1]!.click();
    });
    await h.answer(pickerState({ unlockingProfileID: "p-sam" }), Commands.profileSelect);

    // The PIN prompt sits below the grid, not inside a card or the tile.
    const prompt = document.querySelector(".astrid-profile-pin");
    expect(prompt).toBeTruthy();
    expect(prompt?.closest(".astrid-profile-tile")).toBeNull();
    expect(prompt?.textContent).toContain("Enter the PIN for Sam");
    expect(document.querySelector(".astrid-profile-tile[data-active]")?.textContent).toContain(
      "Sam",
    );
    // Other profiles wait while the PIN is being entered.
    expect(
      document.querySelectorAll(".astrid-profile-tile")[0]!.getAttribute("data-disabled"),
    ).toBe("true");

    const input = document.querySelector<HTMLInputElement>("#astrid-profile-pin-input")!;
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
    await act(async () => {
      setValue.call(input, "1234");
      input.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const submit = prompt!.querySelector<HTMLButtonElement>('button[type="submit"]')!;
    expect(submit.disabled).toBe(false);
    await act(async () => {
      submit.click();
    });
    const pin = h.posts.find((request) => request.command === Commands.profileSubmitPIN);
    expect(pin?.payload).toEqual({ pin: "1234" });
    h.cleanup();
  });

  it("shows the refusal for a wrong PIN", async () => {
    const h = mount();
    await h.render();
    await h.answer(
      pickerState({ unlockingProfileID: "p-sam", pinRejected: true }),
      Commands.profileList,
    );
    const input = document.querySelector<HTMLInputElement>("#astrid-profile-pin-input")!;
    expect(input.getAttribute("aria-invalid")).toBe("true");
    const described = document.getElementById(input.getAttribute("aria-describedby")!);
    expect(described?.textContent).toBe("Incorrect PIN. Please try again.");

    // Typing the next PIN retires the refusal.
    act(() => {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, "1");
      input.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(input.hasAttribute("aria-invalid")).toBe(false);
    h.cleanup();
  });

  it("offers Edit, Restrictions and Delete, except Delete on the primary profile", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    const moreButtons = document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile__more");
    expect(moreButtons.length).toBe(3);
    // Open the menu on Sam (non-primary): Edit + Delete.
    await act(async () => {
      moreButtons[1]!.dispatchEvent(
        new MouseEvent("contextmenu", { bubbles: true, clientX: 100, clientY: 100 }),
      );
    });
    const samMenu = Array.from(document.querySelectorAll(".astrid-context-menu__item")).map(
      (item) => item.textContent,
    );
    expect(samMenu).toEqual(["Edit Profile…", "Restrictions…", "Delete Profile…"]);
    // Dismiss, then open Laura's (the primary profile): no Delete.
    await act(async () => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    await act(async () => {
      moreButtons[0]!.dispatchEvent(
        new MouseEvent("contextmenu", { bubbles: true, clientX: 100, clientY: 100 }),
      );
    });
    const lauraMenu = Array.from(document.querySelectorAll(".astrid-context-menu__item")).map(
      (item) => item.textContent,
    );
    expect(lauraMenu).toEqual(["Edit Profile…", "Restrictions…"]);
    h.cleanup();
  });

  it("asks before deleting and then sends profile.delete", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    await act(async () => {
      document
        .querySelectorAll<HTMLButtonElement>(".astrid-profile-tile__more")[2]!
        .dispatchEvent(
          new MouseEvent("contextmenu", { bubbles: true, clientX: 100, clientY: 100 }),
        );
    });
    const del = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu__item"),
    ).find((item) => item.textContent === "Delete Profile…")!;
    await act(async () => {
      del.click();
    });
    expect(document.querySelector(".astrid-confirm__title")?.textContent).toBe("Delete Alex?");
    expect(h.posts.some((request) => request.command === Commands.profileDelete)).toBe(false);
    const confirm = document.querySelector<HTMLButtonElement>(
      ".astrid-confirm__button[data-variant='destructive']",
    )!;
    await act(async () => {
      confirm.click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    const request = h.posts.find((entry) => entry.command === Commands.profileDelete);
    expect(request?.payload).toEqual({ profileID: "p-alex" });
    h.cleanup();
  });

  it("edits a profile through profile.update, sending only changed fields", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    await act(async () => {
      document
        .querySelectorAll<HTMLButtonElement>(".astrid-profile-tile__more")[1]!
        .dispatchEvent(
          new MouseEvent("contextmenu", { bubbles: true, clientX: 100, clientY: 100 }),
        );
    });
    const edit = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu__item"),
    ).find((item) => item.textContent === "Edit Profile…")!;
    await act(async () => {
      edit.click();
    });
    const dialog = document.querySelector(".astrid-edit-profile");
    expect(dialog).toBeTruthy();
    expect(dialog?.textContent).toContain("Edit profile");
    const nameInput = document.querySelector<HTMLInputElement>("#astrid-edit-profile-name")!;
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
    await act(async () => {
      setValue.call(nameInput, "Sammy");
      nameInput.dispatchEvent(new Event("input", { bubbles: true }));
    });
    const save = dialog!.querySelector<HTMLButtonElement>('button[type="submit"]')!;
    expect(save.disabled).toBe(false);
    await act(async () => {
      save.click();
    });
    const request = h.posts.find((entry) => entry.command === Commands.profileUpdate);
    expect(request?.payload).toEqual({ profileID: "p-sam", name: "Sammy" });
    h.cleanup();
  });

  it("names the profile.update and profile.delete commands", () => {
    expect(Commands.profileUpdate).toBe("profile.update");
    expect(Commands.profileDelete).toBe("profile.delete");
    expect(Commands.profileSubmitManagerPIN).toBe("profile.submitManagerPIN");
    expect(Commands.profileCancelManagerPIN).toBe("profile.cancelManagerPIN");
    expect(Commands.profileClearNotice).toBe("profile.clearNotice");
  });

  it("confirms a deleted profile with a toast", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    await act(async () => {
      document
        .querySelectorAll<HTMLButtonElement>(".astrid-profile-tile__more")[2]!
        .dispatchEvent(
          new MouseEvent("contextmenu", { bubbles: true, clientX: 100, clientY: 100 }),
        );
    });
    const del = Array.from(
      document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu__item"),
    ).find((item) => item.textContent === "Delete Profile…")!;
    await act(async () => {
      del.click();
    });
    await act(async () => {
      document
        .querySelector<HTMLButtonElement>(".astrid-confirm__button[data-variant='destructive']")!
        .click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    const next = pickerState({
      profiles: pickerState().profiles.filter((entry) => entry.id !== "p-alex"),
    });
    await h.answer(next, Commands.profileDelete);
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.textContent).toContain("The profile “Alex” has been deleted.");
    expect(toast?.getAttribute("data-tone")).toBe("success");
    h.cleanup();
  });

  it("reports a failed delete in a toast", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    await act(async () => {
      document
        .querySelectorAll<HTMLButtonElement>(".astrid-profile-tile__more")[2]!
        .dispatchEvent(
          new MouseEvent("contextmenu", { bubbles: true, clientX: 100, clientY: 100 }),
        );
    });
    await act(async () => {
      Array.from(document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu__item"))
        .find((item) => item.textContent === "Delete Profile…")!
        .click();
    });
    await act(async () => {
      document
        .querySelector<HTMLButtonElement>(".astrid-confirm__button[data-variant='destructive']")!
        .click();
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    await h.answer(
      pickerState({ errorMessage: "The primary profile cannot be deleted." }),
      Commands.profileDelete,
    );
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.textContent).toContain("Could not delete the profile “Alex”.");
    expect(toast?.textContent).toContain("cannot be deleted");
    expect(toast?.getAttribute("data-tone")).toBe("error");
    h.cleanup();
  });

  it("confirms a created profile with a toast", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    await act(async () => {
      Array.from(document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile"))
        .find((button) => button.textContent?.includes("Add profile"))!
        .click();
    });
    const nameInput = document.querySelector<HTMLInputElement>("#astrid-new-profile-name")!;
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
    await act(async () => {
      setValue.call(nameInput, "Robin");
      nameInput.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await act(async () => {
      document
        .querySelector<HTMLButtonElement>('.astrid-new-profile button[type="submit"]')!
        .click();
    });
    const created = {
      ...pickerState(),
      profiles: [
        ...pickerState().profiles,
        { id: "p-new", name: "Robin", hasPIN: false, isChild: false, isPrimary: false },
      ],
    };
    await h.answer(created, Commands.profileCreate);
    expect(document.querySelector(".astrid-toast")?.textContent).toContain(
      "The profile “Robin” has been created.",
    );
    // It fades out first, deaf to input, and then goes.
    expect(
      document.querySelector(".astrid-new-profile")!.closest("[data-closing][inert]"),
    ).toBeTruthy();
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, DIALOG_CLOSE_MS + 40));
    });
    expect(document.querySelector(".astrid-new-profile")).toBeNull();
    h.cleanup();
  });

  it("confirms saved changes with a toast", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    await act(async () => {
      document
        .querySelectorAll<HTMLButtonElement>(".astrid-profile-tile__more")[2]!
        .dispatchEvent(
          new MouseEvent("contextmenu", { bubbles: true, clientX: 100, clientY: 100 }),
        );
    });
    await act(async () => {
      Array.from(document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu__item"))
        .find((item) => item.textContent === "Edit Profile…")!
        .click();
    });
    const nameInput = document.querySelector<HTMLInputElement>("#astrid-edit-profile-name")!;
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
    await act(async () => {
      setValue.call(nameInput, "Alexander");
      nameInput.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await act(async () => {
      document
        .querySelector<HTMLButtonElement>('.astrid-edit-profile button[type="submit"]')!
        .click();
    });
    await h.answer(pickerState(), Commands.profileUpdate);
    expect(document.querySelector(".astrid-toast")?.textContent).toContain(
      "The changes to “Alex” have been saved.",
    );
    h.cleanup();
  });

  it("shows the server's restored-profile notice as a toast once, then clears it", async () => {
    const notice =
      "The profile you were watching as is no longer on this server. Choose another one.";
    const state = pickerState({ restoredProfileNotice: notice });
    const h = mount(state);
    await h.render();
    await h.answer(state, Commands.profileList);
    const toast = document.querySelector(".astrid-toast");
    expect(toast?.textContent).toContain(notice);
    expect(toast?.getAttribute("data-tone")).toBe("neutral");
    // Native forgets it once it is up, so a later read does not repeat it.
    expect(h.posts.some((request) => request.command === Commands.profileClearNotice)).toBe(true);
    h.cleanup();
  });

  it("shows a refused creation inside the Add profile dialog, not behind it", async () => {
    const h = mount();
    await h.render();
    await h.answer(pickerState(), Commands.profileList);
    // Open the Add profile tile.
    await act(async () => {
      Array.from(document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile"))
        .find((b) => b.textContent?.includes("Add profile"))!
        .click();
    });
    const nameInput = document.querySelector<HTMLInputElement>("#astrid-new-profile-name")!;
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
    await act(async () => {
      setValue.call(nameInput, "Sammy");
      nameInput.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await act(async () => {
      document
        .querySelector<HTMLButtonElement>('.astrid-new-profile button[type="submit"]')!
        .click();
    });
    // The server refuses (as it does for a non-manager, or a missing primary PIN).
    await h.answer(
      pickerState({
        errorMessage: "Profile management requires the primary profile or admin access",
      }),
      Commands.profileCreate,
    );
    // The dialog stays open and carries the reason itself.
    const dialog = document.querySelector(".astrid-new-profile");
    expect(dialog).toBeTruthy();
    expect(dialog?.querySelector('[role="alert"]')?.textContent).toContain(
      "Profile management requires the primary profile",
    );
    h.cleanup();
  });

  it("asks for the primary profile's PIN when a household write needs it, then replays the write", async () => {
    const owner = { id: "p-owner", name: "Laura", hasPIN: true, isChild: false, isPrimary: true };
    const state = { ...pickerState(), profiles: [owner, ...pickerState().profiles.slice(1)] };
    const h = mount(state);
    await h.render();
    await h.answer(state, Commands.profileList);
    await act(async () => {
      Array.from(document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile"))
        .find((b) => b.textContent?.includes("Add profile"))!
        .click();
    });
    const nameInput = document.querySelector<HTMLInputElement>("#astrid-new-profile-name")!;
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
    await act(async () => {
      setValue.call(nameInput, "Robin");
      nameInput.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await act(async () => {
      document
        .querySelector<HTMLButtonElement>('.astrid-new-profile button[type="submit"]')!
        .click();
    });
    // Native answers "needs the primary's PIN": the prompt appears naming Laura.
    const needsPIN = { ...state, managerPINProfileID: "p-owner" };
    await h.answer(needsPIN, Commands.profileCreate);
    const prompt = document.querySelector(".astrid-manager-pin");
    expect(prompt).toBeTruthy();
    expect(prompt?.textContent).toContain("Enter Laura's PIN");
    // Enter the PIN: the server accepts it, then the create is replayed.
    const pinInput = document.querySelector<HTMLInputElement>("#astrid-manager-pin-input")!;
    await act(async () => {
      setValue.call(pinInput, "1234");
      pinInput.dispatchEvent(new Event("input", { bubbles: true }));
    });
    await act(async () => {
      prompt!.querySelector<HTMLButtonElement>('button[type="submit"]')!.click();
    });
    await h.answer({ ...state, managerPINProfileID: undefined }, Commands.profileSubmitManagerPIN);
    // The stored create is sent again, now without the PIN prompt.
    const creates = h.posts.filter((p) => p.command === Commands.profileCreate);
    expect(creates.length).toBe(2);
    expect(creates[creates.length - 1]?.payload).toEqual({ name: "Robin", isChild: false });
    // It fades out first, deaf to input, and then goes.
    expect(
      document.querySelector(".astrid-manager-pin")!.closest("[data-closing][inert]"),
    ).toBeTruthy();
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, DIALOG_CLOSE_MS + 40));
    });
    expect(document.querySelector(".astrid-manager-pin")).toBeNull();
    h.cleanup();
  });

  it("describes a profile's secondary line only when there is something to say", () => {
    const plain = { id: "p", name: "Alex", hasPIN: false, isChild: false, isPrimary: false };
    expect(profileSecondary(plain, undefined)).toBeUndefined();
    expect(profileSecondary(plain, "pending")).toBe("Signing in…");
    expect(profileSecondary(plain, "signedIn")).toBe("Signed in");
    expect(profileSecondary({ ...plain, isChild: true, hasPIN: true }, undefined)).toBe(
      "Child profile · PIN protected",
    );
  });

  it("marks the currently signed-in profile with a quiet indicator", async () => {
    const h = mount(pickerState({ activeProfileID: "p-alex" }));
    await h.render();
    await h.answer(pickerState({ activeProfileID: "p-alex" }), Commands.profileList);
    const tiles = document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile");
    // Only the signed-in profile is marked: ring/active state, check and label.
    expect(tiles[0]!.getAttribute("data-signed-in")).toBeNull();
    expect(tiles[2]!.getAttribute("data-signed-in")).toBe("true");
    expect(tiles[2]!.getAttribute("data-active")).toBe("true");
    expect(tiles[2]!.getAttribute("aria-current")).toBe("true");
    expect(tiles[2]!.getAttribute("aria-label")).toBe("Alex, signed in");
    expect(tiles[2]!.querySelector(".astrid-profile-tile__meta")?.textContent).toBe("Signed in");
    expect(tiles[2]!.querySelector(".astrid-profile-tile__check")).toBeTruthy();
    h.cleanup();
  });

  it("moves the indicator to the profile being chosen and back if the PIN is cancelled", async () => {
    const signedIn = pickerState({ activeProfileID: "p-alex" });
    const h = mount(signedIn);
    await h.render();
    await h.answer(signedIn, Commands.profileList);
    // Pick the locked profile: the ring moves to Sam while its PIN prompt opens.
    await act(async () => {
      document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile")[1]!.click();
    });
    const unlocking = pickerState({ activeProfileID: "p-alex", unlockingProfileID: "p-sam" });
    await h.answer(unlocking, Commands.profileSelect);
    let tiles = document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile");
    expect(tiles[1]!.getAttribute("data-active")).toBe("true");
    expect(tiles[1]!.querySelector(".astrid-profile-tile__meta")?.textContent).toBe(
      "Signing in… · Child profile",
    );
    expect(tiles[2]!.getAttribute("data-active")).toBeNull();
    expect(tiles[2]!.getAttribute("data-signed-in")).toBeNull();
    // Cancel: the signed-in profile is marked again.
    await act(async () => {
      document
        .querySelector<HTMLButtonElement>(".astrid-profile-pin button[type='button']")!
        .click();
    });
    await h.answer(pickerState({ activeProfileID: "p-alex" }), Commands.profileCancelPIN);
    tiles = document.querySelectorAll<HTMLButtonElement>(".astrid-profile-tile");
    expect(tiles[2]!.getAttribute("data-signed-in")).toBe("true");
    expect(tiles[2]!.getAttribute("data-active")).toBe("true");
    h.cleanup();
  });
});

describe("EditProfileDialog", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("renders the name, child switch, PIN field and preset profile photos, and saves only the edited fields", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    let saved: Record<string, unknown> | undefined;
    await act(async () => {
      root.render(
        <EditProfileDialog
          profile={{ id: "p-sam", name: "Sam", hasPIN: false, isChild: false, isPrimary: false }}
          pinLength={4}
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
          busy={false}
          onCancel={() => {}}
          onSave={(changes) => {
            saved = changes;
          }}
        />,
      );
    });
    const html = document.body.innerHTML;
    expect(html).toContain("Profile name");
    expect(html).toContain("Child profile");
    expect(html).toContain('role="switch"');
    expect(html).toContain("PIN");
    expect(html).toContain("cow");
    // Choose a preset profile photo and toggle the child switch, then save.
    const preset = document.querySelector<HTMLButtonElement>(".astrid-edit-profile__photo")!;
    await act(async () => {
      preset.click();
    });
    expect(preset.getAttribute("aria-pressed")).toBe("true");
    const toggle = document.querySelector<HTMLButtonElement>('[role="switch"]')!;
    await act(async () => {
      toggle.click();
    });
    const save = document.querySelector<HTMLButtonElement>('button[type="submit"]')!;
    await act(async () => {
      save.click();
    });
    expect(saved).toEqual({ isChild: true, profilePhotoPreset: "farm-cow" });
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
