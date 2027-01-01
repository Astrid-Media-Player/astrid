import { useCallback, useEffect, useMemo, useRef, useState } from "react";

/** The titles a page has selected, whatever layout draws them. */
export interface Selection<T> {
  /** At least one item is selected. */
  active: boolean;
  selected: T[];
  has: (id: string) => boolean;
  /** Every item the page has loaded is selected. */
  allSelected: boolean;
  /** Selects or deselects one item. `range` extends from the last one instead. */
  toggle: (id: string, range?: boolean) => void;
  selectAll: () => void;
  /** Deselects these, leaving the other items selected. */
  deselect: (ids: string[]) => void;
  /** Leaves selection mode. */
  end: () => void;
}

interface SelectionState<T> {
  scope: string;
  chosen: ReadonlyMap<string, T>;
  /** Where a Shift-click range starts. */
  anchor?: string;
}

/** Popups and dialogs take Escape and Command-A for themselves. */
const FOREGROUND = '[role="dialog"], [role="alertdialog"], [role="menu"], [role="listbox"]';

function isEditable(target: EventTarget | null): boolean {
  return (
    target instanceof HTMLElement &&
    target.closest("input:not([type=checkbox]), textarea, select, [contenteditable='true']") !==
      null
  );
}

/**
 * Selection with the Mac's conventions, shared by every grid and list.
 *
 * `scope` names the result set. The selection survives a new page, a letter
 * jump or another layout of the same results, and is dropped with the results.
 */
export function useSelection<T>({
  items,
  idOf,
  scope,
  keepsMissing = true,
}: {
  items: T[];
  idOf: (item: T) => string;
  scope: string;
  /** False when `items` is always the complete list, so an item that leaves it
   * no longer exists. A paged list leaves this on. */
  keepsMissing?: boolean;
}): Selection<T> {
  const empty: SelectionState<T> = { scope, chosen: new Map() };
  const [stored, setStored] = useState(empty);
  const state = stored.scope === scope ? stored : empty;
  // Returning to a previous filter must not restore a discarded selection.
  if (stored.scope !== scope) setStored(empty);
  const latest = useRef({ items, idOf });
  latest.current = { items, idOf };

  const update = useCallback(
    (change: (state: SelectionState<T>) => Partial<SelectionState<T>>) =>
      setStored((previous) => {
        const base = previous.scope === scope ? previous : { scope, chosen: new Map<string, T>() };
        return { ...base, ...change(base) };
      }),
    [scope],
  );

  const end = useCallback(() => update(() => ({ chosen: new Map(), anchor: undefined })), [update]);
  const selectAll = useCallback(() => {
    const { items: loaded, idOf: id } = latest.current;
    update(({ chosen }) => {
      const next = new Map(chosen);
      for (const item of loaded) next.set(id(item), item);
      return { chosen: next };
    });
  }, [update]);
  const deselect = useCallback(
    (ids: string[]) =>
      update(({ chosen, anchor }) => {
        const next = new Map(chosen);
        for (const id of ids) next.delete(id);
        return { chosen: next, anchor: next.size > 0 ? anchor : undefined };
      }),
    [update],
  );
  const toggle = useCallback(
    (target: string, range = false) => {
      const { items: loaded, idOf: id } = latest.current;
      update(({ chosen, anchor }) => {
        const next = new Map(chosen);
        const to = loaded.findIndex((item) => id(item) === target);
        const from =
          range && anchor !== undefined ? loaded.findIndex((item) => id(item) === anchor) : -1;
        if (from >= 0 && to >= 0) {
          for (const item of loaded.slice(Math.min(from, to), Math.max(from, to) + 1)) {
            next.set(id(item), item);
          }
          return { chosen: next };
        }
        if (next.has(target)) next.delete(target);
        else if (to >= 0) next.set(target, loaded[to]!);
        return { chosen: next, anchor: next.size > 0 ? target : undefined };
      });
    },
    [update],
  );

  const usable = items.length > 0;
  const { chosen } = state;
  const selected = useMemo(() => {
    if (chosen.size === 0) return [];
    const current = new Map(items.map((item) => [idOf(item), item]));
    return [...chosen].flatMap(([id, item]) => {
      const fresh = current.get(id) ?? (keepsMissing ? item : undefined);
      return fresh === undefined ? [] : [fresh];
    });
  }, [items, idOf, chosen, keepsMissing]);
  const active = selected.length > 0;
  if (!keepsMissing && selected.length !== chosen.size) {
    // A removed item in a complete list should stay deselected if it returns.
    setStored({
      ...state,
      chosen: new Map(selected.map((item) => [idOf(item), item])),
      anchor: active ? state.anchor : undefined,
    });
  }

  useEffect(() => {
    if (!usable && !active) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.defaultPrevented || isEditable(event.target)) return;
      if (document.querySelector(FOREGROUND)) return;
      if (event.key === "Escape" && active) {
        event.preventDefault();
        end();
      } else if (
        event.key.toLowerCase() === "a" &&
        event.metaKey &&
        !event.shiftKey &&
        !event.altKey &&
        !event.ctrlKey
      ) {
        event.preventDefault();
        selectAll();
      }
    };
    // Capture, so that a menu closing on the same Escape is still in place.
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [usable, active, end, selectAll]);

  return {
    active,
    selected,
    has: (id) => chosen.has(id),
    allSelected: usable && items.every((item) => chosen.has(idOf(item))),
    toggle,
    selectAll,
    deselect,
    end,
  };
}
