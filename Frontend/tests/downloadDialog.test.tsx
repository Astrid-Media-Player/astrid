import { libraryTerms, LibraryTermsProvider } from "../src/libraryTerms";
import { act, useState } from "react";
import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { t } from "../src/i18n";
import { DownloadDialog } from "../src/features/downloads/DownloadDialog";
import type {
  DownloadDialogChoice,
  DownloadDialogTarget,
} from "../src/features/downloads/DownloadDialog";
import { formatBytes } from "../src/features/downloads";
import type { DownloadQualityChoice } from "../src/bridge/types";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const choices: DownloadQualityChoice[] = [
  { preset: "original", available: true },
  { preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080, available: true },
  { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720, available: true },
];

function Harness({
  target,
  qualityChoices = choices,
  playbackCeiling,
  maxSourceHeight,
  terminology,
  mode,
  currentQualityPreset,
  currentQualityLabel,
  onConfirm,
}: {
  target: DownloadDialogTarget;
  qualityChoices?: DownloadQualityChoice[];
  playbackCeiling?: number;
  maxSourceHeight?: number;
  terminology?: ReturnType<typeof libraryTerms>;
  mode?: "download" | "changeQuality";
  currentQualityPreset?: string;
  currentQualityLabel?: string;
  onConfirm: (choice: DownloadDialogChoice) => Promise<void>;
}) {
  const [open, setOpen] = useState(true);
  if (!open) return <p>closed</p>;
  return (
    <LibraryTermsProvider value={terminology}>
      <DownloadDialog
        target={target}
        qualityChoices={qualityChoices}
        playbackCeiling={playbackCeiling}
        maxSourceHeight={maxSourceHeight}
        mode={mode}
        currentQualityPreset={currentQualityPreset}
        currentQualityLabel={currentQualityLabel}
        onClose={() => setOpen(false)}
        onConfirm={onConfirm}
      />
    </LibraryTermsProvider>
  );
}

describe("DownloadDialog", () => {
  it("lets the viewer pick a season and a friendly quality, then downloads", async () => {
    const selected: DownloadDialogChoice[] = [];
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
            selected.push(choice);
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
      (node) => node.textContent?.trim() === t("Download episodes"),
    );
    await act(async () => {
      confirm?.click();
    });
    expect(selected).toEqual([{ quality: "2mbps", seasonNumber: 0 }]);
    expect(document.body.textContent).toContain("closed");
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });

  it("identifies the current quality and offers only alternative qualities when changing quality", async () => {
    const selected: DownloadDialogChoice[] = [];
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const target: DownloadDialogTarget = {
      itemID: "movie:heat",
      kind: "movie",
      title: "Heat",
      subtitle: "1995",
      runtimeSeconds: 3600,
    };
    await act(async () => {
      root.render(
        <Harness
          target={target}
          mode="changeQuality"
          currentQualityPreset="original"
          currentQualityLabel={t("Best quality")}
          onConfirm={async (choice) => {
            selected.push(choice);
          }}
        />,
      );
    });
    expect(document.body.textContent).toContain(t("Change Quality"));
    expect(document.body.textContent).toContain(
      t("Current quality: {quality}", { quality: t("Best quality") }),
    );
    expect(document.body.textContent).toContain(t("New quality"));
    expect(document.body.textContent).toContain(
      t("About {size}", { size: formatBytes(((10000 * 1000) / 8) * 3600) }),
    );
    const radios = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    );
    expect(radios.map((input) => input.value)).toEqual(["10mbps", "2mbps"]);
    await act(async () => {
      radios.find((input) => input.value === "2mbps")?.click();
    });
    const confirm = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (node) => node.textContent?.trim() === t("Change Quality"),
    );
    await act(async () => {
      confirm?.click();
    });
    expect(selected).toEqual([{ quality: "2mbps" }]);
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

  it("hides qualities that cannot be downloaded and shows the available sizes note", async () => {
    const unavailableChoices: DownloadQualityChoice[] = [
      { preset: "original", available: true },
      {
        preset: "20mbps",
        bitrateKbps: 20000,
        maxHeight: 2160,
        available: false,
        reason: "playbackCeiling",
      },
      {
        preset: "10mbps",
        bitrateKbps: 10000,
        maxHeight: 1080,
        available: false,
        reason: "sourceResolution",
      },
      { preset: "2mbps", bitrateKbps: 2000, maxHeight: 720, available: true },
    ];
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <Harness
          target={{ itemID: "movie:1", kind: "movie", title: "Heat" }}
          qualityChoices={unavailableChoices}
          playbackCeiling={1080}
          maxSourceHeight={720}
          onConfirm={async () => {}}
        />,
      );
    });
    expect(document.body.textContent).not.toContain(
      "Above this profile's playback quality limit (1080p).",
    );
    expect(document.body.textContent).not.toContain(
      "This title only has up to 720p media — Astrid doesn't upscale downloads.",
    );
    expect(document.body.textContent).toContain(t("Showing all available download sizes."));
    expect(document.body.textContent).not.toContain(
      t("Downloads are saved in Downloads/Astrid on this Mac."),
    );
    const radios = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    );
    expect(radios.map((input) => input.value)).toEqual(["original", "2mbps"]);
    expect(radios.every((input) => !input.disabled)).toBe(true);
    expect(radios.find((input) => input.value === "original")?.checked).toBe(true);
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });

  it("explains batch quality limits and disables the action when nothing fits", async () => {
    const batchChoices: DownloadQualityChoice[] = [
      { preset: "original", available: false, reason: "playbackCeiling" },
      {
        preset: "10mbps",
        bitrateKbps: 10000,
        maxHeight: 1080,
        available: false,
        reason: "batchQuality",
      },
    ];
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <Harness
          target={{ itemID: "series:1", kind: "series", title: "Severance", seasons: [] }}
          qualityChoices={batchChoices}
          playbackCeiling={480}
          onConfirm={async () => {}}
        />,
      );
    });
    expect(document.body.textContent).not.toContain(
      "Whole-season downloads are limited to Best quality on this server.",
    );
    expect(document.querySelectorAll('input[name="download-quality"]')).toHaveLength(0);
    expect(document.body.textContent).toContain(t("Showing all available download sizes."));
    expect(document.body.textContent).toContain(
      "No download quality is available for this title within the current limits.",
    );
    const confirm = Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(
      (node) => node.textContent?.trim() === t("Download"),
    );
    expect(confirm?.disabled).toBe(true);
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });

  it("uses the profile's library names for movie and series actions", async () => {
    const terminology = libraryTerms([
      { kind: "movies", name: "Films" },
      { kind: "tvShows", name: "TV Shows" },
    ]);
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <Harness
          terminology={terminology}
          target={{ itemID: "movie:1", kind: "movie", title: "Heat" }}
          onConfirm={async () => {}}
        />,
      );
    });
    expect(document.body.textContent).toContain(t("Download {library}", { library: "Film" }));
    expect(document.body.textContent).not.toContain(t("Download movie"));

    await act(async () => {
      root.render(
        <Harness
          terminology={terminology}
          target={{
            itemID: "series:1",
            kind: "series",
            title: "Severance",
            seasons: [{ seasonNumber: 1, label: "Season 1", episodeCount: 9 }],
          }}
          onConfirm={async () => {}}
        />,
      );
    });
    expect(document.body.textContent).toContain("Whole TV Show");
    expect(document.body.textContent).toContain(t("Download {library}", { library: "TV Show" }));
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });
  it("shows an estimated storage summary only when runtime and bitrate are reliable", async () => {
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const target: DownloadDialogTarget = {
      itemID: "movie:heat",
      kind: "movie",
      title: "Heat",
      runtimeSeconds: 7200,
    };
    await act(async () => {
      root.render(<Harness target={target} onConfirm={async () => {}} />);
    });
    expect(document.body.textContent).not.toContain(t("Estimated storage"));
    expect(document.body.textContent).not.toContain("Storage depends on");
    expect(document.body.textContent).not.toContain("Silo prepares");
    const fullHD = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    ).find((input) => input.value === "10mbps") as HTMLInputElement;
    await act(async () => {
      fullHD.click();
    });
    expect(document.body.textContent).toContain(
      t("Estimated storage: about {size}", {
        size: formatBytes(((10000 * 1000) / 8) * 7200),
      }),
    );
    const original = Array.from(
      document.querySelectorAll<HTMLInputElement>('input[name="download-quality"]'),
    ).find((input) => input.value === "original") as HTMLInputElement;
    await act(async () => {
      original.click();
    });
    expect(document.body.textContent).not.toContain(t("Estimated storage"));
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });

  it("keeps the poster loaded through the artwork pipeline and falls back when it fails", async () => {
    const previous = (window as { astridBridge?: unknown }).astridBridge;
    (window as { astridBridge?: unknown }).astridBridge = {};
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    try {
      await act(async () => {
        root.render(
          <Harness
            target={{
              itemID: "movie:heat",
              kind: "movie",
              title: "Heat",
              posterURL: "http://silo.test/api/v2/artwork/poster.jpg?exp=1&sig=x",
            }}
            onConfirm={async () => {}}
          />,
        );
      });
      const image = document.querySelector<HTMLImageElement>(".astrid-download-dialog__poster");
      expect(image?.getAttribute("src")).toMatch(/^astrid-artwork:\/\/image\?/);
      expect(image?.getAttribute("src")).toContain("kind=poster");
      expect(image?.getAttribute("src")).toContain("media=movie%3Aheat");
      await act(async () => {
        image?.dispatchEvent(new Event("error"));
      });
      expect(document.querySelector(".astrid-download-dialog__poster--fallback")).not.toBeNull();
      expect(document.querySelector("img.astrid-download-dialog__poster")).toBeNull();
    } finally {
      await act(async () => root.unmount());
      document.body.innerHTML = "";
      (window as { astridBridge?: unknown }).astridBridge = previous;
    }
  });

  it("scrolls only the options while keeping the header and footer fixed", async () => {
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
    };
    await act(async () => {
      root.render(<Harness target={target} onConfirm={async () => {}} />);
    });
    const dialog = document.querySelector(".astrid-download-dialog");
    const header = document.querySelector(".astrid-download-dialog__header");
    const scroll = document.querySelector(".astrid-download-dialog__scroll");
    const footer = document.querySelector(".astrid-download-dialog__footer");
    expect(dialog?.children[0]).toBe(header);
    expect(dialog?.children[1]).toBe(scroll);
    expect(dialog?.children[2]).toBe(footer);
    expect(header?.textContent).toContain("Download options");
    expect(header?.textContent).toContain("Severance");
    expect(scroll?.querySelectorAll("input[name='download-quality']").length).toBeGreaterThan(0);
    expect(header?.querySelector("input")).toBeNull();
    expect(footer?.querySelector("input")).toBeNull();
    expect(footer?.textContent).toContain(t("Showing all available download sizes."));
    expect(footer?.querySelector(".astrid-download-dialog__actions")).not.toBeNull();
    await act(async () => root.unmount());
    document.body.innerHTML = "";
  });
});
