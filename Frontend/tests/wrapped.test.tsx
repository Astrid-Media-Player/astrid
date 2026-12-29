import { act, StrictMode, type ReactNode } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import wrappedFixture from "../../AstridTests/Fixtures/Wrapped/get_wrapped_ok.json";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import {
  Commands,
  Events,
  type BridgeRequest,
  type WrappedReport,
  type WrappedReportState,
} from "../src/bridge/types";
import { BrowseScreen } from "../src/features/home/BrowseScreen";
import { WrappedPresent, WrappedTakeover } from "../src/features/wrapped";
import { libraryTerms } from "../src/libraryTerms";
import { buildScenes, castOf } from "../src/features/wrapped/scenes";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

/** Silo's own fixture, in the camelCase the bridge carries. */
function fixture(): WrappedReport {
  return JSON.parse(
    JSON.stringify(wrappedFixture).replace(/"(\w+)":/g, (_match, key: string) => {
      return `"${key.replace(/_(\w)/g, (_part, letter: string) => letter.toUpperCase())}":`;
    }),
  ) as WrappedReport;
}

const sparse: WrappedReport = {
  year: 2025,
  watchSeconds: 0,
  estimated: false,
  activeDays: 0,
  busiestDaySeconds: 0,
  months: Array.from({ length: 12 }, () => 0),
  movies: 0,
  episodes: 0,
  imports: [],
};

let root: Root;
let container: HTMLElement;
let posts: BridgeRequest[];
let receive: ReturnType<typeof createShim>["receive"];
let answers: Record<string, unknown>;

beforeEach(() => {
  posts = [];
  answers = {};
  container = document.body.appendChild(document.createElement("div"));
  root = createRoot(container);
});

afterEach(async () => {
  await act(async () => root.unmount());
  document.body.innerHTML = "";
});

const sent = (command: string) => posts.filter((post) => post.command === command);
const settle = () => act(async () => void (await new Promise((done) => setTimeout(done, 0))));

async function render(node: ReactNode) {
  const shim = createShim((request) => {
    posts.push(request);
    const result = answers[request.command];
    queueMicrotask(() =>
      shim.receive(
        result instanceof Error
          ? {
              id: request.id,
              ok: false,
              error: { code: "internal_error", message: result.message },
            }
          : { id: request.id, ok: true, result },
      ),
    );
  });
  receive = shim.receive;
  await act(async () =>
    root.render(<BridgeProvider bridge={new BridgeClient(shim.bridge)}>{node}</BridgeProvider>),
  );
  await settle();
}

const button = (label: string) =>
  [...document.querySelectorAll("button")].find(
    (item) => item.textContent === label || item.getAttribute("aria-label") === label,
  );

const press = (key: string) =>
  act(async () => void window.dispatchEvent(new KeyboardEvent("keydown", { key })));
const pause = (ms: number) =>
  act(async () => void (await new Promise((done) => setTimeout(done, ms))));
const sceneID = () => document.querySelector<HTMLElement>(".wrapped-scene")?.dataset.scene;

/** Reduced motion skips the rattle and the autoplay. */
function reduceMotion(reduce: boolean) {
  vi.stubGlobal("matchMedia", () => ({ matches: reduce }));
}

describe("scenes", () => {
  it("tells only what the server reported, and keeps midnight", () => {
    const ids = (report: WrappedReport) =>
      buildScenes(report, castOf(report), libraryTerms()).map((scene) => scene.id);
    expect(ids(sparse)).toEqual(["time", "months"]);
    expect(ids(fixture())).toEqual([
      "time",
      "months",
      "bookends",
      "films",
      "series",
      "binge",
      "rewatch",
      "actor",
      "taste",
      "rhythm",
      "origin",
    ]);
    expect(ids({ ...sparse, usualHour: 0 })).toContain("rhythm");
  });

  it("casts each title once, and prefers those with a poster", () => {
    expect(castOf(fixture()).map((title) => title.title)).toEqual(["Glass Harbor", "North Relay"]);
    const pictured = { ...fixture(), rewatch: { title: "A", kind: "movie", posterUrl: "a.jpg" } };
    expect(castOf(pictured).map((title) => title.title)).toEqual(["A"]);
  });
});

describe("takeover", () => {
  const onClose = vi.fn();
  beforeEach(() => {
    onClose.mockReset();
    reduceMotion(true);
  });
  afterEach(() => vi.unstubAllGlobals());

  const show = async (state: WrappedReportState | Error) => {
    answers[Commands.wrappedReport] = state;
    await render(<WrappedTakeover year={2026} origin={{ x: 10, y: 10 }} onClose={onClose} />);
  };
  const full = () => ({ report: fixture(), hasEarlierYear: true, hasLaterYear: false });

  it("answers the invitation, then plays every scene through to the finale", async () => {
    await show(full());
    expect(sent(Commands.wrappedReport)[0]?.payload).toEqual({ year: 2026 });
    expect(sent(Commands.wrappedDismissInvitation)).toHaveLength(1);
    expect(sceneID()).toBe("opening");

    const seen: string[] = [];
    let text = "";
    for (let i = 0; i < 14; i++) {
      await press("ArrowRight");
      seen.push(sceneID() ?? "");
      text += document.querySelector(".wrapped-scene")?.textContent ?? "";
    }
    expect(seen.slice(-3)).toEqual(["finale", "finale", "finale"]);
    for (const words of ["Glass Harbor", "×2", "Mira Vale", "1990s", "Plex history arrived"]) {
      expect(text).toContain(words);
    }
    await press("ArrowLeft");
    expect(sceneID()).toBe("origin");
  });

  it("unwraps another year from the finale", async () => {
    await show(full());
    for (let i = 0; i < 12; i++) await press("ArrowRight");
    await act(async () => button("Unwrap 2025")?.click());
    await settle();
    expect(sent(Commands.wrappedReport).slice(-1)[0]?.payload).toEqual({ year: 2025 });
    expect(sceneID()).toBe("opening");
    expect(button("Unwrap 2027")).toBeUndefined();
  });

  it("closes on Escape", async () => {
    await show(full());
    await press("Escape");
    await pause(10);
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it("does not play on its own under Reduce Motion", async () => {
    await show(full());
    expect(document.querySelector(".wrapped-progress i")).toBeNull();
    expect(button("Pause")).toBeUndefined();
  });

  it("rattles first, then plays on its own and can be paused", async () => {
    reduceMotion(false);
    await show(full());
    expect(button("Next scene")).toBeUndefined();
    await pause(1400);
    const timer = document.querySelector(".wrapped-progress i");
    await press(" ");
    expect(button("Play")).toBeDefined();
    // React listens for the prefixed name where jsdom has no AnimationEvent.
    for (const name of ["animationend", "webkitAnimationEnd"]) {
      await act(async () => void timer?.dispatchEvent(new Event(name, { bubbles: true })));
    }
    expect(sceneID()).toBe("time");
  });

  it("says when a year is empty, and offers a retry when it cannot be read", async () => {
    await show({ report: sparse, hasEarlierYear: false, hasLaterYear: false });
    expect(document.body.textContent).toContain("Nothing in 2026 yet");
    await press("ArrowRight");
    expect(sceneID()).toBe("opening");
    await act(async () => root.unmount());
    root = createRoot(container);
    await show(new Error("Check that the server is running."));
    expect(document.body.textContent).toContain("Check that the server is running.");
    const before = sent(Commands.wrappedReport).length;
    await act(async () => button("Try again")?.click());
    expect(sent(Commands.wrappedReport)).toHaveLength(before + 1);
  });
});

describe("the present", () => {
  const onOpen = vi.fn();
  beforeEach(() => onOpen.mockReset());
  const present = (ready = true, inviting = true) => (
    <WrappedPresent year={2026} inviting={inviting} ready={ready} onOpen={onOpen} />
  );
  const tag = () => document.querySelector(".wrapped-tag");

  it("is offered on History only when the profile can open the recap", async () => {
    answers[Commands.browseGrid] = { items: [], hasMore: false, isLoadingMore: false };
    await render(<BrowseScreen kind="history" openTitle={vi.fn()} playCard={vi.fn()} />);
    expect(button("Silo Wrapped")).toBeUndefined();
    await render(
      <BrowseScreen kind="history" openTitle={vi.fn()} playCard={vi.fn()} onOpenWrapped={onOpen} />,
    );
    await act(async () => button("Silo Wrapped")?.click());
    expect(onOpen).toHaveBeenCalledTimes(1);
  });

  it("opens without an invitation, and then claims nothing", async () => {
    await render(present(true, false));
    expect(posts).toHaveLength(0);
    await act(async () => button("Unwrap your 2026")?.click());
    expect(onOpen).toHaveBeenCalledTimes(1);
  });

  it.each(["pointer", "keyboard"])("dismisses just the toolbar present by %s", async (input) => {
    answers[Commands.wrappedClaimInvitation] = { prompt: true };
    await render(
      <>
        {present()}
        <button type="button">Full Screen</button>
      </>,
    );
    const gift = button("Unwrap your 2026")!;
    gift.focus();
    await act(async () => {
      gift.dispatchEvent(
        input === "pointer"
          ? new MouseEvent("contextmenu", { bubbles: true, cancelable: true })
          : new KeyboardEvent("keydown", {
              key: "F10",
              shiftKey: true,
              bubbles: true,
              cancelable: true,
            }),
      );
    });
    const action = button("Dismiss")!;
    expect(action.getAttribute("role")).toBe("menuitem");
    if (input === "keyboard") expect(document.activeElement).toBe(action);
    await act(async () => action.click());
    expect(sent(Commands.wrappedDismissPresent).map((post) => post.payload)).toEqual([
      { year: 2026 },
    ]);
    expect(sent(Commands.wrappedDismissInvitation)).toHaveLength(0);
    expect(onOpen).not.toHaveBeenCalled();
    expect(document.querySelector(".wrapped-present")).toBeNull();
    expect(document.activeElement).toBe(button("Full Screen"));
  });

  it("claims once and hangs a tag that can be put away", async () => {
    answers[Commands.wrappedClaimInvitation] = { prompt: true };
    await render(<StrictMode>{present()}</StrictMode>);
    expect(sent(Commands.wrappedClaimInvitation)).toHaveLength(1);
    expect(tag()?.textContent).toContain("Your 2026 is ready to unwrap");
    await act(async () => button("Not now")?.click());
    expect(tag()).toBeNull();
    expect(sent(Commands.wrappedDismissInvitation)).toHaveLength(1);
    expect(onOpen).not.toHaveBeenCalled();
  });

  it("stays plain after a hidden or failed claim, and does not ask again", async () => {
    for (const answer of [{ prompt: false }, new Error("lost")]) {
      posts = [];
      answers[Commands.wrappedClaimInvitation] = answer;
      await render(present());
      expect(sent(Commands.wrappedClaimInvitation)).toHaveLength(1);
      expect(tag()).toBeNull();
      expect(button("Unwrap your 2026")).toBeDefined();
      await act(async () => root.unmount());
      root = createRoot(container);
    }
  });

  it("waits for the page, open dialogs and the player before claiming", async () => {
    answers[Commands.wrappedClaimInvitation] = { prompt: true };
    await render(present(false));
    const other = document.createElement("div");
    other.setAttribute("role", "dialog");
    document.body.appendChild(other);
    await render(present());
    expect(posts).toHaveLength(0);

    await act(async () => receive({ event: Events.playbackState, payload: { mode: "full" } }));
    other.remove();
    await settle();
    expect(posts).toHaveLength(0);

    await act(async () => receive({ event: Events.playbackState, payload: { mode: "hidden" } }));
    await settle();
    expect(sent(Commands.wrappedClaimInvitation)).toHaveLength(1);
    expect(tag()).not.toBeNull();
  });
});
