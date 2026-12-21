import { describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { ProblemState } from "../src/app/App";
import { t } from "../src/i18n";

// The problem page is deliberately plain: the Astrid logo, one short line,
// an optional detail, and a retry button when retrying could help.
describe("ProblemState", () => {
  it("shows the logo and a short title", () => {
    const html = renderToStaticMarkup(<ProblemState />);
    expect(html).toContain("astrid-problem__logo");
    expect(html).toContain('alt="Astrid"');
    expect(html).toContain(t("Something went wrong"));
    expect(t("Something went wrong")).toBe("Something went wrong");
  });

  it("shows the detail and a retry button when given", () => {
    const html = renderToStaticMarkup(
      <ProblemState detail="Quit and open Astrid again." onRetry={() => {}} />,
    );
    expect(html).toContain('class="astrid-problem__detail"');
    expect(html).toContain("Quit and open Astrid again.");
    expect(html).toContain(t("Try again"));
  });

  it("leaves out the detail and button when not provided", () => {
    const html = renderToStaticMarkup(<ProblemState />);
    expect(html).not.toContain("astrid-problem__detail");
    expect(html).not.toContain("astrid-problem__retry");
  });
});
