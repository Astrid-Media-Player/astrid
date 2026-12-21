import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { App } from "./app/App";
import { installContextMenuHandling } from "./utils/contextMenu";
import { setLocale } from "./i18n";

// Start in the device's language (match device) until the native side reports
// the acting profile's `ui.app_language` over the bridge (`app.stateChanged` /
// `app.languageChanged`), which then controls the interface language.
setLocale(typeof navigator !== "undefined" ? navigator.language : undefined);

// Suppress the WebView's own right-click menu and right-click text selection
// for the app's custom context menu; editable fields keep text selection.
installContextMenuHandling();

// Left-button drag on an image drags the image file (and shows the browser's
// ghost): disabled across the interface so artwork cannot be pulled out.
document.addEventListener("dragstart", (event) => {
  if (event.target instanceof Element && event.target.closest("img")) {
    event.preventDefault();
  }
});

// The root mounts into `#root` in index.html, hosted by WKWebView inside the
// native app. There is no dev-server runtime dependency: the built bundle is
// packaged into the app and loaded from the bundle's Resources.
const container = document.getElementById("root");
if (!container) {
  throw new Error("Root container #root was not found");
}

createRoot(container).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
