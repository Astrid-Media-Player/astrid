import { useFieldDescription } from "./fieldDescription";
import { useHeldDisabled } from "../../hooks/useHeldDisabled";
import { t } from "../../i18n";
import { forwardRef, useImperativeHandle, useId, useLayoutEffect, useRef, useState } from "react";
import { Popup } from "../menus/Popup";
import { matchTyped, nextOption } from "./selectNavigation";
import type {
  InputHTMLAttributes,
  ReactNode,
  SelectHTMLAttributes,
  TextareaHTMLAttributes,
} from "react";
import { Icon } from "../common/Icon";
import { FieldError } from "./FieldError";

interface FieldProps {
  label?: string;
  /** Help under the field. */
  hint?: string;
  /** Why the value needs correcting, shown beneath the field. */
  error?: string;
  /** Marks the field when a neighbouring field carries the message. */
  invalid?: boolean;
}

/** The ids and ARIA state that tie a control to its label, hint and error. */
function useField({
  id,
  hint,
  error,
  invalid = false,
  describedBy,
}: FieldProps & {
  id?: string;
  describedBy?: string;
}) {
  const uid = useId();
  const controlID = id ?? uid;
  const hintID = `${controlID}-hint`;
  const errorID = `${controlID}-error`;
  const described = useFieldDescription(
    describedBy,
    hint ? hintID : undefined,
    error ? errorID : undefined,
  );
  return {
    hintID,
    errorID,
    control: {
      id: controlID,
      "aria-invalid": invalid || error ? true : undefined,
      "aria-describedby": described || undefined,
    },
  };
}

function Field({
  bare,
  label,
  hint,
  error,
  field,
  children,
}: FieldProps & {
  /** Only the control. Fixed for the field's life, so an error never remounts it. */
  bare: boolean;
  field: ReturnType<typeof useField>;
  children: ReactNode;
}) {
  if (bare) return <>{children}</>;
  return (
    <div className="astrid-field">
      {label ? <label htmlFor={field.control.id}>{label}</label> : null}
      {children}
      {hint ? (
        <span id={field.hintID} className="astrid-field__hint">
          {hint}
        </span>
      ) : null}
      <FieldError id={field.errorID} message={error} />
    </div>
  );
}

export interface InputProps extends FieldProps, InputHTMLAttributes<HTMLInputElement> {
  /** Small leading glyph inside the field. */
  leadingIcon?: ReactNode;
  /** A small control inside the field's trailing edge. */
  trailingAction?: ReactNode;
}

/** A labelled text field, with its hint and error beneath it. */
export const Input = forwardRef<HTMLInputElement, InputProps>(function Input(props, ref) {
  const {
    label,
    invalid,
    hint,
    error,
    id,
    className,
    leadingIcon,
    trailingAction,
    "aria-describedby": describedBy,
    ...rest
  } = props;
  const field = useField({ id, hint, error, invalid, describedBy });
  const classes = ["astrid-input", leadingIcon ? "astrid-input--with-icon" : "", className]
    .filter(Boolean)
    .join(" ");
  return (
    <Field
      bare={!label && !hint && !("error" in props)}
      label={label}
      hint={hint}
      error={error}
      field={field}
    >
      <span className="astrid-input-wrap">
        {leadingIcon ? (
          <span className="astrid-input__icon" aria-hidden="true">
            {leadingIcon}
          </span>
        ) : null}
        <input ref={ref} className={classes} {...rest} {...field.control} />
        {trailingAction ? <span className="astrid-input__action">{trailingAction}</span> : null}
      </span>
    </Field>
  );
});

export interface TextAreaProps extends FieldProps, TextareaHTMLAttributes<HTMLTextAreaElement> {
  /** Rows the text area opens at; it grows with its content. */
  rows?: number;
}

/** A labelled multi-line field that grows with its content. */
export const TextArea = forwardRef<HTMLTextAreaElement, TextAreaProps>(
  function TextArea(props, ref) {
    const {
      label,
      invalid,
      hint,
      error,
      id,
      className,
      rows = 3,
      "aria-describedby": describedBy,
      ...rest
    } = props;
    const field = useField({ id, hint, error, invalid, describedBy });
    const classes = ["astrid-input", "astrid-input--multiline", className]
      .filter(Boolean)
      .join(" ");
    return (
      <Field
        bare={!label && !hint && !("error" in props)}
        label={label}
        hint={hint}
        error={error}
        field={field}
      >
        <textarea ref={ref} rows={rows} className={classes} {...rest} {...field.control} />
      </Field>
    );
  },
);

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
  const hintID = uid + "-hint";
  const description = useFieldDescription(rest["aria-describedby"], hint ? hintID : undefined);
  const list = useRef<HTMLDivElement>(null);
  const select = useRef<HTMLSelectElement>(null);
  useImperativeHandle(ref, () => select.current as HTMLSelectElement);
  const { isHeld, props: disabledProps } = useHeldDisabled(select, rest.disabled);
  // The options as the arrow keys move through them, for VoiceOver.
  const [spoken, setSpoken] = useState("");
  const [control, setControl] = useState<HTMLSelectElement | null>(null);
  const [active, setActive] = useState(-1);
  const open = Boolean(control && !rest.disabled);
  const options = control ? Array.from(control.options) : [];

  const show = (select: HTMLSelectElement) => {
    if (isHeld || select.disabled || !select.options.length) return;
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
        {...disabledProps}
        ref={select}
        id={controlID}
        aria-describedby={description}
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
          const move = (index: number) => {
            setActive(index);
            const option = options[index];
            if (option)
              setSpoken(
                t("{title}, {position} of {count}", {
                  title: option.getAttribute("aria-label") ?? option.text,
                  position: index + 1,
                  count: options.length,
                }),
              );
          };
          switch (key) {
            case "Escape":
              setControl(null);
              break;
            case "Enter":
            case " ":
              choose(active);
              break;
            case "Home":
              move(nextOption(options, -1, 1));
              break;
            case "End":
              move(nextOption(options, options.length, -1));
              break;
            case "ArrowDown":
              move(nextOption(options, active, 1));
              break;
            case "ArrowUp":
              move(nextOption(options, active, -1));
              break;
            default:
              if (key.length === 1) {
                const labels = options.map(({ text, disabled }) => ({ label: text, disabled }));
                const match = matchTyped(labels, active, key);
                if (match >= 0) move(match);
              }
          }
        }}
      >
        {children}
      </select>
      <span className="astrid-select__chevron" aria-hidden="true">
        <Icon name="chevronDown" size={14} />
      </span>
      <span className="astrid-visually-hidden" aria-live="assertive">
        {open ? spoken : ""}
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
      {hint ? (
        <span id={hintID} className="astrid-field__hint">
          {hint}
        </span>
      ) : null}
    </div>
  );
});
