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
import { SidebarRow } from "../../components/layout/SidebarRow";
import { Tooltip } from "../../components/common/Tooltip";
import { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Commands } from "../../bridge/types";
import type { CommandName } from "../../bridge/types";
import type { MetadataDraftPayload, MetadataEditState } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Icon, type IconName } from "../../components/common/Icon";
import { Skeleton } from "../../components/common/Skeleton";
import { Input, Select, TextArea } from "../../components/forms/Input";
import { t } from "../../i18n";
import { StateView } from "../home/HomeScreen";
import {
  metadataTabs,
  type MetadataFieldKey,
  type MetadataFieldSpec,
  type MetadataTabID,
} from "./MetadataFields";
import { ImagesTab, emptyImages } from "./ImagesTab";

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

export function MetadataEditDialog({
  itemID,
  onClose,
  onChanged,
}: {
  itemID: string;
  onClose: () => void;
  /** Called after a save or a refresh so the title page can reload. */
  onChanged?: () => void;
}) {
  const bridge = useBridge();
  const [state, setState] = useState<MetadataEditState | null>(null);
  const [draft, setDraft] = useState<MetadataDraftPayload | null>(null);
  const [tab, setTab] = useState<MetadataTabID>("details");
  const [refreshMode, setRefreshMode] = useState<"quick" | "complete" | "reset">("quick");
  const [busy, setBusy] = useState(false);
  const [saveAndClose, setSaveAndClose] = useState(false);
  // Enter animation: mount hidden, then flip to open on the next frame so the
  // sheet scales/fades in like the Settings modal.
  const [open, setOpen] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);
  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);

  // A new field copy replaces the local draft whenever the server answered a
  // fresh detail or save; typing only changes `draft`.
  const adopt = useCallback((next: MetadataEditState) => {
    setState(next);
    if (next.draft) setDraft(next.draft);
  }, []);

  useEffect(() => {
    let cancelled = false;
    bridge
      .send<MetadataEditState>(Commands.metadataLoad, { itemID })
      .then((next) => {
        if (!cancelled) adopt(next);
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

  // Opening the Images tab reads the item's image choices (every page).
  useEffect(() => {
    if (tab !== "images" || !itemID) return;
    bridge
      .send<MetadataEditState>(Commands.metadataImages, { itemID })
      .then((next) => adopt(next))
      .catch(() => {});
  }, [bridge, itemID, tab, adopt]);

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

  // Escape closes the dialog (unless an action is mid-flight).
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (
        event.target instanceof HTMLSelectElement &&
        event.target.getAttribute("aria-expanded") === "true"
      )
        return;
      if (event.key === "Escape" && !busy) {
        event.stopPropagation();
        onClose();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onClose]);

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
    void send(Commands.metadataEdit, { itemID, draft }).then((next) => {
      setSaveAndClose(false);
      if (!next || next.errorMessage) return;
      onChanged?.();
      if (closeAfter) onClose();
    });
  };

  const refresh = () => {
    void send(Commands.metadataRefresh, { itemID, mode: refreshMode }).then((next) => {
      if (next && !next.errorMessage) onChanged?.();
    });
  };

  const item = state?.item;
  const loading = !state || state.loading === "loading" || state.loading === "idle";
  const failure = state?.loading === "failed" && !item;
  const isSaving = busy || state?.isSaving === true;
  const dirty =
    draft !== null &&
    state?.draft !== null &&
    JSON.stringify(draft) !== JSON.stringify(state?.draft);
  const tabs = item ? metadataTabs(item) : [];
  const activeTab = tabs.find((candidate) => candidate.id === tab) ?? tabs[0];
  const isImages = activeTab?.id === "images";
  const changedKeys =
    draft && state?.draft ? changedFieldKeys(draft, state.draft) : new Set<DraftKey>();

  // Cmd/Ctrl+S saves from any form tab; handled here so it sees the current tab.
  useEffect(() => {
    if (busy) return;
    const onSaveShortcut = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "s") {
        event.preventDefault();
        if (dirty) save(false);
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
      data-open={open || undefined}
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !busy) onClose();
      }}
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
            onClick={onClose}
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
            <header className="astrid-settings__header">
              <div className="astrid-settings__heading">
                <div className="astrid-settings__heading-text">
                  <h3 className="astrid-settings__section-title">
                    {activeTab ? t(activeTab.label) : t("Edit Metadata")}
                  </h3>
                  {activeTab ? (
                    <p className="astrid-settings__section-desc">{t(activeTab.description)}</p>
                  ) : null}
                </div>
              </div>
            </header>

            {state?.errorMessage ? (
              <div className="astrid-metadata-dialog__notice" data-tone="error" role="alert">
                <Icon name="warningCircle" size={15} />
                <span>{state.errorMessage}</span>
              </div>
            ) : null}
            {state?.notice ? (
              <div className="astrid-metadata-dialog__notice" data-tone="success" role="status">
                <Icon name="checkCircle" size={15} />
                <span>{state.notice}</span>
              </div>
            ) : null}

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
                    "Your server didn't answer the metadata request correctly. Please close the editor and try this again.",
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
                <ImagesTab state={state} setState={setState} adopt={adopt} />
              ) : activeTab && draft ? (
                <form
                  className="astrid-metadata-form"
                  onSubmit={(event) => {
                    event.preventDefault();
                    save(false);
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
              {isImages ? (
                <>
                  {item ? (
                    <section
                      className="astrid-metadata-refresh"
                      aria-label={t("Refresh from providers")}
                    >
                      <p className="astrid-metadata-refresh__hint">
                        {t("Rescan the item's files, or rebuild it from its files.")}
                      </p>
                      <div className="astrid-metadata-refresh__row">
                        <Select
                          aria-label={t("Refresh mode")}
                          value={refreshMode}
                          onChange={(event) =>
                            setRefreshMode(event.target.value as "quick" | "complete" | "reset")
                          }
                        >
                          <option value="quick">{t("Quick refresh")}</option>
                          <option value="complete">{t("Complete rebuild")}</option>
                          {state?.offersReset ? (
                            <option value="reset">{t("Reset to Provider")}</option>
                          ) : null}
                        </Select>
                        <button
                          type="button"
                          className="astrid-button"
                          data-variant={refreshMode === "reset" ? "destructive" : "default"}
                          disabled={busy || state?.refreshing !== undefined}
                          onClick={refresh}
                        >
                          {state?.refreshing ? t("Refreshing…") : t("Refresh")}
                        </button>
                      </div>
                    </section>
                  ) : null}
                  <span className="astrid-metadata-dialog__spacer" />
                  <button type="button" className="astrid-button" onClick={onClose} disabled={busy}>
                    {t("Close")}
                  </button>
                </>
              ) : (
                <>
                  <span className="astrid-metadata-dialog__spacer" />
                  <button
                    type="button"
                    className="astrid-button"
                    onClick={onClose}
                    disabled={isSaving}
                  >
                    {t("Close")}
                  </button>
                  <button
                    type="button"
                    className="astrid-button"
                    disabled={isSaving || !dirty}
                    onClick={() => save(false)}
                  >
                    {isSaving && !saveAndClose ? t("Saving…") : t("Save changes")}
                  </button>
                  <button
                    type="button"
                    className="astrid-button"
                    data-variant="primary"
                    disabled={isSaving || !dirty}
                    onClick={() => save(true)}
                  >
                    {isSaving && saveAndClose ? t("Saving…") : t("Save changes and close")}
                  </button>
                </>
              )}
            </footer>
          </div>
        </div>
      </div>
    </div>
  );

  return createPortal(dialog, document.body);
}

/** One editable field: the shared Input/TextArea component, with a small
 * marker when its value differs from the saved metadata. */
function MetadataField({
  field,
  value,
  changed,
  onChange,
}: {
  field: MetadataFieldSpec;
  value: string;
  changed: boolean;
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
      {marker}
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
