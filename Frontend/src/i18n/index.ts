// Register translations by English source text, including named placeholders.
type Catalog = Readonly<Record<string, string>>;
const registeredCatalogs = new Map<string, Catalog>();

export function shippedLocales(): string[] {
  return [...new Set(["en", ...registeredCatalogs.keys()])];
}

/** The active locale's BCP 47 tag (for `toLocaleDateString` etc.). */
let activeLocale = "en";

/** The shipped or registered catalog key the active locale resolves to. */
let activeCatalogTag: string | undefined;

/** Subscribers notified when the active locale changes (React re-render). */
const localeListeners = new Set<() => void>();

/** Registers a locale catalog (additive over English via `t`'s fallback). */
export function registerLocale(locale: string, catalog: Catalog): void {
  registeredCatalogs.set(locale, catalog);
  // Registering the active language's catalog may change what it resolves to.
  activeCatalogTag = resolveCatalogTag(activeLocale) ?? activeCatalogTag;
  notifyIfChanged();
}

function notifyIfChanged(): void {
  for (const listener of localeListeners) listener();
}

/** The locale's language part, script and region. */
function parseTag(tag: string): { language: string; script: string; region: string } {
  let language = "";
  let script = "";
  let region = "";
  for (const part of tag.replace(/_/g, "-").split("-")) {
    if (!part || part.length === 1) continue; // singleton extension
    if (!language) language = part.toLowerCase();
    else if (part.length === 4 && /^[A-Za-z]+$/.test(part)) script = part.toLowerCase();
    else if ((part.length === 2 && /^[A-Za-z]+$/.test(part)) || part.length === 3)
      region = part.toUpperCase();
  }
  return { language, script, region };
}

/** Matches a BCP 47 tag against a list of candidate locale tags using Silo's
 * documented client rules (`es-MX` → `es`, `pt` → `pt-BR`, `zh-CN` →
 * `zh-Hans`, `zh-TW` → `zh-Hant`, `no` → `nb`). Returns the matching candidate
 * or undefined. */
export function matchLocaleTag(
  tag: string | undefined,
  candidates: readonly string[],
): string | undefined {
  if (!tag) return undefined;
  const trimmed = tag.trim();
  if (!trimmed) return undefined;
  const lower = trimmed.toLowerCase();
  // Pseudo-locales and private-use tags never select a real language.
  if (lower.startsWith("x-") || lower.startsWith("en-xa") || lower.startsWith("ar-xb"))
    return undefined;

  const { language, script, region } = parseTag(trimmed);
  if (!language) return undefined;
  // Norwegian sent as `no` matches Norwegian Bokmål (`nb`).
  const wanted = language === "no" ? "nb" : language;
  // Exact tag first (case-insensitive).
  const exact = candidates.find(
    (candidate) => candidate.toLowerCase() === lower.replace(/_/g, "-"),
  );
  if (exact) return exact;
  const sameLanguage = candidates.filter((candidate) => parseTag(candidate).language === wanted);
  if (sameLanguage.length === 0) return undefined;

  // Chinese matches by script: zh, zh-CN, zh-SG → zh-Hans; zh-TW, zh-HK → zh-Hant.
  if (wanted === "zh") {
    const candidateScript = (candidate: string): string => {
      const parsed = parseTag(candidate);
      if (parsed.script) return parsed.script;
      const regionCode = parsed.region;
      return regionCode === "TW" || regionCode === "HK" || regionCode === "MO" ? "hant" : "hans";
    };
    const wantedScript =
      script || (region === "TW" || region === "HK" || region === "MO" ? "hant" : "hans");
    return sameLanguage.find((candidate) => candidateScript(candidate) === wantedScript);
  }

  // A shipped region variant (`pt-PT` reached by region).
  if (region) {
    const regionMatch = sameLanguage.find((candidate) => parseTag(candidate).region === region);
    if (regionMatch) return regionMatch;
  }
  // The plain language tag.
  const plain = sameLanguage.find((candidate) => !candidate.includes("-"));
  if (plain) return plain;
  // A regional variant: the language's default region (`pt` → `pt-BR`),
  // otherwise the first listed.
  const defaultRegion: Record<string, string> = {
    pt: "BR",
    es: "ES",
    fr: "FR",
    de: "DE",
    en: "US",
    zh: "CN",
  };
  const wantedRegion = defaultRegion[wanted];
  if (wantedRegion) {
    const variant = sameLanguage.find((candidate) => parseTag(candidate).region === wantedRegion);
    if (variant) return variant;
  }
  return sameLanguage[0];
}

/** The registered or shipped catalog key for a localized tag, if any. */
function resolveCatalogTag(tag: string | undefined): string | undefined {
  return matchLocaleTag(tag, shippedLocales());
}

/** The shipped locale the device's language list resolves to, else "en". */
function deviceLocale(): string {
  const languages =
    typeof navigator !== "undefined"
      ? navigator.languages && navigator.languages.length
        ? navigator.languages
        : navigator.language
          ? [navigator.language]
          : []
      : [];
  for (const language of languages) {
    const matched = matchLocaleTag(language, shippedLocales());
    if (matched) return matched;
  }
  return "en";
}

/** Sets the active locale: `locale` empty follows the device list; a tag the
 * build does not ship (a stored `ui.app_language` naming a language this
 * build does not translate, which Silo's open setting allows) falls back to
 * English. The raw tag is kept for locale formatting; catalogs resolve through
 * the matching rules. Returns the active tag. */
export function setLocale(locale: string | undefined): string {
  const trimmed = locale?.trim() ?? "";
  const catalogTag = trimmed ? resolveCatalogTag(trimmed) : undefined;
  const next = trimmed ? (catalogTag ? trimmed : "en") : deviceLocale();
  const nextCatalogTag = resolveCatalogTag(next) ?? "en";
  const changed = next !== activeLocale || nextCatalogTag !== activeCatalogTag;
  activeLocale = next;
  activeCatalogTag = nextCatalogTag;
  if (changed) notifyIfChanged();
  return activeLocale;
}

/** Applies the resolved interface language the native side reports (the
 * acting profile's `ui.app_language` matched against the shipped languages,
 * or the device language when it is unset). `tag` is already resolved. */
export function applyResolvedLanguage(tag: string | undefined): string {
  return setLocale(tag);
}

/** Subscribes to active-locale changes (used by React's locale hook). */
export function subscribeLocale(listener: () => void): () => void {
  localeListeners.add(listener);
  return () => {
    localeListeners.delete(listener);
  };
}

export function getLocale(): string {
  return activeLocale;
}

/** Whether the build ships a translation catalog for a language tag. */
export function isShippedLocale(locale: string): boolean {
  return resolveCatalogTag(locale) !== undefined;
}

/** Parses the numeric selection value for a plural template from a param:
 * `"1,240"` / `"1 240"` / 1240 all select on 1240. */
function numericCount(value: string | number | undefined): number | undefined {
  if (typeof value === "number") return Number.isFinite(value) ? Math.trunc(value) : undefined;
  if (typeof value !== "string") return undefined;
  const digits = value.replace(/[^\d-]/g, "");
  if (!digits) return undefined;
  const parsed = Number(digits);
  return Number.isFinite(parsed) ? parsed : undefined;
}

/** Renders an ICU-style plural template `{count, plural, one {…} other {…}}`
 * with the CLDR category for the active locale (`Intl.PluralRules`). */
function renderPlural(
  template: string,
  params: Record<string, string | number>,
): string | undefined {
  const match = /^\{\s*(\w+)\s*,\s*plural\s*,\s*([\s\S]*)\}\s*$/.exec(template);
  if (!match) return undefined;
  const arg = match[1] ?? "count";
  const count = numericCount(params[arg]);
  if (count === undefined) return undefined;
  const forms: Record<string, string> = {};
  const pattern = /(zero|one|two|few|many|other)\s*\{((?:[^{}]|\{[^{}]*\})*)\}/g;
  let form: RegExpExecArray | null;
  while ((form = pattern.exec(match[2] ?? ""))) {
    if (form[1] && form[2] !== undefined) forms[form[1]] = form[2];
  }
  let category = "other";
  try {
    category = new Intl.PluralRules(
      activeCatalogTag && activeCatalogTag !== "en" ? activeCatalogTag : activeLocale,
    ).select(count);
  } catch {
    category = count === 1 ? "one" : "other";
  }
  const chosen = forms[category] ?? forms.other;
  if (chosen === undefined) return undefined;
  return chosen.replace(/#/g, String(params[arg] ?? count));
}

/** Use English when a locale omits a message. */
export function t(source: string, params?: Record<string, string | number>): string {
  const catalog = registeredCatalogs.get(activeCatalogTag ?? "en");
  let template =
    catalog && Object.prototype.hasOwnProperty.call(catalog, source)
      ? (catalog[source] ?? source)
      : source;
  if (template.includes(", plural,")) {
    const plural = renderPlural(template, params ?? {});
    if (plural !== undefined) template = plural;
  }
  if (!params) return template;
  return template.replace(/\{(\w+)\}/g, (match, name: string) =>
    Object.prototype.hasOwnProperty.call(params, name) ? String(params[name]) : match,
  );
}

/** Formats a whole number for counting text in the active locale, with the
 * locale's digit grouping (1,240 / 1 240). Used wherever a count appears in a
 * sentence ("1,240 titles"), so a raw digits string never reaches the UI. */
export function formatCount(value: number): string {
  if (!Number.isFinite(value)) return "";
  return Math.round(value).toLocaleString(activeLocale);
}

/** Formats a 0 to 1 ratio as a whole percentage in the active locale. Rounds
 * down, so an unfinished title never reads 100%. */
export function formatPercent(ratio: number): string {
  if (!Number.isFinite(ratio)) return "";
  // The epsilon keeps binary fractions such as 0.29 from losing a percent.
  const whole = Math.floor(ratio * 100 + 1e-9) / 100;
  return whole.toLocaleString(activeLocale, { style: "percent", maximumFractionDigits: 0 });
}

/** The clock the profile's time format asks for; undefined leaves it to the locale. */
function preferredHourCycle(): "h23" | "h12" | undefined {
  const format =
    typeof document === "undefined" ? undefined : document.documentElement.dataset.timeFormat;
  return format === "24h" ? "h23" : format === "12h" ? "h12" : undefined;
}

/** Formats the time of day of an epoch instant in a named time zone. */
export function formatClock(ms: number, timeZone?: string): string {
  return new Date(ms).toLocaleTimeString(activeLocale, {
    hour: "numeric",
    minute: "2-digit",
    hourCycle: preferredHourCycle(),
    timeZone,
  });
}

/** Formats an ISO 8601 instant in the active locale, falling back to the raw
 * text when it is not a date. */
export function formatInstant(raw: string | undefined | null): string {
  if (!raw) return "";
  const date = new Date(raw);
  if (Number.isNaN(date.getTime())) return raw;
  const prefs = typeof document === "undefined" ? undefined : document.documentElement.dataset;
  const hourCycle = preferredHourCycle();
  if (prefs?.dateFormat && prefs.dateFormat !== "auto") {
    const local = [
      date.getFullYear(),
      String(date.getMonth() + 1).padStart(2, "0"),
      String(date.getDate()).padStart(2, "0"),
    ];
    const clock = date.toLocaleTimeString(activeLocale, {
      hour: "numeric",
      minute: "2-digit",
      hourCycle,
    });
    return [formatDate(local.join("-")), clock].join(" ");
  }
  return date.toLocaleString(activeLocale, {
    hourCycle,
    year: "numeric",
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });
}

/** Formats a `YYYY-MM-DD` calendar date in the active locale (parsed at noon so
 * a daylight-saving transition cannot move it to another day). */
export function formatDate(raw: string | undefined, options?: Intl.DateTimeFormatOptions): string {
  if (!raw) return "";
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(raw.trim());
  if (!match) return "";
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const date = new Date(year, month - 1, day, 12);
  if (date.getFullYear() !== year || date.getMonth() !== month - 1 || date.getDate() !== day) {
    return "";
  }
  switch (
    typeof document === "undefined" ? undefined : document.documentElement.dataset.dateFormat
  ) {
    case "DD/MM/YYYY":
      return [match[3], match[2], match[1]].join("/");
    case "MM/DD/YYYY":
      return [match[2], match[3], match[1]].join("/");
    case "YYYY-MM-DD":
      return match[0];
  }
  return date.toLocaleDateString(
    activeLocale,
    options ?? { day: "numeric", month: "short", year: "numeric" },
  );
}

/** The localized display name of a language tag in the active locale
 * ("pt-BR" → "portugués (Brasil)" in Spanish, "Brazilian Portuguese" in
 * English). */
export function languageName(tag: string): string {
  if (!tag) return "";
  try {
    const names = new Intl.DisplayNames([activeLocale], { type: "language" });
    const name = names.of(tag);
    return name && name !== tag ? name : tag;
  } catch {
    return tag;
  }
}
