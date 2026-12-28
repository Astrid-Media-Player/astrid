import type { RefObject } from "react";
import { createPortal } from "react-dom";
import type { SidebarDragGhost } from "../../hooks/useSidebarReorder";
import { Icon } from "../common/Icon";

/** The lifted copy of a row that follows the pointer during a reorder. */
export function ReorderGhost({
  ghost,
  ghostRef,
}: {
  ghost: SidebarDragGhost | null;
  ghostRef: RefObject<HTMLDivElement>;
}) {
  if (!ghost) return null;
  return createPortal(
    <div
      ref={ghostRef}
      aria-hidden="true"
      className="astrid-sidebar-row astrid-sidebar-row--ghost"
      style={{ left: ghost.left, top: ghost.top, width: ghost.width, height: ghost.height }}
    >
      <Icon name="dragHandle" size={14} />
      <Icon name={ghost.icon} size={15} />
      <span className="astrid-sidebar-row__title">{ghost.title}</span>
    </div>,
    document.body,
  );
}
