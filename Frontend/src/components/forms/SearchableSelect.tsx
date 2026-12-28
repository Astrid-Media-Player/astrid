import { useFieldDescription } from "./fieldDescription";
import { useHeldDisabled } from "../../hooks/useHeldDisabled";
import { forwardRef, useId, useRef, useState } from "react";
import type { FocusEventHandler, MouseEventHandler } from "react";
import { Icon } from "../common/Icon";
import { t } from "../../i18n";
import { OptionPopup, type OptionPopupLabels, type SearchableSelectOption } from "./OptionPopup";

export {
  filterSearchableOptions,
  SEARCHABLE_SELECT_THRESHOLD,
  type SearchableSelectOption,
} from "./OptionPopup";

export interface SearchableSelectProps extends OptionPopupLabels {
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
  /** False leaves out the search field, for a list short enough to read. */
  searchable?: boolean;
  /** Shown on the trigger when the current value has no matching option. */
  placeholder?: string;
  /** Forwarded to the trigger so a wrapping Tooltip can observe it. */
  onMouseEnter?: MouseEventHandler<HTMLButtonElement>;
  onMouseLeave?: MouseEventHandler<HTMLButtonElement>;
  onFocus?: FocusEventHandler<HTMLButtonElement>;
  onBlur?: FocusEventHandler<HTMLButtonElement>;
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
      searchable,
      placeholder = t("Select an option"),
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
    const hintID = `${uid}-hint`;
    const description = useFieldDescription(hint ? hintID : undefined);
    const triggerRef = useRef<HTMLButtonElement | null>(null);
    const { props: disabledProps } = useHeldDisabled(triggerRef, disabled);
    const [open, setOpen] = useState(false);
    const selected = options.find((option) => option.value === value);
    const name = ariaLabel ?? label;
    const setTriggerRef = (node: HTMLButtonElement | null) => {
      triggerRef.current = node;
      if (typeof ref === "function") ref(node);
      else if (ref) (ref as { current: HTMLButtonElement | null }).current = node;
    };

    const field = (
      <span className="astrid-input-wrap astrid-searchable-select">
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
          aria-haspopup="dialog"
          aria-expanded={open}
          aria-controls={open ? listID : undefined}
          aria-describedby={description}
          aria-label={
            name && selected?.value && !name.endsWith(`: ${selected.label}`)
              ? `${name}: ${selected.label}`
              : name
          }
          aria-invalid={invalid || undefined}
          {...disabledProps}
          onMouseEnter={onMouseEnter}
          onMouseLeave={onMouseLeave}
          onFocus={onFocus}
          onBlur={onBlur}
          onClick={() => !disabled && setOpen(!open)}
          onKeyDown={(event) => {
            if (!disabled && !open && (event.key === "ArrowDown" || event.key === "ArrowUp")) {
              event.preventDefault();
              setOpen(true);
            }
          }}
        >
          <span
            className="astrid-searchable-select__value"
            data-placeholder={!selected || undefined}
          >
            {selected ? selected.label : placeholder}
          </span>
        </button>
        <span className="astrid-select__chevron" aria-hidden="true">
          <Icon name="chevronDown" size={14} />
        </span>
        {open && !disabled && triggerRef.current ? (
          <OptionPopup
            id={listID}
            label={ariaLabel ?? label ?? searchPlaceholder ?? t("Search…")}
            anchor={triggerRef.current}
            value={value}
            options={options}
            onChoose={onChange}
            onClose={() => setOpen(false)}
            searchable={searchable}
            searchPlaceholder={searchPlaceholder}
            searchLabel={searchLabel}
            clearSearchLabel={clearSearchLabel}
            emptyLabel={emptyLabel}
          />
        ) : null}
      </span>
    );
    if (!label && !hint) return field;
    return (
      <div className="astrid-field">
        {label ? <label htmlFor={controlID}>{label}</label> : null}
        {field}
        {hint ? (
          <span id={hintID} className="astrid-field__hint">
            {hint}
          </span>
        ) : null}
      </div>
    );
  },
);
