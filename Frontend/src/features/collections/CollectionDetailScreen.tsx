import { useRequiredField } from "../../components/forms/inputFailure";
import { kindName, useLibraryTerms } from "../../libraryTerms";
import { Notice } from "../../components/common/Notice";
import { Button } from "../../components/common/Button";
import { SheetHeader } from "../../components/common/SheetHeader";
import { PageContinuation } from "../../components/common/PageContinuation";
import { Tooltip } from "../../components/common/Tooltip";
import { GridSkeleton } from "../../components/media/CardSkeleton";
// One collection's editor and detail page, in the same Settings-style sheet
// as the Edit Metadata dialog: a sidebar lists the collection's sections
// (Details, Titles, Rules, Display, Poster, Sync) and the content pane shows
// the selected section with grouped fields. A footer bar carries Discard,
// the unsaved-changes summary, Close and Save. Shared and server collections
// open read-only (no editing sections, no Save).
import { useCallback, useEffect, useRef, useState } from "react";
import { Commands } from "../../bridge/types";
import type {
  CollectionCapabilitiesPayload,
  CollectionDetailState,
  CollectionDraftPayload,
  CollectionItemPayload,
  CollectionPayload,
  CollectionSchemaPayload,
  CollectionSearchResultPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Icon, type IconName } from "../../components/common/Icon";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { reasonFrom, withReason } from "../../components/common/toastMessages";
import { showToast } from "../../components/common/toasts";
import { EpisodeLineTooltip } from "../../components/media/EpisodeLineTooltip";
import { itemHeadline } from "./collectionItem";
import { showCollectionOutcome } from "./collectionToasts";
import { Input, Select, TextArea } from "../../components/forms/Input";
import { SwitchRow } from "../../components/common/SwitchRow";
import { useCommandState } from "../../hooks/useCommandState";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { StateView } from "../../components/common/StateView";
import { formatInstant, t } from "../../i18n";
import { DisplayFilterEditor, SmartRulesEditor } from "./SmartRulesEditor";
import { CollectionPlaceholder } from "./CollectionPlaceholder";
import { useAppearance } from "../../appearance";
import { SPOILER_IMAGE_CLASS, episodeSpoilerPrefs, hidesEpisodeImage } from "../../episodeSpoilers";
import {
  CollectionField,
  CollectionFieldGroup,
  CollectionSheet,
  CollectionSheetContent,
  CollectionSheetFooter,
  CollectionSheetNav,
  type CollectionSheetNavItem,
} from "./CollectionSheet";
import type { CollectionOpenTarget } from "./CollectionsScreen";

export interface CollectionDetailScreenProps {
  collectionID: string;
  source: "user" | "library";
  /** The title shown while the record loads, when known from the list. */
  title?: string;
  onBack: () => void;
  /** Opens another collection (from the "Also in" preview). */
  openCollection?: (target: CollectionOpenTarget) => void;
  onChanged?: () => void;
  /** Leaves the page after the collection is deleted; defaults to onBack. */
  onDeleted?: () => void;
}

type SectionID = "details" | "titles" | "rules" | "display" | "poster" | "sync";

/** One collection's page: its titles, and for its owner its editor. */
export function CollectionDetailScreen({
  collectionID,
  source,
  title,
  onBack,
  onChanged,
  onDeleted,
}: CollectionDetailScreenProps) {
  const bridge = useBridge();
  const detail = useCommandState<CollectionDetailState>(
    Commands.collectionDetail,
    { collectionID, source },
    `${source}/${collectionID}`,
  );
  useTitleChangeRefresh(() => detail.refresh());
  const state = detail.data;
  const collection = state?.collection;
  const canEdit = state?.canEdit === true;

  // Opening a collection lands on its titles ("into" the collection); the
  // owner can switch to Details, Rules, Display, Poster or Sync in the sidebar.
  const [section, setSection] = useState<SectionID>("titles");
  const [draft, setDraft] = useState<CollectionDraftPayload | null>(null);
  const requiredName = useRequiredField(draft?.name ?? "", t("Enter a name for the collection."));
  const [draftBase, setDraftBase] = useState<string>("");
  const [schema, setSchema] = useState<CollectionSchemaPayload | undefined>(undefined);
  const [operation, setOperation] = useState<"save" | "sync" | "upload" | "other">();
  const busy = operation !== undefined;
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [confirmRemovePoster, setConfirmRemovePoster] = useState(false);
  const [searchText, setSearchText] = useState("");
  const fileInput = useRef<HTMLInputElement>(null);
  const searchTimer = useRef<number | undefined>(undefined);

  // Seed the local draft from the server record. Later title writes refresh
  // the record's ETag without changing the draft; only a new record identity
  // or a save/discard reseeds it. The editor resends `draft` on save anyway.
  const seed = useCallback((record: CollectionPayload) => {
    const next = draftFromCollection(record);
    setDraft(next);
    setDraftBase(JSON.stringify(next));
  }, []);

  useEffect(() => {
    if (!collection) return;
    if (!draft) seed(collection);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [collection?.id, collection?.updatedAt]);

  useEffect(() => {
    if (source !== "user") return;
    let cancelled = false;
    bridge
      .send<CollectionSchemaPayload>(Commands.collectionsSchema, { source })
      .then((next) => {
        if (!cancelled) setSchema(next);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [bridge, source]);

  // A fresh record after save reseeds the draft.
  useEffect(() => {
    if (state?.collection && !state.isSaving && state.notice) {
      seed(state.collection);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [state?.notice]);

  const dirty = draft !== null && draftBase !== "" && JSON.stringify(draft) !== draftBase;
  const baseDraft = draftBase ? (JSON.parse(draftBase) as CollectionDraftPayload) : null;

  const send = (
    command: (typeof Commands)[keyof typeof Commands],
    payload: Record<string, unknown>,
    failure: string,
  ) =>
    bridge
      .send<CollectionDetailState>(command, { collectionID, source, ...payload })
      .then((next) => {
        detail.replace(next);
        showCollectionOutcome(next, failure);
        return next;
      })
      .catch((error: unknown) => {
        showToast({ message: withReason(failure, reasonFrom(error)), tone: "error" });
        return undefined;
      });

  const updateDraft = (patch: Partial<CollectionDraftPayload>) =>
    setDraft((current) => (current ? { ...current, ...patch } : current));

  const save = () => {
    if (!draft || !canEdit) return;
    if (!draft.name.trim()) {
      requiredName.onBlur();
      setSection("details");
      return;
    }
    setOperation("save");
    send(
      Commands.collectionUpdate,
      { draft },
      t("Could not save the changes to “{name}”.", { name: displayTitle }),
    )
      .then((next) => {
        // `send` shows the confirmation or the refusal.
        if (next && !next.errorMessage && !next.hasConflict) {
          onChanged?.();
        }
      })
      .finally(() => setOperation(undefined));
  };

  const reload = async () => {
    const next = await detail.reload({ force: true });
    if (next?.collection) seed(next.collection);
  };

  const deleteCollection = async () => {
    setConfirmDelete(false);
    setOperation("other");
    try {
      await bridge.send(Commands.collectionDeleteRecord, { collectionID, source });
      onChanged?.();
      // The sheet closes: show the confirmation on the page we return to.
      showToast({
        message: t("“{name}” has been deleted.", { name: displayTitle }),
        tone: "success",
      });
      (onDeleted ?? onBack)();
    } catch (error) {
      showToast({
        message: withReason(
          t("Could not delete “{name}”.", { name: displayTitle }),
          reasonFrom(error),
        ),
        tone: "error",
      });
    } finally {
      setOperation(undefined);
    }
  };

  const addItem = (itemID: string) => {
    setOperation("other");
    send(
      Commands.collectionAddItem,
      { itemID },
      t("Could not add “{title}” to “{collection}”.", {
        title:
          state?.searchResults.find((result) => result.itemID === itemID)?.title ?? t("this title"),
        collection: displayTitle,
      }),
    )
      .then(() => setSearchText(""))
      .finally(() => setOperation(undefined));
  };

  const removeItem = (itemID: string) => {
    setOperation("other");
    send(
      Commands.collectionRemoveItem,
      { itemID },
      t("Could not remove “{title}” from “{collection}”.", {
        title: state?.items.find((item) => item.itemID === itemID)?.title ?? t("this title"),
        collection: displayTitle,
      }),
    ).finally(() => setOperation(undefined));
  };

  const moveItem = (index: number, delta: -1 | 1) => {
    const target = index + delta;
    if (!state || target < 0 || target >= state.items.length) return;
    send(
      Commands.collectionReorderItems,
      { from: index, to: target },
      t("Could not save the order of the titles in “{name}”.", { name: displayTitle }),
    );
  };

  const loadMore = () => detail.continuePage(Commands.collectionMore, { collectionID, source });

  const onSearchChange = (text: string) => {
    setSearchText(text);
    if (searchTimer.current !== undefined) window.clearTimeout(searchTimer.current);
    searchTimer.current = window.setTimeout(() => {
      void send(
        Commands.collectionSearchTitles,
        { query: text },
        t("Could not search for titles."),
      );
    }, 250);
  };

  const uploadPoster = (file: File) => {
    // Some files reach the page with an empty MIME type: fall back to the
    // extension so a valid PNG/JPEG/WebP is still accepted.
    const extension = file.name.toLowerCase().split(".").pop() ?? "";
    const contentType =
      file.type ||
      (extension === "png"
        ? "image/png"
        : extension === "jpg" || extension === "jpeg"
          ? "image/jpeg"
          : extension === "webp"
            ? "image/webp"
            : "");
    if (!/^image\/(png|jpeg|webp)$/.test(contentType)) {
      showUnusableImage(file.name);
      return;
    }
    setOperation("upload");
    const reader = new FileReader();
    reader.onload = () => {
      const result = typeof reader.result === "string" ? reader.result : "";
      const data = result.includes(",") ? result.slice(result.indexOf(",") + 1) : result;
      send(
        Commands.collectionUploadPoster,
        { data, filename: file.name, contentType },
        t("Could not update the poster for “{name}”.", { name: displayTitle }),
      ).finally(() => setOperation(undefined));
    };
    reader.onabort = () => setOperation(undefined);
    reader.onerror = () => {
      setOperation(undefined);
      showUnusableImage(file.name);
    };
    reader.readAsDataURL(file);
  };

  const removePoster = () => {
    setOperation("other");
    send(
      Commands.collectionRemovePoster,
      {},
      t("Could not remove the poster for “{name}”.", { name: displayTitle }),
    ).finally(() => setOperation(undefined));
  };

  const sync = () => {
    setOperation("sync");
    send(
      Commands.collectionSync,
      {},
      t("Could not sync “{name}”.", { name: displayTitle }),
    ).finally(() => setOperation(undefined));
  };

  // Sheet heading: "Collection" + the collection's name (or the list title).
  const displayTitle = collection?.name ?? title ?? "";

  const shell = (
    content: React.ReactNode,
    footer?: (requestClose: () => void) => React.ReactNode,
    sidebar?: React.ReactNode,
  ) => (
    <CollectionSheet
      title={t("Collections")}
      subtitle={displayTitle || undefined}
      onClose={onBack}
      dirty={canEdit && dirty}
      busy={busy || state?.isSaving === true}
      sidebar={sidebar}
      footer={footer}
    >
      {content}
    </CollectionSheet>
  );

  if (detail.error) {
    return shell(
      <CollectionSheetContent>
        <SheetHeader title={displayTitle} />
        <StateView
          icon="warningCircle"
          title={t("Unable to load this collection")}
          detail={detail.error.message}
          retry={() => void detail.reload()}
        />
      </CollectionSheetContent>,
    );
  }
  if (!state) {
    return shell(
      <CollectionSheetContent>
        <SheetHeader title={displayTitle} />
        {detail.loading ? <CollectionDetailSkeleton /> : null}
      </CollectionSheetContent>,
    );
  }
  if (state.loading === "failed" && state.failure) {
    return shell(
      <CollectionSheetContent>
        <SheetHeader title={displayTitle} />
        <StateView
          icon="warningCircle"
          title={t("Unable to load this collection")}
          detail={state.failure.message}
          retry={() => void reload()}
        />
      </CollectionSheetContent>,
    );
  }

  const caps = state.capabilities;
  const isManual = collection?.collectionType === "manual";
  const isSmart = collection?.collectionType === "smart";
  const isSynced = collection !== undefined && !isManual && !isSmart;
  const libraries = draft?.smartQuery.libraryIDs ?? [];
  const readOnly = !canEdit;

  // Sections offered in the sidebar: the editable ones only for the owner.
  const sections: (CollectionSheetNavItem & { disabled?: boolean })[] = [];
  if (!readOnly) {
    sections.push({
      id: "details",
      label: t("Details"),
      icon: "collection",
      changed: draft !== null && baseDraft !== null && !sameJson(draft.name, baseDraft.name),
    });
  }
  sections.push({ id: "titles", label: t("Titles"), icon: "movies" });
  if (isSmart) sections.push({ id: "rules", label: t("Rules"), icon: "sparkle" });
  if (!readOnly && (isManual || isSmart))
    sections.push({ id: "display", label: t("Display"), icon: "eye" });
  if (!readOnly) sections.push({ id: "poster", label: t("Poster"), icon: "image" });
  if (!readOnly && isSynced) sections.push({ id: "sync", label: t("Sync"), icon: "refresh" });
  // A read-only collection has no editable sections: offer Details + Titles.
  if (readOnly) {
    sections.unshift({ id: "details", label: t("Details"), icon: "collection" });
  }
  const activeSection: SectionID = sections.some((entry) => entry.id === section)
    ? section
    : ((sections[0]?.id as SectionID) ?? "titles");

  const sectionTitle: Record<SectionID, string> = {
    details: t("Details"),
    titles: t("Titles"),
    rules: t("Rules"),
    display: t("Display"),
    poster: t("Poster"),
    sync: t("Sync"),
  };
  const sectionDescription: Record<SectionID, string> = {
    details: t("Its name, description and who can see it."),
    titles: t("The titles in this collection and their order."),
    rules: t("The rules that choose which titles the collection shows."),
    display: t("Choose which of the collection's titles show on its page."),
    poster: t("The collection's poster."),
    sync: t("Where the list comes from, how much of it to keep and when to update it."),
  };

  const syncStatusText = (status: string) => syncStatusLabel(status);

  // A custom poster is one uploaded, linked or imported; with none the
  // collection shows a collage of its titles.
  const hasCustomPoster =
    collection?.posterURL !== undefined &&
    collection.posterURL !== "" &&
    collection.posterIsCollage !== true;

  // Titles the collection already holds are not offered for adding again.
  const presentIDs = new Set(state.items.map((item) => item.itemID));
  const addResults = state.searchResults.filter((result) => !presentIDs.has(result.itemID));

  let panel: React.ReactNode = null;
  if (activeSection === "details") {
    if (readOnly) {
      panel = (
        <>
          {collection?.description ? (
            <p className="astrid-collection-detail__description">{collection.description}</p>
          ) : (
            <p className="astrid-collection-detail__hint">
              {t("This collection has no description.")}
            </p>
          )}
          <div className="astrid-collection-note" role="status">
            <Icon name="lock" size={16} />
            <div className="astrid-collection-note__copy">
              <strong>
                {collection?.creatorName
                  ? t("Shared by {name}", { name: collection.creatorName })
                  : t("Read only")}
              </strong>
              <span>
                {collection?.creatorName
                  ? t("Only {name} can change this collection.", { name: collection.creatorName })
                  : t("You can browse this collection but not change it.")}
              </span>
            </div>
          </div>
        </>
      );
    } else if (draft && collection) {
      panel = (
        <form
          className="astrid-collection-form"
          onSubmit={(event) => {
            event.preventDefault();
            save();
          }}
        >
          <CollectionFieldGroup legend={t("About")}>
            <CollectionField full>
              <Input
                label={t("Name")}
                value={draft.name}
                error={requiredName.error}
                onBlur={requiredName.onBlur}
                onChange={(event) => updateDraft({ name: event.target.value })}
              />
            </CollectionField>
            <CollectionField full>
              <TextArea
                label={t("Description")}
                value={draft.description}
                rows={2}
                onChange={(event) => updateDraft({ description: event.target.value })}
              />
            </CollectionField>
          </CollectionFieldGroup>
          <CollectionFieldGroup legend={t("Visibility")} wide>
            {caps?.loginSharing ? (
              <SwitchRow
                title={t("Show to other profiles")}
                detail={t(
                  "Other profiles on this account can see it, but only you can make changes.",
                )}
                checked={draft.isShared}
                onChange={(next) => updateDraft({ isShared: next })}
              />
            ) : null}
            <SwitchRow
              title={t("Show in the library's Collections tab")}
              detail={t(
                "Lists this collection alongside the server's collections for every profile that is able to see it.",
              )}
              checked={draft.includeInServerCollections}
              onChange={(next) => updateDraft({ includeInServerCollections: next })}
            />
          </CollectionFieldGroup>
          <button type="submit" hidden aria-hidden="true" tabIndex={-1} />
        </form>
      );
    }
  } else if (activeSection === "titles") {
    panel = (
      <>
        <div className="astrid-collection-detail__section-header">
          <span className="astrid-collection-detail__count">{countText(state.total)}</span>
        </div>
        {canEdit && isManual ? (
          <div className="astrid-collection-detail__add">
            <Input
              label={t("Search titles")}
              placeholder={t("Search for a title to add")}
              value={searchText}
              spellCheck={false}
              onChange={(event) => onSearchChange(event.target.value)}
            />
            {state.searchLoading ? (
              <p className="astrid-collection-detail__hint" role="status">
                {t("Searching…")}
              </p>
            ) : null}
            {searchText.trim() && addResults.length > 0 ? (
              <ul
                className="astrid-collection-detail__search-results"
                aria-label={t("Search titles")}
              >
                {addResults.map((result) => (
                  <SearchResultRow
                    key={result.itemID}
                    result={result}
                    busy={busy}
                    onAdd={() => addItem(result.itemID)}
                  />
                ))}
              </ul>
            ) : null}
            {searchText.trim() && !state.searchLoading && addResults.length === 0 ? (
              <p className="astrid-collection-detail__hint" role="status">
                {state.searchResults.length > 0
                  ? t("All matching titles are already in this collection.")
                  : t("No titles match your search.")}
              </p>
            ) : null}
          </div>
        ) : null}

        {state.itemsError ? (
          <StateView
            icon="warningCircle"
            title={t("Unable to load this collection's titles")}
            detail={state.itemsError}
            retry={() => void reload()}
          />
        ) : state.itemsLoading && state.items.length === 0 ? (
          <p className="astrid-collection-detail__hint" role="status">
            {t("Loading titles…")}
          </p>
        ) : state.items.length === 0 ? (
          <StateView
            icon="collection"
            title={t("This collection is empty")}
            detail={
              canEdit && isManual
                ? t("Search for a title above to add it.")
                : t("No titles have been added to this collection yet.")
            }
          />
        ) : (
          <>
            <div className="astrid-grid astrid-collection-detail__titles-grid">
              {state.items.map((item, index) => (
                <CollectionTitleCard
                  key={item.itemID}
                  item={item}
                  index={index}
                  count={state.items.length}
                  canEdit={canEdit && isManual}
                  busy={busy || state.busyItemIDs.includes(item.itemID)}
                  onRemove={() => removeItem(item.itemID)}
                  onMove={(delta) => moveItem(index, delta)}
                />
              ))}
            </div>
            {state.hasMoreItems && !state.isLoadingMoreItems && (
              <PageContinuation
                key={state.items.length}
                shown={state.items.length}
                loadMore={loadMore}
              />
            )}
          </>
        )}
      </>
    );
  } else if (activeSection === "rules" && isSmart && draft) {
    panel = (
      <>
        <SmartRulesEditor
          query={draft.smartQuery}
          schema={schema}
          libraries={libraries.map((id) => ({ id, name: id }))}
          onChange={(next) => {
            updateDraft({ smartQuery: next });
            if (canEdit) {
              void bridge
                .send<CollectionDetailState>(Commands.collectionDraft, {
                  collectionID,
                  source,
                  draft: { ...draft, smartQuery: next },
                  preview: true,
                })
                .then((nextState) => detail.replace(nextState))
                .catch(() => {});
            }
          }}
        />
        <div className="astrid-collection-detail__preview">
          <h3 className="astrid-collection-detail__subheading">{t("Preview")}</h3>
          {canEdit ? (
            <p className="astrid-collection-detail__hint">
              {t("The preview shows your unsaved rules.")}
            </p>
          ) : null}
          {state.previewLoading ? (
            <p className="astrid-collection-detail__hint" role="status">
              {t("Matching titles…")}
            </p>
          ) : state.previewError ? (
            <p className="astrid-collection-detail__hint">{state.previewError}</p>
          ) : state.preview && state.preview.items.length > 0 ? (
            <>
              <p className="astrid-collection-detail__hint">
                {state.preview.total === 1
                  ? t("1 matching title")
                  : t("{count} matching titles", { count: state.preview.total })}
              </p>
              <div className="astrid-collection-detail__preview-grid">
                {state.preview.items.map((item) => (
                  <CollectionPreviewCard key={item.itemID} item={item} />
                ))}
              </div>
            </>
          ) : (
            <p className="astrid-collection-detail__hint">
              {t("No titles match these rules yet.")}
            </p>
          )}
        </div>
      </>
    );
  } else if (activeSection === "display" && draft && collection) {
    panel = (
      <>
        <p className="astrid-collection-detail__hint">
          {t("Hides titles from view without removing them from the collection.")}
        </p>
        <CollectionFieldGroup legend={t("Display")} wide>
          <DisplayFilterEditor
            filter={draft.displayFilter}
            presets={
              schema?.displayFilterPresets ??
              caps?.displayFilterPresets ?? { watched: [], media: [] }
            }
            onChange={(next) => updateDraft({ displayFilter: next })}
          />
        </CollectionFieldGroup>
      </>
    );
  } else if (activeSection === "sync" && draft && collection && isSynced) {
    panel = (
      <>
        <dl className="astrid-collection-detail__facts">
          <div>
            <dt>{t("Source")}</dt>
            <dd>{collection.sourceURL || "—"}</dd>
          </div>
          <div>
            <dt>{t("Last synced")}</dt>
            <dd>
              {collection.lastSyncAt ? formatInstant(collection.lastSyncAt) : t("Never")}
              {collection.lastSyncStatus ? ` · ${syncStatusText(collection.lastSyncStatus)}` : ""}
            </dd>
          </div>
          <div>
            <dt>{t("Next sync")}</dt>
            <dd>{collection.nextSyncAt ? formatInstant(collection.nextSyncAt) : t("Never")}</dd>
          </div>
        </dl>
        {collection.lastSyncMessage ? (
          <p className="astrid-collection-detail__hint">{collection.lastSyncMessage}</p>
        ) : null}
        <div className="astrid-form__actions astrid-collection-detail__sync-action">
          <Button
            busyLabel={operation === "sync" ? t("Syncing…") : undefined}
            type="button"
            onClick={sync}
            disabled={busy}
          >
            <Icon name="refresh" size={15} />
            {t("Sync now")}
          </Button>
        </div>
        <CollectionFieldGroup legend={t("Sync")}>
          <CollectionField>
            <Input
              label={t("Maximum titles")}
              hint={t("Enter 0 for the whole list.")}
              inputMode="numeric"
              value={String(draft.maxItems)}
              onChange={(event) =>
                updateDraft({ maxItems: Number(event.target.value.replace(/[^0-9]/g, "") || "0") })
              }
            />
          </CollectionField>
          {caps?.syncScheduleEditable ? (
            <CollectionField>
              <Select
                label={t("Schedule")}
                value={draft.syncSchedule === "custom" ? "" : draft.syncSchedule}
                onChange={(event) => updateDraft({ syncSchedule: event.target.value })}
              >
                <option value="">{t("Manual Only")}</option>
                <option value="daily">{t("Daily")}</option>
                <option value="weekly">{t("Weekly")}</option>
                <option value="monthly">{t("Monthly")}</option>
              </Select>
            </CollectionField>
          ) : null}
        </CollectionFieldGroup>
        {collection.collectionType === "mdblist" || collection.collectionType === "tmdb_list" ? (
          <CollectionFieldGroup legend={t("Source")}>
            <CollectionField full>
              <Input
                label={t("List link")}
                value={draft.sourceURL}
                spellCheck={false}
                onChange={(event) => updateDraft({ sourceURL: event.target.value })}
              />
            </CollectionField>
          </CollectionFieldGroup>
        ) : null}
      </>
    );
  } else if (activeSection === "poster" && collection) {
    panel = (
      <div className="astrid-collection-detail__artwork">
        <div className="astrid-collection-detail__artwork-preview">
          {collection.posterURL ? (
            <ArtworkImage src={collection.posterURL} alt="" draggable={false} />
          ) : (
            <CollectionPlaceholder name={collection.name} />
          )}
        </div>
        <div className="astrid-collection-detail__artwork-actions">
          {!collection.posterURL || collection.posterIsCollage ? (
            <p className="astrid-collection-detail__hint">
              {t("No poster is set. A collage of posters will be shown instead.")}
            </p>
          ) : null}
          {caps?.artwork ? (
            <>
              <input
                ref={fileInput}
                type="file"
                accept="image/png,image/jpeg,image/webp"
                hidden
                onChange={(event) => {
                  const file = event.target.files?.[0];
                  if (file) uploadPoster(file);
                  event.target.value = "";
                }}
              />
              <div className="astrid-collection-detail__artwork-buttons">
                <Button
                  busyLabel={operation === "upload" ? t("Uploading…") : undefined}
                  type="button"
                  onClick={() => fileInput.current?.click()}
                  disabled={busy}
                >
                  <Icon name="upload" size={15} />
                  {hasCustomPoster ? t("Upload new poster") : t("Upload poster")}
                </Button>
                {hasCustomPoster ? (
                  <Tooltip label={t("Remove poster")}>
                    <button
                      type="button"
                      className="astrid-collection-detail__artwork-remove"
                      aria-label={t("Remove poster")}
                      onClick={() => setConfirmRemovePoster(true)}
                      disabled={busy}
                    >
                      <Icon name="trash" size={15} />
                    </button>
                  </Tooltip>
                ) : null}
              </div>
            </>
          ) : null}
        </div>
      </div>
    );
  }

  const footer = (requestClose: () => void) => (
    <CollectionSheetFooter>
      {canEdit ? (
        <>
          <span className="astrid-metadata-dialog__summary">
            {dirty ? t("Unsaved changes") : t("No changes")}
          </span>
          <Button type="button" onClick={requestClose} disabled={busy}>
            {t("Close")}
          </Button>
          <Button
            busyLabel={operation === "save" ? t("Saving…") : undefined}
            type="button"
            variant="primary"
            disabled={busy || !dirty}
            onClick={save}
          >
            {t("Save changes")}
          </Button>
          <Button
            type="button"
            variant="destructive"
            onClick={() => setConfirmDelete(true)}
            disabled={busy}
          >
            {t("Delete collection")}
          </Button>
        </>
      ) : (
        <>
          <span className="astrid-metadata-dialog__summary" />
          <Button type="button" onClick={onBack} disabled={busy}>
            {t("Close")}
          </Button>
        </>
      )}
    </CollectionSheetFooter>
  );

  return (
    <>
      {shell(
        <CollectionSheetContent>
          <SheetHeader
            title={sectionTitle[activeSection]}
            description={sectionDescription[activeSection]}
          />

          {state.hasConflict ? (
            <Notice
              tone="warning"
              action={
                <Button type="button" size="sm" onClick={() => void reload()}>
                  {t("Reload")}
                </Button>
              }
            >
              <strong>{t("This collection has changed since you last opened it.")}</strong>{" "}
              {t("Reload to see the latest version, then make your changes again.")}
            </Notice>
          ) : null}

          {panel}
        </CollectionSheetContent>,
        footer,
        <CollectionSheetNav
          items={sections.map((entry) => ({
            id: entry.id,
            label: entry.label,
            icon: entry.icon as IconName,
            changed: entry.changed,
          }))}
          selectedID={activeSection}
          onSelect={(id) => setSection(id as SectionID)}
        />,
      )}

      {confirmRemovePoster ? (
        <ConfirmDialog
          title={t("Remove poster?")}
          message={t("The collection will show a collage of its titles again.")}
          icon="trash"
          destructive
          confirmLabel={t("Remove poster")}
          busy={busy}
          onCancel={() => setConfirmRemovePoster(false)}
          onConfirm={() => {
            setConfirmRemovePoster(false);
            removePoster();
          }}
        />
      ) : null}

      {confirmDelete ? (
        <ConfirmDialog
          title={t("Delete “{name}”?", { name: displayTitle })}
          message={
            collection?.isShared
              ? t(
                  "This deletes the collection for everyone you shared it with. Your media stays in your library.",
                )
              : t("This deletes the collection. Your media stays in your library.")
          }
          icon="trash"
          destructive
          confirmLabel={t("Delete")}
          busy={busy}
          onCancel={() => setConfirmDelete(false)}
          onConfirm={() => void deleteCollection()}
        />
      ) : null}
    </>
  );
}

/** One title in a collection preview (a smart collection's unsaved rules):
 * a confirmed artwork change for that item swaps its poster in place. */
function CollectionPreviewCard({
  item,
}: {
  item: { itemID: string; title: string; posterURL?: string };
}) {
  const poster = useArtworkImage(item.itemID, "poster", item.posterURL);
  return (
    <div className="astrid-collection-card astrid-collection-card--small">
      <span className="astrid-collection-card__poster">
        {poster.src ? (
          <ArtworkImage
            src={poster.src}
            imageKey={poster.key}
            alt=""
            loading="lazy"
            draggable={false}
          />
        ) : null}
      </span>
      <span className="astrid-collection-card__title">{item.title}</span>
    </div>
  );
}

function CollectionTitleCard({
  item,
  index,
  count,
  canEdit,
  busy,
  onRemove,
  onMove,
}: {
  item: CollectionItemPayload;
  index: number;
  count: number;
  canEdit: boolean;
  busy: boolean;
  onRemove: () => void;
  onMove: (delta: -1 | 1) => void;
}) {
  const terms = useLibraryTerms();
  const poster = useArtworkImage(item.itemID, "poster", item.posterURL);
  const appearance = useAppearance();
  const hideStill =
    item.kind === "episode" &&
    hidesEpisodeImage(
      episodeSpoilerPrefs(appearance),
      {
        played: item.userState?.played,
        isInProgress: item.isInProgress,
        positionSeconds: item.positionSeconds,
      },
      item.posterIsEpisodeStill,
    );
  const shortened =
    item.compactEpisodeLine !== undefined && item.compactEpisodeLine !== item.episodeLine;
  // The cards are not links while editing: opening a title would leave the
  // sheet and drop unsaved changes.
  return (
    <div className="astrid-collection-title" data-busy={busy || undefined}>
      <div className="astrid-collection-title__open">
        <span className="astrid-collection-card__poster">
          {poster.src ? (
            <ArtworkImage
              src={poster.src}
              imageKey={poster.key}
              className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
              alt=""
              loading="lazy"
              draggable={false}
            />
          ) : (
            <span className="astrid-collection-card__fallback" aria-hidden="true">
              <Icon name="movies" size={20} />
            </span>
          )}
        </span>
        <span className="astrid-collection-card__title">{itemHeadline(item)}</span>
        <EpisodeLineTooltip shown={item.compactEpisodeLine} full={item.episodeLine}>
          {/* The tile opens nothing, so a shortened line takes focus itself. */}
          <span
            className="astrid-collection-card__count"
            {...(shortened ? { role: "note", tabIndex: 0, "aria-label": item.episodeLine } : {})}
          >
            {item.kind === "episode"
              ? (item.compactEpisodeLine ?? item.episodeLine)
              : (item.year ?? kindName(item.isSeries ? "series" : "movie", terms))}
          </span>
        </EpisodeLineTooltip>
      </div>
      {canEdit ? (
        <div
          className="astrid-collection-title__actions"
          role="group"
          aria-label={t("{title}, {position} of {count}", {
            title: item.title,
            position: index + 1,
            count,
          })}
        >
          <Tooltip label={t("Move earlier")}>
            <button
              type="button"
              className="astrid-collections__move"
              aria-label={t("Move earlier")}
              disabled={busy || index === 0}
              onClick={() => onMove(-1)}
            >
              <Icon name="arrowUp" size={14} />
            </button>
          </Tooltip>
          <Tooltip label={t("Move later")}>
            <button
              type="button"
              className="astrid-collections__move"
              aria-label={t("Move later")}
              disabled={busy || index >= count - 1}
              onClick={() => onMove(1)}
            >
              <Icon name="arrowDown" size={14} />
            </button>
          </Tooltip>
          <Tooltip label={t("Remove")}>
            <button
              type="button"
              className="astrid-collections__move"
              aria-label={t("Remove {title} from the collection", { title: item.title })}
              disabled={busy}
              onClick={onRemove}
            >
              <Icon name="trash" size={15} />
            </button>
          </Tooltip>
        </div>
      ) : null}
    </div>
  );
}

function SearchResultRow({
  result,
  busy,
  onAdd,
}: {
  result: CollectionSearchResultPayload;
  busy: boolean;
  onAdd: () => void;
}) {
  const appearance = useAppearance();
  const hideStill =
    result.kind === "episode" &&
    hidesEpisodeImage(
      episodeSpoilerPrefs(appearance),
      {
        played: result.userState?.played,
        isInProgress: result.isInProgress,
        positionSeconds: result.positionSeconds,
      },
      result.posterIsEpisodeStill,
    );
  return (
    <li className="astrid-collection-detail__search-row">
      <span className="astrid-collection-detail__search-poster">
        {result.posterURL ? (
          <ArtworkImage
            src={result.posterURL}
            className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
            alt=""
            loading="lazy"
            draggable={false}
          />
        ) : null}
      </span>
      <span className="astrid-collection-detail__search-copy">
        <strong>{result.title}</strong>
        {result.subtitle ? <small>{result.subtitle}</small> : null}
      </span>
      <Button type="button" size="sm" onClick={onAdd} disabled={busy}>
        {t("Add")}
      </Button>
    </li>
  );
}

function CollectionDetailSkeleton() {
  return (
    <div role="status" aria-busy="true" aria-label={t("Loading collection…")}>
      <GridSkeleton />
    </div>
  );
}

function draftFromCollection(collection: CollectionPayload): CollectionDraftPayload {
  const query = (collection.queryDefinition ?? {}) as Record<string, unknown>;
  const rawGroups = Array.isArray(query.groups) ? (query.groups as unknown[]) : [];
  const groups = rawGroups
    .map((raw) => {
      if (!raw || typeof raw !== "object") return null;
      const group = raw as Record<string, unknown>;
      const rules = Array.isArray(group.rules) ? (group.rules as unknown[]) : [];
      return {
        match: group.match === "any" ? "any" : "all",
        rules: rules
          .map((rawRule) => {
            if (!rawRule || typeof rawRule !== "object") return null;
            const rule = rawRule as Record<string, unknown>;
            const field = typeof rule.field === "string" ? rule.field : "";
            const op = typeof rule.op === "string" ? rule.op : "is";
            const isBool = typeof rule.value === "boolean";
            if (Array.isArray(rule.value)) {
              return {
                field,
                op,
                value: String(rule.value[0] ?? ""),
                valueMax: String(rule.value[1] ?? ""),
              };
            }
            return {
              field,
              op,
              value: isBool ? "" : String(rule.value ?? ""),
              isBoolean: isBool ? (rule.value as boolean) : undefined,
            };
          })
          .filter((rule): rule is NonNullable<typeof rule> => rule !== null),
      };
    })
    .filter((group): group is NonNullable<typeof group> => group !== null);

  const sortConfig = (collection.sortConfig ?? {}) as Record<string, unknown>;
  const displayQuery = (collection.displayQueryDefinition ?? {}) as Record<string, unknown>;
  const sortField = typeof sortConfig.field === "string" ? sortConfig.field : "";
  const sortOrder = typeof sortConfig.order === "string" ? sortConfig.order : "";
  const libraryIDs = Array.isArray(query.library_ids)
    ? (query.library_ids as unknown[]).map(String)
    : [];
  const mediaScope = typeof query.media_scope === "string" ? query.media_scope : "";
  const smartSort = (query.sort ?? {}) as Record<string, unknown>;
  return {
    name: collection.name,
    description: collection.description,
    isShared: collection.isShared,
    includeInServerCollections: collection.includeInServerCollections,
    smartQuery: {
      match: query.match === "any" ? "any" : "all",
      groups,
      libraryIDs,
      mediaScope,
      sortField: typeof smartSort.field === "string" ? smartSort.field : undefined,
      sortOrder: typeof smartSort.order === "string" ? smartSort.order : undefined,
    },
    displayFilter: {
      watched: typeof displayQuery.watched === "string" ? displayQuery.watched : "all",
      media: typeof displayQuery.media === "string" ? displayQuery.media : "all",
    },
    sortField: sortField || (typeof smartSort.field === "string" ? smartSort.field : ""),
    sortOrder: sortOrder || (typeof smartSort.order === "string" ? smartSort.order : ""),
    syncSchedule:
      collection.syncCadence === "custom" ? collection.syncSchedule : collection.syncCadence,
    maxItems: collection.itemCount,
    sourceURL: collection.sourceURL,
    collectionType: collection.collectionType,
  };
}

function sameJson(a: unknown, b: unknown): boolean {
  return JSON.stringify(a) === JSON.stringify(b);
}

function countText(count: number): string {
  return count === 1 ? t("1 title") : t("{count} titles", { count });
}

function syncStatusLabel(status: string): string {
  switch (status) {
    case "success":
      return t("Succeeded");
    case "partial":
      return t("Partly succeeded");
    case "failed":
      return t("Failed");
    default:
      return status;
  }
}

function showUnusableImage(filename: string) {
  showToast({
    message: withReason(
      t("Could not use “{filename}”.", { filename }),
      t("Choose a PNG, JPEG or WebP image."),
    ),
    tone: "error",
  });
}

export type { CollectionCapabilitiesPayload };
