import { act, useRef, useState } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { CatalogCardPayload } from "../src/bridge/types";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Button } from "../src/components/common/Button";
import { ConfirmDialog } from "../src/components/common/ConfirmDialog";
import { StateView } from "../src/components/common/StateView";
import { Switch } from "../src/components/common/Switch";
import { SwitchRow } from "../src/components/common/SwitchRow";
import { Tabs } from "../src/components/common/Tabs";
import { ToastHost } from "../src/components/common/Toast";
import { showToast, currentToasts } from "../src/components/common/toasts";
import { Input, Select } from "../src/components/forms/Input";
import { SearchableSelect } from "../src/components/forms/SearchableSelect";
import { PosterCard } from "../src/components/media/PosterCard";
import { ContextMenu } from "../src/components/menus/ContextMenu";
import { SettingsRow } from "../src/features/settings/SettingsRow";
import { useFocusRestoration } from "../src/hooks/useFocusRestoration";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

let container: HTMLElement;
let root: Root;
const show = (element: React.ReactElement) => act(() => root.render(element));
const $ = <T extends HTMLElement = HTMLElement>(selector: string) =>
  document.querySelector<T>(selector)!;
const press = (key: string, init: KeyboardEventInit = {}) =>
  act(() => {
    document.activeElement!.dispatchEvent(
      new KeyboardEvent("keydown", { key, bubbles: true, cancelable: true, ...init }),
    );
  });
const describedBy = (element: HTMLElement) =>
  (element.getAttribute("aria-describedby") ?? "")
    .split(" ")
    .map((id) => document.getElementById(id)?.textContent)
    .join(" ");

beforeEach(() => {
  container = document.body.appendChild(document.createElement("div"));
  root = createRoot(container);
});
afterEach(() => {
  act(() => root.unmount());
  document.body.replaceChildren();
  vi.useRealTimers();
});

describe("dialogs", () => {
  function Opener() {
    const [open, setOpen] = useState(false);
    return (
      <>
        <button type="button" id="opener" onClick={() => setOpen(true)}>
          Open
        </button>
        {open ? (
          <ConfirmDialog
            title="Delete?"
            message="It cannot be undone."
            confirmLabel="Delete"
            onCancel={() => setOpen(false)}
            onConfirm={() => {}}
          />
        ) : null}
      </>
    );
  }

  it("include notification controls in the frontmost dialog's tab order", () => {
    show(
      <>
        <Opener />
        <ToastHost />
      </>,
    );
    act(() => $("#opener").click());
    act(() => showToast({ message: "Could not save.", tone: "error" }));
    const buttons = document.querySelectorAll<HTMLButtonElement>(".astrid-confirm button");
    const last = buttons[buttons.length - 1]!;
    act(() => last.focus());
    press("Tab");
    expect(document.activeElement).toBe($(".astrid-toast__close"));
    press("Tab", { shiftKey: true });
    expect(document.activeElement).toBe(last);
  });

  it("return focus to the control that opened them", () => {
    vi.useFakeTimers();
    show(<Opener />);
    act(() => $("#opener").focus());
    act(() => $("#opener").click());
    expect($(".astrid-confirm").contains(document.activeElement)).toBe(true);
    expect(describedBy($(".astrid-confirm"))).toBe("It cannot be undone.");
    press("Escape");
    act(() => void vi.runAllTimers());
    expect(document.querySelector(".astrid-confirm")).toBeNull();
    expect(document.activeElement).toBe($("#opener"));
  });
});

describe("controls that turn off while they work", () => {
  it("keep keyboard focus and ignore input", () => {
    const click = vi.fn();
    const change = vi.fn();
    const both = (busy: boolean) => (
      <>
        <Button disabled={busy} onClick={click}>
          Save
        </Button>
        <Switch checked={false} disabled={busy} label="Alerts" onChange={change} />
      </>
    );
    show(both(false));
    act(() => $(".astrid-button").focus());
    show(both(true));
    const button = $<HTMLButtonElement>(".astrid-button");
    expect(button.disabled).toBe(false);
    expect(button.getAttribute("aria-disabled")).toBe("true");
    act(() => button.click());
    expect(click).not.toHaveBeenCalled();
    // The control beside it never had focus, so it is simply off.
    expect($<HTMLButtonElement>(".astrid-switch").disabled).toBe(true);

    act(() => button.blur());
    expect(button.disabled).toBe(true);
    show(both(false));
    act(() => button.click());
    expect(click).toHaveBeenCalledOnce();
  });
});

describe("names and descriptions", () => {
  it("read a row's explanation with its control", () => {
    show(
      <>
        <SwitchRow title="Share" detail="Others can see it." checked onChange={() => {}} />
        <SettingsRow label="Alerts" details={<span>When downloads finish.</span>}>
          <Switch checked label="Alerts" onChange={() => {}} />
        </SettingsRow>
      </>,
    );
    const [share, alerts] = Array.from(document.querySelectorAll<HTMLElement>("[role=switch]"));
    expect(describedBy(share!)).toBe("Others can see it.");
    expect(describedBy(alerts!)).toBe("When downloads finish.");
  });

  it("tie a field to its label and hint without an id", () => {
    show(<Input label="Name" hint="Enter a name." invalid />);
    const input = $<HTMLInputElement>("input");
    expect($<HTMLLabelElement>("label").htmlFor).toBe(input.id);
    expect(input.id).not.toBe("");
    expect(describedBy(input)).toBe("Enter a name.");
  });

  it("say what a searchable list is set to, and open it as a modal of its own", () => {
    show(
      <SearchableSelect
        aria-label="Genre"
        value="drama"
        options={[
          { value: "comedy", label: "Comedy" },
          { value: "drama", label: "Drama" },
        ]}
        onChange={() => {}}
      />,
    );
    const trigger = $<HTMLButtonElement>(".astrid-searchable-select__trigger");
    expect(trigger.getAttribute("aria-label")).toBe("Genre: Drama");
    act(() => trigger.click());
    const popup = $(".astrid-searchable-select-menu");
    expect(popup.getAttribute("role")).toBe("dialog");
    expect(popup.getAttribute("aria-modal")).toBe("true");
    expect(popup.contains(document.activeElement)).toBe(true);
  });

  it("speak a select's options as the arrow keys reach them", () => {
    show(
      <Select aria-label="Sort" value="a" onChange={() => {}}>
        <option value="a">Title</option>
        <option value="b">Year</option>
      </Select>,
    );
    act(() => $("select").focus());
    press("ArrowDown");
    press("ArrowDown");
    expect($("[aria-live]").textContent).toBe("Year, 2 of 2");
    press("Escape");
    expect($("[aria-live]").textContent).toBe("");
  });

  it("announce a failure and give it a heading", () => {
    show(<StateView icon="warning" title="Unable to load" retry={() => {}} />);
    expect($("[role=alert] h2").textContent).toBe("Unable to load");
  });
});

describe("tabs", () => {
  it("are one stop, with arrows between them", () => {
    const change = vi.fn();
    const items = ["one", "two", "three"].map((id) => ({ id, label: id, panelID: `p-${id}` }));
    show(<Tabs items={items} value="two" onChange={change} ariaLabel="Views" />);
    const tabs = Array.from(document.querySelectorAll<HTMLElement>("[role=tab]"));
    expect(tabs.map((tab) => tab.tabIndex)).toEqual([-1, 0, -1]);
    expect(tabs.map((tab) => tab.getAttribute("aria-controls"))).toEqual([null, "p-two", null]);
    act(() => tabs[1]!.focus());
    press("ArrowRight");
    expect(document.activeElement).toBe(tabs[2]);
    press("ArrowRight");
    expect(document.activeElement).toBe(tabs[0]);
    press("End");
    expect(document.activeElement).toBe(tabs[2]);
    expect(change).not.toHaveBeenCalled();
  });
});

describe("context menus", () => {
  it("open from the keyboard, move with the arrows and give focus back", () => {
    const select = vi.fn();
    show(
      <ContextMenu
        items={[
          { id: "play", label: "Play" },
          { id: "edit", label: "Edit" },
          { id: "off", label: "Off", disabled: true },
        ]}
        onSelect={select}
      >
        <button type="button" id="card">
          Card
        </button>
      </ContextMenu>,
    );
    act(() => $("#card").focus());
    press("Enter", { ctrlKey: true });
    expect(document.activeElement?.textContent).toBe("Play");
    press("ArrowUp");
    expect(document.activeElement?.textContent).toBe("Edit");
    press("p");
    expect(document.activeElement?.textContent).toBe("Play");
    press("Escape");
    expect(document.querySelector("[role=menu]")).toBeNull();
    expect(document.activeElement).toBe($("#card"));

    press("F10", { shiftKey: true });
    act(() => (document.activeElement as HTMLElement).click());
    expect(select).toHaveBeenCalledWith("play");
  });
});

describe("cards", () => {
  const card = (overrides: Partial<CatalogCardPayload>): CatalogCardPayload =>
    ({
      id: "a",
      kind: "movie",
      title: "Heat",
      headline: "Heat",
      overview: "",
      genres: [],
      isSeries: false,
      isDirectlyPlayable: true,
      isPlayable: true,
      isWatched: false,
      isInWatchlist: false,
      ...overrides,
    }) as CatalogCardPayload;
  const showCard = (overrides: Partial<CatalogCardPayload>) =>
    show(
      <BridgeProvider bridge={new BridgeClient(createShim(() => {}).bridge)}>
        <PosterCard card={card(overrides)} onOpen={() => {}} onPlay={() => {}} />
      </BridgeProvider>,
    );

  it("say in words what is drawn on the artwork", () => {
    showCard({ progress: 0.45 });
    expect(describedBy($(".astrid-poster-card__open"))).toBe("Movie, 45% watched");
    showCard({ isWatched: true });
    expect(describedBy($(".astrid-poster-card__open"))).toBe("Movie, Watched");
    showCard({ kind: "series", isSeries: true, unplayedCount: 3, watchedCount: 1 });
    expect(describedBy($(".astrid-poster-card__open"))).toBe("Series, 3 unwatched episodes");
  });

  it("distinguishes remakes and identifies the episode behind a series link", () => {
    for (const year of [1986, 1995]) {
      showCard({ year });
      expect(describedBy($(".astrid-poster-card__open"))).toBe(`Movie, ${year}`);
    }
    showCard({ kind: "episode", seriesID: "series", subtitle: "S2 E3 · Heatwave" });
    expect(describedBy($(".astrid-poster-card__open"))).toBe("Series, S2 E3 · Heatwave");
    showCard({ kind: "audiobook", subtitle: "Bill Buford" });
    expect(describedBy($(".astrid-poster-card__open"))).toBe("Audiobook, Bill Buford");
  });

  it("offer each action once, by name", () => {
    showCard({});
    const reachable = Array.from(document.querySelectorAll("button")).filter(
      (button) => button.tabIndex >= 0,
    );
    expect(reachable.map((button) => button.getAttribute("aria-label"))).toEqual([
      "Heat",
      "Play Heat",
    ]);
  });
});

describe("page changes", () => {
  function Pages({ page, cards = ["a", "b"] }: { page: string; cards?: string[] }) {
    const ref = useRef<HTMLElement>(null);
    useFocusRestoration(ref, page);
    return (
      <>
        <button type="button" id="sidebar">
          Sidebar
        </button>
        <main ref={ref} tabIndex={-1}>
          <div key={page}>
            {cards.map((id) => (
              <div key={id} data-card-id={id}>
                <button type="button" id={`${page}-${id}`}>
                  {id}
                </button>
              </div>
            ))}
          </div>
        </main>
      </>
    );
  }

  it("move focus to the new page, and back to the card once it has loaded", async () => {
    show(<Pages page="home" />);
    act(() => $("#home-b").focus());
    show(<Pages page="title" />);
    expect(document.activeElement).toBe($("main"));

    show(<Pages page="home" cards={[]} />);
    expect(document.activeElement).toBe($("main"));
    await act(async () => root.render(<Pages page="home" />));
    expect(document.activeElement).toBe($("#home-b"));
  });

  it("leave focus alone where it still stands", () => {
    show(<Pages page="home" />);
    act(() => $("#sidebar").focus());
    show(<Pages page="title" />);
    expect(document.activeElement).toBe($("#sidebar"));
  });
});

describe("toasts", () => {
  it("wait while they are being used", () => {
    vi.useFakeTimers();
    show(<ToastHost />);
    act(() => {
      showToast({ message: "Saved", tone: "success" });
    });
    act(() => $(".astrid-toast__close").focus());
    act(() => void vi.advanceTimersByTime(5000));
    expect(currentToasts()).toHaveLength(1);
    act(() => $(".astrid-toast__close").blur());
    act(() => void vi.advanceTimersByTime(10000));
    act(() => void vi.advanceTimersByTime(10000));
    expect(currentToasts()).toHaveLength(0);
  });
});
