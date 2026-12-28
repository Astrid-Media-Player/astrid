import { Skeleton } from "../common/Skeleton";

/** Fits either a grid cell or a fixed-width strip item. */
export function CardSkeleton({
  index = 0,
  landscape = false,
}: {
  index?: number;
  landscape?: boolean;
}) {
  return (
    <div className="astrid-grid-skeleton__card" aria-hidden="true">
      <div
        className="astrid-skeleton astrid-grid-skeleton__poster"
        data-landscape={landscape || undefined}
      />
      <Skeleton width={["72%", "90%", "60%"][index % 3]} height={13} radius={4} />
      <Skeleton width={landscape ? "48%" : index % 2 === 0 ? 42 : 56} height={11} radius={4} />
    </div>
  );
}

export function GridSkeleton({ count = 36 }: { count?: number }) {
  return (
    <div className="astrid-grid" aria-hidden="true">
      {Array.from({ length: count }, (_, index) => (
        <CardSkeleton key={index} index={index} />
      ))}
    </div>
  );
}
