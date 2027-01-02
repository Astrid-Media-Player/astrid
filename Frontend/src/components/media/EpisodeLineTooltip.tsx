import type { ReactElement } from "react";
import { Tooltip } from "../common/Tooltip";

/** Wraps a card's short episode line ("S4 E2 · Title") so pointing at it or
 * focusing it gives the full wording. Nothing is added when they are the same. */
export function EpisodeLineTooltip({
  shown,
  full,
  children,
}: {
  shown?: string;
  full?: string;
  children: ReactElement<Record<string, unknown>>;
}) {
  if (!full || full === shown) return children;
  return <Tooltip content={full}>{children}</Tooltip>;
}
