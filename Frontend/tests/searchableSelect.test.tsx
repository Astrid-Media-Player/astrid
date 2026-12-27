import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  filterSearchableOptions,
  SearchableSelect,
  type SearchableSelectOption,
} from "../src/components/forms/SearchableSelect";
import { Tooltip } from "../src/components/common/Tooltip";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const OPTIONS: SearchableSelectOption[] = [
  { value: "apple", label: "Apple", detail: "Red fruit" },
  { value: "banana", label: "Banana", detail: "Yellow fruit" },
  { value: "cherry", label: "Cherry", detail: "Stone fruit", disabled: true },
  { value: "date", label: "Date", keywords: ["palm"] },
];

function mount(options: readonly SearchableSelectOption[] = OPTIONS, initial = "apple") {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  let value = initial;
  const onChange = vi.fn((next: string) => {
    value = next;
    render();
  });
  const render = () =>
    act(() => {
      root.render(
        <SearchableSelect label="Fruit" value={value} options={options} onChange={onChange} />,
      );
    });
  render();
  return {
    container,
    root,
    onChange,
    trigger: () =>
      container.querySelector<HTMLButtonElement>(".astrid-searchable-select__trigger")!,
    input: () =>
      document.querySelector<HTMLInputElement>(".astrid-searchable-select__search input"),
    menu: () => document.querySelector<HTMLElement>(".astrid-searchable-select-menu"),
    options: () => Array.from(document.querySelectorAll<HTMLElement>('[role="option"]')),
    cleanup: () => {
      act(() => root.unmount());
      document.body.innerHTML = "";
    },
  };
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("SearchableSelect", () => {
  it("filters options and clears the search with the little x button", () => {
    const view = mount();
    expect(view.trigger().textContent).toContain("Apple");

    act(() => view.trigger().click());
    expect(view.menu()).not.toBeNull();
    expect(view.options()).toHaveLength(4);
    expect(document.activeElement).toBe(view.input());
    expect(document.querySelector(".astrid-searchable-select__search button")).toBeNull();

    const search = view.input()!;
    act(() => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(search, "yellow");
      search.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(view.options().map((option) => option.textContent)).toEqual(["BananaYellow fruit"]);
    expect(document.querySelector(".astrid-searchable-select__search button")).not.toBeNull();

    act(() => {
      document
        .querySelector<HTMLButtonElement>(".astrid-searchable-select__search button")!
        .click();
    });
    expect(view.input()?.value).toBe("");
    expect(view.options()).toHaveLength(4);
    expect(document.activeElement).toBe(view.input());

    act(() => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(view.input()!, "palm");
      view.input()!.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(view.options().map((option) => option.textContent)).toEqual(["Date"]);
    act(() => view.options()[0]!.click());
    expect(view.onChange).toHaveBeenCalledWith("date");
    expect(view.menu()).toBeNull();
    expect(document.activeElement).toBe(view.trigger());

    view.cleanup();
  });

  it("shows an empty state and supports keyboard selection skipping disabled options", () => {
    const view = mount(OPTIONS, "");
    expect(view.trigger().textContent).toContain("Select an option");
    act(() => view.trigger().click());

    const search = view.input()!;
    act(() => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(search, "zzz");
      search.dispatchEvent(new Event("input", { bubbles: true }));
    });
    expect(view.menu()?.querySelector(".astrid-searchable-select__empty")?.textContent).toBe(
      "No matches",
    );

    act(() => {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
      setter.call(search, "");
      search.dispatchEvent(new Event("input", { bubbles: true }));
    });
    // First enabled option is active on open; ArrowDown moves through the list
    // and skips the disabled Cherry option.
    act(() => {
      search.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true }));
    });
    act(() => {
      search.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true }));
    });
    act(() => {
      search.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));
    });
    expect(view.onChange).toHaveBeenCalledWith("date");
    expect(view.menu()).toBeNull();

    act(() => view.trigger().click());
    act(() => {
      view.input()!.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    });
    expect(view.menu()).toBeNull();
    expect(document.activeElement).toBe(view.trigger());
    view.cleanup();
  });

  it("closes on an outside press and marks the popup as dark inside a sheet", () => {
    const sheet = document.createElement("div");
    sheet.className = "astrid-settings-overlay";
    document.body.appendChild(sheet);
    const container = document.createElement("div");
    sheet.appendChild(container);
    const root = createRoot(container);
    const onChange = vi.fn();
    act(() => {
      root.render(
        <SearchableSelect
          aria-label="Pick one"
          value="apple"
          options={OPTIONS}
          onChange={onChange}
        />,
      );
    });
    const trigger = container.querySelector<HTMLButtonElement>(
      ".astrid-searchable-select__trigger",
    )!;
    act(() => trigger.click());
    const menu = document.querySelector<HTMLElement>(".astrid-searchable-select-menu");
    expect(menu?.getAttribute("data-dark-container")).toBe("true");
    act(() => {
      document.body.dispatchEvent(new MouseEvent("pointerdown", { bubbles: true }));
    });
    expect(document.querySelector(".astrid-searchable-select-menu")).toBeNull();
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("matches labels, details and keywords case-insensitively", () => {
    expect(filterSearchableOptions(OPTIONS, "  FRUIT ").map((option) => option.value)).toEqual([
      "apple",
      "banana",
      "cherry",
    ]);
    expect(filterSearchableOptions(OPTIONS, "PALM").map((option) => option.value)).toEqual([
      "date",
    ]);
    expect(filterSearchableOptions(OPTIONS, "")).toHaveLength(4);
  });

  it("works as a Tooltip trigger", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => {
      root.render(
        <Tooltip label="Fruit picker">
          <SearchableSelect value="apple" options={OPTIONS} onChange={() => {}} />
        </Tooltip>,
      );
    });
    const trigger = container.querySelector<HTMLButtonElement>(
      ".astrid-searchable-select__trigger",
    )!;
    act(() => {
      trigger.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    });
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 400));
    });
    expect(document.querySelector(".astrid-tooltip-pill")?.textContent).toBe("Fruit picker");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
