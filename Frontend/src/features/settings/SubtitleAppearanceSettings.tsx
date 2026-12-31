import { Slider } from "../../components/forms/Slider";
import { useEffect, useRef, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type SubtitleAppearancePayload as Settings } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { Switch } from "../../components/common/Switch";
import { Select } from "../../components/forms/Input";
import { SettingsDisclosure } from "./SettingsDisclosure";
import { t } from "../../i18n";
import { SavingStatus, SettingsRow } from "./SettingsRow";

type Setting = "appearance" | "brightness";
type Style = Settings["appearance"];
type Range = keyof Settings["brightness"];
const formats = { sdr: "SDR", hdr: "HDR", dolbyVision: "Dolby Vision" };

function Percent({
  label,
  value,
  min,
  onChange,
}: {
  label: string;
  value: number;
  min: number;
  onChange: (value: number) => void;
}) {
  return (
    <SettingsRow label={label}>
      <Slider
        className="astrid-settings-slider"
        aria-label={label}
        min={min}
        max={100}
        value={value}
        onChange={(event) => onChange(event.target.valueAsNumber)}
      />
      <span className="astrid-settings-slider__value">{value}%</span>
    </SettingsRow>
  );
}

function Preview({ style, brightness }: { style: Style; brightness: number }) {
  const bg =
    style.backgroundColor +
    Math.round((style.backgroundOpacity * 255) / 100)
      .toString(16)
      .padStart(2, "0");
  const shadow =
    style.backgroundStyle === "shadow"
      ? `0 2px 3px ${bg}`
      : style.backgroundStyle === "outline"
        ? [
            [2, 0],
            [-2, 0],
            [0, 2],
            [0, -2],
          ]
            .map(([x, y]) => `${x}px ${y}px 0 ${bg}`)
            .join(", ")
        : "none";
  const size = { small: 18, medium: 23, large: 28, xlarge: 34, xxlarge: 40 }[style.fontSize];
  return (
    <div
      className="astrid-subtitle-appearance-preview"
      role="img"
      aria-label={t("Subtitle appearance")}
      style={{ alignItems: style.position === "top" ? "flex-start" : "flex-end" }}
    >
      <span
        className="astrid-subtitle-appearance-preview__cue"
        style={{
          marginBottom: style.position === "lower-third" ? 34 : 0,
          backgroundColor: style.backgroundStyle === "box" ? bg : "transparent",
          fontSize: size,
          fontFamily: style.fontFamily,
          filter: `brightness(${brightness}%)`,
        }}
      >
        <span
          style={{
            opacity: style.textOpacity / 100,
            color: style.fontColor,
            textShadow: shadow,
            WebkitTextStroke: style.textOutline ? `2px ${style.textOutlineColor}` : undefined,
            paintOrder: "stroke fill",
          }}
        >
          {t("We’re almost there.")}
        </span>
      </span>
    </div>
  );
}

function StyleRows({
  style,
  update,
  reveal,
}: {
  reveal: boolean;
  style: Style;
  update: (patch: Partial<Style>) => void;
}) {
  function choice(
    key: "fontSize" | "fontFamily" | "position" | "backgroundStyle",
    label: string,
    labels: Record<string, string>,
  ) {
    const options = Object.entries(labels).map(([value, name]) => ({ value, label: name }));
    const change = (value: string) => update({ [key]: value });
    return (
      <SettingsRow label={label}>
        {key === "position" || key === "backgroundStyle" ? (
          <SegmentedControl
            ariaLabel={label}
            options={options}
            value={style[key]}
            onChange={change}
          />
        ) : (
          <Select
            className="astrid-pref-select--control"
            aria-label={label}
            value={style[key]}
            onChange={(event) => change(event.target.value)}
          >
            {options.map((option) => (
              <option key={option.value} value={option.value}>
                {option.label}
              </option>
            ))}
          </Select>
        )}
      </SettingsRow>
    );
  }
  function color(key: "fontColor" | "textOutlineColor" | "backgroundColor", label: string) {
    return (
      <SettingsRow label={label}>
        <span className="astrid-pref-row__detail">{style[key].toUpperCase()}</span>
        <input
          className="astrid-subtitle-color"
          type="color"
          aria-label={label}
          value={style[key]}
          onChange={(event) => update({ [key]: event.target.value })}
        />
      </SettingsRow>
    );
  }
  const fonts: Record<string, string> = {
    "sans-serif": t("Sans Serif"),
    serif: t("Serif"),
    monospace: t("Monospace"),
    Georgia: "Georgia",
    Helvetica: "Helvetica",
    Menlo: "Menlo",
  };
  if (!Object.keys(fonts).includes(style.fontFamily)) fonts[style.fontFamily] = style.fontFamily;
  return (
    <div className="astrid-pref-list">
      {choice("fontFamily", t("Font"), fonts)}
      {choice("fontSize", t("Text size"), {
        small: t("Small"),
        medium: t("Medium"),
        large: t("Large"),
        xlarge: t("Extra Large"),
        xxlarge: t("Largest"),
      })}
      {color("fontColor", t("Text colour"))}
      {choice("position", t("Position"), {
        bottom: t("Bottom"),
        "lower-third": t("Lower Third"),
        top: t("Top"),
      })}
      <SettingsDisclosure name="subtitle-style" reveal={reveal}>
        <Percent
          label={t("Text opacity")}
          min={1}
          value={style.textOpacity}
          onChange={(textOpacity) => update({ textOpacity })}
        />
        <SettingsRow label={t("Text outline")}>
          <Switch
            label={t("Text outline")}
            checked={style.textOutline}
            onChange={(textOutline) => update({ textOutline })}
          />
        </SettingsRow>
        {style.textOutline && color("textOutlineColor", t("Outline colour"))}
        {choice("backgroundStyle", t("Background"), {
          box: t("Box"),
          shadow: t("Shadow"),
          outline: t("Outline"),
          none: t("None"),
        })}
        {style.backgroundStyle !== "none" && (
          <>
            {color("backgroundColor", t("Background colour"))}
            <Percent
              label={t("Background opacity")}
              min={0}
              value={style.backgroundOpacity}
              onChange={(backgroundOpacity) => update({ backgroundOpacity })}
            />
          </>
        )}
      </SettingsDisclosure>
    </div>
  );
}

export function subtitleSearchLabels() {
  return {
    appearance: [
      t("Subtitle appearance"),
      t("Image-based and burned-in subtitles can’t be restyled."),
      t("Font"),
      t("Text size"),
      t("Text colour"),
      t("Text opacity"),
      t("Text outline"),
      t("Outline colour"),
      t("Background"),
      t("Background colour"),
      t("Background opacity"),
      t("Position"),
    ],
    brightness: [
      t("Subtitle brightness"),
      t("Adjust brightness for each video format."),
      ...Object.values(formats),
    ],
  };
}

export function SubtitleAppearanceSettings({
  track,
  matches,
  reveal = false,
}: {
  reveal?: boolean;
  track: <T>(run: () => Promise<T>) => Promise<T>;
  matches?: { appearance: boolean; brightness: boolean };
}) {
  const bridge = useBridge();
  const [settings, setSettings] = useState<Settings | null>(null);
  const [error, setError] = useState(false);
  const [retry, setRetry] = useState(0);
  const [reset, setReset] = useState<Setting | null>(null);
  const [range, setRange] = useState<Range>("sdr");
  const [saving, setSaving] = useState(false);
  const pending = useRef(new Map<Setting, Style | Settings["brightness"] | null>());
  const confirmed = useRef<Settings | null>(null);

  useEffect(() => {
    let cancelled = false;
    bridge
      .send<Settings>(Commands.playbackGetSubtitleAppearance, {})
      .then((result) => {
        if (cancelled) return;
        if (!result?.appearance || !result.brightness) return setError(true);
        confirmed.current = result;
        setSettings(result);
      })
      .catch(() => {
        if (!cancelled) setError(true);
      });
    return () => {
      cancelled = true;
    };
  }, [bridge, retry]);

  if (!settings)
    return error ? (
      <div role="alert" className="astrid-pref-row__error">
        {t("Subtitle settings couldn't be loaded.")}
        <Button
          variant="subtle"
          size="sm"
          onClick={() => {
            setError(false);
            setRetry(retry + 1);
          }}
        >
          {t("Try again")}
        </Button>
      </div>
    ) : (
      <p role="status" className="astrid-settings-card__hint">
        {t("Loading preferences")}
      </p>
    );

  // Keep the preview responsive, but send only the latest drag value while a
  // previous write is in flight. Never echo scope metadata back as a setting.
  function write(key: Setting, document: Style | Settings["brightness"] | null) {
    if (document) setSettings((state) => state && { ...state, [key]: document });
    pending.current.set(key, document);
    if (saving) return;
    setSaving(true);
    setError(false);
    void track(async () => {
      try {
        while (pending.current.size) {
          const [setting, value] = pending.current.entries().next().value!;
          pending.current.delete(setting);
          confirmed.current =
            value === null
              ? await bridge.send<Settings>(Commands.playbackResetSubtitleAppearance, { setting })
              : await bridge.send<Settings>(Commands.playbackSetSubtitleAppearance, {
                  setting,
                  value,
                });
        }
      } catch {
        pending.current.clear();
        setError(true);
      } finally {
        setSettings(confirmed.current);
        setSaving(false);
      }
    });
  }

  const { appearance, brightness, appearanceScope, brightnessScope } = settings;
  const scope = (key: Setting) => (key === "appearance" ? appearanceScope : brightnessScope);
  const actions = (key: Setting) => (
    <div className="astrid-subtitle-actions">
      <span className="astrid-settings-card__hint">
        {scope(key) !== "profile_device"
          ? t("Changes sync with your profile.")
          : key === "appearance"
            ? t("Saving updates your Silo profile and removes this Mac’s appearance override.")
            : t("Changes apply to this Mac only.")}
      </span>
      <Button
        variant="subtle"
        size="sm"
        type="button"
        disabled={saving || scope(key) === "default"}
        onClick={() => setReset(key)}
      >
        {t("Reset to default")}
      </Button>
    </div>
  );
  return (
    <>
      {(!matches || matches.appearance) && appearanceScope !== "unavailable" && (
        <section
          className="astrid-settings-card"
          data-setting="appearance"
          aria-label={t("Subtitle appearance")}
        >
          <header className="astrid-settings-card__head">
            <h3>{t("Subtitle appearance")}</h3>
            <p className="astrid-settings-card__hint">
              {t("Image-based and burned-in subtitles can’t be restyled.")}
            </p>
          </header>
          <Preview style={appearance} brightness={brightness[range]} />
          <StyleRows
            reveal={!!matches || reveal}
            style={appearance}
            update={(patch) => write("appearance", { ...appearance, ...patch })}
          />
          {actions("appearance")}
        </section>
      )}
      {(!matches || matches.brightness) && brightnessScope !== "unavailable" && (
        <section
          className="astrid-settings-card"
          data-setting="brightness"
          aria-label={t("Subtitle brightness")}
        >
          <SettingsDisclosure
            name="subtitle-brightness"
            label={t("Subtitle brightness")}
            reveal={!!matches || reveal}
          >
            <header className="astrid-settings-card__head">
              {matches && <h3>{t("Subtitle brightness")}</h3>}
              <p className="astrid-settings-card__hint">
                {t("Adjust brightness for each video format.")}
              </p>
            </header>
            <Preview style={appearance} brightness={brightness[range]} />
            <div className="astrid-pref-list">
              {(Object.keys(formats) as Range[]).map((key) => (
                <Percent
                  key={key}
                  label={formats[key]}
                  min={10}
                  value={brightness[key]}
                  onChange={(value) => {
                    setRange(key);
                    write("brightness", { ...brightness, [key]: value });
                  }}
                />
              ))}
            </div>
            {actions("brightness")}
          </SettingsDisclosure>
        </section>
      )}
      {saving && <SavingStatus />}
      {error && (
        <span className="astrid-pref-row__error" role="alert">
          {t("Could not save subtitle settings. Try again.")}
        </span>
      )}
      {reset && (
        <ConfirmDialog
          title={
            reset === "appearance"
              ? t("Reset subtitle appearance?")
              : t("Reset subtitle brightness?")
          }
          message={
            scope(reset) === "profile_device"
              ? reset === "appearance"
                ? t("Remove this Mac’s appearance override and your profile’s appearance settings?")
                : t(
                    "Remove this Mac’s local override and use your server's profile settings instead?",
                  )
              : reset === "appearance"
                ? t(
                    "Remove your profile’s subtitle appearance settings and use the server defaults.",
                  )
                : t(
                    "Remove your profile’s brightness settings for all three video formats and use the server defaults.",
                  )
          }
          confirmLabel={t("Reset to default")}
          onCancel={() => setReset(null)}
          onConfirm={() => {
            setReset(null);
            write(reset, null);
          }}
        />
      )}
    </>
  );
}
