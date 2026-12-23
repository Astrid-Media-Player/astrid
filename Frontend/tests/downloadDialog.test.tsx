import { act, useState } from "react";
import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { t } from "../src/i18n";
import { DownloadDialog } from "../src/features/downloads/DownloadDialog";
import type {
  DownloadDialogChoice,
  DownloadDialogTarget,
} from "../src/features/downloads/DownloadDialog";
import type { DownloadQuality } from "../src/bridge/types";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const qualities: DownloadQuality[] = [
  { preset: "original" },
  { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080 },
  { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720 },
];

function Harness({
  target,
  onConfirm,
}: {
  target: DownloadDialogTarget;
  onConfirm: (choice: DownloadDialogChoice) => Promise<void>;
}) {
  const [open, setOpen] = useState(true);
  if (!open) return <p>closed</p>;
  return (
    <DownloadDialog
      target={target}
      qualities={qualities}
      onClose={() => setOpen(false)}
      onConfirm={onConfirm}
    />
  );
}

describe("DownloadDialog", () => {
  it("lets the viewer pick a season and a friendly quality, then downloads", async () => {
    const choices: DownloadDialogChoice[] = [];
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const target: DownloadDialogTarget = {
      itemID: "series:1",
      kind: "series",
      title: "Severance",
      subtitle: "Season 1",
      seasonNumber: 1,
      seasons: [
        { seasonNumber: 1, label: "Season 1", episodeCount: 9 },
        { seasonNumber: 0, label: "Specials", episodeCount: 2 },
      ],
      runtimeSeconds: 45 * 60,
    };
    await act(async () => {
      root.render(
        <Harness
          target={target}
          onConfirm={async (choice) => {
            choices.push(choice);
          }}
        />,
      );
    });
    expect(document.body.textContent).toContain(t("Download options"));
    expect(document.body.textContent).toContain(t("Best quality"));
    expect(document.body.textContent).toContain(t("Full HD"));
    expect(document.body.textContent).toContain(t("HD"));
    expect(document.body.textContent).not.toContain("Mbps");
    expect(document.body.textContent).toContain(t("Whole series"));
    expect(document.body.textContent).toContain(t("Season 1"));
    expect(document.body.textContent).toContain(t("Specials"));

    const seasonRadio = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-scope"]'),
    ).find((input) => input.value === "0") as HTMLInputElement;
    const hdRadio = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    ).find((input) => input.value === "2mbps") as HTMLInputElement;
    await act(async () => {
      seasonRadio.click();
      hdRadio.click();
    });
    const confirm = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (node) => node.textContent?.trim() === t("Download season"),
    );
    await act(async () => {
      confirm?.click();
    });
    expect(choices).toEqual([{ quality: "2mbps", seasonNumber: 0 }]);
    expect(document.body.textContent).toContain("closed");
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });

  it("shows a failure inside the dialog and stays open", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <Harness
          target={{ itemID: "movie:1", kind: "movie", title: "Heat" }}
          onConfirm={async () => {
            throw {
              code: "internal_error",
              message: "This item is already downloaded on this Mac.",
            };
          }}
        />,
      );
    });
    const confirm = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (node) => node.textContent?.trim() === t("Download movie"),
    );
    await act(async () => {
      confirm?.click();
    });
    expect(document.body.textContent).toContain("This item is already downloaded on this Mac.");
    expect(document.body.textContent).not.toContain("closed");
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });
});
