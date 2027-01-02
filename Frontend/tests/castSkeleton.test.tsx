import { AppearanceContext } from "../src/appearance";
import { describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { CastSkeleton, TitleDetailSkeleton } from "../src/features/detail/TitleDetailScreen";

// The cast skeleton stands in for the cast strip while the credits are on
// their way: same heading, round portrait discs with a faint silhouette, and
// name/character bars whose lines vary like real billing.
describe("CastSkeleton", () => {
  it("draws the Cast heading and a row of realistic placeholder tiles", () => {
    const html = renderToStaticMarkup(<CastSkeleton />);
    expect(html).toContain("astrid-cast-skeleton");
    expect(html).toContain("Cast</h2>");
    expect(html).toContain('role="status"');
    expect(html).toContain('aria-busy="true"');
    expect(html).toContain('aria-label="Loading cast"');
    expect(html.match(/class="astrid-cast-skeleton__member"/g)?.length).toBe(32);
    expect(html.match(/class="astrid-cast-skeleton__photo"/g)?.length).toBe(32);
    expect(html.match(/class="astrid-cast-skeleton__portrait"/g)?.length).toBe(32);
    expect(html.match(/class="astrid-cast-skeleton__text"/g)?.length).toBe(32);
    // Some tiles wrap the name onto two lines, as the real cast names do.
    const bars = html.match(/astrid-skeleton/g)?.length ?? 0;
    expect(bars).toBeGreaterThan(64);
  });
});

it("reserves full cast and season strips during the initial title load", () => {
  const html = renderToStaticMarkup(<TitleDetailSkeleton />);
  // A film has no seasons to make room for.
  expect(renderToStaticMarkup(<TitleDetailSkeleton kind="movie" />)).not.toContain(
    "astrid-detail-skeleton__season",
  );
  // The logo's space, unless the profile turned title art off.
  expect(html).toContain("astrid-detail-skeleton__logo");
  expect(
    renderToStaticMarkup(
      <AppearanceContext.Provider value={{ "ui.title_art": false }}>
        <TitleDetailSkeleton />
      </AppearanceContext.Provider>,
    ),
  ).not.toContain("astrid-detail-skeleton__logo");
  expect(html.match(/astrid-detail-skeleton__season"/g)).toHaveLength(20);
  expect(html.indexOf("astrid-cast-skeleton")).toBeGreaterThan(
    html.indexOf("astrid-detail-skeleton__seasons"),
  );
  expect(html).toContain("astrid-cast-skeleton__member");
});
