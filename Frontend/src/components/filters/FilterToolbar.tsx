import { AccordionPanel } from "../common/Accordion";
import { Spinner } from "../common/Spinner";
import {
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type ReactNode,
  type SelectHTMLAttributes,
} from "react";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { t } from "../../i18n";
import { Icon, type IconName } from "../common/Icon";
import { Tooltip } from "../common/Tooltip";
import { Select } from "../forms/Input";
import {
  OptionPopup,
  SEARCHABLE_SELECT_THRESHOLD,
  type OptionPopupLabels,
  type SearchableSelectOption,
} from "../forms/OptionPopup";
import { SearchableSelect } from "../forms/SearchableSelect";
import { Popup } from "../menus/Popup";
import "./filters.css";

/** One way to narrow a page: a name, the values on offer and the one chosen. */
export interface FilterField extends OptionPopupLabels {
  id: string;
  label: string;
  /** The chosen value, or empty while the filter is off. */
  value?: string;
  options: readonly SearchableSelectOption[];
  /** Names the choice that turns the filter off. */
  anyLabel: string;
  /** The active chip's text, when "Label: value" does not read well. */
  chip?: string;
  loading?: boolean;
  /** Reports the new value, or undefined when the filter is turned off. */
  onChange: (value: string | undefined) => void;
}

/** The field's choices, led by "any". A chosen value the server no longer
 * lists, or has not listed yet, stays available. */
function choices({ options, value, anyLabel }: FilterField): SearchableSelectOption[] {
  const listed = [{ value: "", label: anyLabel }, ...options];
  if (value && !options.some((option) => option.value === value)) {
    listed.push({ value, label: value });
  }
  return listed;
}

function chipLabel(field: FilterField): string {
  if (field.chip) return field.chip;
  const value = choices(field).find((option) => option.value === field.value)?.label ?? "";
  return t("{filter}: {value}", { filter: field.label, value });
}

const searchLabels = ({
  searchPlaceholder,
  searchLabel,
  clearSearchLabel,
  emptyLabel,
}: OptionPopupLabels) => ({ searchPlaceholder, searchLabel, clearSearchLabel, emptyLabel });

/** The button behind every filter. It names the filter, and its chip below
 * names the value, so choosing one never moves the toolbar. */
function FilterButton({
  label,
  description,
  icon,
  active,
  count,
  loading,
  popup,
  children,
}: {
  label: string;
  /** Accessible name, with the value a sighted viewer reads from the chip. */
  description: string;
  icon?: IconName;
  active: boolean;
  count?: number;
  loading?: boolean;
  popup: "listbox" | "dialog";
  children: (anchor: HTMLElement, id: string, close: () => void) => ReactNode;
}) {
  const ref = useRef<HTMLButtonElement>(null);
  const id = useId();
  const [open, setOpen] = useState(false);
  return (
    <>
      <button
        ref={ref}
        type="button"
        className="astrid-filter-button"
        data-active={active || undefined}
        aria-label={description}
        aria-haspopup={popup}
        aria-expanded={open}
        aria-controls={open ? id : undefined}
        aria-busy={loading || undefined}
        onClick={() => setOpen(!open)}
        onKeyDown={(event) => {
          if (open || (event.key !== "ArrowDown" && event.key !== "ArrowUp")) return;
          event.preventDefault();
          setOpen(true);
        }}
      >
        {icon ? <Icon name={icon} size={14} /> : null}
        {label}
        {count ? <span className="astrid-filter-button__count">{count}</span> : null}
        {loading ? <Spinner /> : <Icon name="chevronDown" size={14} />}
      </button>
      {open && ref.current ? children(ref.current, id, () => setOpen(false)) : null}
    </>
  );
}

/** A filter used often enough to have its own place in the toolbar. */
function FilterMenu({ field }: { field: FilterField }) {
  const options = choices(field);
  return (
    <FilterButton
      label={field.label}
      description={field.value ? chipLabel(field) : field.label}
      active={Boolean(field.value)}
      loading={field.loading}
      popup="listbox"
    >
      {(anchor, id, close) => (
        <OptionPopup
          {...searchLabels(field)}
          id={id}
          label={field.label}
          anchor={anchor}
          value={field.value ?? ""}
          options={options}
          searchable={options.length > SEARCHABLE_SELECT_THRESHOLD}
          onChoose={(value) => field.onChange(value || undefined)}
          onClose={close}
        />
      )}
    </FilterButton>
  );
}

/** A view switch can share the grouped filters' popup and expose the current
 * scope in the toolbar, even when no optional filter fields are available. */
interface ViewOptions {
  label: string;
  title: string;
  icon: IconName;
  beforeFields: ReactNode;
  afterFields: (close: () => void) => ReactNode;
}

/** The less used filters, together behind one button. */
function FilterPopover({
  fields,
  onReset,
  view,
}: {
  fields: FilterField[];
  onReset?: () => void;
  view?: ViewOptions;
}) {
  const count = fields.filter((field) => field.value).length;
  return (
    <FilterButton
      label={view?.label ?? t("Filters")}
      description={
        view
          ? t("{filter}: {value}", { filter: view.title, value: view.label })
          : count
            ? t("Filters, {count} active", { count })
            : t("Filters")
      }
      icon={view?.icon ?? "filter"}
      active={count > 0}
      count={view ? undefined : count}
      popup="dialog"
    >
      {(anchor, id, close) => (
        <FilterPanel
          id={id}
          anchor={anchor}
          fields={fields}
          view={view}
          onReset={count ? onReset : undefined}
          onClose={close}
        />
      )}
    </FilterButton>
  );
}

function FilterPanel({
  id,
  anchor,
  fields,
  view,
  onReset,
  onClose,
}: {
  id: string;
  anchor: HTMLElement;
  fields: FilterField[];
  view?: ViewOptions;
  onReset?: () => void;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const first = useRef<HTMLButtonElement>(null);
  useFocusTrap(ref);
  const closeAndFocus = () => {
    onClose();
    anchor.focus({ preventScroll: true });
  };
  useLayoutEffect(() => {
    const selected = ref.current?.querySelector<HTMLButtonElement>('button[aria-pressed="true"]');
    (selected ?? first.current)?.focus({ preventScroll: true });
  }, []);
  return (
    <Popup
      ref={ref}
      id={id}
      role="dialog"
      aria-label={view?.title ?? t("Filters")}
      tabIndex={-1}
      className="astrid-filter-panel"
      anchor={anchor}
      onClose={onClose}
      follows
      onKeyDown={(event) => {
        if (event.key !== "Escape") return;
        event.preventDefault();
        event.stopPropagation();
        closeAndFocus();
      }}
    >
      {view?.beforeFields}
      {fields.map((field, index) => {
        const options = choices(field);
        return (
          <div
            key={field.id}
            className="astrid-filter-panel__row"
            data-active={field.value ? true : undefined}
          >
            <span aria-hidden="true">{field.label}</span>
            <SearchableSelect
              {...searchLabels(field)}
              ref={index === 0 ? first : undefined}
              aria-label={field.value ? chipLabel(field) : field.label}
              value={field.value ?? ""}
              options={options}
              searchable={options.length > SEARCHABLE_SELECT_THRESHOLD}
              onChange={(value) => field.onChange(value || undefined)}
            />
          </div>
        );
      })}
      {view ? (
        view.afterFields(closeAndFocus)
      ) : (
        <button
          type="button"
          className="astrid-filter-clear"
          disabled={!onReset}
          onClick={() => {
            onReset?.();
            first.current?.focus({ preventScroll: true });
          }}
        >
          {t("Reset")}
        </button>
      )}
    </Popup>
  );
}

/**
 * The controls above a list, the same on every page. Filters sit on the left,
 * after an optional `leading` view or scope switch. Whatever orders, lays out
 * or acts on the list goes on the right as children: `SortSelect`, a
 * `SegmentedControl`, a `SearchInput`, then buttons. The filters that are on
 * show as removable chips underneath.
 */
export function FilterToolbar({
  label,
  leading,
  filters = [],
  moreFilters = [],
  viewOptions,
  onClear,
  onResetMore,
  reserveChipRow = false,
  busy = false,
  children,
}: {
  /** Names the toolbar for assistive technology. */
  label: string;
  leading?: ReactNode;
  /** The filters people reach for, each with its own button. */
  filters?: FilterField[];
  /** The rest, together behind "Filters". */
  moreFilters?: FilterField[];
  /** Put the grouped fields with the view controls at the end of the toolbar. */
  viewOptions?: ViewOptions;
  /** Turns every filter off in one change. */
  onClear?: () => void;
  /** Turns only `moreFilters` off in one change. */
  onResetMore?: () => void;
  /** Keeps one chip row of space when no filters are active. */
  reserveChipRow?: boolean;
  /** The list is waiting for these filters' results. */
  busy?: boolean;
  children?: ReactNode;
}) {
  const root = useRef<HTMLDivElement>(null);
  const showGroupedFilters = moreFilters.length > 0 && !viewOptions;
  const active = [...filters, ...moreFilters].filter((field) => field.value);
  // The chips stay in their row while it folds shut.
  const lastActive = useRef(active);
  if (active.length) lastActive.current = active;
  const chips = active.length || reserveChipRow ? active : lastActive.current;
  const rowID = useId();
  // The pressed chip is about to go, so hand its focus to a control that stays.
  const keepFocus = () =>
    root.current
      ?.querySelector<HTMLElement>(".astrid-filter-button")
      ?.focus({ preventScroll: true });
  return (
    <div className="astrid-filters" role="group" aria-label={label} ref={root}>
      <div className="astrid-filters__bar">
        {leading}
        {filters.length || showGroupedFilters ? (
          <div className="astrid-filters__group">
            {filters.map((field) => (
              <FilterMenu key={field.id} field={field} />
            ))}
            {showGroupedFilters ? (
              <FilterPopover fields={moreFilters} onReset={() => onResetMore?.()} />
            ) : null}
          </div>
        ) : null}
        {children || viewOptions ? (
          <div className="astrid-filters__group astrid-filters__group--end">
            {children}
            {viewOptions && <FilterPopover fields={moreFilters} view={viewOptions} />}
          </div>
        ) : null}
      </div>
      <AccordionPanel id={rowID} expanded={active.length > 0 || reserveChipRow} unmountOnCollapse>
        <div
          className="astrid-filters__active"
          data-reserved={reserveChipRow || undefined}
          role={active.length ? "group" : undefined}
          aria-label={active.length ? t("Active filters") : undefined}
        >
          {chips.map((field) => {
            const text = chipLabel(field);
            const remove = t("Remove {filter}", { filter: text });
            return (
              <span key={field.id} className="astrid-filter-chip">
                <span className="astrid-filter-chip__label">{text}</span>
                <Tooltip label={remove}>
                  <button
                    type="button"
                    className="astrid-filter-chip__remove"
                    aria-label={remove}
                    onClick={() => {
                      field.onChange(undefined);
                      keepFocus();
                    }}
                  >
                    <Icon name="close" size={11} />
                  </button>
                </Tooltip>
              </span>
            );
          })}
          {onClear && chips.length > 0 ? (
            <button
              type="button"
              className="astrid-filter-clear"
              onClick={() => {
                onClear();
                keepFocus();
              }}
            >
              {t("Clear all")}
            </button>
          ) : null}
          {busy ? <Spinner label={t("Loading…")} /> : null}
        </div>
      </AccordionPanel>
    </div>
  );
}

/** The order of a list. It always has a value, so it never looks active. */
export function SortSelect(props: SelectHTMLAttributes<HTMLSelectElement>) {
  return (
    <span className="astrid-sort">
      <Icon name="sort" size={14} />
      <Select aria-label={t("Sort")} {...props} />
    </span>
  );
}
