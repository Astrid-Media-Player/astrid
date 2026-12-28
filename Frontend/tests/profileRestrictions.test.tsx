import { afterEach, describe, expect, it } from "vitest";
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { ToastHost } from "../src/components/common/Toast";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import { DIALOG_CLOSE_MS } from "../src/hooks/useDialogTransition";
import type {
  BridgeRequest,
  HouseholdRestrictionsPayload,
  ProfilePickerState,
} from "../src/bridge/types";
import { ProfilePickerScreen } from "../src/features/profiles/ProfilePickerScreen";
import { restrictions } from "./restrictionsFixture";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let root: Root;

afterEach(() => {
  // A saved dialog is still fading out. Left mounted, its timer can fire after
  // jsdom is torn down and fail the run with "window is not defined".
  act(() => root.unmount());
  document.body.innerHTML = "";
});

const picker: ProfilePickerState = {
  schema: "profiles.state.v1",
  stage: "choosing",
  accountName: "laura",
  profiles: [
    { id: "p-owner", name: "Laura", hasPIN: true, isChild: false, isPrimary: true },
    { id: "p-sam", name: "Sam", hasPIN: false, isChild: true, isPrimary: false },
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
};

const loaded: HouseholdRestrictionsPayload = {
  picker,
  profileID: "p-sam",
  restrictions: restrictions({ maxAdvisoryAge: 13, requireAdvisoryAge: true }),
  libraries: [
    { id: "1", name: "Movies", type: "movies" },
    { id: "2", name: "Kids", type: "movies" },
  ],
};

/** Opens Restrictions from Sam's menu; `answers` are used once each, in order. */
async function open(answers: Partial<Record<string, unknown[]>>) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const result = answers[request.command]?.shift() ?? picker;
    receive({ id: request.id, ok: true, result });
  });
  root = createRoot(document.body.appendChild(document.createElement("div")));
  await act(async () =>
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <ProfilePickerScreen />
        <ToastHost />
      </BridgeProvider>,
    ),
  );
  await act(async () => {
    document
      .querySelectorAll(".astrid-profile-tile__more")[1]!
      .dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, clientX: 9, clientY: 9 }));
  });
  await act(async () => {
    [...document.querySelectorAll<HTMLButtonElement>(".astrid-context-menu__item")]
      .find((item) => item.textContent === "Restrictions…")!
      .click();
  });
  return posts;
}

const dialog = () => document.querySelector(".astrid-profile-restrictions");
const save = () => dialog()!.querySelector<HTMLButtonElement>('button[type="submit"]')!;
const toggle = (label: string) =>
  act(async () =>
    dialog()!.querySelector<HTMLButtonElement>(`[role="switch"][aria-label="${label}"]`)!.click(),
  );
const type = (selector: string, value: string) =>
  act(async () => {
    const input = document.querySelector<HTMLInputElement>(selector)!;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
const sentUpdate = (posts: BridgeRequest[]) =>
  posts.find((post) => post.command === Commands.profileUpdate)?.payload;

describe("household restrictions", () => {
  it("sends only what changed, for the chosen profile", async () => {
    const posts = await open({ [Commands.profileRestrictions]: [loaded] });
    expect(dialog()?.textContent).toContain("Restrictions for Sam");
    expect(save().disabled).toBe(true);

    await toggle("Limit libraries");
    expect(dialog()?.textContent).toContain("won't see anything");
    await toggle("Show Kids");
    // Turned off and on again: not a change.
    await toggle("Allow requests");
    await toggle("Allow requests");
    await act(async () => save().click());

    expect(sentUpdate(posts)).toEqual({
      profileID: "p-sam",
      libraryRestrictionsEnabled: true,
      allowedLibraryIDs: ["2"],
    });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, DIALOG_CLOSE_MS + 40));
    });
    expect(dialog()).toBeNull();
  });

  it("can save tags without leaving the field, and keeps a comma being typed", async () => {
    const posts = await open({ [Commands.profileRestrictions]: [loaded] });
    await type("#astrid-profile-excluded-tags", "gore, ");
    expect(document.querySelector<HTMLInputElement>("#astrid-profile-excluded-tags")!.value).toBe(
      "gore, ",
    );
    await type("#astrid-profile-excluded-tags", "gore, horror");
    expect(save().disabled).toBe(false);
    await act(async () => save().click());
    expect(sentUpdate(posts)).toEqual({ profileID: "p-sam", excludedTags: ["gore", "horror"] });
  });

  it("asks for the primary profile's PIN, then opens", async () => {
    const locked = { ...loaded, restrictions: undefined, libraries: [] };
    const posts = await open({
      [Commands.profileRestrictions]: [
        { ...locked, picker: { ...picker, managerPINProfileID: "p-owner" } },
        loaded,
      ],
    });
    expect(dialog()).toBeNull();
    await type("#astrid-manager-pin-input", "1234");
    await act(async () =>
      document
        .querySelector<HTMLButtonElement>('.astrid-manager-pin button[type="submit"]')!
        .click(),
    );
    expect(posts.filter((post) => post.command === Commands.profileRestrictions)).toHaveLength(2);
    expect(dialog()).not.toBeNull();
  });

  it("keeps the edits and says why when a save is refused", async () => {
    await open({
      [Commands.profileRestrictions]: [loaded],
      [Commands.profileUpdate]: [{ ...picker, errorMessage: "Not allowed" }],
    });
    await toggle("Allow requests");
    await act(async () => save().click());
    expect(dialog()?.textContent).toContain("Not allowed");
    expect(save().disabled).toBe(false);
  });

  it("explains a failed read instead of opening empty", async () => {
    await open({
      [Commands.profileRestrictions]: [
        { ...loaded, restrictions: undefined, picker: { ...picker, errorMessage: "Server busy" } },
      ],
    });
    expect(dialog()).toBeNull();
    expect(document.body.textContent).toContain("Server busy");
  });
});
