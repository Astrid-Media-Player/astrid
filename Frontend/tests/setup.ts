// Vitest setup. The jsdom environment provides `window`/`document`; no further
// global configuration is needed for the bridge and icon tests.
export {};

// jsdom has no PointerEvent constructor; the drag-reorder tests dispatch
// pointer events, so give them a MouseEvent-based stand-in carrying the
// pointer fields the app reads.
if (typeof globalThis.PointerEvent === "undefined" && typeof globalThis.MouseEvent !== "undefined") {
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
