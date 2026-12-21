import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import type { CSSProperties, ReactNode } from "react";
import { Icon, type IconName } from "../common/Icon";

export interface ContextMenuProps {
  /** The item the menu acts on. */
  children: ReactNode | ((expanded: boolean) => ReactNode);
  disabled?: boolean;
  items: {
    id: string;
    label: string;
    icon?: IconName;
    /** Fill the icon (for an "on" state like a filled heart). */
    iconFilled?: boolean;
    destructive?: boolean;
    /** Shown greyed out and inert: the action is not available here. */
    disabled?: boolean;
    /** Draws a hairline separator above this item (groups related actions). */
    separatorBefore?: boolean;
  }[];
  onSelect: (id: string) => void;
  /** The menu opens on this event; defaults to right-click. `"trigger"` opens
   * on a click of a descendant `[aria-haspopup]` element and anchors the menu
   * to that element's bottom-right corner. */
  trigger?: "contextmenu" | "click" | "trigger";
  /** Optional per-item detail text (a second, dimmer line). */
  itemDetail?: Record<string, string>;
  /**
   * When set, the menu only opens when the event target is inside an element
   * matching this selector; right-clicks on the wrapper's other children (for
   * example a card's subtitle or actions) do nothing.
   */
  openOnSelector?: string;
}

export interface ContextMenuAnchor {
  x: number;
  y: number;
}

/** Keeps the menu clear of the window edges: flips it back inside when the
 * pointer is near the right or bottom edge. */
function clampAnchor(anchor: ContextMenuAnchor, width: number, height: number): ContextMenuAnchor {
  const margin = 8;
  const maxX = Math.max(margin, window.innerWidth - width - margin);
  const maxY = Math.max(margin, window.innerHeight - height - margin);
  return {
    x: Math.min(Math.max(margin, anchor.x), maxX),
    y: Math.min(Math.max(margin, anchor.y), maxY),
  };
}

/**
 * A right-click (or click) context menu anchored at the pointer. Only the
 * wrapped element opens it: the menu is rendered in a portal so it is never
 * clipped by a scrolling row, and it closes on an outside press, a scroll, or
 * Escape. This is the app's custom replacement for the native context menu.
 */
export function ContextMenu({
  children,
  disabled,
  items,
  onSelect,
  trigger = "contextmenu",
  itemDetail,
  openOnSelector,
}: ContextMenuProps) {
  const [anchor, setAnchor] = useState<ContextMenuAnchor | null>(null);
  const [position, setPosition] = useState<ContextMenuAnchor | null>(null);
  const rootRef = useRef<HTMLDivElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);

  const triggerRef = useRef<HTMLElement | null>(null);

  useEffect(() => {
    if (disabled) setAnchor(null);
  }, [disabled]);

  useEffect(() => {
    if (!anchor) {
      setPosition(null);
      return;
    }
    const close = () => setAnchor(null);
    const onPointerDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (menuRef.current?.contains(target)) return;
      // A trigger-anchored menu toggles on a click of its trigger, so the
      // trigger's own press must not close it first.
      if (
        trigger === "trigger" &&
        rootRef.current?.querySelector("[aria-haspopup]")?.contains(target)
      )
        return;
      if (rootRef.current?.contains(target)) {
        // A left press on the wrapped content dismisses an open right-click
        // menu: only the menu itself keeps the press for selecting an item.
        if (event.button === 0) setAnchor(null);
        return;
      }
      setAnchor(null);
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        setAnchor(null);
        triggerRef.current?.focus();
      }
    };
    // A scrolling row moves away from the pointer: close rather than float.
    const onScroll = () => setAnchor(null);
    document.addEventListener("mousedown", onPointerDown, true);
    document.addEventListener("keydown", onKey);
    window.addEventListener("scroll", onScroll, true);
    window.addEventListener("resize", close);
    return () => {
      document.removeEventListener("mousedown", onPointerDown, true);
      document.removeEventListener("keydown", onKey);
      window.removeEventListener("scroll", onScroll, true);
      window.removeEventListener("resize", close);
    };
  }, [anchor, trigger]);

  // Trigger anchors store the right edge until the actual menu width is known.
  useLayoutEffect(() => {
    const menu = menuRef.current;
    if (!anchor || !menu) return;
    const { offsetWidth: width, offsetHeight: height } = menu;
    const origin = trigger === "trigger" ? { ...anchor, x: anchor.x - width } : anchor;
    setPosition(clampAnchor(origin, width, height));
    if (trigger === "trigger") {
      menu.querySelector<HTMLButtonElement>("button:enabled")?.focus({ preventScroll: true });
    }
  }, [anchor, trigger]);

  const openAt = (event: React.MouseEvent) => {
    if (disabled) return;
    if (openOnSelector) {
      const target = event.target as Element | null;
      if (!target?.closest(openOnSelector)) return;
    }
    if (trigger === "trigger") {
      const target = event.target as Element | null;
      const button = target?.closest<HTMLElement>("[aria-haspopup]");
      if (!button) return;
      // Right-align the menu just below the trigger button.
      const rect = button.getBoundingClientRect();
      triggerRef.current = button;
      event.preventDefault();
      event.stopPropagation();
      if (anchor) {
        setAnchor(null);
        return;
      }
      setAnchor({ x: rect.right, y: rect.bottom + 4 });
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    setAnchor({ x: event.clientX, y: event.clientY });
  };

  const style: CSSProperties = {
    position: "fixed",
    left: position?.x ?? -9999,
    top: position?.y ?? -9999,
    zIndex: 4000,
  };

  return (
    <div
      ref={rootRef}
      onContextMenu={trigger === "contextmenu" ? openAt : undefined}
      onClick={trigger === "click" || trigger === "trigger" ? openAt : undefined}
    >
      {typeof children === "function" ? children(Boolean(anchor && !disabled)) : children}
      {anchor && !disabled
        ? createPortal(
            <div
              ref={menuRef}
              className="astrid-menu astrid-context-menu"
              role="menu"
              style={style}
              aria-label={triggerRef.current?.getAttribute("aria-label") ?? undefined}
              onKeyDown={(event) => {
                if (trigger !== "trigger") return;
                if (event.key === "Tab") {
                  setAnchor(null);
                  triggerRef.current?.focus();
                  return;
                }
                if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
                event.preventDefault();
                const buttons = Array.from(
                  event.currentTarget.querySelectorAll<HTMLButtonElement>("button:enabled"),
                );
                const index = buttons.findIndex((button) => button === document.activeElement);
                const step = event.key === "ArrowDown" ? 1 : -1;
                buttons[(index + step + buttons.length) % buttons.length]?.focus();
              }}
              onContextMenu={(event) => event.preventDefault()}
            >
              {items.map((item, index) => (
                <div key={item.id} className="astrid-context-menu__entry">
                  {item.separatorBefore && index > 0 ? (
                    <div className="astrid-context-menu__separator" role="separator" />
                  ) : null}
                  <button
                    className="astrid-menu-item astrid-context-menu__item"
                    role="menuitem"
                    data-tone={item.destructive ? "destructive" : undefined}
                    data-disabled={item.disabled || undefined}
                    aria-disabled={item.disabled || undefined}
                    disabled={item.disabled}
                    onClick={() => {
                      if (item.disabled) return;
                      setAnchor(null);
                      triggerRef.current?.focus();
                      onSelect(item.id);
                    }}
                  >
                    {item.icon ? (
                      <span
                        className="astrid-context-menu__icon"
                        aria-hidden="true"
                        data-filled={item.iconFilled || undefined}
                      >
                        <Icon
                          name={item.icon}
                          size={14}
                          weight={item.iconFilled ? "fill" : "regular"}
                          className={item.icon === "spinner" ? "astrid-spin" : undefined}
                        />
                      </span>
                    ) : null}
                    <span className="astrid-context-menu__label">
                      {item.label}
                      {itemDetail?.[item.id] ? (
                        <span className="astrid-menu-item__detail">{itemDetail[item.id]}</span>
                      ) : null}
                    </span>
                  </button>
                </div>
              ))}
            </div>,
            document.body,
          )
        : null}
    </div>
  );
}
