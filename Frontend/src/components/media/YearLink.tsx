import { createContext, useContext } from "react";
import { t } from "../../i18n";
import { MetadataLink } from "./MetadataLink";

export interface YearNavigation {
  /** Whether the profile has a library that lists this kind of title by year. */
  canOpen: (kind: string) => boolean;
  open: (year: number, kind: string) => void;
}

/** How a year opens its library, provided by the shell. Without it, years are plain text. */
export const YearNavigationContext = createContext<YearNavigation | null>(null);

/** Silo sends no year, or 0, for a title whose year it does not know. */
export function isReleaseYear(year: number | undefined): year is number {
  return year !== undefined && Number.isInteger(year) && year >= 1000 && year <= 9999;
}

/** A title's release year, linked to the library of its kind filtered by that
 * year. Only films and series are listed by release year: an episode's year is
 * when it aired, so for one it stays plain text. */
export function YearLink({ year, kind }: { year: number; kind: string }) {
  const navigation = useContext(YearNavigationContext);
  const isListed = kind === "movie" || kind === "series";
  if (!isListed || !isReleaseYear(year) || !navigation?.canOpen(kind)) return <>{year}</>;
  return (
    <MetadataLink
      label={t("Show titles from {year}", { year: String(year) })}
      onSelect={() => navigation.open(year, kind)}
    >
      {year}
    </MetadataLink>
  );
}
