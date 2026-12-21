import { forwardRef, useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import type { CSSProperties, FocusEventHandler, MouseEventHandler } from "react";
import { createPortal } from "react-dom";
import { Icon } from "../common/Icon";
import { Tooltip } from "../common/Tooltip";
import { t } from "../../i18n";
import { menuBounds, nextOption } from "./selectNavigation";

export interface SearchableSelectOption {
  value: string;
  label: string;
  /** Optional secondary line shown under the label and matched by the search. */
  detail?: string;
  /** Extra search terms that should match this option. */
  keywords?: readonly string[];
  disabled?: boolean;
}

export interface SearchableSelectProps {
  label?: string;
  hint?: string;
  "aria-label"?: string;
  id?: string;
  className?: string;
  value: string;
  options: readonly SearchableSelectOption[];
  onChange: (value: string) => void;
  disabled?: boolean;
  invalid?: boolean;
  /** Shown on the trigger when the current value has no matching option. */
  placeholder?: string;
  searchPlaceholder?: string;
  searchLabel?: string;
  clearSearchLabel?: string;
  emptyLabel?: string;
  /** Forwarded to the trigger so a wrapping Tooltip can observe it. */
  onMouseEnter?: MouseEventHandler<HTMLButtonElement>;
  onMouseLeave?: MouseEventHandler<HTMLButtonElement>;
  onFocus?: FocusEventHandler<HTMLButtonElement>;
  onBlur?: FocusEventHandler<HTMLButtonElement>;
}

/** Option count above which data-backed selects switch to the searchable list. */
export const SEARCHABLE_SELECT_THRESHOLD = 8;

export function filterSearchableOptions(
  options: readonly SearchableSelectOption[],
  query: string,
): readonly SearchableSelectOption[] {
  const term = query.trim().toLocaleLowerCase();
  if (!term) return options;
  return options.filter((option) =>
    [option.label, option.detail ?? "", ...(option.keywords ?? [])].some((text) =>
      text.toLocaleLowerCase().includes(term),
    ),
  );
}

/**
 * A select-style dropdown whose popup carries a search field with a clear
 * button. The trigger shows the current label; opening focuses the search so
 * long or dynamic option lists can be filtered immediately.
 */
export const SearchableSelect = forwardRef<HTMLButtonElement, SearchableSelectProps>(
  function SearchableSelect(
    {
      label,
      hint,
      "aria-label": ariaLabel,
      id,
      className,
      value,
      options,
      onChange,
      disabled = false,
      invalid = false,
      placeholder,
      searchPlaceholder,
      searchLabel,
      clearSearchLabel,
      emptyLabel,
      onMouseEnter,
      onMouseLeave,
      onFocus,
      onBlur,
    },
    ref,
  ) {
    const uid = useId();
    const controlID = id ?? uid;
    const listID = `${uid}-listbox`;
    const triggerRef = useRef<HTMLButtonElement | null>(null);
    const rootRef = useRef<HTMLSpanElement>(null);
    const menuRef = useRef<HTMLDivElement>(null);
    const searchRef = useRef<HTMLInputElement>(null);
    const listRef = useRef<HTMLDivElement>(null);
    const [open, setOpen] = useState(false);
    const [query, setQuery] = useState("");
    const [active, setActive] = useState(-1);
    const [bounds, setBounds] = useState<ReturnType<typeof menuBounds>>();

    const selected = options.find((option) => option.value === value);
    const filtered = filterSearchableOptions(options, query);
    const resolvedPlaceholder = placeholder ?? t("Select an option");
    const resolvedSearchPlaceholder = searchPlaceholder ?? t("Search…");
    const resolvedSearchLabel = searchLabel ?? t("Search options");
    const resolvedClearLabel = clearSearchLabel ?? t("Clear search");
    const resolvedEmptyLabel = emptyLabel ?? t("No matches");
    const setTriggerRef = (node: HTMLButtonElement | null) => {
      triggerRef.current = node;
      if (typeof ref === "function") ref(node);
      else if (ref) (ref as { current: HTMLButtonElement | null }).current = node;
    };

    const dismiss = () => {
      setOpen(false);
      setQuery("");
    };

    const show = () => {
      if (disabled || !triggerRef.current) return;
      const current = filterSearchableOptions(options, "");
      const selectedIndex = current.findIndex(
        (option) => option.value === value && !option.disabled,
      );
      setQuery("");
      setActive(selectedIndex >= 0 ? selectedIndex : nextOption(current, -1, 1));
      setBounds(
        menuBounds(
          triggerRef.current.getBoundingClientRect(),
          window.innerWidth,
          window.innerHeight,
        ),
      );
      setOpen(true);
    };

    const choose = (option: SearchableSelectOption) => {
      if (option.disabled) return;
      onChange(option.value);
      dismiss();
      triggerRef.current?.focus();
    };

    const changeQuery = (next: string) => {
      setQuery(next);
      const matches = filterSearchableOptions(options, next);
      const selectedIndex = matches.findIndex(
        (option) => option.value === value && !option.disabled,
      );
      setActive(selectedIndex >= 0 ? selectedIndex : nextOption(matches, -1, 1));
    };

    const clearQuery = () => {
      changeQuery("");
      searchRef.current?.focus();
    };

    useEffect(() => {
      if (!open) return;
      const onPointerDown = (event: Event) => {
        const target = event.target;
        if (
          target instanceof Node &&
          (rootRef.current?.contains(target) || menuRef.current?.contains(target))
        )
          return;
        setOpen(false);
        setQuery("");
      };
      const onScroll = (event: Event) => {
        const target = event.target;
        if (target instanceof Node && listRef.current?.contains(target)) return;
        setOpen(false);
        setQuery("");
      };
      const onResize = () => {
        setOpen(false);
        setQuery("");
      };
      document.addEventListener("pointerdown", onPointerDown, true);
      window.addEventListener("scroll", onScroll, true);
      window.addEventListener("resize", onResize);
      return () => {
        document.removeEventListener("pointerdown", onPointerDown, true);
        window.removeEventListener("scroll", onScroll, true);
        window.removeEventListener("resize", onResize);
      };
    }, [open]);

    useLayoutEffect(() => {
      if (open) searchRef.current?.focus({ preventScroll: true });
    }, [open]);

    useLayoutEffect(() => {
      if (!open || active < 0) return;
      listRef.current?.children[active]?.scrollIntoView?.({ block: "nearest" });
    }, [active, open, query]);

    const onSearchKeyDown = (event: React.KeyboardEvent<HTMLInputElement>) => {
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopPropagation();
        dismiss();
        triggerRef.current?.focus();
        return;
      }
      if (event.key === "Tab") {
        dismiss();
        return;
      }
      if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        event.preventDefault();
        if (!filtered.length) return;
        const step = event.key === "ArrowDown" ? 1 : -1;
        setActive((current) =>
          step === 1
            ? nextOption(filtered, current, 1)
            : current < 0
              ? nextOption(filtered, filtered.length, -1)
              : nextOption(filtered, current, -1),
        );
        return;
      }
      if (event.key === "Home") {
        event.preventDefault();
        setActive(nextOption(filtered, -1, 1));
        return;
      }
      if (event.key === "End") {
        event.preventDefault();
        setActive(nextOption(filtered, filtered.length, -1));
        return;
      }
      if (event.key === "Enter") {
        event.preventDefault();
        const option = filtered[active];
        if (option) choose(option);
      }
    };

    const dark = Boolean(open && triggerRef.current?.closest(".astrid-settings-overlay"));
    const menu = (
      <div
        ref={menuRef}
        className="astrid-menu astrid-select-menu astrid-searchable-select-menu"
        data-dark-container={dark || undefined}
        style={bounds as CSSProperties | undefined}
      >
        <div className="astrid-searchable-select__search">
          <span className="astrid-searchable-select__search-icon" aria-hidden="true">
            <Icon name="search" size={13} />
          </span>
          <input
            ref={searchRef}
            type="search"
            className="astrid-searchable-select__search-input"
            role="combobox"
            aria-label={resolvedSearchLabel}
            aria-expanded="true"
            aria-controls={listID}
            aria-autocomplete="list"
            aria-activedescendant={active >= 0 ? `${listID}-option-${active}` : undefined}
            placeholder={resolvedSearchPlaceholder}
            value={query}
            spellCheck={false}
            autoComplete="off"
            autoCorrect="off"
            onChange={(event) => changeQuery(event.target.value)}
            onKeyDown={onSearchKeyDown}
          />
          {query ? (
            <Tooltip label={resolvedClearLabel}>
              <button
                type="button"
                className="astrid-searchable-select__clear"
                aria-label={resolvedClearLabel}
                onClick={clearQuery}
              >
                <Icon name="close" size={11} />
              </button>
            </Tooltip>
          ) : null}
        </div>
        <div
          ref={listRef}
          id={listID}
          className="astrid-searchable-select__options"
          role="listbox"
          aria-label={ariaLabel ?? label ?? resolvedSearchPlaceholder}
        >
          {filtered.map((option, index) => (
            <div
              key={option.value}
              id={`${listID}-option-${index}`}
              role="option"
              aria-selected={option.value === value}
              aria-disabled={option.disabled || undefined}
              className="astrid-menu-item"
              data-active={index === active || undefined}
              data-value={option.value}
              onMouseMove={() => {
                if (!option.disabled) setActive(index);
              }}
              onClick={() => choose(option)}
            >
              <span className="astrid-searchable-select__option-text">
                <span>{option.label}</span>
                {option.detail ? (
                  <span className="astrid-searchable-select__option-detail">{option.detail}</span>
                ) : null}
              </span>
              {option.value === value ? <Icon name="check" size={14} /> : null}
            </div>
          ))}
        </div>
        {filtered.length === 0 ? (
          <div className="astrid-searchable-select__empty" role="status">
            {resolvedEmptyLabel}
          </div>
        ) : null}
      </div>
    );

    const field = (
      <span ref={rootRef} className="astrid-input-wrap astrid-searchable-select">
        <button
          ref={setTriggerRef}
          id={controlID}
          type="button"
          className={[
            "astrid-input",
            "astrid-select",
            "astrid-searchable-select__trigger",
            className,
          ]
            .filter(Boolean)
            .join(" ")}
          aria-haspopup="listbox"
          aria-expanded={open}
          aria-controls={open ? listID : undefined}
          aria-label={ariaLabel ?? label}
          data-invalid={invalid || undefined}
          disabled={disabled}
          onMouseEnter={onMouseEnter}
          onMouseLeave={onMouseLeave}
          onFocus={onFocus}
          onBlur={onBlur}
          onClick={() => (open ? dismiss() : show())}
          onKeyDown={(event) => {
            if (!open && (event.key === "ArrowDown" || event.key === "ArrowUp")) {
              event.preventDefault();
              show();
            }
          }}
        >
          <span
            className="astrid-searchable-select__value"
            data-placeholder={!selected || undefined}
          >
            {selected ? selected.label : resolvedPlaceholder}
          </span>
        </button>
        <span className="astrid-select__chevron" aria-hidden="true">
          <Icon name="chevronDown" size={14} />
        </span>
        {open && typeof document !== "undefined" && document.body
          ? createPortal(menu, document.body)
          : null}
      </span>
    );
    if (!label && !hint) return field;
    return (
      <div className="astrid-field">
        {label ? <label htmlFor={controlID}>{label}</label> : null}
        {field}
        {hint ? <span className="astrid-field__hint">{hint}</span> : null}
      </div>
    );
  },
);
