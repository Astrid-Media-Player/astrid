import { renderToStaticMarkup } from "react-dom/server";
import { afterEach, expect, it, vi } from "vitest";
import { SettingsDisclosure } from "../src/features/settings/SettingsDisclosure";
import { isAdvancedPreference } from "../src/features/settings/settingsText";

function markup(name: string, reveal = false) {
  return renderToStaticMarkup(
    <SettingsDisclosure name={name} reveal={reveal}>
      Options
    </SettingsDisclosure>,
  );
}

afterEach(() => {
  vi.restoreAllMocks();
  localStorage.removeItem("astrid.settings.expanded.player");
});

it("starts closed and restores each disclosure independently", () => {
  expect(markup("player")).toContain('aria-expanded="false"');
  localStorage.setItem("astrid.settings.expanded.player", "1");
  expect(markup("player")).toContain('aria-expanded="true"');
  expect(markup("server")).toContain('inert=""');
  localStorage.setItem("astrid.settings.expanded.player", "0");
  expect(markup("player", true)).toBe("Options");
  expect(markup("player")).toContain('inert=""');
});

it("falls back to closed when storage is unavailable", () => {
  vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
    throw new Error("Unavailable");
  });
  expect(markup("player")).toContain('inert=""');
});

it("keeps common and unknown preferences visible while grouping technical controls", () => {
  for (const key of [
    "playback.preferred_quality",
    "playback.auto_play_next",
    "player.future_option",
  ]) {
    expect(isAdvancedPreference({ key })).toBe(false);
  }
  for (const key of ["playback.max_bitrate_kbps", "player.seek_cache_enabled"]) {
    expect(isAdvancedPreference({ key })).toBe(true);
  }
});
