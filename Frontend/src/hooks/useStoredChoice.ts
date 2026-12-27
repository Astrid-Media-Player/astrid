import { useEffect, useState } from "react";

/** Tells every place that shows a choice that it was made somewhere else. */
const CHOSEN = "astrid:stored-choice";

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
  useEffect(() => {
    const onChosen = (event: Event) => {
      const chosen = (event as CustomEvent<{ key: string; value: string }>).detail;
      if (chosen.key === key) setValue(chosen.value);
    };
    window.addEventListener(CHOSEN, onChosen);
    return () => window.removeEventListener(CHOSEN, onChosen);
  }, [key]);
  return [
    value,
    (next: string) => {
      setValue(next);
      window.dispatchEvent(new CustomEvent(CHOSEN, { detail: { key, value: next } }));
      try {
        localStorage.setItem(key, next);
      } catch {
        /* Keep the in-memory choice. */
      }
    },
  ] as const;
}
