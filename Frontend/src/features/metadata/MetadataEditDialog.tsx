// The metadata editor dialog ("Edit Metadata…" on a title's right-click menu).
//
// Native owns every Silo call: opening the dialog reads the item's metadata
// and the account's curation capabilities (`metadata.load` / `metadata.edit`
// and friends). The dialog edits a copy of the fields and sends the changed
// ones; the server answers the refreshed metadata, which replaces the copy.
// The Images tab applies artwork immediately (like Silo's image picker).
//
// Match repair lives in its own "Match…" dialog (`MatchItemDialog`), so it is
// not duplicated here.
//
// Layout: a fixed-size card that never grows past the window — the header,
// tab strip and footer stay put while only the body scrolls.
import { Notice } from "../../components/common/Notice";
import { Button } from "../../components/common/Button";
import { SheetHeader } from "../../components/common/SheetHeader";
import { SidebarRow } from "../../components/layout/SidebarRow";
import { Tooltip } from "../../components/common/Tooltip";
import { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { useDialogTransition } from "../../hooks/useDialogTransition";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Commands, Events } from "../../bridge/types";
import type { CommandName } from "../../bridge/types";
import type {
  MetadataDraftPayload,
  MetadataEditState,
  TitleChangedPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { Icon, type IconName } from "../../components/common/Icon";
import { Skeleton } from "../../components/common/Skeleton";
import { Input, TextArea } from "../../components/forms/Input";
import { t } from "../../i18n";
import { StateView } from "../../components/common/StateView";
import {
  metadataTabs,
  type MetadataFieldKey,
  type MetadataFieldSpec,
  type MetadataTabID,
} from "./MetadataFields";
import { ImagesTab, emptyImages } from "./ImagesTab";
import { RefreshTab } from "./RefreshTab";
import { type ItemRefreshMode, useItemRefreshState } from "./useItemMetadataRefresh";

type DraftKey = MetadataFieldKey;

/** The metadata state sent back by the bridge for a `metadata.*` command. */
function metadataStateFromPayload(
  payload: Partial<MetadataEditState> & { error?: string; itemID?: string },
): MetadataEditState {
  const { error, ...rest } = payload;
  return {
    schema: "metadata.edit.v1",
    itemID: rest.itemID ?? "",
    loading: rest.loading ?? "loaded",
    offersReset: rest.offersReset ?? false,
    offersMatchHints: rest.offersMatchHints ?? false,
    hasChanges: rest.hasChanges ?? false,
    isSaving: rest.isSaving ?? false,
    matchPhase: rest.matchPhase ?? "idle",
    matchQuery: rest.matchQuery ?? "",
    matchYear: rest.matchYear ?? "",
    matchImdbID: rest.matchImdbID ?? "",
    matchTmdbID: rest.matchTmdbID ?? "",
    matchTvdbID: rest.matchTvdbID ?? "",
    matchProviderIDs: rest.matchProviderIDs ?? {},
    ...rest,
    images: rest.images ?? emptyImages(),
    ...(error ? { errorMessage: error } : {}),
  };
}

function bridgeErrorMessage(error: unknown, fallback: string): string {
  if (error && typeof error === "object" && "message" in error) {
    const message = String((error as { message: unknown }).message).trim();
    if (message.length > 0) return message;
  }
  return fallback;
}

const NO_LOCK_CHANGES: ReadonlyMap<number, boolean> = new Map();

export function MetadataEditDialog({
  itemID,
  onClose,
  onChanged,
  onRefresh,
  onMoved,
}: {
  itemID: string;
  onClose: () => void;
  /** Called after a save so the title page can reload. */
  onChanged?: () => void;
  /** Starts a refresh, rebuild or reset. The shell follows it and says how it
   * ended, so closing the editor does not lose the outcome. */
  onRefresh?: (title: string, mode: ItemRefreshMode) => void;
  /** Called when a rebuild moved the title to another identity. */
  onMoved?: (contentID: string) => void;
}) {
  const bridge = useBridge();
  const [state, setState] = useState<MetadataEditState | null>(null);
  const [draft, setDraft] = useState<MetadataDraftPayload | null>(null);
  const [tab, setTab] = useState<MetadataTabID>("details");
  // Locks changed by hand. An edited field is locked without being listed.
  const [lockChanges, setLockChanges] = useState<ReadonlyMap<number, boolean>>(NO_LOCK_CHANGES);
  const refreshState = useItemRefreshState(itemID);
  const [busy, setBusy] = useState(false);
  const [imagesPending, setImagesPending] = useState(false);
  const [saveAndClose, setSaveAndClose] = useState(false);
  const [confirmingDiscard, setConfirmingDiscard] = useState(false);
  const { closing, transition } = useDialogTransition();
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);

  // `state.draft` is what the server holds and `draft` what the viewer typed.
  // Every answer brings the server's copy; typing is laid over it, so opening
  // the Images tab or a refresh finishing does not throw an edit away.
  const current = useRef({ draft, saved: state?.draft });
  current.current = { draft, saved: state?.draft };
  const adopt = useCallback((next: MetadataEditState, discardEdits = false) => {
    setState(next);
    if (!next.draft) return;
    const { draft: typed, saved } = current.current;
    if (discardEdits || !typed || !saved) {
      setDraft(next.draft);
      return;
    }
    const kept = [...changedFieldKeys(typed, saved)].map((key) => [key, typed[key]]);
    setDraft({ ...next.draft, ...Object.fromEntries(kept) });
  }, []);

  useEffect(() => {
    let cancelled = false;
    setLockChanges(NO_LOCK_CHANGES);
    bridge
      .send<MetadataEditState>(Commands.metadataLoad, { itemID })
      .then((next) => {
        if (!cancelled) adopt(next, true);
      })
      .catch(() => {
        if (!cancelled) {
          setState(metadataStateFromPayload({ itemID, loading: "failed" }));
        }
      });
    return () => {
      cancelled = true;
    };
  }, [bridge, itemID, adopt]);

  // A refresh finished: show what it wrote. Unsaved typing survives, unless
  // the point was to undo edits.
  const refreshPhase = refreshState?.phase;
  const refreshMode = refreshState?.mode;
  const wasRefreshing = useRef(false);
  useEffect(() => {
    const isRefreshing = refreshState?.isBusy === true;
    const finished = wasRefreshing.current && !isRefreshing;
    wasRefreshing.current = isRefreshing;
    if (!finished || refreshPhase !== "succeeded") return;
    let cancelled = false;
    bridge
      .send<MetadataEditState>(Commands.metadataLoad, { itemID })
      .then((next) => {
        // A failed read must not take the editor away from someone typing.
        if (cancelled || !next.draft) return;
        adopt(next, refreshMode === "reset");
        if (refreshMode === "reset") setLockChanges(NO_LOCK_CHANGES);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [bridge, itemID, adopt, refreshState?.isBusy, refreshPhase, refreshMode]);

  useBridgeEvent<TitleChangedPayload | undefined>(Events.titleChanged, (payload) => {
    if (payload?.itemID === itemID && payload.contentID) onMoved?.(payload.contentID);
  });

  const imagesRequest = useRef(0);
  const loadImages = useCallback(() => {
    const request = ++imagesRequest.current;
    setImagesPending(true);
    void bridge
      .send<MetadataEditState>(Commands.metadataImages, { itemID })
      .then((next) => adopt(next))
      .catch((error: unknown) => {
        const message = bridgeErrorMessage(error, t("The metadata request failed."));
        setState((current) =>
          current
            ? { ...current, images: { ...current.images, loading: "failed", error: message } }
            : current,
        );
      })
      .finally(() => {
        if (request === imagesRequest.current) setImagesPending(false);
      });
  }, [bridge, itemID, adopt]);

  // Opening the Images tab reads the item's image choices (every page). The
  // item's kind decides the slots, so this waits for the item itself.
  const itemKind = state?.item?.kind;
  useEffect(() => {
    if (tab === "images" && itemKind !== undefined) loadImages();
  }, [tab, itemKind, loadImages]);

  // A success/error notice belongs to the action that raised it. Switching
  // tabs drops it (and tells native so it does not follow the person to the
  // next visit to the dialog). The initial load's own error (a failed load or
  // an account that may not curate) stays.
  const loadedOnce = useRef(false);
  useEffect(() => {
    if (!loadedOnce.current) {
      if (state) loadedOnce.current = true;
      return;
    }
    if (!state || state.canCurate === false || state.loading === "failed") return;
    if (!state.notice && !state.errorMessage) return;
    setState((current) =>
      current ? { ...current, notice: undefined, errorMessage: undefined } : current,
    );
    void bridge.send(Commands.metadataNoticeClear, { itemID }).catch(() => {});
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [tab]);

  const updateField = (key: DraftKey, value: string) => {
    setDraft((current) => (current ? { ...current, [key]: value } : current));
  };

  const send = async (
    command: CommandName,
    payload: object,
  ): Promise<MetadataEditState | undefined> => {
    setBusy(true);
    try {
      const next = await bridge.send<MetadataEditState>(command, payload);
      adopt(next);
      return next;
    } catch (error) {
      const message = bridgeErrorMessage(error, t("The metadata request failed."));
      setState((current) => (current ? { ...current, errorMessage: message } : current));
      return undefined;
    } finally {
      setBusy(false);
    }
  };

  const save = (closeAfter: boolean) => {
    if (!draft) return;
    setSaveAndClose(closeAfter);
    const lock = [...lockChanges].filter(([, locked]) => locked).map(([number]) => number);
    const unlock = [...lockChanges].filter(([, locked]) => !locked).map(([number]) => number);
    void send(Commands.metadataEdit, { itemID, draft, lock, unlock }).then((next) => {
      setSaveAndClose(false);
      if (!next || next.errorMessage) return;
      adopt(next, true);
      setLockChanges(NO_LOCK_CHANGES);
      onChanged?.();
      if (closeAfter) onClose();
    });
  };

  const item = state?.item;
  const loading = !state || state.loading === "loading" || state.loading === "idle";
  const failure = state?.loading === "failed" && !item;
  const isSaving = busy || state?.isSaving === true;
  const isRefreshing = refreshState?.isBusy === true;
  const dirty =
    draft !== null &&
    state?.draft !== null &&
    (lockChanges.size > 0 || JSON.stringify(draft) !== JSON.stringify(state?.draft));
  /** Leaves, once the viewer agrees to lose any unsaved edits. */
  const requestClose = () => {
    if (dirty) setConfirmingDiscard(true);
    else onClose();
  };
  // Escape closes the dialog, unless an action is mid-flight.
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (
        event.target instanceof HTMLSelectElement &&
        event.target.getAttribute("aria-expanded") === "true"
      )
        return;
      // A confirmation on top of the sheet owns Escape.
      if (document.querySelector(".astrid-dialog-backdrop")) return;
      if (event.key === "Escape" && !busy && !closing) {
        event.stopPropagation();
        requestClose();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  });

  const tabs = item ? metadataTabs(item) : [];
  const activeTab = tabs.find((candidate) => candidate.id === tab) ?? tabs[0];
  const isImages = activeTab?.id === "images";
  const isRefresh = activeTab?.id === "refresh";
  const changedKeys =
    draft && state?.draft ? changedFieldKeys(draft, state.draft) : new Set<DraftKey>();

  // The locks as a save would leave them: an edit locks its field, and the
  // viewer's own choice wins over that.
  const locked = new Set(item?.lockedFields);
  for (const key of changedKeys) {
    const lock = item?.fieldLocks[key];
    if (lock !== undefined) locked.add(lock);
  }
  for (const [lock, isLocked] of lockChanges) {
    if (isLocked) locked.add(lock);
    else locked.delete(lock);
  }
  const toggleLock = (lock: number) =>
    setLockChanges((changes) => new Map(changes).set(lock, !locked.has(lock)));

  // Cmd/Ctrl+S saves from any form tab; handled here so it sees the current tab.
  useEffect(() => {
    if (busy) return;
    const onSaveShortcut = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "s") {
        event.preventDefault();
        if (dirty && !isRefreshing) save(false);
      }
    };
    window.addEventListener("keydown", onSaveShortcut);
    return () => window.removeEventListener("keydown", onSaveShortcut);
  });

  // Tab keyboard navigation: left/right move between tabs (roving focus).
  const onTabKeyDown = (event: React.KeyboardEvent, index: number) => {
    if (!tabs.length) return;
    if (event.key !== "ArrowRight" && event.key !== "ArrowLeft") return;
    event.preventDefault();
    const step = event.key === "ArrowRight" ? 1 : -1;
    const nextIndex = (index + step + tabs.length) % tabs.length;
    const next = tabs[nextIndex];
    if (!next) return;
    setTab(next.id);
    const target = document.querySelector<HTMLButtonElement>(`[data-metadata-tab="${next.id}"]`);
    target?.focus();
  };

  const dialog = (
    <div
      className="astrid-settings-overlay astrid-metadata-overlay"
      {...transition}
      role="presentation"
      // The backdrop does not dismiss the sheet: a stray click must not throw
      // away an edit.
    >
      <div
        ref={dialogRef}
        className="astrid-settings astrid-metadata-sheet"
        role="dialog"
        aria-modal="true"
        aria-labelledby="astrid-metadata-dialog-title"
      >
        <Tooltip label={t("Close")}>
          <button
            type="button"
            className="astrid-settings__close"
            aria-label={t("Close")}
            onClick={requestClose}
            disabled={busy}
          >
            <Icon name="close" size={15} />
          </button>
        </Tooltip>

        <aside
          className="astrid-settings__sidebar astrid-metadata-sidebar"
          aria-label={t("Metadata sections")}
        >
          <div className="astrid-metadata-sidebar__heading">
            <h2 id="astrid-metadata-dialog-title" className="astrid-metadata-sidebar__title">
              {t("Edit Metadata")}
            </h2>
            {item ? (
              <span className="astrid-metadata-sidebar__item">
                {item.title}
                {item.year ? ` · ${item.year}` : ""}
                {item.kind ? ` · ${kindLabel(item.kind)}` : ""}
              </span>
            ) : null}
          </div>
          <nav className="astrid-settings__nav" aria-label={t("Metadata sections")}>
            <div
              className="astrid-settings__nav-list"
              role="tablist"
              aria-label={t("Metadata sections")}
              aria-orientation="vertical"
            >
              {tabs.map((spec, index) => {
                const selected = spec.id === activeTab?.id;
                return (
                  <SidebarRow
                    key={spec.id}
                    role="tab"
                    id={`astrid-metadata-tab-${spec.id}`}
                    data-metadata-tab={spec.id}
                    aria-selected={selected}
                    aria-controls={`astrid-metadata-panel-${spec.id}`}
                    tabIndex={selected ? 0 : -1}
                    className="astrid-settings__nav-item astrid-metadata-nav-item"
                    icon={spec.icon as IconName}
                    selected={selected}
                    onClick={() => setTab(spec.id)}
                    onKeyDown={(event) => onTabKeyDown(event, index)}
                  >
                    <span>{t(spec.label)}</span>
                    {spec.id !== "images" &&
                    spec.groups.some((g) => g.fields.some((f) => changedKeys.has(f.key))) ? (
                      <span className="astrid-metadata-dialog__dot" aria-hidden="true" />
                    ) : null}
                  </SidebarRow>
                );
              })}
            </div>
          </nav>
        </aside>

        <div className="astrid-settings__content astrid-metadata-content">
          <div className="astrid-settings__content-inner astrid-metadata-content__inner">
            <SheetHeader
              title={activeTab ? t(activeTab.label) : t("Edit Metadata")}
              description={activeTab ? t(activeTab.description) : undefined}
            />

            {state?.errorMessage ? <Notice tone="error">{state.errorMessage}</Notice> : null}
            {state?.notice ? <Notice tone="success">{state.notice}</Notice> : null}

            <div
              className="astrid-metadata-dialog__body"
              role="tabpanel"
              id={activeTab ? `astrid-metadata-panel-${activeTab.id}` : undefined}
              aria-labelledby={activeTab ? `astrid-metadata-tab-${activeTab.id}` : undefined}
            >
              {loading ? (
                <div className="astrid-metadata-dialog__loading">
                  <Skeleton height={28} width={"60%"} />
                  <Skeleton height={14} width={"100%"} />
                  <Skeleton height={14} width={"90%"} />
                  <Skeleton height={14} width={"80%"} />
                </div>
              ) : failure ? (
                <StateView
                  compact
                  icon="warningCircle"
                  title={state.failure?.message ?? t("The metadata request failed.")}
                  detail={t(
                    "Your server didn't answer the metadata request correctly. Close the editor and try again.",
                  )}
                />
              ) : state?.canCurate === false ? (
                <StateView
                  compact
                  icon="lock"
                  title={t(
                    "This account can't edit metadata. If you think this is a mistake, contact your server admin.",
                  )}
                  detail={t(
                    "You need the correct permissions to edit metadata. If you think this is an error, contact your server admin.",
                  )}
                />
              ) : isImages && state ? (
                <ImagesTab
                  state={state}
                  setState={setState}
                  adopt={adopt}
                  reading={imagesPending}
                  reload={loadImages}
                />
              ) : isRefresh && item ? (
                <RefreshTab
                  item={item}
                  offersReset={state?.offersReset === true}
                  running={isRefreshing ? (refreshState?.mode ?? "quick") : undefined}
                  disabled={isSaving || !onRefresh}
                  onRefresh={(mode) => onRefresh?.(item.title, mode)}
                />
              ) : activeTab && draft ? (
                <form
                  className="astrid-metadata-form"
                  onSubmit={(event) => {
                    event.preventDefault();
                    if (dirty && !isRefreshing) save(false);
                  }}
                >
                  {activeTab.groups.map((group) => (
                    <fieldset key={group.title} className="astrid-metadata-form__group">
                      <legend>{t(group.title)}</legend>
                      <div className="astrid-metadata-form__grid">
                        {group.fields.map((field) => (
                          <MetadataField
                            key={field.key}
                            field={field}
                            value={draft[field.key]}
                            changed={changedKeys.has(field.key)}
                            lock={item?.fieldLocks[field.key]}
                            locked={locked.has(item?.fieldLocks[field.key] ?? -1)}
                            onToggleLock={toggleLock}
                            onChange={(value) => updateField(field.key, value)}
                          />
                        ))}
                      </div>
                    </fieldset>
                  ))}
                  <button type="submit" hidden aria-hidden="true" tabIndex={-1} />
                </form>
              ) : null}
            </div>

            <footer className="astrid-metadata-dialog__footer">
              {isImages || isRefresh ? (
                <>
                  <span className="astrid-metadata-dialog__spacer" />
                  <Button type="button" onClick={requestClose} disabled={busy}>
                    {t("Close")}
                  </Button>
                </>
              ) : (
                <>
                  <span className="astrid-metadata-dialog__spacer" />
                  <Button type="button" onClick={requestClose} disabled={isSaving}>
                    {t("Close")}
                  </Button>
                  <Button
                    type="button"
                    disabled={isSaving || isRefreshing || !dirty}
                    onClick={() => save(false)}
                  >
                    {isSaving && !saveAndClose ? t("Saving…") : t("Save changes")}
                  </Button>
                  <Button
                    type="button"
                    variant="primary"
                    disabled={isSaving || isRefreshing || !dirty}
                    onClick={() => save(true)}
                  >
                    {isSaving && saveAndClose ? t("Saving…") : t("Save changes and close")}
                  </Button>
                </>
              )}
            </footer>
          </div>
        </div>
      </div>
    </div>
  );

  return (
    <>
      {createPortal(dialog, document.body)}
      {confirmingDiscard ? (
        <ConfirmDialog
          title={t("Discard changes?")}
          message={t("Your unsaved edits to this title will be lost.")}
          destructive
          cancelLabel={t("Keep editing")}
          confirmLabel={t("Discard")}
          onCancel={() => setConfirmingDiscard(false)}
          onConfirm={() => {
            setConfirmingDiscard(false);
            onClose();
          }}
        />
      ) : null}
    </>
  );
}

/** One editable field: the shared Input/TextArea component, a small marker
 * when its value differs from the saved metadata, and its lock. */
function MetadataField({
  field,
  value,
  changed,
  lock,
  locked,
  onToggleLock,
  onChange,
}: {
  field: MetadataFieldSpec;
  value: string;
  changed: boolean;
  /** The lock that covers this field; undefined when nothing can lock it. */
  lock?: number;
  locked: boolean;
  onToggleLock: (lock: number) => void;
  onChange: (value: string) => void;
}) {
  const label = t(field.label);
  const placeholder = field.placeholder ? t(field.placeholder) : undefined;
  const id = `astrid-metadata-field-${field.key}`;
  const marker = changed ? (
    <Tooltip label={t("Changed")}>
      <span className="astrid-metadata-form__changed" aria-label={t("Changed")}>
        <Icon name="pencil" size={13} />
      </span>
    </Tooltip>
  ) : null;
  const control = field.multiline ? (
    <TextArea
      id={id}
      label={label}
      rows={field.rows ?? 2}
      value={value}
      placeholder={placeholder}
      onChange={(event) => onChange(event.target.value)}
    />
  ) : (
    <Input
      id={id}
      label={label}
      type="text"
      inputMode={
        field.numeric || field.decimal ? (field.decimal ? "decimal" : "numeric") : undefined
      }
      value={value}
      placeholder={placeholder}
      onChange={(event) => onChange(event.target.value)}
      className={field.numeric || field.decimal ? "astrid-metadata-form__numeric" : undefined}
    />
  );
  return (
    <div
      className="astrid-metadata-form__item"
      data-wide={field.multiline || undefined}
      data-changed={changed || undefined}
    >
      {control}
      <span className="astrid-metadata-form__marks">
        {marker}
        {lock !== undefined ? (
          <Tooltip
            label={
              locked
                ? t("Locked. A refresh keeps this value.")
                : t("Unlocked. A refresh can replace this value.")
            }
          >
            <button
              type="button"
              className="astrid-metadata-form__lock"
              aria-label={t("Lock {field}", { field: label })}
              aria-pressed={locked}
              onClick={() => onToggleLock(lock)}
            >
              <Icon
                name={locked ? "lock" : "unlock"}
                size={13}
                weight={locked ? "fill" : undefined}
              />
            </button>
          </Tooltip>
        ) : null}
      </span>
    </div>
  );
}

/** The draft fields whose value differs from the saved metadata. */
export function changedFieldKeys(
  draft: MetadataDraftPayload,
  saved: MetadataDraftPayload,
): Set<DraftKey> {
  const changed = new Set<DraftKey>();
  for (const key of Object.keys(draft) as DraftKey[]) {
    if (draft[key] !== saved[key]) changed.add(key);
  }
  return changed;
}

function kindLabel(kind: string): string {
  switch (kind) {
    case "movie":
      return t("Movie");
    case "series":
      return t("Series");
    case "season":
      return t("Season");
    case "episode":
      return t("Episode");
    case "audiobook":
      return t("Audiobook");
    case "ebook":
      return t("Ebook");
    default:
      return kind;
  }
}
