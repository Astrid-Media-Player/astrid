import type { CollectionItemPayload } from "../../bridge/types";

/** The name a collection's title leads with: the show for an episode, when it
 * is known, and the title itself for everything else. */
export function itemHeadline(item: CollectionItemPayload): string {
  return (item.kind === "episode" && item.seriesTitle) || item.title;
}
