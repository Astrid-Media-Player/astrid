import { useContext, useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import type { CSSProperties, HTMLAttributes, ReactNode, RefObject } from "react";
import { Icon, type IconName } from "../common/Icon";
import { useFadeOut } from "./Popup";
import { ServerActionsDisabled } from "../../hooks/useServerUnavailable";
import { focusFirstMenuItem, followMenuPointer, moveMenuFocus } from "../../utils/menuFocus";
import { t } from "../../i18n";

export interface ContextMenuItem {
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
  /** A nested dropdown opened from this item. */
  submenu?: {
    description?: string;
    items: ContextMenuItem[];
  };
}

export interface ContextMenuProps {
  /** The item the menu acts on. */
  children: ReactNode | ((expanded: boolean) => ReactNode);
  disabled?: boolean;
  items: ContextMenuItem[];
  onSelect: (id: string) => void;
  /** Runs when the menu opens. Its optional cleanup runs when the menu closes. */
  onOpen?: () => void | (() => void);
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
  /** `"chrome"` gives a menu opened from the sidebar the darker surface the
   * account menu and activity popovers use. */
  surface?: "chrome";
}

/** How long a submenu stays open while the pointer crosses other rows, so that
 * it can be reached in a straight line. */
const SUBMENU_LEAVE_MS = 180;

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

/** One level of the menu. */
function MenuSurface({
  surfaceRef,
  ...rest
}: HTMLAttributes<HTMLDivElement> & {
  surfaceRef: RefObject<HTMLDivElement>;
  "data-surface"?: string;
}) {
  useFadeOut(surfaceRef);
  return <div ref={surfaceRef} {...rest} />;
}

/** The keys that open a context menu: ⌃↩ on macOS, ⇧F10 and Menu elsewhere. */
function opensContextMenu(event: React.KeyboardEvent): boolean {
  return (
    event.key === "ContextMenu" ||
    (event.key === "F10" && event.shiftKey) ||
    (event.key === "Enter" && event.ctrlKey)
  );
}

/**
 * A right-click (or click) context menu anchored at the pointer. Only the
 * wrapped element opens it: the menu is rendered in a portal so it is never
 * clipped by a scrolling row, and it closes on an outside press, a scroll, or
 * Escape. Items may open a nested submenu for grouped choices like monitoring
 * modes. From the keyboard, ⌃↩ opens it under the focused control. This is the app's custom replacement for the native context menu.
 */
export function ContextMenu({
  children,
  disabled: disabledProp,
  items,
  onSelect,
  onOpen,
  trigger = "contextmenu",
  itemDetail,
  openOnSelector,
  surface,
}: ContextMenuProps) {
  const disabled = useContext(ServerActionsDisabled) || disabledProp;
  const [anchor, setAnchor] = useState<ContextMenuAnchor | null>(null);
  const [position, setPosition] = useState<ContextMenuAnchor | null>(null);
  const [submenu, setSubmenu] = useState<{
    item: ContextMenuItem;
    anchor: ContextMenuAnchor;
  } | null>(null);
  const [submenuPosition, setSubmenuPosition] = useState<ContextMenuAnchor | null>(null);
  const rootRef = useRef<HTMLDivElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  const submenuRef = useRef<HTMLDivElement>(null);
  const submenuTriggerRef = useRef<HTMLButtonElement | null>(null);
  const focusSubmenuRef = useRef(false);
  const submenuTimer = useRef<number | undefined>(undefined);
  const keepSubmenu = () => window.clearTimeout(submenuTimer.current);
  /** Runs `action` at once, or after a pause while a submenu is open. */
  const leaveSubmenu = (action: () => void) => {
    keepSubmenu();
    if (submenu) submenuTimer.current = window.setTimeout(action, SUBMENU_LEAVE_MS);
    else action();
  };

  /** The control the menu belongs to, which gets focus back when it closes. */
  const triggerRef = useRef<HTMLElement | null>(null);
  const openedByKeyboard = useRef(false);
  const onOpenRef = useRef(onOpen);
  onOpenRef.current = onOpen;
  const open = Boolean(anchor && !disabled);

  useEffect(() => {
    if (open) return onOpenRef.current?.();
  }, [open]);

  // A pause belongs to the submenu it was started for.
  useEffect(() => () => window.clearTimeout(submenuTimer.current), [submenu, open]);

  useEffect(() => {
    if (disabled) {
      setAnchor(null);
      setSubmenu(null);
    }
  }, [disabled]);

  useEffect(() => {
    if (!anchor) {
      setPosition(null);
      setSubmenu(null);
      setSubmenuPosition(null);
      return;
    }
    const close = () => {
      setAnchor(null);
      setSubmenu(null);
    };
    const onPointerDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (menuRef.current?.contains(target) || submenuRef.current?.contains(target)) return;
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
        if (event.button === 0) close();
        return;
      }
      close();
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (submenu) {
        event.preventDefault();
        setSubmenu(null);
        submenuTriggerRef.current?.focus();
      } else {
        setAnchor(null);
        triggerRef.current?.focus();
      }
    };
    // A scrolling row moves away from the pointer: close rather than float.
    const onScroll = close;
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
  }, [anchor, submenu, trigger]);

  // Trigger anchors store the right edge until the actual menu width is known.
  useLayoutEffect(() => {
    const menu = menuRef.current;
    if (!anchor || !menu) return;
    const { offsetWidth: width, offsetHeight: height } = menu;
    const origin = trigger === "trigger" ? { ...anchor, x: anchor.x - width } : anchor;
    setPosition(clampAnchor(origin, width, height));
    // Under the pointer nothing is chosen yet, but the menu takes the keyboard.
    if (trigger === "trigger" || openedByKeyboard.current) focusFirstMenuItem(menu);
    else menu.focus({ preventScroll: true });
  }, [anchor, trigger]);

  // Keep the nested submenu beside its parent item, flipping left at the edge.
  useLayoutEffect(() => {
    if (!submenu) {
      setSubmenuPosition(null);
      return;
    }
    const menu = submenuRef.current;
    if (!menu) return;
    const { offsetWidth: width, offsetHeight: height } = menu;
    const gap = 4;
    let x = submenu.anchor.x + gap;
    if (x + width > window.innerWidth - 8) {
      x = submenu.anchor.x - width - gap;
    }
    const y = Math.max(8, Math.min(submenu.anchor.y - 6, window.innerHeight - height - 8));
    setSubmenuPosition({ x: Math.max(8, x), y });
    if (focusSubmenuRef.current) {
      focusSubmenuRef.current = false;
      focusFirstMenuItem(menu);
    }
  }, [submenu]);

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
        setSubmenu(null);
        return;
      }
      setAnchor({ x: rect.right, y: rect.bottom + 4 });
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    openedByKeyboard.current = false;
    const reachable = 'button:not([tabindex="-1"]), a';
    triggerRef.current =
      (event.target as Element | null)?.closest<HTMLElement>(reachable) ??
      rootRef.current?.querySelector<HTMLElement>(reachable) ??
      null;
    setAnchor({ x: event.clientX, y: event.clientY });
    setSubmenu(null);
  };

  const openFromKeyboard = (event: React.KeyboardEvent) => {
    const target = event.target as HTMLElement;
    if (disabled || anchor || !opensContextMenu(event)) return;
    if (openOnSelector && !target.closest(openOnSelector)) return;
    event.preventDefault();
    event.stopPropagation();
    openedByKeyboard.current = true;
    triggerRef.current = target;
    const rect = target.getBoundingClientRect();
    setAnchor({ x: rect.left + 12, y: Math.min(rect.bottom, rect.top + 48) });
  };

  const openSubmenu = (item: ContextMenuItem, button: HTMLButtonElement, focusFirst: boolean) => {
    if (!item.submenu?.items.length) return;
    const rect = button.getBoundingClientRect();
    submenuTriggerRef.current = button;
    focusSubmenuRef.current = focusFirst;
    setSubmenu({ item, anchor: { x: rect.right, y: rect.top } });
  };

  const selectItem = (id: string) => {
    setAnchor(null);
    setSubmenu(null);
    triggerRef.current?.focus();
    onSelect(id);
  };

  const style: CSSProperties = {
    position: "fixed",
    left: position?.x ?? -9999,
    top: position?.y ?? -9999,
    // Grow from the pointer or the button, wherever the window let the menu go.
    transformOrigin:
      anchor && position ? `${anchor.x - position.x}px ${anchor.y - position.y}px` : undefined,
    zIndex: 4000,
  };
  const submenuStyle: CSSProperties = {
    position: "fixed",
    left: submenuPosition?.x ?? -9999,
    top: submenuPosition?.y ?? -9999,
    zIndex: 4001,
  };

  const renderItem = (item: ContextMenuItem, index: number, nested = false) => (
    <div key={item.id} className="astrid-context-menu__entry" role="none">
      {item.separatorBefore && index > 0 && !nested ? (
        <div className="astrid-context-menu__separator" role="separator" />
      ) : null}
      <button
        className="astrid-menu-item astrid-context-menu__item"
        role="menuitem"
        type="button"
        data-item-id={item.id}
        data-tone={item.destructive ? "destructive" : undefined}
        data-disabled={item.disabled || undefined}
        data-has-submenu={item.submenu ? true : undefined}
        data-submenu-open={submenu?.item.id === item.id || undefined}
        aria-disabled={item.disabled || undefined}
        aria-haspopup={item.submenu ? "menu" : undefined}
        aria-expanded={item.submenu ? submenu?.item.id === item.id : undefined}
        disabled={item.disabled}
        onMouseEnter={(event) => {
          if (nested) return;
          const row = event.currentTarget;
          if (submenu?.item.id === item.id) keepSubmenu();
          else if (item.submenu) leaveSubmenu(() => openSubmenu(item, row, false));
          else leaveSubmenu(() => setSubmenu(null));
        }}
        onClick={(event) => {
          // Portal clicks bubble through the React tree to the trigger wrapper;
          // stop them so opening a submenu never toggles the parent menu shut.
          event.stopPropagation();
          if (item.disabled) return;
          if (item.submenu) {
            if (submenu?.item.id === item.id) {
              setSubmenu(null);
            } else {
              openSubmenu(item, event.currentTarget, true);
            }
            return;
          }
          selectItem(item.id);
        }}
      >
        {item.icon ? (
          <span
            className="astrid-context-menu__icon"
            aria-hidden="true"
            data-filled={item.iconFilled || undefined}
          >
            <Icon name={item.icon} size={14} weight={item.iconFilled ? "fill" : "regular"} />
          </span>
        ) : null}
        <span className="astrid-context-menu__label">
          {item.label}
          {itemDetail?.[item.id] ? (
            <span className="astrid-menu-item__detail">{itemDetail[item.id]}</span>
          ) : null}
        </span>
        {item.submenu ? (
          <span className="astrid-context-menu__chevron" aria-hidden="true">
            <Icon name="chevronRight" size={13} />
          </span>
        ) : null}
      </button>
    </div>
  );

  return (
    <div
      ref={rootRef}
      onContextMenu={trigger === "contextmenu" ? openAt : undefined}
      onKeyDown={trigger === "contextmenu" ? openFromKeyboard : undefined}
      onClick={trigger === "click" || trigger === "trigger" ? openAt : undefined}
    >
      {typeof children === "function" ? children(open) : children}
      {open
        ? createPortal(
            <>
              <MenuSurface
                surfaceRef={menuRef}
                className="astrid-menu astrid-context-menu"
                data-surface={surface}
                role="menu"
                tabIndex={-1}
                style={style}
                aria-label={triggerRef.current?.getAttribute("aria-label") ?? t("Options")}
                onKeyDown={(event) => {
                  if (event.key === "Tab") {
                    event.preventDefault();
                    setAnchor(null);
                    setSubmenu(null);
                    triggerRef.current?.focus();
                    return;
                  }
                  if (event.key === "ArrowRight") {
                    const button = document.activeElement as HTMLButtonElement | null;
                    const id = button?.dataset.itemId;
                    const item = items.find((candidate) => candidate.id === id);
                    if (item?.submenu && button) {
                      event.preventDefault();
                      openSubmenu(item, button, true);
                    }
                    return;
                  }
                  moveMenuFocus(event);
                }}
                onPointerMove={followMenuPointer}
                onContextMenu={(event) => event.preventDefault()}
              >
                {items.map((item, index) => renderItem(item, index))}
              </MenuSurface>
              {submenu?.item.submenu ? (
                <MenuSurface
                  surfaceRef={submenuRef}
                  className="astrid-menu astrid-context-menu astrid-context-submenu"
                  data-surface={surface}
                  role="menu"
                  style={submenuStyle}
                  onMouseEnter={keepSubmenu}
                  aria-label={submenu.item.label}
                  onKeyDown={(event) => {
                    if (event.key === "Escape" || event.key === "ArrowLeft") {
                      event.preventDefault();
                      event.stopPropagation();
                      setSubmenu(null);
                      submenuTriggerRef.current?.focus();
                      return;
                    }
                    if (event.key === "Tab") {
                      event.preventDefault();
                      setAnchor(null);
                      setSubmenu(null);
                      triggerRef.current?.focus();
                      return;
                    }
                    moveMenuFocus(event);
                  }}
                  onPointerMove={followMenuPointer}
                  onContextMenu={(event) => event.preventDefault()}
                >
                  {submenu.item.submenu.description ? (
                    <p className="astrid-context-submenu__description">
                      {submenu.item.submenu.description}
                    </p>
                  ) : null}
                  {submenu.item.submenu.items.map((item, index) => renderItem(item, index, true))}
                </MenuSurface>
              ) : null}
            </>,
            document.body,
          )
        : null}
    </div>
  );
}
