import { useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import type { SidebarDestination } from "../../components/layout/Sidebar";
import { useSidebarReorder } from "../../hooks/useSidebarReorder";
import { t } from "../../i18n";
import {
  arrangeSidebar,
  EMPTY_SIDEBAR_LAYOUT,
  layoutsEqual,
  moveSidebarItem,
  reconcileSidebarLayout,
  setSidebarHidden,
  toggleSidebarPin,
  type SidebarLayout,
} from "../../utils/sidebarLayout";

interface EditorProps {
  destinations: Map<string, SidebarDestination>;
  initial: SidebarLayout;
  onCancel: () => void;
  onSave: (layout: SidebarLayout) => boolean;
}

export function SidebarEditor({ destinations, initial, onCancel, onSave }: EditorProps) {
  const [draft, setDraft] = useState(initial);
  const [failed, setFailed] = useState(false);
  const [announcement, announce] = useState("");
  const panel = useRef<HTMLElement>(null);
  const focusID = useRef<string>();
  const ids = [...destinations.keys()];
  const arranged = arrangeSidebar(draft, ids);
  useLayoutEffect(() => {
    panel.current?.focus();
  }, []);
  useLayoutEffect(() => {
    const id = focusID.current;
    if (!id) return;
    focusID.current = undefined;
    const row = Array.from(
      panel.current?.querySelectorAll<HTMLElement>("[data-sidebar-row]") ?? [],
    ).find((element) => element.dataset.sidebarRow === id);
    row?.querySelector("button")?.focus();
    row?.scrollIntoView?.({ block: "nearest" });
  }, [draft]);

  function update(next: SidebarLayout, id?: string) {
    const clean = reconcileSidebarLayout(next, ids).layout;
    focusID.current = id;
    setDraft(clean);
    setFailed(false);
    const title = id && destinations.get(id)?.title;
    if (!id || !title) return;
    const { pinned, visible } = arrangeSidebar(clean, ids);
    const group = clean.hidden.includes(id) ? clean.hidden : pinned.includes(id) ? pinned : visible;
    announce(
      t("{title}, {group}, {position} of {count}", {
        title,
        group: group === pinned ? t("Pinned") : group === visible ? t("Visible") : t("Hidden"),
        position: group.indexOf(id) + 1,
        count: group.length,
      }),
    );
  }

  return (
    <section
      className="astrid-sidebar sidebar-editor"
      aria-label={t("Edit Sidebar")}
      tabIndex={-1}
      ref={panel}
      onKeyDown={(event) => {
        if (event.key === "Escape") {
          event.stopPropagation();
          event.preventDefault();
          onCancel();
        }
      }}
    >
      <header>
        <strong>{t("Edit Sidebar")}</strong>
        <Button
          size="sm"
          variant="subtle"
          disabled={layoutsEqual(draft, EMPTY_SIDEBAR_LAYOUT)}
          onClick={() => update(EMPTY_SIDEBAR_LAYOUT)}
        >
          {t("Reset")}
        </Button>
      </header>
      <div className="astrid-sidebar__scroll">
        <div className="sidebar-editor__home">
          <Icon name="home" size={16} />
          {t("Home")}
        </div>
        {(["pinned", "visible", "hidden"] as const).map((kind) => {
          const order = kind === "hidden" ? draft.hidden : arranged[kind];
          return order.length ? (
            <EditorGroup
              key={kind}
              kind={kind}
              order={order}
              destinations={destinations}
              onSort={(next) =>
                update({ ...draft, [kind === "pinned" ? "pinned" : "order"]: next })
              }
              onMove={(id, direction) => update(moveSidebarItem(draft, ids, id, direction), id)}
              onPin={(id) => update(toggleSidebarPin(draft, ids, id), id)}
              onHide={(id) => update(setSidebarHidden(draft, ids, id, kind !== "hidden"), id)}
            />
          ) : null;
        })}
      </div>
      <span className="astrid-visually-hidden" role="status">
        {announcement}
      </span>
      {failed && <p role="alert">{t("Couldn't save the sidebar layout on this Mac.")}</p>}
      <footer>
        <Button size="sm" variant="subtle" onClick={onCancel}>
          {t("Cancel")}
        </Button>
        <Button
          size="sm"
          variant="primary"
          onClick={() => {
            if (layoutsEqual(initial, draft)) onCancel();
            else if (!onSave(draft)) setFailed(true);
          }}
        >
          {t("Done")}
        </Button>
      </footer>
    </section>
  );
}

interface GroupProps {
  kind: "pinned" | "visible" | "hidden";
  order: string[];
  destinations: EditorProps["destinations"];
  onSort: (order: string[]) => void;
  onMove: (id: string, direction: -1 | 1) => void;
  onPin: (id: string) => void;
  onHide: (id: string) => void;
}

// Separate drag containers keep reordering from silently exchanging pins.
function EditorGroup({ kind, order, destinations, onSort, onMove, onPin, onHide }: GroupProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const [preview, setPreview] = useState<string[] | null>(null);
  const shown = preview ?? order;
  const { draggingID, ghost, ghostRef, startDrag } = useSidebarReorder({
    order: shown,
    containerRef,
    onPreview: setPreview,
    onCommit: onSort,
  });
  const pinned = kind === "pinned";
  const hidden = kind === "hidden";
  const movable = !hidden && order.length > 1;
  return (
    <div ref={containerRef} className="astrid-sidebar__group" data-group={kind}>
      <div className="astrid-sidebar__heading">
        {pinned ? t("Pinned") : hidden ? t("Hidden") : t("Visible")}
      </div>
      {shown.map((id) => {
        const entry = destinations.get(id);
        if (!entry) return null;
        const { title, icon } = entry;
        const content = (
          <>
            <Icon name={icon} size={15} />
            <span>{title}</span>
          </>
        );
        const moveLabel = t("Reorder {title} with the up and down arrow keys", { title });
        return (
          <div
            key={id}
            className="astrid-sidebar-row sidebar-editor__row"
            data-sidebar-row={id}
            data-sidebar-title={title}
            data-sidebar-icon={icon}
            data-dragging={draggingID === id || undefined}
          >
            {movable ? (
              <Tooltip label={moveLabel}>
                <button
                  type="button"
                  className="sidebar-editor__item"
                  aria-label={moveLabel}
                  onPointerDown={(event) => startDrag(id, event)}
                  onKeyDown={(event) => {
                    if (event.key !== "ArrowUp" && event.key !== "ArrowDown") return;
                    event.preventDefault();
                    if (!draggingID) onMove(id, event.key === "ArrowUp" ? -1 : 1);
                  }}
                >
                  <Icon name="dragHandle" size={14} />
                  {content}
                </button>
              </Tooltip>
            ) : (
              <div className="sidebar-editor__item">{content}</div>
            )}
            {!hidden && (
              <Button
                variant="subtle"
                size="sm"
                icon={pinned ? "unpin" : "pin"}
                aria-label={pinned ? t("Unpin {title}", { title }) : t("Pin {title}", { title })}
                aria-pressed={pinned}
                onClick={() => onPin(id)}
              />
            )}
            <Button
              variant="subtle"
              size="sm"
              icon={hidden ? "eye" : "eyeSlash"}
              aria-label={
                hidden
                  ? t("Show {title} in sidebar", { title })
                  : t("Hide {title} from sidebar", { title })
              }
              onClick={() => onHide(id)}
            />
          </div>
        );
      })}
      {ghost &&
        createPortal(
          <div
            ref={ghostRef}
            aria-hidden="true"
            className="astrid-sidebar-row astrid-sidebar-row--ghost"
            style={{ left: ghost.left, top: ghost.top, width: ghost.width, height: ghost.height }}
          >
            <Icon name="dragHandle" size={14} />
            <Icon name={ghost.icon} size={15} />
            <span className="astrid-sidebar-row__title">{ghost.title}</span>
          </div>,
          document.body,
        )}
    </div>
  );
}
