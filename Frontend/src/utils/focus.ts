/** Whether an open dialog covers `element`. */
export function isBehindDialog(element: Element): boolean {
  return [...document.querySelectorAll('[aria-modal="true"]')].some(
    (dialog) => !dialog.contains(element) && !dialog.closest("[data-closing]"),
  );
}

/** Focuses `target` after an update the person did not cause directly. Leaves
 * focus alone when they are using something outside `scope`, or a dialog is
 * open on top. */
export function claimFocus(
  target: HTMLElement | null | undefined,
  scope?: Element | null,
): boolean {
  if (!target || isBehindDialog(target)) return false;
  const active = document.activeElement;
  if (active && active !== document.body && !scope?.contains(active)) return false;
  target.focus();
  return true;
}
