// Keep the bridge key searchable alongside the words shown in the interface.
export function searchWords(text: string) {
  return text
    .replace(/([a-z])([A-Z])/g, "$1 $2")
    .normalize("NFKD")
    .replace(/\p{M}/gu, "")
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim()
    .replace(/\b(?:captions?|subtitles)\b/g, "subtitle")
    .replace(/\bcolor(s?)\b/g, "colour$1")
    .replace(/\bfavorite(s?)\b/g, "favourite$1")
    .replace(/\bbehavior(s?)\b/g, "behaviour$1")
    .replace(/\bcenter(s)?\b/g, "centre$1")
    .replace(/\bcenter(ed|ing)\b/g, "centr$1")
    .replace(/\b(custom|organ|priorit|normal|synchron)iz(e|es|ed|ing|ation)\b/g, "$1is$2")
    .replace(/\bprogram(s?)\b/g, "programme$1")
    .replace(/\b(cancel|label)(ed|ing)\b/g, "$1l$2");
}

// Accept a single typo in longer names, including swapped adjacent letters.
// Keep short queries and descriptions literal to avoid noisy matches.
function closeWord(a: string, b: string) {
  if (a.length < 5 || Math.abs(a.length - b.length) > 1) return false;
  if (a.length > b.length) [a, b] = [b, a];
  let i = 0;
  while (i < a.length && a[i] === b[i]) i++;
  if (a.length !== b.length) return a.slice(i) === b.slice(i + 1);
  return (
    a.slice(i + 1) === b.slice(i + 1) ||
    (a[i] === b[i + 1] && a[i + 1] === b[i] && a.slice(i + 2) === b.slice(i + 2))
  );
}

export function settingsMatcher(phrase: string) {
  const terms = phrase.split(" ");
  const match = (title: string, context: string, details: string[], key = "") => {
    const name = searchWords(title);
    const identifier = searchWords(key);
    if (phrase === name || (key && phrase === identifier)) return 100;
    if (!phrase) return 0;
    const path = searchWords(context).split(" ");
    const names = name.split(" ");
    const extra = details.map(searchWords).join(" ");
    let score = 0;
    let specific = false;
    for (const term of terms) {
      if (names.some((word) => word.startsWith(term))) score += 8;
      else if (path.includes(term)) {
        score += 2;
        continue;
      } else if (name.includes(term)) score += 5;
      else if (identifier.includes(term)) score += 4;
      else if (extra.includes(term)) score += 3;
      else if (names.some((word) => closeWord(term, word))) score += 1;
      else return 0;
      specific = true;
    }
    return specific ? score / terms.length + (name.startsWith(phrase) ? 5 : 0) : 0;
  };
  return match;
}

export function nextSettingsResult<T>(visible: T[], index: number, key: "ArrowUp" | "ArrowDown") {
  if (!visible.length) return undefined;
  if (index < 0) return key === "ArrowDown" ? visible[0] : visible[visible.length - 1];
  const step = key === "ArrowDown" ? 1 : -1;
  return visible[(index + step + visible.length) % visible.length];
}
