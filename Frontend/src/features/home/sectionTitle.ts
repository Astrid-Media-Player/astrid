/** Swift resolves built-in section names and preserves custom library names. */
export function rowTitle(row: {
  title: string;
  titleKey?: string;
  titleArgs?: Record<string, string>;
}): string {
  return row.title;
}
