import type { HomeLayoutEdit, HomeLayoutRow } from "../../bridge/types";

/** A row in the editor. `presetID` marks one that is not saved yet. */
export type DraftRow = HomeLayoutRow & { presetID?: string };

/** Only what the draft changed, so a save leaves everything else as Silo has it.
 * Undefined when nothing did. */
export function homeLayoutEdit(saved: HomeLayoutRow[], draft: DraftRow[]) {
  const edit: HomeLayoutEdit = {
    changes: {},
    added: draft.flatMap(({ id, presetID }) => (presetID ? [{ id, presetID }] : [])),
    deleted: saved.filter((row) => !draft.some(({ id }) => id === row.id)).map(({ id }) => id),
  };
  for (const row of draft) {
    const before = saved.find(({ id }) => id === row.id);
    const change: HomeLayoutEdit["changes"][string] = {};
    if (row.hidden !== (before?.hidden ?? false)) change.hidden = row.hidden;
    if (row.hero !== (before?.hero ?? false)) change.hero = row.hero;
    if (before ? row.title !== before.title : row.title !== row.defaultTitle)
      change.title = !row.own && row.title === row.defaultTitle ? "" : row.title;
    if (Object.keys(change).length) edit.changes[row.id] = change;
  }
  // New rows go last by themselves; sending an order fixes every row's place.
  const order = draft.map(({ id }) => id);
  const untouched = [
    ...saved.map(({ id }) => id).filter((id) => !edit.deleted.includes(id)),
    ...edit.added.map(({ id }) => id),
  ];
  if (order.some((id, index) => id !== untouched[index])) edit.order = order;
  return edit.order || edit.added.length || edit.deleted.length || Object.keys(edit.changes).length
    ? edit
    : undefined;
}

/** A UUID for a new row. `crypto.randomUUID` is missing outside secure pages. */
export function newRowID(): string {
  const hex = Array.from(crypto.getRandomValues(new Uint8Array(16)), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
  return hex.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, "$1-$2-$3-$4-$5");
}
