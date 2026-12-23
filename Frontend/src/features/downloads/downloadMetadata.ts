/** True for server-generated season/series labels such as "Season 5". */
export function isSeasonLabel(value: string | undefined): boolean {
  return /^(?:season|series)\s+\d+$/i.test(value?.trim() ?? "");
}
