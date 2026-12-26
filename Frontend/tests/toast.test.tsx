import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { Toast, ToastRegion } from "../src/components/common/Toast";

// The toast region is portalled to document.body so its `position: fixed`
// anchors to the window's bottom edge, not to a transformed ancestor (the
// page transition wrapper keeps a transform, which on a short page left the
// toast floating high above the bottom).
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

describe("ToastRegion", () => {
  it("renders the toast in a body portal, fixed to the window bottom", () => {
    document.body.innerHTML = '<div id="app"><div class="astrid-page__transition"></div></div>';
    const app = document.getElementById("app")!;
    const root = createRoot(app);
    act(() => {
      root.render(
        <ToastRegion>
          <Toast message="Added to watchlist" tone="success" />
        </ToastRegion>,
      );
    });
    // The region is not inside the (transformed) page wrapper: it is on body.
    const region = document.querySelector(".astrid-toast-region");
    expect(region).not.toBeNull();
    expect(region?.parentElement).toBe(document.body);
    expect(app.querySelector(".astrid-toast-region")).toBeNull();
    expect(region?.querySelector(".astrid-toast__message")?.textContent).toBe("Added to watchlist");
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
