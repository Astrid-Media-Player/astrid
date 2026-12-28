// Vitest setup. The jsdom environment provides `window`/`document`; the
// bridge and icon tests need nothing further.
import { afterEach } from "vitest";
import { clearToasts } from "../src/components/common/toasts";

// The toast list belongs to the app, not to a screen, so it outlives a root.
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
