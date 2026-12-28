import type { IconName } from "./Icon";

export type ToastTone = "neutral" | "success" | "warning" | "error";

export interface ToastOptions {
  /** One or two full sentences that name what was affected. */
  message: string;
  tone: ToastTone;
  /** Names what is being done. A later toast for the same operation takes this
   * one's place, so "Refreshing…" turns into its own result. */
  operation?: string;
  icon?: IconName;
  /** One way to recover, such as trying again. */
  action?: { label: string; onSelect: () => void };
}

export interface ToastEntry extends ToastOptions {
  id: number;
}

/** More than this covers the page and cannot be read in time. */
export const MAX_TOASTS = 3;

let entries: readonly ToastEntry[] = [];
let lastID = 0;
const listeners = new Set<() => void>();

function publish(next: readonly ToastEntry[]) {
  entries = next;
  for (const listener of listeners) listener();
}

/** Shows a toast above every page, sheet and dialog. It outlives the screen
 * that raised it. Repeating a toast that is still up restarts it. */
export function showToast(toast: ToastOptions): void {
  const entry: ToastEntry = { ...toast, id: ++lastID };
  const index = entries.findIndex(
    (shown) =>
      (toast.operation !== undefined && shown.operation === toast.operation) ||
      (shown.message === toast.message && shown.tone === toast.tone),
  );
  if (index >= 0) {
    publish(entries.map((shown, at) => (at === index ? entry : shown)));
    return;
  }
  const next = [...entries, entry];
  if (next.length > MAX_TOASTS) {
    // Keep failures the longest: they are the ones that need a decision.
    const expendable = next.findIndex((shown) => shown.tone !== "error" && shown !== entry);
    next.splice(Math.max(expendable, 0), 1);
  }
  publish(next);
}

export function dismissToast(id: number): void {
  if (entries.some((shown) => shown.id === id)) publish(entries.filter((shown) => shown.id !== id));
}

export function clearToasts(): void {
  if (entries.length > 0) publish([]);
}

export function currentToasts(): readonly ToastEntry[] {
  return entries;
}

export function subscribeToToasts(listener: () => void): () => void {
  listeners.add(listener);
  return () => listeners.delete(listener);
}
