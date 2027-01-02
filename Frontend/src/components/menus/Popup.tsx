import {
  forwardRef,
  useImperativeHandle,
  useLayoutEffect,
  useRef,
  useState,
  type HTMLAttributes,
  type RefObject,
} from "react";
import { createPortal } from "react-dom";
import { prefersReducedMotion } from "../../utils/reducedMotion";
import { menuBounds } from "../forms/selectNavigation";

/** Shorter than the way in, so a choice never feels held up. */
const CLOSE_MS = 100;

/**
 * Fades a popup out after React has removed it. A lifeless copy plays the
 * animation, so the real popup is gone from the page as soon as it closes.
 */
export function useFadeOut(ref: RefObject<HTMLElement>, { shrinks = true } = {}) {
  useLayoutEffect(() => {
    const node = ref.current;
    const openedAt = performance.now();
    return () => {
      // Strict Mode mounts twice in development, which is not a close.
      if (!node || performance.now() - openedAt < 50) return;
      if (typeof node.animate !== "function") return;
      const ghost = node.cloneNode(true) as HTMLElement;
      for (const element of [ghost, ...ghost.querySelectorAll("[id], [role]")]) {
        element.removeAttribute("id");
        element.removeAttribute("role");
      }
      ghost.setAttribute("aria-hidden", "true");
      ghost.setAttribute("inert", "");
      ghost.style.pointerEvents = "none";
      ghost.style.animation = "none";
      document.body.append(ghost);
      // A copy starts scrolled to the top, so put each list back.
      const lists = ".astrid-searchable-select__options";
      ghost.scrollTop = node.scrollTop;
      const copies = ghost.querySelectorAll(lists);
      node.querySelectorAll(lists).forEach((list, index) => {
        copies[index]!.scrollTop = list.scrollTop;
      });
      const fade = ghost.animate(
        [
          { opacity: 1, transform: "none" },
          { opacity: 0, transform: shrinks && !prefersReducedMotion() ? "scale(0.98)" : "none" },
        ],
        { duration: CLOSE_MS, easing: "ease-in", fill: "forwards" },
      );
      fade.onfinish = fade.oncancel = () => ghost.remove();
    };
  }, [ref, shrinks]);
}

export interface PopupProps extends HTMLAttributes<HTMLDivElement> {
  /** The control the popup hangs from. */
  anchor: HTMLElement;
  onClose: () => void;
  /** Stay beside the anchor while the page scrolls or resizes, instead of
   * closing. For a popup that stays open while the page behind it changes. */
  follows?: boolean;
}

/**
 * A popup under (or above) a control: its position, layer, animation and the
 * presses and scrolls that dismiss it. What it holds owns the keyboard.
 */
export const Popup = forwardRef<HTMLDivElement, PopupProps>(function Popup(
  { anchor, onClose, follows = false, className, children, onClick, ...rest },
  ref,
) {
  const own = useRef<HTMLDivElement>(null);
  useImperativeHandle(ref, () => own.current!, []);
  const place = () =>
    menuBounds(anchor.getBoundingClientRect(), window.innerWidth, window.innerHeight);
  const [bounds, setBounds] = useState(place);
  const latest = useRef({ onClose, place });
  latest.current = { onClose, place };
  useFadeOut(own);

  useLayoutEffect(() => {
    const holds = (target: EventTarget | null) => {
      const popup = own.current;
      if (!(target instanceof Node) || !popup) return false;
      if (popup.contains(target) || anchor.contains(target)) return true;
      // A select inside this popup opens its own, later in the document.
      const other = target instanceof Element ? target.closest(".astrid-select-menu") : null;
      return Boolean(
        other && popup.compareDocumentPosition(other) & Node.DOCUMENT_POSITION_FOLLOWING,
      );
    };
    const onPointerDown = (event: Event) => {
      if (!holds(event.target)) latest.current.onClose();
    };
    const onMove = (event: Event) => {
      if (holds(event.target)) return;
      if (follows && anchor.isConnected) setBounds(latest.current.place());
      else latest.current.onClose();
    };
    document.addEventListener("pointerdown", onPointerDown, true);
    window.addEventListener("scroll", onMove, true);
    window.addEventListener("resize", onMove);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown, true);
      window.removeEventListener("scroll", onMove, true);
      window.removeEventListener("resize", onMove);
    };
  }, [anchor, follows]);

  return createPortal(
    <div
      {...rest}
      ref={own}
      className={["astrid-menu", "astrid-select-menu", className].filter(Boolean).join(" ")}
      data-dark-container={anchor.closest(".astrid-settings-overlay") ? true : undefined}
      style={bounds}
      onClick={(event) => {
        // Portal clicks bubble through React to whatever holds the control.
        event.stopPropagation();
        onClick?.(event);
      }}
    >
      {children}
    </div>,
    document.body,
  );
});
