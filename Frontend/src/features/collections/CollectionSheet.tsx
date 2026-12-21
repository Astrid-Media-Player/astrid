// The collections sheet: the Settings / Edit Metadata sheet design used for
// every collection flow (creating a collection and the collection editor).
// A dark modal sheet with a left sidebar nav, a
// scrolling content pane with grouped fields, and a footer action bar.
// Small confirmation-style dialogs keep using ConfirmDialog instead.
import { SidebarRow } from "../../components/layout/SidebarRow";
import { Tooltip } from "../../components/common/Tooltip";
import { useEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";
import { Icon, type IconName } from "../../components/common/Icon";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { t } from "../../i18n";

export interface CollectionSheetNavItem {
  id: string;
  label: string;
  icon: IconName;
  /** A small dot marking unsaved changes in this section. */
  changed?: boolean;
}

/** The modal sheet surface (overlay + sheet + close button + sidebar slot). */
export function CollectionSheet({
  title,
  subtitle,
  onClose,
  busy = false,
  sidebar,
  children,
  footer,
  labelledBy,
}: {
  title: string;
  /** A secondary line under the title (the collection's name, "New collection"…). */
  subtitle?: string;
  onClose: () => void;
  busy?: boolean;
  sidebar?: ReactNode;
  children: ReactNode;
  footer?: ReactNode;
  labelledBy?: string;
}) {
  // Enter animation: mount hidden, then flip to open on the next frame so the
  // sheet scales and fades in like the Settings / Edit Metadata sheet.
  const [open, setOpen] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);
  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);

  // Escape closes unless an action is in flight.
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

  const headingId = labelledBy ?? "astrid-collection-sheet-title";

  return createPortal(
    <div
      className="astrid-settings-overlay astrid-collection-overlay"
      data-open={open || undefined}
      role="presentation"
      // The backdrop does not dismiss the sheet: a stray click must not throw
      // away a filled-in form. Close / Cancel are explicit.
    >
      <div
        ref={dialogRef}
        className="astrid-settings astrid-collection-sheet"
        role="dialog"
        aria-modal="true"
        aria-labelledby={title ? headingId : undefined}
        aria-label={title ? undefined : (subtitle ?? t("New collection"))}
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
        {sidebar ? (
          <aside
            className="astrid-settings__sidebar astrid-collection-sidebar"
            aria-label={t("Collection sections")}
          >
            {title || subtitle ? (
              <div className="astrid-collection-sidebar__heading">
                {title ? (
                  <h2 id={headingId} className="astrid-collection-sidebar__title">
                    {title}
                  </h2>
                ) : null}
                {subtitle ? (
                  <Tooltip label={subtitle}>
                    <span className="astrid-collection-sidebar__subtitle">{subtitle}</span>
                  </Tooltip>
                ) : null}
              </div>
            ) : null}
            {sidebar}
          </aside>
        ) : (
          <h2 id={headingId} className="astrid-collection-sheet__sr-title">
            {title}
          </h2>
        )}
        <div className="astrid-settings__content astrid-collection-content">
          <div className="astrid-collection-content__scroll">{children}</div>
          {footer}
        </div>
      </div>
    </div>,
    document.body,
  );
}

/** The sheet's sidebar navigation: rows with icons. */
export function CollectionSheetNav({
  items,
  selectedID,
  onSelect,
}: {
  items: CollectionSheetNavItem[];
  selectedID: string;
  onSelect: (id: string) => void;
}) {
  const rowRefs = useRef(new Map<string, HTMLButtonElement>());

  const register = (id: string) => (element: HTMLButtonElement | null) => {
    if (element) rowRefs.current.set(id, element);
    else rowRefs.current.delete(id);
  };

  const onKeyDown = (event: React.KeyboardEvent, index: number) => {
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
    event.preventDefault();
    const step = event.key === "ArrowDown" ? 1 : -1;
    const next = items[(index + step + items.length) % items.length];
    if (!next) return;
    onSelect(next.id);
    rowRefs.current.get(next.id)?.focus();
  };

  return (
    <nav className="astrid-settings__nav" aria-label={t("Collection sections")}>
      <div className="astrid-settings__nav-list" role="tablist" aria-orientation="vertical">
        {items.map((item, index) => {
          const selected = item.id === selectedID;
          const disabled =
            (item as CollectionSheetNavItem & { disabled?: boolean }).disabled === true;
          return (
            <SidebarRow
              key={item.id}
              ref={register(item.id)}
              role="tab"
              aria-selected={selected}
              tabIndex={selected ? 0 : -1}
              className="astrid-settings__nav-item astrid-collection-nav-item"
              icon={item.icon}
              selected={selected}
              disabled={disabled}
              onClick={() => onSelect(item.id)}
              onKeyDown={(event) => onKeyDown(event, index)}
            >
              <span>{item.label}</span>
              {item.changed ? (
                <span className="astrid-collection-nav-item__dot" aria-hidden="true" />
              ) : null}
            </SidebarRow>
          );
        })}
      </div>
    </nav>
  );
}

/** The sheet content's header: a section title, a description and an action slot. */
export function CollectionSheetHeader({
  title,
  description,
  actions,
}: {
  title: string;
  description?: string;
  actions?: ReactNode;
}) {
  return (
    <header className="astrid-settings__header astrid-collection-content__header">
      <div className="astrid-settings__heading">
        <div className="astrid-settings__heading-text">
          <h3 className="astrid-settings__section-title">{title}</h3>
          {description ? <p className="astrid-settings__section-desc">{description}</p> : null}
        </div>
      </div>
      {actions ? <div className="astrid-collection-content__header-actions">{actions}</div> : null}
    </header>
  );
}

/** The sheet content's inner scroll wrapper (Settings' content geometry). */
export function CollectionSheetContent({ children }: { children: ReactNode }) {
  return (
    <div className="astrid-settings__content-inner astrid-collection-content__inner">
      {children}
    </div>
  );
}

/** A grouped block of form fields inside the sheet, like the metadata form's
 * fieldset groups (a caption legend over a responsive two-column grid). */
export function CollectionFieldGroup({
  legend,
  children,
  wide,
}: {
  legend: string;
  children: ReactNode;
  /** A single full-width column instead of the two-column field grid. */
  wide?: boolean;
}) {
  return (
    <fieldset className="astrid-collection-form__group">
      <legend>{legend}</legend>
      <div className={wide ? "astrid-collection-form__stack" : "astrid-collection-form__grid"}>
        {children}
      </div>
    </fieldset>
  );
}

/** One field in a `CollectionFieldGroup`: spans the full row when `full`. */
export function CollectionField({ children, full }: { children: ReactNode; full?: boolean }) {
  return (
    <div className="astrid-collection-form__item" data-wide={full || undefined}>
      {children}
    </div>
  );
}

/** The sheet's footer action bar (matches the metadata editor's footer). */
export function CollectionSheetFooter({ children }: { children: ReactNode }) {
  return (
    <footer className="astrid-metadata-dialog__footer astrid-collection-footer">{children}</footer>
  );
}
