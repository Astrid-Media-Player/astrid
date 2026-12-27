import type { LiveTVItem } from "../../bridge/types";
import { PageContinuation } from "../../components/common/PageContinuation";
import { Skeleton } from "../../components/common/Skeleton";
import { t } from "../../i18n";
import { LiveTVCard, type LiveTVActions } from "./LiveTVCard";

export function OnNowSkeleton() {
  return (
    <div
      className="astrid-live-grid astrid-grid-skeleton"
      role="status"
      aria-busy="true"
      aria-label={t("Loading channels")}
    >
      {Array.from({ length: 12 }, (_, index) => (
        <div key={index} className="astrid-live-card" aria-hidden="true">
          <div className="astrid-skeleton astrid-grid-skeleton__poster" data-landscape />
          <div className="astrid-live-card__about" data-loading>
            <Skeleton width={["62%", "78%", "54%"][index % 3]} height={15} radius={4} />
            <Skeleton width="46%" height={12} radius={4} />
            <Skeleton width="70%" height={12} radius={4} />
          </div>
        </div>
      ))}
    </div>
  );
}

export function OnNowView({
  items,
  hasMore,
  loadMore,
  nowMs,
  timeZone,
  actions,
}: {
  items: LiveTVItem[];
  hasMore: boolean;
  loadMore: () => Promise<{ items: readonly unknown[] } | undefined>;
  nowMs: number;
  timeZone?: string;
  actions: LiveTVActions;
}) {
  return (
    <>
      <div className="astrid-live-grid">
        {items.map((item) => (
          <LiveTVCard
            key={item.channel.id}
            item={item}
            nowMs={nowMs}
            timeZone={timeZone}
            actions={actions}
          />
        ))}
      </div>
      {hasMore ? <PageContinuation shown={items.length} loadMore={loadMore} /> : null}
    </>
  );
}
