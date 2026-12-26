import { Button } from "../common/Button";
import { Tooltip } from "../common/Tooltip";
import { useEffect, useId, useRef, useState } from "react";
import type { ReactNode } from "react";
import { Icon, type IconName } from "../common/Icon";

export interface MenuItem {
  id: string;
  label: string;
  icon?: IconName;
  /** Marks the selected entry (e.g. the active subtitle/quality rung). */
  selected?: boolean;
  disabled?: boolean;
  /** A secondary line, for menus that carry detail. */
  detail?: string;
}

export interface DropdownProps {
  /** The button label / trigger. */
  trigger: ReactNode;
  items: MenuItem[];
  onSelect: (id: string) => void;
  /** Accessible name for the menu button. */
  label: string;
}

/**
 * A popup menu of selectable entries, used for the quality/subtitle/audio menus
 * and the account menu. Selection is announced to the caller; the menu itself
 * owns only open/close and focus behaviour.
 */
export function Dropdown({ trigger, items, onSelect, label }: DropdownProps) {
  const [open, setOpen] = useState(false);
  const rootRef = useRef<HTMLDivElement>(null);
  const buttonId = useId();

  useEffect(() => {
    if (!open) {
      return;
    }
    const onPointerDown = (event: MouseEvent) => {
      if (rootRef.current && !rootRef.current.contains(event.target as Node)) {
        setOpen(false);
      }
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        setOpen(false);
      }
    };
    document.addEventListener("mousedown", onPointerDown);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onPointerDown);
      document.removeEventListener("keydown", onKey);
    };
  }, [open]);

  return (
    <div className="astrid-dropdown" ref={rootRef}>
      <Tooltip label={label}>
        <Button
          id={buttonId}
          aria-haspopup="menu"
          aria-expanded={open}
          aria-label={label}
          onClick={() => setOpen((value) => !value)}
        >
          {trigger}
        </Button>
      </Tooltip>
      {open ? (
        <div className="astrid-menu" role="menu" aria-labelledby={buttonId}>
          {items.map((item) => (
            <button
              key={item.id}
              className="astrid-menu-item"
              role="menuitemradio"
              aria-checked={item.selected}
              data-selected={item.selected || undefined}
              disabled={item.disabled}
              onClick={() => {
                setOpen(false);
                onSelect(item.id);
              }}
            >
              {item.icon ? <Icon name={item.icon} size={16} /> : null}
              <span style={{ flex: 1 }}>
                {item.label}
                {item.detail ? (
                  <span className="astrid-menu-item__detail">{item.detail}</span>
                ) : null}
              </span>
              {item.selected ? <Icon name="check" size={16} /> : null}
            </button>
          ))}
        </div>
      ) : null}
    </div>
  );
}
