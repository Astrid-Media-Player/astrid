// Alphabet navigation helpers for a title-ordered library grid.
//
// The server's letter index carries the letters that have titles, each
// letter's first list position, and the runs that cover the whole result.
// Runs (not letters) map a list position to its letter, because a database
// collation can sort part of a letter's titles apart from the rest.
import type { LibraryLetterPayload, LibraryLetterRunPayload } from "../../bridge/types";

/** The bar's entries in display order; `#` holds digits, symbols and others. */
export const ALPHABET_LETTERS = ["#", ..."ABCDEFGHIJKLMNOPQRSTUVWXYZ"] as const;

/** The letter whose titles occupy `position` in the sorted list. */
export function letterAtPosition(
  runs: readonly LibraryLetterRunPayload[],
  position: number,
): string | undefined {
  let current: LibraryLetterRunPayload | undefined;
  for (const run of runs) {
    if (run.position > position) break;
    current = run;
  }
  return current?.letter;
}

/** The letter's entry in the server's index, or undefined when it has no titles. */
export function letterEntry(
  letters: readonly LibraryLetterPayload[] | undefined,
  letter: string,
): LibraryLetterPayload | undefined {
  return letters?.find((entry) => entry.letter === letter);
}

/** Letters with titles, in display order. */
export function availableLetters(letters: readonly LibraryLetterPayload[] | undefined): string[] {
  if (!letters?.length) return [];
  const present = new Set(letters.map((entry) => entry.letter));
  return ALPHABET_LETTERS.filter((letter) => present.has(letter));
}
