import { forwardRef, useId, useLayoutEffect, useRef, useState } from "react";
import { Popup } from "../menus/Popup";
import { matchTyped, nextOption } from "./selectNavigation";
import type {
  InputHTMLAttributes,
  ReactNode,
  SelectHTMLAttributes,
  TextareaHTMLAttributes,
} from "react";
import { Icon } from "../common/Icon";

export interface InputProps extends InputHTMLAttributes<HTMLInputElement> {
  label?: string;
  /** Marks the field as failed validation, for a red border. */
  invalid?: boolean;
  /** Help or error text under the field. */
  hint?: string;
  /** Small leading glyph inside the field. */
  leadingIcon?: ReactNode;
  /** A small button inside the field's trailing edge. */
  trailingAction?: ReactNode;
}

/** A labelled text field, with invalid and hint states. */
export const Input = forwardRef<HTMLInputElement, InputProps>(function Input(
  { label, invalid = false, hint, id, className, leadingIcon, trailingAction, ...rest },
  ref,
) {
  const uid = useId();
  const controlID = id ?? uid;
  const hintID = uid + "-hint";
  const classes = ["astrid-input", leadingIcon ? "astrid-input--with-icon" : "", className]
    .filter(Boolean)
    .join(" ");
  const field = (
    <span className="astrid-input-wrap">
      {leadingIcon ? (
        <span className="astrid-input__icon" aria-hidden="true">
          {leadingIcon}
        </span>
      ) : null}
      <input
        ref={ref}
        id={controlID}
        className={classes}
        data-invalid={invalid || undefined}
        aria-invalid={invalid || undefined}
        aria-describedby={hint ? hintID : undefined}
        {...rest}
      />
      {trailingAction ? <span className="astrid-input__action">{trailingAction}</span> : null}
    </span>
  );
  if (!label && !hint) {
    return field;
  }
  return (
    <div className="astrid-field">
      {label ? <label htmlFor={controlID}>{label}</label> : null}
      {field}
      {hint ? (
        <span
          id={hintID}
          role={invalid ? "alert" : undefined}
          className="astrid-field__hint"
          data-tone={invalid ? "error" : undefined}
        >
          {hint}
        </span>
      ) : null}
    </div>
  );
});

export interface TextAreaProps extends TextareaHTMLAttributes<HTMLTextAreaElement> {
  label?: string;
  invalid?: boolean;
  hint?: string;
  /** Rows the text area opens at; it grows with its content. */
  rows?: number;
}

/** A labelled multi-line field that grows with its content. */
export const TextArea = forwardRef<HTMLTextAreaElement, TextAreaProps>(function TextArea(
  { label, invalid = false, hint, id, className, rows = 3, ...rest },
  ref,
) {
  const classes = ["astrid-input", "astrid-input--multiline", className].filter(Boolean).join(" ");
  const field = (
    <textarea
      ref={ref}
      id={id}
      rows={rows}
      className={classes}
      data-invalid={invalid || undefined}
      aria-invalid={invalid || undefined}
      {...rest}
    />
  );
  if (!label && !hint) return field;
  return (
    <div className="astrid-field">
      {label ? <label htmlFor={id}>{label}</label> : null}
      {field}
      {hint ? (
        <span className="astrid-field__hint" data-tone={invalid ? "error" : undefined}>
          {hint}
        </span>
      ) : null}
    </div>
  );
});

export interface SelectProps extends SelectHTMLAttributes<HTMLSelectElement> {
  label?: string;
  hint?: string;
}

/** Keep the native form value, label, ref and change event. The popup uses
 * Astrid menu rows and escapes scrolling sheets through a portal. */
export const Select = forwardRef<HTMLSelectElement, SelectProps>(function Select(
  { label, hint, id, className, children, onMouseDown, onKeyDown, onBlur, ...rest },
  ref,
) {
  const uid = useId();
  const controlID = id ?? uid;
  const listID = uid + "-options";
  const list = useRef<HTMLDivElement>(null);
  const [control, setControl] = useState<HTMLSelectElement | null>(null);
  const [active, setActive] = useState(-1);
  const open = Boolean(control && !rest.disabled);
  const options = control ? Array.from(control.options) : [];

  const show = (select: HTMLSelectElement) => {
    if (select.disabled || !select.options.length) return;
    select.focus({ preventScroll: true });
    setControl(select);
    setActive(
      select.selectedIndex < 0
        ? nextOption(Array.from(select.options), -1, 1)
        : select.selectedIndex,
    );
  };

  const choose = (index: number) => {
    const option = control?.options[index];
    if (!control || !option || option.disabled) return;
    setControl(null);
    if (index !== control.selectedIndex) {
      control.selectedIndex = index;
      control.dispatchEvent(new Event("change", { bubbles: true }));
    }
  };

  useLayoutEffect(() => {
    if (rest.disabled) setControl(null);
  }, [rest.disabled]);

  useLayoutEffect(() => {
    list.current?.children[active]?.scrollIntoView?.({ block: "nearest" });
  }, [active, control]);

  const field = (
    <span className="astrid-input-wrap">
      <select
        {...rest}
        ref={ref}
        id={controlID}
        className={["astrid-input", "astrid-select", className].filter(Boolean).join(" ")}
        aria-expanded={open}
        aria-controls={open ? listID : undefined}
        aria-activedescendant={open && active >= 0 ? listID + active : undefined}
        onBlur={(event) => {
          setControl(null);
          onBlur?.(event);
        }}
        onMouseDown={(event) => {
          onMouseDown?.(event);
          if (event.defaultPrevented || event.button !== 0 || rest.multiple) return;
          event.preventDefault();
          if (open) setControl(null);
          else show(event.currentTarget);
        }}
        onKeyDown={(event) => {
          onKeyDown?.(event);
          if (event.defaultPrevented || rest.multiple) return;
          const key = event.key;
          if (!open) {
            if ([" ", "Enter", "ArrowDown", "ArrowUp"].includes(key)) {
              event.preventDefault();
              show(event.currentTarget);
            }
            return;
          }
          if (key === "Tab") {
            setControl(null);
            return;
          }
          event.preventDefault();
          event.stopPropagation();
          switch (key) {
            case "Escape":
              setControl(null);
              break;
            case "Enter":
            case " ":
              choose(active);
              break;
            case "Home":
              setActive(nextOption(options, -1, 1));
              break;
            case "End":
              setActive(nextOption(options, options.length, -1));
              break;
            case "ArrowDown":
              setActive(nextOption(options, active, 1));
              break;
            case "ArrowUp":
              setActive(nextOption(options, active, -1));
              break;
            default:
              if (key.length === 1) {
                const labels = options.map(({ text, disabled }) => ({ label: text, disabled }));
                const match = matchTyped(labels, active, key);
                if (match >= 0) setActive(match);
              }
          }
        }}
      >
        {children}
      </select>
      <span className="astrid-select__chevron" aria-hidden="true">
        <Icon name="chevronDown" size={14} />
      </span>
      {open && control && (
        <Popup
          ref={list}
          anchor={control}
          onClose={() => setControl(null)}
          id={listID}
          role="listbox"
          aria-label={rest["aria-label"] ?? label}
          onMouseDown={(event) => event.preventDefault()}
        >
          {options.map((option, index) => (
            <div
              key={index}
              id={listID + index}
              role="option"
              aria-selected={option.selected}
              aria-disabled={option.disabled}
              aria-label={option.getAttribute("aria-label") ?? undefined}
              className="astrid-menu-item"
              data-active={index === active || undefined}
              onMouseMove={() => {
                if (!option.disabled) setActive(index);
              }}
              onClick={() => choose(index)}
            >
              <span>{option.text}</span>
              {option.selected && <Icon name="check" size={14} />}
            </div>
          ))}
        </Popup>
      )}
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
});
