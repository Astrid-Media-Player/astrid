import { act, useState } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, describe, expect, it, vi } from "vitest";
import { FilterToolbar, type FilterField } from "../src/components/filters/FilterToolbar";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

type Values = Record<string, string | undefined>;
let root: Root;
let container: HTMLDivElement;
const onChange = vi.fn();

function Page({ initial }: { initial: Values }) {
  const [values, setValues] = useState(initial);
  const field = (id: string, label: string, options: string[]): FilterField => ({
    id,
    label,
    value: values[id],
    options: options.map((value) => ({ value, label: value })),
    anyLabel: "Any",
    onChange: (value) => {
      onChange(id, value);
      setValues((current) => ({ ...current, [id]: value }));
    },
  });
  return (
    <FilterToolbar
      label="Filters for this page"
      filters={[field("genre", "Genre", ["Comedy", "Drama", "Horror"])]}
      moreFilters={[
        field("rating", "Rating", ["PG", "R"]),
        field("audio", "Audio", ["English", "French"]),
      ]}
      onClear={() => setValues({})}
      onResetMore={() => setValues(({ genre }) => ({ genre }))}
    />
  );
}

function show(initial: Values = {}) {
  container = document.body.appendChild(document.createElement("div"));
  root = createRoot(container);
  act(() => root.render(<Page initial={initial} />));
}

const named = (name: string) =>
  document.querySelector<HTMLButtonElement>(`button[aria-label="${name}"]`)!;
const button = (text: string) =>
  [...document.querySelectorAll("button")].find((element) => element.textContent === text)!;
const chips = () =>
  [...container.querySelectorAll(".astrid-filter-chip")].map((chip) => chip.textContent);
const panel = () => document.querySelector<HTMLElement>('[role="dialog"]');
const list = () => document.querySelector<HTMLElement>('[role="listbox"]');
const press = (element: HTMLElement) => act(() => element.click());
const key = (name: string) =>
  act(() => {
    document.activeElement!.dispatchEvent(
      new KeyboardEvent("keydown", { key: name, bubbles: true, cancelable: true }),
    );
  });
const pick = (text: string) =>
  press(
    [...document.querySelectorAll<HTMLElement>('[role="option"]')].find(
      (option) => option.textContent === text,
    )!,
  );

afterEach(() => {
  act(() => root.unmount());
  document.body.innerHTML = "";
  onChange.mockReset();
});

describe("FilterToolbar", () => {
  it("marks a filter as on and names its value in a chip that removes it", () => {
    show();
    expect(named("Genre").dataset.active).toBeUndefined();
    expect(chips()).toEqual([]);
    press(named("Genre"));
    pick("Drama");
    expect(chips()).toEqual(["Genre: Drama"]);
    const genre = named("Genre: Drama");
    expect(genre.dataset.active).toBe("true");
    expect(genre.textContent).toBe("Genre");

    press(named("Remove Genre: Drama"));
    expect(onChange).toHaveBeenLastCalledWith("genre", undefined);
    expect(chips()).toEqual([]);
    expect(document.activeElement).toBe(named("Genre"));
  });

  it("clears every filter at once, or only the grouped ones", () => {
    show({ genre: "Drama", rating: "PG", audio: "French" });
    expect(chips()).toEqual(["Genre: Drama", "Rating: PG", "Audio: French"]);
    press(named("Filters, 2 active"));
    press(button("Reset"));
    expect(chips()).toEqual(["Genre: Drama"]);
    press(button("Clear all"));
    expect(chips()).toEqual([]);
    expect(document.querySelector('[aria-label="Active filters"]')).toBeNull();
  });

  it("keeps the grouped filters open while several are chosen", () => {
    show();
    press(named("Filters"));
    expect(document.activeElement).toBe(named("Rating: Any"));
    press(named("Rating: Any"));
    act(() => {
      list()!.dispatchEvent(new MouseEvent("pointerdown", { bubbles: true }));
    });
    pick("PG");
    expect(list()).toBeNull();
    // Results that change behind the panel can scroll the page.
    act(() => {
      window.dispatchEvent(new Event("scroll"));
    });
    expect(panel()).not.toBeNull();
    press(named("Audio: Any"));
    pick("French");
    expect(chips()).toEqual(["Rating: PG", "Audio: French"]);
    act(() => {
      document.body.dispatchEvent(new MouseEvent("pointerdown", { bubbles: true }));
    });
    expect(panel()).toBeNull();
  });

  it("closes one layer for each Escape and returns focus to its button", () => {
    show();
    press(named("Filters"));
    press(named("Rating: Any"));
    key("Escape");
    expect(list()).toBeNull();
    expect(panel()).not.toBeNull();
    expect(document.activeElement).toBe(named("Rating: Any"));
    key("Escape");
    expect(panel()).toBeNull();
    expect(document.activeElement).toBe(named("Filters"));
  });

  it("works from the keyboard, by arrows or by typing a letter", () => {
    show();
    named("Genre").focus();
    key("ArrowDown");
    expect(document.activeElement).toBe(list());
    key("h");
    key("Enter");
    expect(chips()).toEqual(["Genre: Horror"]);
    key("ArrowDown");
    key("ArrowUp");
    key(" ");
    expect(chips()).toEqual(["Genre: Drama"]);
  });

  it("keeps a chosen value the server no longer lists", () => {
    show({ genre: "Western" });
    expect(chips()).toEqual(["Genre: Western"]);
    press(named("Genre: Western"));
    expect(list()!.querySelector('[aria-selected="true"]')?.textContent).toBe("Western");
  });
});
