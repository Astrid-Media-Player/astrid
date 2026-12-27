// What the profile arranges about Live TV: which collections it sees, and the
// On Now rows on its Home. Collections switch at once; the rows are saved
// together, over the rows they were read from.
import { useEffect, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { isBridgeError } from "../../bridge/client";
import {
  Commands,
  type HomeSectionPayload,
  type LiveTVHomeRow,
  type LiveTVHomeRows,
  type LiveTVLineup,
} from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { SheetHeader } from "../../components/common/SheetHeader";
import { Skeleton } from "../../components/common/Skeleton";
import { StateView } from "../../components/common/StateView";
import { Switch } from "../../components/common/Switch";
import { SwitchRow } from "../../components/common/SwitchRow";
import { Tooltip } from "../../components/common/Tooltip";
import { Icon } from "../../components/common/Icon";
import { Input, Select } from "../../components/forms/Input";
import { useCommandState } from "../../hooks/useCommandState";
import { t } from "../../i18n";
import {
  CollectionSheet,
  CollectionSheetContent,
  CollectionSheetFooter,
  CollectionSheetNav,
} from "../collections/CollectionSheet";
import { rowTitle } from "../home/sectionTitle";
import { useLogoLabels } from "./ChannelLogo";
import { sourceFilter } from "./liveTVText";

type Section = "home" | "collections" | "appearance";
const NEW_ROW_LIMIT = 20;

/** What a row is called on Home when nobody gave it a name. */
export function homeRowTitle(row: Pick<LiveTVHomeRow, "title" | "source" | "group">): string {
  if (row.title) return row.title;
  if (row.source === "favorites") return t("Favourite channels");
  return row.source === "group" && row.group ? row.group : t("On now");
}

export function LiveTVSheet({
  lineup,
  homeSections,
  onClose,
  onSaved,
}: {
  lineup: LiveTVLineup;
  /** The rows of Home a Live TV row can stand after. */
  homeSections: HomeSectionPayload[];
  onClose: () => void;
  onSaved: (message: string) => void;
}) {
  const bridge = useBridge();
  const [section, setSection] = useState<Section>("home");
  const saved = useCommandState<LiveTVHomeRows>(Commands.liveTVHomeRows, { editing: true });
  const [rows, setRows] = useState<LiveTVHomeRow[]>();
  const [hidden, setHidden] = useState<Record<string, boolean>>({});
  const [logoLabels, setLogoLabels] = useLogoLabels();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  useEffect(() => setRows(saved.data?.rows), [saved.data]);
  const changed =
    rows !== undefined && JSON.stringify(rows) !== JSON.stringify(saved.data?.rows ?? []);

  const update = (index: number, change: Partial<LiveTVHomeRow>) =>
    setRows((current) => current?.map((row, at) => (at === index ? { ...row, ...change } : row)));
  const move = (index: number, step: -1 | 1) =>
    setRows((current) => {
      const next = [...(current ?? [])];
      const [row] = next.splice(index, 1);
      if (row) next.splice(index + step, 0, row);
      return next;
    });
  const add = (value: string) => {
    const { favoritesOnly, collectionID, group } = sourceFilter(value);
    const collection = lineup.collections.find((item) => item.id === collectionID);
    setRows((current) => [
      ...(current ?? []),
      {
        title: collection?.name ?? "",
        source: favoritesOnly ? "favorites" : collectionID ? "collection" : "group",
        collectionID,
        group,
        itemLimit: NEW_ROW_LIMIT,
        isOwn: true,
        isHidden: false,
        isAvailable: true,
        items: [],
      },
    ]);
  };

  const save = async () => {
    if (!rows || !saved.data?.etag) return;
    setBusy(true);
    setError(undefined);
    try {
      await bridge.send(Commands.liveTVSaveHomeRows, {
        etag: saved.data.etag,
        rows: rows.map(({ items: _items, isAvailable: _available, ...row }) => row),
      });
      onSaved(t("Home rows saved"));
      onClose();
    } catch (failure) {
      setError(isBridgeError(failure) ? failure.message : t("Couldn't save your Home rows."));
      // Someone else's change is what the next save has to be made over.
      await saved.refresh();
    } finally {
      setBusy(false);
    }
  };

  const setCollectionHidden = (collectionID: string, next: boolean) => {
    setHidden((current) => ({ ...current, [collectionID]: next }));
    setError(undefined);
    bridge.send(Commands.liveTVSetCollectionHidden, { collectionID, hidden: next }).catch(() => {
      setHidden((current) => ({ ...current, [collectionID]: !next }));
      setError(t("Couldn't update the collection."));
    });
  };

  return (
    <CollectionSheet
      title={t("Customise Live TV")}
      onClose={onClose}
      busy={busy}
      sectionsLabel={t("Live TV sections")}
      sidebar={
        <CollectionSheetNav
          label={t("Live TV sections")}
          items={[
            { id: "home", label: t("Home rows"), icon: "home", changed },
            { id: "collections", label: t("Collections"), icon: "collection" },
            { id: "appearance", label: t("Appearance"), icon: "paintBrush" },
          ]}
          selectedID={section}
          onSelect={(id) => setSection(id as Section)}
        />
      }
      footer={
        <CollectionSheetFooter>
          <span className="astrid-metadata-dialog__summary">
            {changed ? t("Unsaved changes") : t("No changes")}
          </span>
          <Button type="button" onClick={onClose} disabled={busy}>
            {t("Close")}
          </Button>
          <Button
            type="button"
            variant="primary"
            disabled={!changed || busy}
            onClick={() => void save()}
          >
            {busy ? t("Saving…") : t("Save")}
          </Button>
        </CollectionSheetFooter>
      }
    >
      <CollectionSheetContent>
        {error ? (
          <p className="astrid-collection-notice" data-tone="error" role="alert">
            {error}
          </p>
        ) : null}
        {section === "appearance" ? (
          <>
            <SheetHeader
              title={t("Appearance")}
              description={t("How channels look on this Mac.")}
            />
            <SwitchRow
              title={t("Show logos instead of names")}
              detail={t("Channels without a logo keep their name.")}
              checked={logoLabels}
              onChange={setLogoLabels}
            />
          </>
        ) : section === "collections" ? (
          <>
            <SheetHeader
              title={t("Collections")}
              description={t(
                "Turn a collection off to hide its channels. Your favourites always stay.",
              )}
            />
            {lineup.collections.length === 0 ? (
              <StateView compact icon="collection" title={t("No collections on this server")} />
            ) : (
              <div className="astrid-live-sheet__list">
                {lineup.collections.map((collection) => (
                  <SwitchRow
                    key={collection.id}
                    title={collection.name}
                    detail={channelCount(collection.channelCount)}
                    checked={!(hidden[collection.id] ?? collection.isHidden)}
                    onChange={(shown) => setCollectionHidden(collection.id, !shown)}
                  />
                ))}
              </div>
            )}
          </>
        ) : (
          <>
            <SheetHeader
              title={t("Home rows")}
              description={t("See what's on now from your Home page.")}
            />
            {saved.error ? (
              <StateView
                compact
                icon="warningCircle"
                title={t("Unable to load your Home rows")}
                detail={saved.error.message}
                retry={() => void saved.reload()}
              />
            ) : rows === undefined ? (
              <div role="status" aria-label={t("Loading Home rows")}>
                <Skeleton height={148} radius={14} />
              </div>
            ) : (
              <>
                <div className="astrid-live-sheet__list">
                  {rows.map((row, index) => (
                    <HomeRowEditor
                      key={row.id ?? `new-${index}`}
                      row={row}
                      sections={homeSections}
                      isFirst={index === 0}
                      isLast={index === rows.length - 1}
                      onChange={(change) => update(index, change)}
                      onMove={(step) => move(index, step)}
                      onRemove={() => setRows(rows.filter((_, at) => at !== index))}
                    />
                  ))}
                </div>
                <Select
                  label={t("Add a row")}
                  value=""
                  onChange={(event) => {
                    if (event.target.value) add(event.target.value);
                  }}
                >
                  <option value="">{t("Choose channels…")}</option>
                  <option value="favorites">{t("Favourite channels")}</option>
                  {lineup.collections
                    .filter((collection) => !collection.isHidden)
                    .map((collection) => (
                      <option key={collection.id} value={`collection:${collection.id}`}>
                        {collection.name}
                      </option>
                    ))}
                  {lineup.groups.map((group) => (
                    <option key={group.name} value={`group:${group.name}`}>
                      {group.name}
                    </option>
                  ))}
                </Select>
              </>
            )}
          </>
        )}
      </CollectionSheetContent>
    </CollectionSheet>
  );
}

function channelCount(count: number): string {
  return count === 1 ? t("1 channel") : t("{count} channels", { count });
}

function HomeRowEditor({
  row,
  sections,
  isFirst,
  isLast,
  onChange,
  onMove,
  onRemove,
}: {
  row: LiveTVHomeRow;
  sections: HomeSectionPayload[];
  isFirst: boolean;
  isLast: boolean;
  onChange: (change: Partial<LiveTVHomeRow>) => void;
  onMove: (step: -1 | 1) => void;
  onRemove: () => void;
}) {
  const title = homeRowTitle(row);
  // A section this page does not draw still holds the row's place.
  const isElsewhere = row.after !== undefined && !sections.some((item) => item.id === row.after);
  return (
    <div className="astrid-live-sheet__row" data-muted={row.isHidden || undefined}>
      <div className="astrid-live-sheet__row-head">
        <div className="astrid-switch-row__text">
          <span className="astrid-switch-row__title">{title}</span>
          <span className="astrid-switch-row__detail">
            {!row.isAvailable
              ? t("These channels aren't available right now")
              : row.isOwn
                ? t("Added by you")
                : t("Added by your server admin")}
          </span>
        </div>
        <Tooltip label={t("Move up")}>
          <button
            type="button"
            className="astrid-icon-button"
            aria-label={t("Move {title} up", { title })}
            disabled={isFirst}
            onClick={() => onMove(-1)}
          >
            <Icon name="arrowUp" size={15} />
          </button>
        </Tooltip>
        <Tooltip label={t("Move down")}>
          <button
            type="button"
            className="astrid-icon-button"
            aria-label={t("Move {title} down", { title })}
            disabled={isLast}
            onClick={() => onMove(1)}
          >
            <Icon name="arrowDown" size={15} />
          </button>
        </Tooltip>
        {row.isOwn ? (
          <Tooltip label={t("Remove")}>
            <button
              type="button"
              className="astrid-icon-button"
              aria-label={t("Remove {title}", { title })}
              onClick={onRemove}
            >
              <Icon name="trash" size={15} />
            </button>
          </Tooltip>
        ) : null}
        <Switch
          checked={!row.isHidden}
          label={t("Show {title} on Home", { title })}
          onChange={(shown) => onChange({ isHidden: !shown })}
        />
      </div>
      <div className="astrid-form__row astrid-form__row--fields">
        {row.isOwn ? (
          <Input
            label={t("Name")}
            value={row.title}
            maxLength={200}
            placeholder={homeRowTitle({ ...row, title: "" })}
            onChange={(event) => onChange({ title: event.target.value })}
          />
        ) : null}
        <Select
          label={t("Position")}
          value={row.after ?? ""}
          onChange={(event) => onChange({ after: event.target.value || undefined })}
        >
          <option value="">{t("Top of Home")}</option>
          {isElsewhere ? <option value={row.after}>{t("Keep its current place")}</option> : null}
          {sections.map((item) => (
            <option key={item.id} value={item.id}>
              {t("After {title}", { title: rowTitle(item) })}
            </option>
          ))}
        </Select>
      </div>
    </div>
  );
}
