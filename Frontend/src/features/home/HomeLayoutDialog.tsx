// Edits the rows of Home for the acting profile. Silo keeps the arrangement,
// so it applies everywhere the profile signs in.
import { useRef, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { CommandName, HomeLayoutPayload } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { DiscardChangesDialog } from "../../components/common/DiscardChangesDialog";
import { DialogFrame } from "../../components/common/DialogFrame";
import { Icon } from "../../components/common/Icon";
import { SkeletonText } from "../../components/common/Skeleton";
import { Notice } from "../../components/common/Notice";
import { Tooltip } from "../../components/common/Tooltip";
import { SearchableSelect } from "../../components/forms/SearchableSelect";
import { ReorderGhost } from "../../components/layout/ReorderGhost";
import { useCommandState } from "../../hooks/useCommandState";
import { useSidebarReorder } from "../../hooks/useSidebarReorder";
import { t } from "../../i18n";
import { homeLayoutEdit, newRowID, type DraftRow } from "./homeLayoutEdit";

export function HomeLayoutDialog({ onClose }: { onClose: () => void }) {
  const bridge = useBridge();
  const layout = useCommandState<HomeLayoutPayload>(Commands.personalHomeLayout, {});
  const [draft, setDraft] = useState<DraftRow[]>();
  const [preview, setPreview] = useState<string[] | null>(null);
  const [renaming, setRenaming] = useState<string>();
  const [resetting, setResetting] = useState(false);
  const [discarding, setDiscarding] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();
  const [announcement, announce] = useState("");
  const list = useRef<HTMLDivElement>(null);

  const saved = layout.data?.rows ?? [];
  const rows = draft ?? saved;
  const inOrder = (ids: string[]) =>
    ids.flatMap((id) => rows.filter((candidate) => candidate.id === id));
  const shown = preview ? inOrder(preview) : rows;
  const { draggingID, ghost, ghostRef, startDrag } = useSidebarReorder({
    order: shown.map(({ id }) => id),
    containerRef: list,
    onPreview: setPreview,
    onCommit: (ids) => setDraft(inOrder(ids)),
  });
  const edit = homeLayoutEdit(saved, rows);

  const update = (id: string, change: Partial<DraftRow>) =>
    setDraft(rows.map((row) => (row.id === id ? { ...row, ...change } : row)));
  const move = (id: string, step: -1 | 1) => {
    const from = rows.findIndex((row) => row.id === id);
    const to = from + step;
    if (draggingID || to < 0 || to >= rows.length) return;
    const next = [...rows];
    next.splice(to, 0, ...next.splice(from, 1));
    setDraft(next);
    announce(
      t("{title}, {position} of {count}", {
        title: next[to]!.title,
        position: to + 1,
        count: next.length,
      }),
    );
  };
  const finish = async (command: CommandName, payload: object) => {
    if (busy) return;
    setBusy(true);
    setError(undefined);
    try {
      await bridge.send(command, payload);
      onClose();
    } catch (reason) {
      setError(
        (reason as { message?: string } | undefined)?.message ??
          t("Your Home rows couldn't be saved. Try again."),
      );
      setResetting(false);
      setBusy(false);
    }
  };

  if (resetting)
    return (
      <ConfirmDialog
        title={t("Reset Home?")}
        message={t(
          "Home goes back to your server's layout on all your devices. Rows you added are deleted.",
        )}
        icon="retry"
        destructive
        confirmLabel={t("Reset")}
        busy={busy}
        onCancel={() => setResetting(false)}
        onConfirm={() => void finish(Commands.personalHomeLayoutReset, {})}
      />
    );

  if (discarding)
    return (
      <DiscardChangesDialog
        message={t("Your changes to Home will be lost.")}
        onKeep={() => setDiscarding(false)}
        onDiscard={onClose}
      />
    );

  return (
    <DialogFrame
      className="astrid-edit-profile astrid-home-layout"
      titleID="astrid-home-layout-title"
      busy={busy || Boolean(draggingID)}
      onCancel={() => {
        if (renaming) setRenaming(undefined);
        // A stray click outside must not throw the arrangement away.
        else if (edit) setDiscarding(true);
        else onClose();
      }}
    >
      <h2 id="astrid-home-layout-title" className="astrid-confirm__title">
        {t("Edit Home")}
      </h2>
      <p className="astrid-home-layout__note">
        {t("Changes apply to this profile on all your devices.")}
      </p>
      {layout.error ? (
        <Notice
          tone="error"
          action={
            <Button type="button" size="sm" onClick={() => void layout.reload()}>
              {t("Try again")}
            </Button>
          }
        >
          {layout.error.message}
        </Notice>
      ) : null}
      {!layout.data && !layout.error ? <SkeletonText lines={6} /> : null}
      <div ref={list} className="sidebar-editor astrid-home-layout__rows">
        {shown.map((row) => (
          <LayoutRow
            key={row.id}
            row={row}
            busy={busy}
            dragging={draggingID === row.id}
            renaming={renaming === row.id}
            onDrag={(event) => startDrag(row.id, event)}
            onMove={(step) => move(row.id, step)}
            onRename={(value) => {
              setRenaming(undefined);
              if (value !== undefined)
                update(row.id, { title: value.trim() || row.defaultTitle || row.title });
            }}
            onStartRename={() => setRenaming(row.id)}
            onHide={() => update(row.id, { hidden: !row.hidden })}
            onHero={() =>
              setDraft(rows.map((other) => ({ ...other, hero: other.id === row.id && !row.hero })))
            }
            onDelete={() => setDraft(rows.filter((other) => other.id !== row.id))}
          />
        ))}
      </div>
      {layout.data?.presets.length ? (
        <SearchableSelect
          aria-label={t("Add a row")}
          placeholder={t("Add a row")}
          value=""
          options={layout.data.presets.map(({ id, title, detail }) => ({
            value: id,
            label: title,
            detail,
          }))}
          disabled={busy}
          onChange={(presetID) => {
            const preset = layout.data?.presets.find(({ id }) => id === presetID);
            if (!preset) return;
            const added: DraftRow = {
              id: newRowID(),
              presetID: preset.id,
              title: preset.title,
              defaultTitle: preset.title,
              own: true,
              hidden: false,
              hero: false,
              canBeHero: true,
            };
            setDraft([...rows, added]);
            announce(t("{title} added", { title: preset.title }));
          }}
        />
      ) : null}
      <span className="astrid-visually-hidden" role="status">
        {announcement}
      </span>
      {error ? <Notice tone="error">{error}</Notice> : null}
      <div className="astrid-home-layout__actions">
        <Button
          type="button"
          variant="subtle"
          disabled={busy || !layout.data}
          onClick={() => setResetting(true)}
        >
          {t("Reset…")}
        </Button>
        <Button type="button" disabled={busy} onClick={onClose}>
          {t("Cancel")}
        </Button>
        <Button
          type="button"
          variant="primary"
          disabled={busy || !edit}
          onClick={() => void finish(Commands.personalHomeLayoutSave, { edit })}
        >
          {t("Save")}
        </Button>
      </div>
      <ReorderGhost ghost={ghost} ghostRef={ghostRef} />
    </DialogFrame>
  );
}

function LayoutRow({
  row,
  busy,
  dragging,
  renaming,
  onDrag,
  onMove,
  onRename,
  onStartRename,
  onHide,
  onHero,
  onDelete,
}: {
  row: DraftRow;
  busy: boolean;
  dragging: boolean;
  renaming: boolean;
  onDrag: (event: React.PointerEvent<HTMLElement>) => void;
  onMove: (step: -1 | 1) => void;
  /** The new name, or undefined to leave it. */
  onRename: (value?: string) => void;
  onStartRename: () => void;
  onHide: () => void;
  onHero: () => void;
  onDelete: () => void;
}) {
  const { title } = row;
  const renameButton = useRef<HTMLButtonElement>(null);
  const moveLabel = t("Reorder {title} with the up and down arrow keys", { title });
  return (
    <div
      className="astrid-sidebar-row sidebar-editor__row"
      data-sidebar-row={row.id}
      data-sidebar-title={title}
      data-sidebar-icon="list"
      data-dragging={dragging || undefined}
      data-hidden={row.hidden || undefined}
    >
      {renaming ? (
        <input
          className="astrid-input"
          autoFocus
          aria-label={t("Name for {title}", { title })}
          placeholder={row.defaultTitle}
          defaultValue={title}
          maxLength={200}
          onBlur={(event) => onRename(event.currentTarget.value)}
          onKeyDown={(event) => {
            // Leaving the field is what keeps the name.
            if (event.key === "Enter") renameButton.current?.focus();
          }}
        />
      ) : (
        <Tooltip label={moveLabel}>
          <button
            type="button"
            className="sidebar-editor__item"
            aria-label={moveLabel}
            disabled={busy}
            onPointerDown={onDrag}
            onKeyDown={(event) => {
              if (event.key !== "ArrowUp" && event.key !== "ArrowDown") return;
              event.preventDefault();
              onMove(event.key === "ArrowUp" ? -1 : 1);
            }}
          >
            <Icon name="dragHandle" size={14} />
            <span>{title}</span>
          </button>
        </Tooltip>
      )}
      <Button
        ref={renameButton}
        type="button"
        variant="subtle"
        size="sm"
        icon="pencil"
        aria-label={t("Rename {title}", { title })}
        disabled={busy}
        onClick={onStartRename}
      />
      <Button
        type="button"
        variant="subtle"
        size="sm"
        icon="star"
        iconWeight={row.hero ? "fill" : undefined}
        aria-label={t("Show {title} as the banner", { title })}
        aria-pressed={row.hero}
        disabled={busy || !row.canBeHero || row.hidden}
        onClick={onHero}
      />
      <Button
        type="button"
        variant="subtle"
        size="sm"
        icon={row.hidden ? "eye" : "eyeSlash"}
        aria-label={
          row.hidden ? t("Show {title} on Home", { title }) : t("Hide {title} from Home", { title })
        }
        disabled={busy}
        onClick={onHide}
      />
      {row.own ? (
        <Button
          type="button"
          variant="subtle"
          size="sm"
          icon="trash"
          aria-label={t("Delete {title}", { title })}
          disabled={busy}
          onClick={onDelete}
        />
      ) : null}
    </div>
  );
}
