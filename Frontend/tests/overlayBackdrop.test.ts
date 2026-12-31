import screens from "../src/styles/screens.css?inline";
import { expect, it } from "vitest";

// Include shared rules as well as the overlay's own declarations.
const rules = Array.from(
  screens.replace(/\/\*[\s\S]*?\*\//g, "").matchAll(/([^{}]+)\{([^{}]*)\}/g),
);

function declarations(selector: string): string {
  const matches = rules.filter((rule) =>
    rule[1]!.split(",").some((item) => item.trim() === selector),
  );
  expect(matches.length, `Expected a CSS rule for ${selector}`).toBeGreaterThan(0);
  return matches.map((rule) => rule[2]).join("\n");
}

// The overlays' blur used to sit on the same element as the dialog content.
// Toggling a switch animates a descendant, which in WebKit invalidates the
// ancestor's backdrop-filter and flickers the blurred background. Keep the
// blur on a dedicated layer behind the content instead.
it("keeps blurred modal backdrop filters off the elements hosting animated controls", () => {
  const overlays = [
    {
      overlay: ".astrid-settings-overlay",
      backdrop: ".astrid-settings-overlay::before",
      content: ".astrid-settings",
    },
    {
      overlay: ".astrid-dialog-backdrop",
      backdrop: ".astrid-dialog-backdrop::before",
      content: ".astrid-dialog",
    },
  ];

  for (const { overlay, backdrop, content } of overlays) {
    const overlayRule = declarations(overlay);
    expect(overlayRule).not.toContain("backdrop-filter:");
    // No opacity on the ancestor: while it is below 1 it forms a backdrop
    // root, so the blurred layer cannot see the page until the fade ends.
    expect(overlayRule).not.toMatch(/opacity/);
    const backdropRule = declarations(backdrop);
    expect(backdropRule).toContain("-webkit-backdrop-filter: blur(");
    expect(backdropRule).toContain("backdrop-filter: blur(");
    expect(backdropRule).toContain("background:");
    expect(backdropRule).toContain("pointer-events: none");
    expect(backdropRule).toMatch(/opacity:\s*0/);
    expect(backdropRule).toMatch(/transition:\s*opacity/);
    expect(declarations(`${overlay}[data-open]::before`)).toMatch(/opacity:\s*1/);
    const contentRule = declarations(content);
    expect(contentRule).toMatch(/position:\s*relative/);
    expect(contentRule).toMatch(/z-index:\s*1/);
    expect(contentRule).toMatch(/opacity:\s*0/);
    expect(contentRule).toMatch(/transition:[^;]*opacity/);
    expect(declarations(`${overlay}[data-open] ${content}`)).toMatch(/opacity:\s*1/);
  }
});
