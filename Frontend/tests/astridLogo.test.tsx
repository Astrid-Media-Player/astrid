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
    expect(html).toContain(`src="${mark}"`);
    expect(html).toContain('alt="Astrid"');
  });
});
