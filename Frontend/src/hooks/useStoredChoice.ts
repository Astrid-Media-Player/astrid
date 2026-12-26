import { useState } from "react";

/** One of a few choices, remembered on this Mac. `initial` wins over what was saved. */
export function useStoredChoice(key: string, choices: [string, ...string[]], initial?: string) {
  const [value, setValue] = useState(() => {
    if (initial && choices.includes(initial)) return initial;
    try {
      const saved = localStorage.getItem(key);
      if (saved && choices.includes(saved)) return saved;
    } catch {
      /* Storage may be disabled. */
    }
    return choices[0];
  });
  return [
    value,
    (next: string) => {
      setValue(next);
      try {
        localStorage.setItem(key, next);
      } catch {
        /* Keep the in-memory choice. */
      }
    },
  ] as const;
}
