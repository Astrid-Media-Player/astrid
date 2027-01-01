import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, expect, it } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { LibraryPlaybackSettings } from "../src/features/settings/LibraryPlaybackSettings";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

it("saves one library's choice and returns it to the profile's", async () => {
  const sent: unknown[] = [];
  const { receive, bridge } = createShim((request) => {
    const payload = request.payload as { changes?: object };
    if (payload.changes) sent.push(payload);
    receive({
      id: request.id,
      ok: true,
      result: {
        items: [{ library_id: "2", subtitle_mode: "always" }],
        subtitles: [],
        canResetSubtitles: false,
      },
    });
  });
  const root = createRoot(document.body.appendChild(document.createElement("div")));
  await act(async () =>
    root.render(
      <BridgeProvider bridge={new BridgeClient(bridge)}>
        <LibraryPlaybackSettings
          groups={[]}
          libraries={[
            { id: "1", name: "Films", type: "movies" },
            { id: "2", name: "Anime", type: "series" },
            { id: "3", name: "Books", type: "ebooks" },
          ]}
        />
      </BridgeProvider>,
    ),
  );
  expect(document.body.textContent).toContain("Anime");
  expect(document.body.textContent).not.toContain("Books");
  const choose = async (picker: string, label: string) => {
    await act(async () =>
      document.querySelector<HTMLButtonElement>(`button[aria-label^="${picker}:"]`)!.click(),
    );
    await act(async () =>
      [...document.querySelectorAll<HTMLElement>('[role="option"]')]
        .find((option) => option.textContent === label)!
        .click(),
    );
  };
  await choose("Films: Forced subtitles", "Off");
  await choose("Anime: Subtitles", "Same as My Settings");
  expect(sent).toEqual([
    { libraryID: "1", libraryIDs: ["1", "2"], changes: { show_forced_subtitles: false } },
    { libraryID: "2", libraryIDs: ["1", "2"], changes: { subtitle_mode: null } },
  ]);
});
