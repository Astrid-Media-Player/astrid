import { useRef } from "react";
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, describe, expect, it } from "vitest";
import { ConfirmDialog } from "../src/components/common/ConfirmDialog";
import { SearchableSelect } from "../src/components/forms/SearchableSelect";
import { useFocusTrap } from "../src/hooks/useFocusTrap";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const roots: Root[] = [];

function mount(element: React.ReactElement): HTMLElement {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  roots.push(root);
  act(() => root.render(element));
  return container;
}

function pressTab(shiftKey = false): KeyboardEvent {
  const target = document.activeElement ?? window;
  const event = new KeyboardEvent("keydown", {
    key: "Tab",
    shiftKey,
    bubbles: true,
    cancelable: true,
  });
  act(() => {
    target.dispatchEvent(event);
  });
  return event;
}

function confirmButtons(index = 0): HTMLButtonElement[] {
  const dialog = document.querySelectorAll<HTMLElement>(".astrid-confirm")[index];
  return Array.from(dialog?.querySelectorAll<HTMLButtonElement>(".astrid-confirm__button") ?? []);
}

afterEach(() => {
  for (const root of roots.splice(0)) {
    act(() => root.unmount());
  }
  document.body.innerHTML = "";
});

describe("modal focus trap", () => {
  it("cycles Tab and Shift+Tab inside a dialog instead of the interface behind it", () => {
    const background = document.createElement("input");
    document.body.appendChild(background);
    mount(
      <ConfirmDialog
        title="Delete?"
        confirmLabel="Delete"
        destructive
        onCancel={() => {}}
        onConfirm={() => {}}
      />,
    );
    const [cancel, confirm] = confirmButtons();

    act(() => confirm!.focus());
    expect(pressTab().defaultPrevented).toBe(true);
    expect(document.activeElement).toBe(cancel);

    act(() => cancel!.focus());
    expect(pressTab(true).defaultPrevented).toBe(true);
    expect(document.activeElement).toBe(confirm);
  });

  it("brings focus into the dialog when Tab is pressed while focus is behind it", () => {
    const background = document.createElement("input");
    document.body.appendChild(background);
    mount(
      <ConfirmDialog
        title="Delete?"
        confirmLabel="Delete"
        onCancel={() => {}}
        onConfirm={() => {}}
      />,
    );
    const [cancel, confirm] = confirmButtons();

    act(() => background.focus());
    pressTab();
    expect(document.activeElement).toBe(cancel);

    act(() => background.focus());
    pressTab(true);
    expect(document.activeElement).toBe(confirm);
  });

  it("keeps only the frontmost dialog trapping focus", () => {
    mount(
      <ConfirmDialog
        title="Outer"
        confirmLabel="Outer confirm"
        onCancel={() => {}}
        onConfirm={() => {}}
      />,
    );
    mount(
      <ConfirmDialog
        title="Inner"
        confirmLabel="Inner confirm"
        onCancel={() => {}}
        onConfirm={() => {}}
      />,
    );
    const [outerCancel, outerConfirm] = confirmButtons(0);
    const [innerCancel, innerConfirm] = confirmButtons(1);

    act(() => innerConfirm!.focus());
    pressTab();
    expect(document.activeElement).toBe(innerCancel);

    act(() => roots[1]!.unmount());
    roots.splice(1, 1);
    document.querySelectorAll<HTMLElement>(".astrid-confirm")[1]?.remove();

    act(() => outerConfirm!.focus());
    pressTab();
    expect(document.activeElement).toBe(outerCancel);
  });

  it("skips hidden and disabled controls when wrapping", () => {
    function Fixture() {
      const ref = useRef<HTMLDivElement>(null);
      useFocusTrap(ref);
      return (
        <div>
          <input id="background" />
          <div ref={ref} role="dialog">
            <button type="button" id="first">
              First
            </button>
            <button type="button" id="hidden" style={{ display: "none" }}>
              Hidden
            </button>
            <button type="button" id="disabled" disabled>
              Disabled
            </button>
            <button type="button" id="last">
              Last
            </button>
            <button type="button" id="removed" tabIndex={-1}>
              Not tabbable
            </button>
          </div>
        </div>
      );
    }
    const container = mount(<Fixture />);
    const first = container.querySelector<HTMLButtonElement>("#first")!;
    const last = container.querySelector<HTMLButtonElement>("#last")!;

    act(() => last.focus());
    pressTab();
    expect(document.activeElement).toBe(first);

    act(() => first.focus());
    pressTab(true);
    expect(document.activeElement).toBe(last);
  });

  it("lets a portalled select menu close on Tab without escaping the dialog", () => {
    function Fixture() {
      const ref = useRef<HTMLDivElement>(null);
      useFocusTrap(ref);
      return (
        <div>
          <input id="background" />
          <div ref={ref} role="dialog">
            <SearchableSelect
              label="Provider"
              value="tmdb"
              options={[
                { value: "tmdb", label: "TMDB" },
                { value: "imdb", label: "IMDB" },
              ]}
              onChange={() => {}}
            />
            <button type="button">After</button>
          </div>
        </div>
      );
    }
    const container = mount(<Fixture />);
    const trigger = container.querySelector<HTMLButtonElement>(
      ".astrid-searchable-select__trigger",
    )!;
    act(() => trigger.click());
    expect(document.querySelector(".astrid-searchable-select-menu")).not.toBeNull();
    expect(document.activeElement?.className).toContain("astrid-searchable-select__search-input");

    pressTab();
    expect(document.querySelector(".astrid-searchable-select-menu")).toBeNull();
    expect(container.querySelector('[role="dialog"]')?.contains(document.activeElement)).toBe(true);
  });
});
