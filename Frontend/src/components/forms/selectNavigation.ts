export function nextOption(
  options: readonly { disabled?: boolean }[],
  index: number,
  step: 1 | -1,
) {
  for (let i = index + step; i >= 0 && i < options.length; i += step) {
    if (!options[i]?.disabled) return i;
  }
  return index;
}

export function menuBounds(
  rect: Pick<DOMRect, "top" | "bottom" | "left" | "width">,
  width: number,
  height: number,
) {
  const below = height - rect.bottom - 12;
  const above = rect.top - 12;
  const up = below < 260 && above > below;
  const maxWidth = Math.min(420, width - 16);
  return {
    ...(rect.left + maxWidth <= width - 8
      ? { left: Math.max(8, rect.left) }
      : { right: Math.max(8, Math.min(width - rect.left - rect.width, width - maxWidth - 8)) }),
    minWidth: Math.min(maxWidth, Math.max(180, rect.width)),
    maxWidth,
    maxHeight: Math.min(320, Math.max(0, up ? above : below)),
    ...(up ? { bottom: height - rect.top + 4 } : { top: rect.bottom + 4 }),
  };
}

/** Whether a keyboard event originated inside an open searchable select popup.
 * Dialogs use this to let Escape close the popup before the dialog itself. */
export function isSearchableSelectTarget(target: EventTarget | null): boolean {
  return target instanceof Element && target.closest(".astrid-searchable-select-menu") !== null;
}
