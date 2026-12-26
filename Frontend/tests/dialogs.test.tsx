import { afterEach, describe, expect, it, vi } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { Commands } from "../src/bridge/types";
import { ConfirmDialog } from "../src/components/common/ConfirmDialog";
import { NewProfileDialog, NewProfileTile } from "../src/features/profiles/ProfilePickerScreen";

// The shared confirmation dialog: a centred icon, a title, and two equal
// full-width buttons with Cancel on the left and the destructive action on
// the right. The profile picker's add-profile tile and dialog use the same
// shape. The dialogs portal to the document body, so they are rendered into a
// real root rather than with the server renderer.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const mountedRoots = new Map<ReturnType<typeof createRoot>, HTMLElement>();

function render(element: React.ReactElement) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  mountedRoots.set(root, container);
  act(() => {
    root.render(element);
  });
}

function bodyText(): string {
  return document.body.innerHTML;
}

afterEach(() => {
  act(() => {
    for (const root of mountedRoots.keys()) root.unmount();
  });
  for (const container of mountedRoots.values()) container.remove();
  mountedRoots.clear();
  vi.useRealTimers();
});

describe("ConfirmDialog", () => {
  it("puts Cancel on the left and the destructive action on the right", () => {
    render(
      <ConfirmDialog
        title="Sign out?"
        message="You'll need to sign in again."
        icon="signOut"
        destructive
        confirmLabel="Sign out"
        onCancel={() => {}}
        onConfirm={() => {}}
      />,
    );
    const html = bodyText();
    const cancel = html.indexOf(">Cancel<");
    const confirm = html.indexOf(">Sign out<");
    expect(html).toContain("astrid-confirm__icon");
    expect(html).toContain('role="alertdialog"');
    expect(cancel).toBeGreaterThan(-1);
    expect(confirm).toBeGreaterThan(cancel);
    expect(html.match(/astrid-confirm__button/g)?.length).toBe(2);
    expect(html).toContain('data-variant="destructive"');
  });

  it("animates in: mounts hidden then flips data-open on the next frame", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    mountedRoots.set(root, container);
    await act(async () => {
      root.render(
        <ConfirmDialog
          title="Delete?"
          confirmLabel="Delete"
          destructive
          onCancel={() => {}}
          onConfirm={() => {}}
        />,
      );
    });
    const backdrop = document.querySelector(".astrid-dialog-backdrop");
    expect(backdrop).toBeTruthy();
    // The backdrop/dialog CSS transitions from hidden to open; the state that
    // drives it is set on the animation frame after mount.
    await act(async () => {
      await new Promise((resolve) => window.requestAnimationFrame(() => resolve(undefined)));
    });
    expect(backdrop?.hasAttribute("data-open")).toBe(true);
  });

  it("uses a primary button for a non-destructive confirmation", () => {
    render(
      <ConfirmDialog
        title="Continue?"
        confirmLabel="Continue"
        onCancel={() => {}}
        onConfirm={() => {}}
      />,
    );
    const html = bodyText();
    expect(html).toContain('data-variant="primary"');
    expect(html).not.toContain('data-variant="destructive"');
  });

  it("calls onCancel when Escape is pressed, after the exit transition", async () => {
    vi.useFakeTimers();
    let cancelled = false;
    render(
      <ConfirmDialog
        title="Sign out?"
        confirmLabel="Sign out"
        onCancel={() => {
          cancelled = true;
        }}
        onConfirm={() => {}}
      />,
    );
    await act(async () => {
      vi.advanceTimersByTime(20);
    });
    act(() => {
      window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    // The exit transition plays first: the dialog is marked closing and the
    // caller's handler runs when it finishes.
    const backdrop = document.querySelector(".astrid-dialog-backdrop");
    expect(backdrop?.hasAttribute("data-closing")).toBe(true);
    expect(cancelled).toBe(false);
    act(() => {
      vi.advanceTimersByTime(300);
    });
    expect(cancelled).toBe(true);
  });
});

describe("New profile", () => {
  it("names the profile.create command", () => {
    expect(Commands.profileCreate).toBe("profile.create");
  });

  it("keeps the add-profile action text-only", () => {
    render(<NewProfileTile disabled={false} onSelect={() => {}} />);
    const html = bodyText();
    expect(html).toContain("astrid-profile-tile--new");
    expect(html).toContain("astrid-profile-photo--new");
    expect(html).toContain("Add profile");
    expect(html).not.toContain("<svg");
  });

  it("asks for a name and whether the profile is a child", () => {
    render(<NewProfileDialog busy={false} onCancel={() => {}} onCreate={() => {}} />);
    const html = bodyText();
    expect(html).toContain("New profile");
    expect(html).toContain("Profile name");
    expect(html).toContain("Child profile");
    expect(html).toContain('role="switch"');
    expect(html).toContain("Create profile");
  });
});
