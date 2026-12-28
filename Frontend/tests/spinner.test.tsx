import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { Button } from "../src/components/common/Button";
import { CircularProgress } from "../src/components/common/CircularProgress";
import { Spinner } from "../src/components/common/Spinner";

describe("loading indicators", () => {
  it.each([
    ["inline", 14, 1.75],
    ["section", 20, 2],
    ["page", 28, 2.5],
  ] as const)("matches the native %s arc", (size, diameter, stroke) => {
    const markup = renderToStaticMarkup(<Spinner size={size} />);
    expect(markup).toContain(`width="${diameter}" height="${diameter}"`);
    expect(markup).toContain(`stroke-width="${stroke}"`);
    expect(markup).toContain('stroke-dasharray="72 100"');
    expect(markup).toContain('stroke="currentColor"');
    expect(markup).toContain('aria-hidden="true"');
  });

  it("exposes the amount only when measured and swaps out the spinner", () => {
    const unknown = renderToStaticMarkup(<CircularProgress indeterminate value={0} label="Sync" />);
    expect(unknown).toContain("astrid-spin");
    expect(unknown).toContain('aria-label="Sync"');
    expect(unknown).not.toContain("aria-valuenow");
    const measured = renderToStaticMarkup(<CircularProgress value={0.42} label="Sync" />);
    expect(measured).toContain('aria-valuenow="42"');
    expect(measured).not.toContain("astrid-spin");
  });

  it("uses the original button content for sizing and the busy label for VoiceOver", () => {
    const markup = renderToStaticMarkup(<Button busyLabel="Saving…">Save changes</Button>);
    expect(markup).toContain('aria-busy="true"');
    expect(markup).toContain('aria-label="Saving…"');
    expect(markup).toContain('class="astrid-button__idle" aria-hidden="true">Save changes');
    expect(markup.match(/astrid-spin/g)).toHaveLength(1);
  });
});
