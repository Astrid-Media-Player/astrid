import type { BridgeClient } from "../../bridge/client";
import {
  Commands,
  type NotificationSnapshot,
  type NotificationTone,
  type NotificationUpdate,
} from "../../bridge/types";

export type ToastTone = NotificationTone;

export interface ToastOptions {
  message: string;
  detail?: string;
  tone: ToastTone;
  operation?: string;
  action?: { label: string; onSelect: () => void };
}

export interface ToastEntry extends ToastOptions {
  id: number;
  durationMS?: number;
}

let entries: readonly ToastEntry[] = [];
let lastID = 0;
const content = new Map<number, ToastOptions>();
const listeners = new Set<() => void>();

function publish(next: readonly ToastEntry[]) {
  entries = next;
  for (const listener of listeners) listener();
}

type Dispatch = (
  update: NotificationUpdate,
  apply: (snapshot: NotificationSnapshot) => void,
) => void;
let dispatch: Dispatch | undefined;

export function connectToasts(send: Dispatch) {
  dispatch = send;
  return () => {
    generation++;
    dispatch = undefined;
    content.clear();
    publish([]);
  };
}

/** Keep command replies in submission order, including a reset on navigation
 * between profiles. Never send button callbacks across the bridge. */
export function connectNativeToasts(bridge: BridgeClient) {
  let pending = Promise.resolve();
  let queued = 0;
  let latest: (() => void) | undefined;
  return connectToasts((update, apply) => {
    queued++;
    pending = pending.then(async () => {
      try {
        const snapshot = await bridge.send<NotificationSnapshot>(Commands.notifications, update);
        if (!Array.isArray(snapshot?.retained) || !Array.isArray(snapshot?.visible)) {
          throw new Error("Invalid notification snapshot");
        }
        // Publish one settled frame for a burst of simultaneous actions.
        latest = () => apply(snapshot);
      } catch {
        // A rejected command must not recursively raise another notification.
        if (update.kind === "show") content.delete(update.id);
        if (update.kind === "dismiss") {
          content.delete(update.id);
          publish(entries.filter((item) => item.id !== update.id));
        }
      } finally {
        if (--queued === 0) {
          latest?.();
          latest = undefined;
        }
      }
    });
  });
}

let generation = 0;
function updateQueue(update: NotificationUpdate) {
  const scope = generation;
  const submitted = lastID;
  dispatch?.(update, (snapshot) => {
    if (scope !== generation) return;
    const retained = new Set(snapshot.retained);
    for (const id of content.keys()) {
      if (id <= submitted && !retained.has(id)) content.delete(id);
    }
    publish(
      snapshot.visible.flatMap(({ id, durationMS }) => {
        const toast = content.get(id);
        return toast ? [{ ...toast, id, durationMS }] : [];
      }),
    );
  });
}

export function showToast(toast: ToastOptions): void {
  const id = ++lastID;
  content.set(id, toast);
  updateQueue({
    kind: "show",
    id,
    message: [toast.message, toast.detail].filter(Boolean).join(" "),
    tone: toast.tone,
    ...(toast.operation ? { operation: toast.operation } : {}),
    actionable: !!toast.action,
  });
}

export function dismissToast(id: number): void {
  updateQueue({ kind: "dismiss", id });
}

export function clearToasts(): void {
  generation++;
  content.clear();
  if (entries.length) publish([]);
  updateQueue({ kind: "reset" });
}

export function currentToasts(): readonly ToastEntry[] {
  return entries;
}

export function subscribeToToasts(listener: () => void): () => void {
  listeners.add(listener);
  return () => listeners.delete(listener);
}
