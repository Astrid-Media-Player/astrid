import { useRef } from "react";
import { t } from "../../i18n";
import { Icon } from "../common/Icon";
import { Tooltip } from "../common/Tooltip";

/** A page's own search box: Escape or the clear button empties it. */
export function SearchInput({
  value,
  onChange,
  label,
  placeholder,
  maxLength,
}: {
  value: string;
  onChange: (value: string) => void;
  label: string;
  placeholder: string;
  maxLength?: number;
}) {
  const input = useRef<HTMLInputElement>(null);
  return (
    <div className="astrid-search-field" role="search">
      <Icon name="search" size={16} className="astrid-search-field__icon" />
      <input
        ref={input}
        className="astrid-search-field__input"
        type="search"
        placeholder={placeholder}
        aria-label={label}
        value={value}
        maxLength={maxLength}
        spellCheck={false}
        autoComplete="off"
        autoCorrect="off"
        onChange={(event) => onChange(event.target.value)}
        onKeyDown={(event) => {
          if (event.key !== "Escape" || !value) return;
          event.preventDefault();
          onChange("");
        }}
      />
      {value ? (
        <Tooltip label={t("Clear search")}>
          <button
            type="button"
            className="astrid-search-field__clear"
            aria-label={t("Clear search")}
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
