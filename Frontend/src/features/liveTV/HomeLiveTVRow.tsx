import type { LiveTVFilter, LiveTVHomeRow } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { HorizontalScroller } from "../../components/media/HorizontalScroller";
import { t } from "../../i18n";
import { LiveTVCard } from "./LiveTVCard";
import { homeRowTitle } from "./LiveTVSheet";
import { nextProgramChange } from "./liveTVText";
import { type LiveTVNotice, useChannelActions } from "./useChannelActions";
import { useRefreshWhenDue, useServerNow } from "./useLiveTVList";
import "./liveTV.css";

function rowFilter(row: LiveTVHomeRow): LiveTVFilter {
  if (row.source === "favorites") return { favoritesOnly: true };
  return row.source === "collection" ? { collectionID: row.collectionID } : { group: row.group };
}

/** The Home rows of what live TV has on now that stand in one place of the page. */
export function HomeLiveTVRows({
  rows,
  clockOffsetMs,
  onRefresh,
  openLiveTV,
  openTitle,
  onNotice,
}: {
  rows: LiveTVHomeRow[];
  clockOffsetMs: number;
  onRefresh?: () => Promise<void>;
  openLiveTV?: (filter: LiveTVFilter) => void;
  openTitle: (itemID: string) => void;
  onNotice?: LiveTVNotice;
}) {
  const now = useServerNow(clockOffsetMs);
  const { actionsFor, withFavorite, dialog } = useChannelActions({
    nowMs: now,
    openTitle,
    onNotice,
  });
  useRefreshWhenDue(() => void onRefresh?.(), {
    changeMs: nextProgramChange(rows.flatMap((row) => row.items)),
    clockOffsetMs,
    since: rows,
  });
  return (
    <div className="astrid-live-home">
      {rows.map((row) => {
        const title = homeRowTitle(row);
        const filter = rowFilter(row);
        const actions = actionsFor(filter);
        return (
          <section key={row.id} className="astrid-row" data-layout="landscape" aria-label={title}>
            <header className="astrid-row__header">
              <h3 className="astrid-row__title">{title}</h3>
              <Button type="button" variant="subtle" size="sm" onClick={() => openLiveTV?.(filter)}>
                {t("See all")}
              </Button>
            </header>
            <HorizontalScroller
              className="astrid-row__strip"
              trackClassName="astrid-row__track"
              itemSelector=".astrid-row__item"
              itemCount={row.items.length}
              ariaLabel={title}
            >
              {row.items.map((item) => (
                <div key={item.channel.id} className="astrid-row__item">
                  <LiveTVCard item={withFavorite(item)} nowMs={now} actions={actions} />
                </div>
              ))}
            </HorizontalScroller>
          </section>
        );
      })}
      {dialog}
    </div>
  );
}
