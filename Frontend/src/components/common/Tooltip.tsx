// A portalled hover/focus tooltip for controls inside scrolling or
// overflow-clipped containers (sheets, lists): the shared CSS `.astrid-tooltip`
// pseudo-element is cut off by an ancestor's `overflow`, so this draws the
// same pill in a portal at the trigger's fixed viewport position.
import { cloneElement, useCallback, useEffect, useRef, useState } from "react";
import type { HTMLAttributes, ReactElement, ReactNode, RefObject } from "react";
import { createPortal } from "react-dom";
import { useFadeOut } from "../menus/Popup";

const GAP_PX = 6;
const MARGIN_PX = 8;
const SHOW_DELAY_MS = 350;
/** Time to cross the gap between the control and a pill worth reading. */
const LEAVE_DELAY_MS = 120;
/** After one label, the next control's appears without the wait. */
const WARM_MS = 300;
let warmUntil = 0;

/** Keys that move focus. After any other key, or a press, focus was sent to the
 * control by a click or by something that closed, and its label is not news. */
const FOCUS_KEYS = new Set([
  "Tab",
  "ArrowUp",
  "ArrowDown",
  "ArrowLeft",
  "ArrowRight",
  "Home",
  "End",
]);
let movesFocusByKeyboard = false;
if (typeof window !== "undefined") {
  window.addEventListener(
    "keydown",
    (event) => {
      movesFocusByKeyboard = FOCUS_KEYS.has(event.key);
    },
    true,
  );
  window.addEventListener(
    "mousedown",
    () => {
      movesFocusByKeyboard = false;
    },
    true,
  );
}

/** The Settings sheet is always dark whatever the system theme; a pill over
 * it takes that palette (the pill is portalled to the body, outside the
 * sheet's subtree, so it asks the trigger where it lives). */
function nearSettingsSheet(element: HTMLElement | null): boolean {
  return (
    element !== null &&
    (element.closest(".astrid-settings-overlay") !== null ||
      element.closest("[data-dark-container]") !== null)
  );
}

/** The toolbar and the dialogs it opens share the top bar's palette; a pill
 * over any of them takes that palette too. As above, the trigger is asked
 * because the pill lives in a body portal. */
function inToolbarSection(element: HTMLElement | null): boolean {
  return (
    element !== null &&
    element.closest(
      ".astrid-toolbar, .astrid-quick-search, .astrid-account-menu, .astrid-activity-popover",
    ) !== null
  );
}

/** A portalled tooltip must belong to the frontmost modal, if one is open. */
export function canShowTooltip(trigger: HTMLElement | null): boolean {
  if (!trigger || (trigger instanceof HTMLButtonElement && trigger.disabled)) return false;
  // The menu or popover it opened says more, and the pill would cover it.
  if (trigger.hasAttribute("aria-haspopup") && trigger.getAttribute("aria-expanded") === "true")
    return false;
  const modals = trigger.ownerDocument.querySelectorAll('[aria-modal="true"]');
  // Popups such as selects portalled to the body belong to the dialog that
  // opened them even though their DOM sits outside it.
  if (trigger.closest(".astrid-select-menu")) return true;
  return !modals.length || modals[modals.length - 1]!.contains(trigger);
}

export function isClipped(element: HTMLElement): boolean {
  return element.scrollWidth > element.clientWidth || element.scrollHeight > element.clientHeight;
}

export interface TooltipProps {
  /** Resolve the visible text only after hover/focus settles, never while rendering a grid. */
  clippedText?: (trigger: HTMLElement, target: Element) => HTMLElement | null;
  clippedLabel?: (element: HTMLElement, target: Element) => string | null;
  /** The tooltip label. Nothing is shown when empty. */
  label?: string;
  /** Rich tooltip content. Takes precedence over `label` when present. */
  content?: ReactNode;
  /** Which side the pill prefers; it flips when there is no room. */
  placement?: "top" | "bottom";
  /** Suppresses the pill while true (for example while a popover opened by
   * the trigger is showing) and cancels any pending show timer. */
  disabled?: boolean;
  /** The trigger. It keeps its own accessible name (`aria-label`). */
  children: ReactElement<Record<string, unknown>>;
}

interface TooltipPosition {
  left: number;
  top: number;
  arrowX: number;
  side: "top" | "bottom";
  maxHeight?: number;
}

function Pill({
  pillRef,
  ...rest
}: HTMLAttributes<HTMLDivElement> & {
  pillRef: RefObject<HTMLDivElement>;
  [data: `data-${string}`]: unknown;
}) {
  useFadeOut(pillRef, { shrinks: false });
  return <div ref={pillRef} {...rest} />;
}

/**
 * Wraps one control with a portalled tooltip. The pill sits above (or below)
 * the control, stays inside the window, and keeps its arrow over the control
 * even when the pill has to shift sideways at a window edge. It appears after
 * a short delay so sweeping across a row of icon buttons does not flash a
 * trail of pills, and hides on a press, pointer leave, blur, Escape or when the
 * control becomes disabled. Focus shows it only when the keyboard moved there.
 */
export function Tooltip({
  label,
  clippedText,
  clippedLabel,
  content,
  placement = "top",
  disabled = false,
  children,
}: TooltipProps) {
  const trigger = useRef<HTMLElement | null>(null);
  const pillRef = useRef<HTMLDivElement>(null);
  const showTimer = useRef<number | undefined>(undefined);
  const disabledRef = useRef(disabled);
  disabledRef.current = disabled;
  const [clipped, setClipped] = useState<{ text: HTMLElement; target: Element } | null>(null);
  const [visible, setVisible] = useState(false);
  const [position, setPosition] = useState<TooltipPosition | null>(null);
  const hasContent = content !== undefined && content !== null && content !== false;

  const clippedContent =
    clipped && (clippedLabel?.(clipped.text, clipped.target) ?? clipped.text.textContent);
  const interactive = hasContent || !!clippedText;
  const clearTimer = useCallback(() => {
    if (showTimer.current !== undefined) {
      window.clearTimeout(showTimer.current);
      showTimer.current = undefined;
    }
  }, []);

  const show = useCallback(
    (target: EventTarget) => {
      if (!label && !hasContent && !clippedText) return;
      clearTimer();
      const delay = !clippedText && performance.now() < warmUntil ? 0 : SHOW_DELAY_MS;
      showTimer.current = window.setTimeout(() => {
        // Focus can return to a menu trigger just before a dialog mounts.
        const element = trigger.current;
        if (!element || disabledRef.current || !canShowTooltip(element)) return;
        if (clippedText) {
          if (!(target instanceof Element) || !element.contains(target)) return;
          const text = clippedText(element, target);
          if (!text || !isClipped(text)) return;
          setClipped({ text, target });
        }
        setVisible(true);
      }, delay);
    },
    [clearTimer, hasContent, label, clippedText],
  );

  const hide = useCallback(() => {
    clearTimer();
    setVisible(false);
  }, [clearTimer]);

  useEffect(() => clearTimer, [clearTimer]);

  useEffect(() => {
    if (disabled) hide();
  }, [disabled, hide]);

  // Hide if the label goes away or the control becomes disabled while shown.
  useEffect(() => {
    if (visible && ((!label && !interactive) || !canShowTooltip(trigger.current)))
      setVisible(false);
  }, [visible, interactive, label]);

  const measure = useCallback(() => {
    const element = trigger.current;
    const pill = pillRef.current;
    if (!element || !pill) return;
    if (clipped && (!element.contains(clipped.text) || !isClipped(clipped.text))) {
      setVisible(false);
      return;
    }
    const rect = (clipped?.text ?? element).getBoundingClientRect();
    const pillWidth = pill.offsetWidth;
    const contentHeight = pill.scrollHeight;
    const centreX = rect.left + rect.width / 2;
    const left = Math.min(
      Math.max(MARGIN_PX, centreX - pillWidth / 2),
      Math.max(MARGIN_PX, window.innerWidth - pillWidth - MARGIN_PX),
    );
    const arrowX = Math.min(Math.max(12, centreX - left), Math.max(12, pillWidth - 12));
    const spaceAbove = Math.max(0, rect.top - GAP_PX - MARGIN_PX);
    const spaceBelow = Math.max(0, window.innerHeight - rect.bottom - GAP_PX - MARGIN_PX);
    const preferred: "top" | "bottom" = placement === "bottom" ? "bottom" : "top";
    const preferredSpace = preferred === "top" ? spaceAbove : spaceBelow;
    const other: "top" | "bottom" = preferred === "top" ? "bottom" : "top";
    const otherSpace = other === "top" ? spaceAbove : spaceBelow;
    const side =
      contentHeight <= preferredSpace || preferredSpace >= otherSpace ? preferred : other;
    const available = side === "top" ? spaceAbove : spaceBelow;
    const maxHeight = interactive ? available : undefined;
    const renderedHeight =
      maxHeight === undefined ? contentHeight : Math.min(contentHeight, maxHeight);
    const rawTop = side === "top" ? rect.top - GAP_PX - renderedHeight : rect.bottom + GAP_PX;
    const top = Math.min(
      Math.max(MARGIN_PX, rawTop),
      Math.max(MARGIN_PX, window.innerHeight - renderedHeight - MARGIN_PX),
    );
    setPosition({ left, top, arrowX, side, maxHeight });
  }, [interactive, placement, clipped]);

  useEffect(() => {
    if (!visible) {
      setPosition(null);
      setClipped(null);
      return;
    }
    // The pill is measured after it has mounted (its width is only known then),
    // so place it on the next frame, hidden off-screen until positioned.
    const frame = window.requestAnimationFrame(measure);
    return () => window.cancelAnimationFrame(frame);
  }, [visible, measure, label, content]);

  useEffect(() => {
    if (!visible) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (clippedText) {
        event.preventDefault();
        event.stopPropagation();
      }
      hide();
    };
    const onMove = () => measure();
    window.addEventListener("keydown", onKey, true);
    window.addEventListener("scroll", onMove, true);
    window.addEventListener("resize", onMove);
    return () => {
      window.removeEventListener("keydown", onKey, true);
      window.removeEventListener("scroll", onMove, true);
      window.removeEventListener("resize", onMove);
    };
  }, [visible, measure, clippedText, hide]);

  const child = children as ReactElement<{
    ref?: (element: HTMLElement | null) => void;
    onMouseOver?: (event: React.MouseEvent) => void;
    onMouseEnter?: (event: React.MouseEvent) => void;
    onMouseLeave?: (event: React.MouseEvent) => void;
    onMouseDown?: (event: React.MouseEvent) => void;
    onFocus?: (event: React.FocusEvent) => void;
    onBlur?: (event: React.FocusEvent) => void;
  }>;
  const originalRef = (child as unknown as { ref?: unknown }).ref;

  const triggerElement = cloneElement(child, {
    ref: (element: HTMLElement | null) => {
      trigger.current = element;
      if (typeof originalRef === "function")
        (originalRef as (value: HTMLElement | null) => void)(element);
      else if (originalRef && typeof originalRef === "object") {
        (originalRef as { current: HTMLElement | null }).current = element;
      }
    },
    onMouseEnter: (event: React.MouseEvent) => {
      child.props.onMouseEnter?.(event);
      if (!clippedText) show(event.target);
    },
    onMouseOver: (event: React.MouseEvent) => {
      child.props.onMouseOver?.(event);
      if (!clippedText || !(event.target instanceof Element)) return;
      // A card can have separate title and episode actions.
      if (clipped && clippedText(event.currentTarget as HTMLElement, event.target) !== clipped.text)
        hide();
      show(event.target);
    },
    onMouseLeave: (event: React.MouseEvent) => {
      child.props.onMouseLeave?.(event);
      if (visible) warmUntil = performance.now() + WARM_MS;
      if (clippedText && trigger.current?.matches(":focus-within")) return;
      if (interactive && visible) {
        clearTimer();
        showTimer.current = window.setTimeout(hide, LEAVE_DELAY_MS);
      } else hide();
    },
    onMouseDown: (event: React.MouseEvent) => {
      child.props.onMouseDown?.(event);
      hide();
    },
    onFocus: (event: React.FocusEvent) => {
      child.props.onFocus?.(event);
      if (movesFocusByKeyboard) show(event.target);
    },
    onBlur: (event: React.FocusEvent) => {
      child.props.onBlur?.(event);
      hide();
    },
  });

  return (
    <>
      {triggerElement}
      {visible &&
      (clippedContent ?? content ?? label) &&
      typeof document !== "undefined" &&
      document.body
        ? createPortal(
            <Pill
              pillRef={pillRef}
              className="astrid-tooltip-pill"
              data-placed={position ? true : undefined}
              data-rich={hasContent || undefined}
              data-clipped={clipped ? true : undefined}
              data-dark-container={nearSettingsSheet(trigger.current) || undefined}
              data-toolbar-section={inToolbarSection(trigger.current) || undefined}
              role="tooltip"
              data-side={position?.side ?? placement}
              onMouseEnter={clearTimer}
              onMouseLeave={() => {
                if (!clippedText || !trigger.current?.matches(":focus-within")) hide();
              }}
              style={
                position
                  ? {
                      left: position.left,
                      top: position.top,
                      maxHeight: position.maxHeight,
                      ["--tooltip-arrow-x" as string]: `${position.arrowX}px`,
                    }
                  : { left: -9999, top: -9999 }
              }
            >
              {clippedContent ?? content ?? label}
            </Pill>,
            document.body,
          )
        : null}
    </>
  );
}
