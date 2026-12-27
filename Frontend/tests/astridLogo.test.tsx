import { describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import logo from "../src/assets/astrid-logo-white.svg";
import mark from "../src/assets/astrid-mark.svg";
import { AstridLogo } from "../src/components/layout/AstridLogo";

describe("AstridLogo", () => {
  it("renders the full logo by default", () => {
    const html = renderToStaticMarkup(<AstridLogo />);
    expect(html).toContain(`src="${logo}"`);
    expect(html).toContain('alt="Astrid"');
  });

  it("renders the mark alone for the compact rail", () => {
    const html = renderToStaticMarkup(<AstridLogo variant="mark" />);
    // React escapes the data URL's quotes in static markup.
    expect(html).toContain(`src="${mark.replace(/'/g, "&#x27;")}"`);
    expect(html).toContain('alt="Astrid"');
  });
});
