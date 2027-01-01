import { useId, useState } from "react";
import {
  AccordionIndicator,
  AccordionPanel,
  restoreAccordionFocus,
} from "../../components/common/Accordion";
import type { PreferenceItemPayload } from "../../bridge/types";
import { preferenceOptionLabel } from "./settingsText";
import { useAppearance } from "../../appearance";
import { Icon } from "../../components/common/Icon";
import { SearchInput } from "../../components/forms/SearchInput";
import { posterBadgeColours } from "../../components/media/PosterAppearance";
import { t } from "../../i18n";
import { relativeLuminance } from "../../utils/backdropContrast";
import { SettingsRow } from "./SettingsRow";
import { searchWords } from "./settingsSearch";

export function displaySummary(items: Pick<PreferenceItemPayload, "key" | "options" | "value">[]) {
  const labels = ["ui.text_scale", "ui.text_weight"].map((key) => {
    const item = items.find((entry) => entry.key === key);
    const option = item?.options.find((choice) => choice.value === item.value);
    if (!item || !option) return undefined;
    if (option.value === "default")
      return key === "ui.text_scale" ? t("Default size") : t("Default weight");
    return preferenceOptionLabel(item, option, "");
  });
  const contrast = items.find((entry) => entry.key === "ui.high_contrast")?.value;
  if (typeof contrast === "boolean")
    labels.push(contrast ? t("High contrast") : t("Standard contrast"));
  return labels.filter(Boolean).join(" · ");
}

function shortcutRows() {
  return [
    [t("Search"), "⌘ F", "command f"],
    [t("Open context menu"), "⌃ Return · ⇧ F10", "control enter shift f10"],
    [t("Play or pause"), "Space", "spacebar"],
    [t("Skip back or forward"), "← · →", "left right arrow"],
    [t("Previous or next episode"), "⌘ ← · ⌘ →", "command left right arrow"],
    [t("Change volume"), "↑ · ↓", "up down arrow"],
    [t("Mute or unmute"), "M", "mute"],
    [t("Toggle full screen"), "F", "fullscreen"],
    [t("Subtitles"), "⇧ ⌘ S", "shift command s"],
    [t("Playback settings"), "⇧ ⌘ P", "shift command p"],
    [t("Close menu or dialog"), "Esc", "escape"],
  ] as const;
}

export function matchingShortcuts(query: string) {
  const symbols = query.match(/[⌘⇧⌃←→↑↓]/g) ?? [];
  const terms = searchWords(query).split(" ").filter(Boolean);
  return shortcutRows().filter(([title, keys, aliases]) => {
    if (symbols.some((symbol) => !keys.includes(symbol))) return false;
    if (!terms.length) return !!symbols.length || !query.trim();
    const words = searchWords([title, keys, aliases].join(" ")).split(" ");
    return terms.every((term) => words.some((word) => word.startsWith(term)));
  });
}

export function ShortcutReference({ expanded }: { expanded: boolean }) {
  const [open, setOpen] = useState(expanded);
  const [query, setQuery] = useState("");
  const id = useId();
  const rows = matchingShortcuts(query);
  return (
    <>
      <button
        type="button"
        className="astrid-settings-link"
        data-setting="shortcuts"
        aria-expanded={open}
        aria-controls={id}
        onClick={(event) => {
          if (open) restoreAccordionFocus(event.currentTarget);
          setOpen(!open);
        }}
      >
        {t("Keyboard shortcuts")}
        <AccordionIndicator size={14} />
      </button>
      <AccordionPanel id={id} expanded={open} unmountOnCollapse>
        <SearchInput
          size="sm"
          value={query}
          onChange={setQuery}
          label={t("Search shortcuts")}
          placeholder={t("Search shortcuts…")}
          clearsOnEscape
          data-owns-escape={query ? true : undefined}
        />
        <div className="astrid-pref-list astrid-shortcuts">
          {rows.map(([title, keys]) => (
            <SettingsRow key={keys} label={title}>
              <kbd className="astrid-shortcut-keys">{keys}</kbd>
            </SettingsRow>
          ))}
          {!rows.length && <p role="status">{t("No matching shortcuts")}</p>}
        </div>
      </AccordionPanel>
    </>
  );
}

// Composite translucent badge colours over both bright and dark artwork.
function composite(hex: string, behind: number[]) {
  const alpha = hex.length === 9 ? Number.parseInt(hex.slice(7), 16) / 255 : 1;
  return behind.map(
    (channel, index) =>
      Number.parseInt(hex.slice(1 + 2 * index, 3 + 2 * index), 16) * alpha + channel * (1 - alpha),
  );
}

export function badgeNeedsContrast(text: string, background: string) {
  const luminance = ([r = 0, g = 0, b = 0]: number[]) => relativeLuminance(r, g, b);
  // If the text switches from lighter to darker, some intermediate
  // backdrop has exactly the same luminance as the text.
  let lighter: boolean | undefined;
  return [0, 255].some((value) => {
    const surface = composite(background, [value, value, value]);
    const a = luminance(surface);
    const b = luminance(composite(text, surface));
    if (lighter !== undefined && lighter !== b > a) return true;
    lighter = b > a;
    return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) < 4.5;
  });
}

export function BadgePreview() {
  const prefs = useAppearance();
  const config = prefs["ui.card_overlays"] ?? prefs.defaults;
  const samples = [posterBadgeColours(config)];
  for (const item of Object.values(config?.items ?? {})) {
    if (item?.enabled && item.accentColor)
      samples.push(posterBadgeColours(config, item.accentColor));
  }
  const lowContrast = samples.find((sample) =>
    badgeNeedsContrast(sample.color, sample.backgroundColor),
  );
  const colours = lowContrast ?? samples[0];
  return (
    <div className="astrid-pref-list" data-setting="badges">
      <SettingsRow label={t("Saved colours")}>
        <span className="astrid-badge-preview" style={colours}>
          {t("4K · HDR")}
        </span>
      </SettingsRow>
      {lowContrast && (
        <p role="status" className="astrid-badge-warning">
          <Icon name="warningCircle" size={16} />{" "}
          {t(
            "These colours may be hard to read. Turn on High Contrast to use white text on black.",
          )}
        </p>
      )}
      <SettingsRow label={t("High Contrast")}>
        <span className="astrid-badge-preview" data-high>
          {t("4K · HDR")}
        </span>
      </SettingsRow>
    </div>
  );
}
