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
          <div className="astrid-live-card__about">
            <Skeleton width={56} height={36} radius={6} />
            <div className="astrid-live-card__text astrid-live-card__text--loading">
              <Skeleton width={["72%", "90%", "60%"][index % 3]} height={13} radius={4} />
              <Skeleton width="48%" height={11} radius={4} />
              <Skeleton width="80%" height={11} radius={4} />
            </div>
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
