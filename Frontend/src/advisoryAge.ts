// The Content tab's optional advisory-age badge on movie and series pages.

import type { Appearance } from "./appearance";
import { t } from "./i18n";

const ADVISORY_SOURCE_LABELS: Record<string, string> = {
  commonsense: "Common Sense",
  mdblist: "MDBList",
};

export function showsAdvisoryAge(
  appearance: Appearance,
  age: number | undefined,
  isEpisode: boolean,
): boolean {
  return (
    appearance["catalog.show_advisory_age"] === true && !isEpisode && age !== undefined && age > 0
  );
}

export function advisoryAgePresentation(
  age: number,
  source?: string,
): { label: string; title: string } {
  const sourceLabel = source ? (ADVISORY_SOURCE_LABELS[source] ?? source) : undefined;
  return {
    label: sourceLabel ? t("{source} {age}+", { source: sourceLabel, age }) : t("{age}+", { age }),
    title: sourceLabel
      ? t("{source} suggests age {age} and up.", { source: sourceLabel, age })
      : t("Suggested for ages {age} and up.", { age }),
  };
}
