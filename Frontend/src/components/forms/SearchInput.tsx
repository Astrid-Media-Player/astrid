import { useRef, type InputHTMLAttributes, type RefObject } from "react";
import { t } from "../../i18n";
import { Icon } from "../common/Icon";
import { Tooltip } from "../common/Tooltip";

interface Props extends Omit<InputHTMLAttributes<HTMLInputElement>, "onChange" | "size"> {
  value: string;
  onChange: (value: string) => void;
  /** Accessible name, and the placeholder unless one is given. */
  label: string;
  clearLabel?: string;
  /** `sm` fills its container, for a sidebar, a popup or a panel's header. */
  size?: "sm" | "md";
  /** Escape empties the field before it does anything else. */
  clearsOnEscape?: boolean;
  inputRef?: RefObject<HTMLInputElement>;
}

/** Filters a list or a page. The toolbar's quick search is its own control
 * (`SearchField`). Other attributes go to the input. */
export function SearchInput({
  value,
  onChange,
  label,
  clearLabel = t("Clear search"),
  placeholder = label,
  size = "md",
  clearsOnEscape = false,
  inputRef,
  className,
  onKeyDown,
  ...rest
}: Props) {
  const own = useRef<HTMLInputElement>(null);
  const input = inputRef ?? own;
  return (
    <div
      className={["astrid-search-field", className].filter(Boolean).join(" ")}
      data-size={size}
      role="search"
    >
      <Icon name="search" size={size === "sm" ? 14 : 16} className="astrid-search-field__icon" />
      <input
        {...rest}
        ref={input}
        type="search"
        className="astrid-search-field__input"
        aria-label={label}
        placeholder={placeholder}
        value={value}
        spellCheck={false}
        autoComplete="off"
        autoCorrect="off"
        onChange={(event) => onChange(event.target.value)}
        onKeyDown={(event) => {
          onKeyDown?.(event);
          if (clearsOnEscape && event.key === "Escape" && value) {
            event.preventDefault();
            onChange("");
          }
        }}
      />
      {value ? (
        <Tooltip label={clearLabel}>
          <button
            type="button"
            className="astrid-search-field__clear"
            aria-label={clearLabel}
            onClick={() => {
              onChange("");
              input.current?.focus();
            }}
          >
            <Icon name="close" size={12} />
          </button>
        </Tooltip>
      ) : null}
    </div>
  );
}
