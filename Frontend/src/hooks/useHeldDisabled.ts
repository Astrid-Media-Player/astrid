import { useLayoutEffect, useState, type RefObject } from "react";

/**
 * Turns a control off without dropping keyboard focus.
 *
 * WebKit blurs a focused control as soon as it is disabled, so saving a setting
 * with the keyboard would send the viewer back to the top of the page. While
 * the control has focus it is only marked as disabled. Callers ignore input
 * while `isHeld`, and style `[data-held]` like `:disabled`.
 */
export function useHeldDisabled(ref: RefObject<HTMLElement>, disabled = false) {
  const [hasFocus, setHasFocus] = useState(false);
  const isHeld = disabled && (hasFocus || ref.current === document.activeElement);

  // Once focus moves on, the control can be disabled like any other.
  useLayoutEffect(() => {
    const element = ref.current;
    if (!isHeld || !element) return;
    setHasFocus(true);
    const release = () => setHasFocus(false);
    element.addEventListener("blur", release);
    return () => element.removeEventListener("blur", release);
  }, [isHeld, ref]);

  return {
    isHeld,
    props: {
      disabled: disabled && !isHeld,
      ...(isHeld ? { "aria-disabled": true, "data-held": true } : {}),
    },
  };
}
