// The icon each collection kind uses, shared by the "New collection" dialog's
// kind picker and the collection page's kind badge so the two always match.
import type { IconName } from "../../components/common/Icon";

/** The kind bucket for a collection's `collection_type`. */
export type CollectionKind = "manual" | "smart" | "synced";

export function kindOf(collectionType: string | undefined): CollectionKind {
  if (collectionType === "manual") return "manual";
  if (collectionType === "smart") return "smart";
  return "synced";
}

export const KIND_ICONS: Record<CollectionKind, IconName> = {
  manual: "collection",
  smart: "sparkle",
  synced: "refresh",
};
