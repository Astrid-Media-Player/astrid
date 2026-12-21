import { describe, expect, it } from "vitest";
import { blockNativeContextMenu } from "../src/utils/contextMenu";

// The native context menu is disabled until the app supplies a custom one.
// The DOM-level handler prevents the event for every target (so a custom menu
// replacing it only has to stop propagation or let this default stand).
describe("blockNativeContextMenu", () => {
  it("prevents the native menu on ordinary content", () => {
    const event = new MouseEvent("contextmenu", { cancelable: true });
    blockNativeContextMenu(event);
    expect(event.defaultPrevented).toBe(true);
  });

  it("prevents the native menu on editable fields too", () => {
    const input = document.createElement("input");
    document.body.appendChild(input);
    const event = new MouseEvent("contextmenu", { bubbles: true, cancelable: true });
    input.dispatchEvent(event);
    blockNativeContextMenu(event);
    expect(event.defaultPrevented).toBe(true);
    input.remove();
  });
});
