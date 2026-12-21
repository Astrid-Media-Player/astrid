// The native right-click menu is disabled until the custom one lands. The
// document handler below suppresses it for DOM content; the capture listener
// in the Swift-injected shim cancels WebKit's default contextmenu action
// before this handler runs, so a custom menu can later call
// event.preventDefault() itself without a second handler undoing it.
export function blockNativeContextMenu(event: MouseEvent): void {
  event.preventDefault();
}

/** The right-button press that precedes a context menu: WebKit selects the
 * word under the pointer (and can extend a selection), leaving text
 * highlighted. Collapse any selection a right press makes; normal left-drag
 * selection is untouched and editable fields keep theirs. */
export function blockRightClickSelection(event: MouseEvent): void {
  if (event.button !== 2) return;
  const target = event.target as HTMLElement | null;
  if (target?.closest("input, textarea, [contenteditable='true']")) return;
  const selection = window.getSelection?.();
  if (selection && !selection.isCollapsed) {
    selection.removeAllRanges();
  }
}

/** Installs the two document listeners the entry point uses. */
export function installContextMenuHandling(doc: Document = document): void {
  doc.addEventListener("contextmenu", blockNativeContextMenu);
  doc.addEventListener("mousedown", blockRightClickSelection);
}
