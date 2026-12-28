// Vitest setup. The jsdom environment provides `window`/`document`; the
// bridge and icon tests need nothing further.
import { afterEach, beforeEach } from "vitest";
import { clearToasts, connectToasts } from "../src/components/common/toasts";

// The toast list belongs to the app, not to a screen, so it outlives a root.
// Feature tests have no macOS host. Supply immediate presentation replies.
// Queue priority, deduplication and overflow are covered in WebNotificationQueueTests.
beforeEach(() => {
  const rows = new Map<string | number, { id: number; durationMS?: number }>();
  const disconnect = connectToasts((update, apply) => {
    if (update.kind === "reset") rows.clear();
    if (update.kind === "dismiss") {
      for (const [key, row] of rows) if (row.id === update.id) rows.delete(key);
    }
    if (update.kind === "show") {
      rows.set(update.operation ?? update.id, {
        id: update.id,
        durationMS: update.tone === "success" && !update.actionable ? 4000 : undefined,
      });
    }
    const visible = [...rows.values()];
    apply({ visible, retained: visible.map((row) => row.id) });
  });
  return disconnect;
});
afterEach(clearToasts);

// jsdom has no PointerEvent constructor; the drag-reorder tests dispatch
// pointer events, so give them a MouseEvent-based stand-in carrying the
// pointer fields the app reads.
if (
  typeof globalThis.PointerEvent === "undefined" &&
  typeof globalThis.MouseEvent !== "undefined"
) {
  class PointerEventShim extends MouseEvent {
    pointerId: number;
    isPrimary: boolean;
    pointerType: string;
    constructor(type: string, init: PointerEventInit = {}) {
      super(type, init);
      this.pointerId = init.pointerId ?? 0;
      this.isPrimary = init.isPrimary ?? false;
      this.pointerType = init.pointerType ?? "mouse";
    }
  }
  (globalThis as { PointerEvent?: unknown }).PointerEvent = PointerEventShim;
}
