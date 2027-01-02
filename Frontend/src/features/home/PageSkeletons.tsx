import { Skeleton } from "../../components/common/Skeleton";
import { CardSkeleton, GridSkeleton } from "../../components/media/CardSkeleton";
import { t } from "../../i18n";

export function PosterGridSkeleton({
  titleWidth = 180,
  label = t("Loading…"),
}: {
  /** Null where the page keeps its own heading while it loads. */
  titleWidth?: number | null;
  label?: string;
}) {
  return (
    <div
      className="astrid-page--scroll astrid-grid-skeleton"
      role="status"
      aria-busy="true"
      aria-label={label}
    >
      {titleWidth === null ? null : <Skeleton width={titleWidth} height={26} radius={6} />}
      <GridSkeleton />
    </div>
  );
}

export function RowSkeleton({
  landscape = false,
  titleWidth = 180,
}: {
  landscape?: boolean;
  titleWidth?: number;
}) {
  return (
    <div
      className="astrid-row"
      data-layout={landscape ? "landscape" : undefined}
      aria-hidden="true"
    >
      <div className="astrid-row__header">
        <Skeleton width={titleWidth} height={22} radius={6} />
        <Skeleton width={56} height={16} radius={4} />
      </div>
      <div className="astrid-strip__track astrid-skeleton-track">
        {Array.from({ length: landscape ? 12 : 20 }, (_, index) => (
          <div key={index} className="astrid-row__item">
            <CardSkeleton index={index} landscape={landscape} />
          </div>
        ))}
      </div>
    </div>
  );
}

export function LibrarySkeleton() {
  return (
    <div
      className="astrid-library__panel astrid-library__panel--rows astrid-home-skeleton"
      role="status"
      aria-busy="true"
      aria-label={t("Loading library")}
    >
      {[0, 1].map((group) => (
        <div key={group} className="astrid-library-skeleton__group">
          {[180, 140, 160].map((width) => (
            <RowSkeleton key={width} titleWidth={width} />
          ))}
        </div>
      ))}
    </div>
  );
}
