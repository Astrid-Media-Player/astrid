import { afterEach, describe, expect, it } from "vitest";
import { createRoot, type Root } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type { BridgeRequest, PersonPayload, PersonState } from "../src/bridge/types";
import { PersonScreen } from "../src/features/detail/PersonScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function personPayload(overrides: Partial<PersonPayload> = {}): PersonPayload {
  return {
    id: "person:7",
    name: "Al Pacino",
    biography: "A long biography.",
    birthDate: "1940-04-25",
    birthplace: "New York",
    deathDate: "",
    lifeLine: "New York · 1940",
    homepage: "https://example.com/al",
    imdbID: "nm0000199",
    tmdbID: "1158",
    tvdbID: "12345",
    ...overrides,
  };
}

function personState(overrides: Partial<PersonState> = {}): PersonState {
  return {
    schema: "person.state.v1",
    loading: "loaded",
    personID: "person:7",
    knownName: "Al Pacino",
    person: personPayload(),
    credits: [],
    ...overrides,
  };
}

function mount() {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => posts.push(request));
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  return { posts, receive, bridge, container, root };
}

async function mountWith(
  payload: PersonState,
  props: { personID?: string; name?: string } = {},
): Promise<ReturnType<typeof mount> & { root: Root }> {
  const harness = mount();
  await act(async () => {
    harness.root.render(
      <BridgeProvider bridge={new BridgeClient(harness.bridge)}>
        <PersonScreen
          personID={props.personID ?? payload.personID}
          name={props.name ?? payload.knownName}
          openTitle={() => {}}
        />
      </BridgeProvider>,
    );
  });
  await act(async () => {
    harness.receive({ id: harness.posts[0]!.id, ok: true, result: payload });
  });
  return harness;
}

function linkButtons(container: HTMLElement): HTMLButtonElement[] {
  return Array.from(container.querySelectorAll<HTMLButtonElement>(".astrid-person__link-button"));
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Person page external links", () => {
  it("renders icon-only buttons with accessible names for each documented provider", async () => {
    const { container, posts, root } = await mountWith(personState());
    const links = linkButtons(container);
    expect(links.map((button) => button.getAttribute("aria-label"))).toEqual([
      "Open website",
      "Open on IMDb",
      "Open on TMDB",
      "Open on TheTVDB",
    ]);
    // The buttons carry no visible text: the mark is either a globe or an SVG.
    for (const button of links) {
      expect(button.textContent).toBe("");
      expect(button.querySelector("svg")).not.toBeNull();
    }
    expect(container.querySelector('[role="group"][aria-label="External links"]')).not.toBeNull();

    const expected = [
      "https://example.com/al",
      "https://www.imdb.com/name/nm0000199/",
      "https://www.themoviedb.org/person/1158",
      "https://thetvdb.com/people/12345",
    ];
    for (const [index, button] of links.entries()) {
      const before = posts.length;
      await act(async () => button.click());
      const command = posts.slice(before).find((post) => post.command === Commands.openExternal);
      expect(command?.payload).toEqual({ url: expected[index] });
    }
    act(() => root.unmount());
  });

  it("omits links that are missing, blank or not http(s)", async () => {
    const { container, root } = await mountWith(
      personState({
        person: personPayload({
          homepage: "javascript:alert(1)",
          imdbID: "  ",
          tmdbID: "",
          tvdbID: "",
        }),
      }),
    );
    expect(linkButtons(container)).toHaveLength(0);
    act(() => root.unmount());
  });

  it("renders a home page link for an http URL and encodes provider ids", async () => {
    const { container, posts, root } = await mountWith(
      personState({
        person: personPayload({
          homepage: "http://example.com/person?x=1",
          imdbID: "nm 0000199",
          tmdbID: "",
          tvdbID: "",
        }),
      }),
    );
    const links = linkButtons(container);
    expect(links.map((button) => button.getAttribute("aria-label"))).toEqual(["Open website", "Open on IMDb"]);
    await act(async () => links[0]!.click());
    await act(async () => links[1]!.click());
    const urls = posts.filter((post) => post.command === Commands.openExternal).map((post) => post.payload);
    expect(urls).toEqual([
      { url: "http://example.com/person?x=1" },
      { url: "https://www.imdb.com/name/nm%200000199/" },
    ]);
    act(() => root.unmount());
  });
});

describe("Person page facts and biography", () => {
  it("shows birthplace with a map pin and the life years", async () => {
    const { container, root } = await mountWith(personState());
    const facts = container.querySelector(".astrid-person__facts");
    expect(facts?.textContent).toContain("New York");
    expect(facts?.textContent).toContain("1940");
    expect(facts?.querySelector(".astrid-person__fact svg")).not.toBeNull();
    act(() => root.unmount());
  });

  it("shows the death year and no link row when the person has no ids", async () => {
    const { container, root } = await mountWith(
      personState({
        person: personPayload({
          deathDate: "2019-01-02",
          homepage: "",
          imdbID: "",
          tmdbID: "",
          tvdbID: "",
          lifeLine: "New York · 1940–2019",
        }),
      }),
    );
    expect(container.querySelector(".astrid-person__facts")?.textContent).toContain("1940–2019");
    expect(linkButtons(container)).toHaveLength(0);
    act(() => root.unmount());
  });

  it("toggles a long biography and resets it when the person changes", async () => {
    const longBio = Array.from({ length: 12 }, (_, index) => `Line ${index}`).join("\n");
    const first = await mountWith(personState({ person: personPayload({ biography: longBio }) }));
    const toggle = () => first.container.querySelector<HTMLButtonElement>(".astrid-person__bio-toggle");
    expect(first.container.querySelector(".astrid-person__bio.is-collapsed")).not.toBeNull();
    expect(toggle()?.textContent).toBe("Show more");
    await act(async () => toggle()!.click());
    expect(first.container.querySelector(".astrid-person__bio.is-collapsed")).toBeNull();
    expect(toggle()?.textContent).toBe("Show less");

    await act(async () => {
      first.root.render(
        <BridgeProvider bridge={new BridgeClient(first.bridge)}>
          <PersonScreen personID="person:8" name="Someone Else" openTitle={() => {}} />
        </BridgeProvider>,
      );
    });
    await act(async () => {
      first.receive({
        id: first.posts[1]!.id,
        ok: true,
        result: personState({ personID: "person:8", person: personPayload({ biography: longBio }) }),
      });
    });
    expect(first.container.querySelector(".astrid-person__bio.is-collapsed")).not.toBeNull();
    expect(toggle()?.textContent).toBe("Show more");
    act(() => first.root.unmount());
  });

  it("reserves the link row in the loading skeleton", async () => {
    const harness = mount();
    await act(async () => {
      harness.root.render(
        <BridgeProvider bridge={new BridgeClient(harness.bridge)}>
          <PersonScreen personID="person:7" name="Al Pacino" openTitle={() => {}} />
        </BridgeProvider>,
      );
    });
    expect(harness.container.querySelector(".astrid-person__links-skeleton")).toBeNull();
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 220));
    });
    expect(harness.container.querySelectorAll(".astrid-person__links-skeleton .astrid-skeleton")).toHaveLength(3);
    act(() => harness.root.unmount());
  });
});
