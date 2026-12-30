import { useEffect, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type AudiobookGroups } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { StateView } from "../../components/common/StateView";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { FilterToolbar, SortSelect } from "../../components/filters/FilterToolbar";
import { SearchInput } from "../../components/forms/SearchInput";
import { formatCount, t } from "../../i18n";
import { Icon } from "../../components/common/Icon";

export type BookAxis = "author" | "narrator" | "series";

export function AudiobookGroupsView({
  libraryID,
  axis,
  select,
}: {
  libraryID: string;
  axis: BookAxis;
  select: (value: string) => void;
}) {
  const bridge = useBridge();
  const [search, setSearch] = useState("");
  const [sort, setSort] = useState("name");
  const [cursor, setCursor] = useState<string>();
  const [page, setPage] = useState<AudiobookGroups>();
  const [failed, setFailed] = useState(false);
  const [retry, setRetry] = useState(0);
  const [loading, setLoading] = useState(true);
  function reset() {
    setPage(undefined);
    setCursor(undefined);
    setLoading(true);
  }
  useEffect(() => {
    let active = true;
    setFailed(false);
    setLoading(true);
    const timer = window.setTimeout(
      () => {
        void bridge
          .send<AudiobookGroups>(Commands.audiobookGroups, {
            libraryID,
            axis,
            sort,
            search,
            cursor,
          })
          .then((next) => {
            if (active)
              setPage((previous) => ({
                items: cursor ? [...(previous?.items ?? []), ...next.items] : next.items,
                nextCursor: next.nextCursor,
              }));
          })
          .catch(() => {
            if (active) setFailed(true);
          })
          .finally(() => {
            if (active) setLoading(false);
          });
      },
      search ? 250 : 0,
    );
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [bridge, libraryID, axis, sort, search, cursor, retry]);
  return (
    <div className="astrid-library__panel">
      <FilterToolbar label={t("Library filters")}>
        <SearchInput
          value={search}
          onChange={(value) => {
            reset();
            setSearch(value);
          }}
          label={t("Search groups")}
        />
        <SortSelect
          value={sort}
          onChange={(event) => {
            reset();
            setSort(event.target.value);
          }}
        >
          <option value="name">{t("Name")}</option>
          <option value="count">{t("Book count")}</option>
          <option value="duration">{t("Listening duration")}</option>
        </SortSelect>
      </FilterToolbar>
      {page?.items.map((group) => (
        <button
          type="button"
          key={group.name}
          className="astrid-book-row"
          onClick={() => select(group.name)}
        >
          <span className="astrid-book-cover">
            <Icon name="audiobook" size={24} />
            <ArtworkImage
              src={group.cover}
              kind="poster"
              width={54}
              height={54}
              loading="lazy"
              alt=""
            />
          </span>
          <span className="astrid-book-name" title={group.name}>
            {group.name}
          </span>
          <small>
            {group.count === 1
              ? t("1 book")
              : t("{count} books", { count: formatCount(group.count) })}
            {group.durationLabel && " · " + group.durationLabel}
          </small>
        </button>
      ))}
      {loading ? (
        <p role="status">{t("Loading audiobooks…")}</p>
      ) : failed ? (
        <StateView
          icon="audiobook"
          title={t("Couldn’t load audiobooks")}
          retry={() => setRetry(retry + 1)}
        />
      ) : !page?.items.length ? (
        <StateView
          icon="audiobook"
          title={search ? t("No matching audiobooks") : t("No audiobooks yet")}
        />
      ) : (
        page.nextCursor && (
          <Button onClick={() => setCursor(page.nextCursor)}>{t("Show more")}</Button>
        )
      )}
    </div>
  );
}
