import { describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { Icon } from "../src/components/common/Icon";
import { SidebarRow } from "../src/components/layout/SidebarRow";

// The icon system must render from the single name map with the chosen family
// (Phosphor, MIT). This locks: every semantic name resolves, and the glyph
// renders as an inline SVG with the requested size and accessible attributes.
describe("Icon", () => {
  it("renders every mapped name as an SVG", () => {
    const names = [
      "home",
      "play",
      "restart",
      "copy",
      "timestamp",
      "pause",
      "search",
      "subtitles",
      "paintBrush",
      "volumeHigh",
      "pictureInPicture",
      "chevronLeft",
      "close",
      "warning",
      "checkCircle",
      "xCircle",
    ] as const;
    for (const name of names) {
      const markup = renderToStaticMarkup(<Icon name={name} />);
      expect(markup).toContain("<svg");
    }
  });

  it("uses the solid green check circle for watched media", () => {
    expect(renderToStaticMarkup(<Icon name="watched" />)).toBe(
      renderToStaticMarkup(<Icon name="checkCircle" weight="fill" color="var(--success)" />),
    );
  });

  it("honours the size prop", () => {
    const markup = renderToStaticMarkup(<Icon name="home" size={24} />);
    expect(markup).toContain('width="24"');
    expect(markup).toContain('height="24"');
  });

  it("is hidden from assistive tech without a label, labelled when given one", () => {
    const unlabelled = renderToStaticMarkup(<Icon name="home" />);
    expect(unlabelled).toContain('aria-hidden="true"');

    const labelled = renderToStaticMarkup(<Icon name="home" label="Home" />);
    expect(labelled).toContain('aria-label="Home"');
    expect(labelled).not.toContain('aria-hidden="true"');
  });

  it("uses currentColor so it follows the text colour", () => {
    const markup = renderToStaticMarkup(<Icon name="home" />);
    expect(markup).toContain('fill="currentColor"');
  });
});

describe("SidebarRow", () => {
  it("fills only selected icons and keeps their dimensions fixed", () => {
    for (const selected of [false, true]) {
      const row = renderToStaticMarkup(
        <SidebarRow icon="home" selected={selected}>
          Home
        </SidebarRow>,
      );
      // SidebarRow renders its icon at size 18 (see SidebarRow.tsx), matching
      // the increased icon sizes from UI: increase text/icon sizes. The test
      // must use the same size, otherwise the markup can never contain it.
      const icon = renderToStaticMarkup(
        <Icon name="home" size={18} weight={selected ? "fill" : "regular"} />,
      );
      expect(row).toContain(icon);
      expect(row.includes('data-selected="true"')).toBe(selected);
    }
  });
});
