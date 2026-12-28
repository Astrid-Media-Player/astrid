import { useId, useLayoutEffect, useRef, useState, type KeyboardEvent } from "react";
import { t } from "../../i18n";
import { Icon } from "../common/Icon";
import { Popup } from "../menus/Popup";
import { SearchInput } from "./SearchInput";
import { matchTyped, nextOption } from "./selectNavigation";

export interface SearchableSelectOption {
  value: string;
  label: string;
  /** Optional secondary line shown under the label and matched by the search. */
  detail?: string;
  /** How many results the option has. */
  count?: number;
  /** Extra search terms that should match this option. */
  keywords?: readonly string[];
  disabled?: boolean;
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

export interface OptionPopupLabels {
  searchPlaceholder?: string;
  searchLabel?: string;
  clearSearchLabel?: string;
  emptyLabel?: string;
}

/** The list a select-style control opens. It takes the keyboard on opening
 * and hands it back to the control on closing. */
export function OptionPopup({
  id,
  label,
  anchor,
  value,
  options,
  onChoose,
  onClose,
  searchable = true,
  searchPlaceholder = t("Search…"),
  searchLabel = t("Search options"),
  clearSearchLabel = t("Clear search"),
  emptyLabel = t("No matches"),
}: OptionPopupLabels & {
  id?: string;
  /** Names the list. */
  label: string;
  anchor: HTMLElement;
  value: string;
  options: readonly SearchableSelectOption[];
  onChoose: (value: string) => void;
  onClose: () => void;
  searchable?: boolean;
}) {
  const uid = useId();
  const listID = id ?? uid;
  const searchRef = useRef<HTMLInputElement>(null);
  const listRef = useRef<HTMLDivElement>(null);
  const startAt = (list: readonly SearchableSelectOption[]) => {
    const selected = list.findIndex((option) => option.value === value && !option.disabled);
    return selected >= 0 ? selected : nextOption(list, -1, 1);
  };
  const [query, setQuery] = useState("");
  const [active, setActive] = useState(() => startAt(options));
  const filtered = filterSearchableOptions(options, query);
  const activeID = active >= 0 ? `${listID}-option-${active}` : undefined;

  useLayoutEffect(() => {
    (searchRef.current ?? listRef.current)?.focus({ preventScroll: true });
  }, []);

  useLayoutEffect(() => {
    if (active < 0) return;
    listRef.current?.children[active]?.scrollIntoView?.({ block: "nearest" });
  }, [active, query]);

  const choose = (option: SearchableSelectOption | undefined) => {
    if (!option || option.disabled) return;
    onChoose(option.value);
    onClose();
    anchor.focus();
  };

  const onKeyDown = (event: KeyboardEvent) => {
    const { key } = event;
    if (key === "Tab") {
      // Tab then moves on from the control, not from the end of the page.
      anchor.focus();
      onClose();
      return;
    }
    if (key === "Escape") {
      event.stopPropagation();
      onClose();
      anchor.focus();
    } else if (key === "ArrowDown") {
      setActive((current) => nextOption(filtered, current, 1));
    } else if (key === "ArrowUp") {
      setActive((current) => nextOption(filtered, current < 0 ? filtered.length : current, -1));
    } else if (key === "Home") {
      setActive(nextOption(filtered, -1, 1));
    } else if (key === "End") {
      setActive(nextOption(filtered, filtered.length, -1));
    } else if (key === "Enter" || (key === " " && !searchable)) {
      choose(filtered[active]);
    } else {
      if (searchable || key.length !== 1 || event.metaKey || event.ctrlKey) return;
      const match = matchTyped(filtered, active, key);
      if (match >= 0) setActive(match);
    }
    event.preventDefault();
  };

  return (
    <Popup
      role="dialog"
      aria-modal="true"
      aria-label={label}
      anchor={anchor}
      onClose={onClose}
      className="astrid-searchable-select-menu"
    >
      {searchable ? (
        <div className="astrid-searchable-select__search">
          <SearchInput
            size="sm"
            inputRef={searchRef}
            role="combobox"
            label={searchLabel}
            clearLabel={clearSearchLabel}
            aria-expanded="true"
            aria-controls={listID}
            aria-autocomplete="list"
            aria-activedescendant={activeID}
            placeholder={searchPlaceholder}
            value={query}
            onChange={(next) => {
              setQuery(next);
              setActive(startAt(filterSearchableOptions(options, next)));
            }}
            onKeyDown={onKeyDown}
          />
        </div>
      ) : null}
      <div
        ref={listRef}
        id={listID}
        className="astrid-searchable-select__options"
        role="listbox"
        aria-label={label}
        {...(searchable ? {} : { tabIndex: -1, "aria-activedescendant": activeID, onKeyDown })}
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
            {option.count !== undefined ? (
              <span className="astrid-searchable-select__option-count">{option.count}</span>
            ) : null}
            {option.value === value ? <Icon name="check" size={14} /> : null}
          </div>
        ))}
      </div>
      {filtered.length === 0 ? (
        <div className="astrid-searchable-select__empty" role="status">
          {emptyLabel}
        </div>
      ) : null}
    </Popup>
  );
}
