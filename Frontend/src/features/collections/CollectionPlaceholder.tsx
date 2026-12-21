// The placeholder poster for a collection without artwork: a warm gradient
// tile with the collection's initial in a soft serif-like display treatment
// and a small collection glyph. The tint is picked from the name so two
// neighbouring collections never look identical, while staying inside the
// app's muted palette.
import { Icon } from "../../components/common/Icon";

/** The first meaningful character of a collection's name, uppercased. */
export function collectionInitial(name: string | undefined): string {
  const trimmed = (name ?? "").trim();
  if (!trimmed) return "?";
  const first = Array.from(trimmed)[0] ?? "?";
  return first.toLocaleUpperCase();
}

/** A stable tint index (0–3) from a collection's name. */
export function collectionTint(name: string | undefined): number {
  const text = (name ?? "").trim();
  let hash = 0;
  for (let index = 0; index < text.length; index += 1) {
    hash = (hash * 31 + text.charCodeAt(index)) | 0;
  }
  return Math.abs(hash) % 4;
}

export function CollectionPlaceholder({
  name,
  className,
  showGlyph = true,
}: {
  name: string;
  className?: string;
  /** A small collection glyph under the initial (hidden on tiny tiles). */
  showGlyph?: boolean;
}) {
  return (
    <span
      className={`astrid-collection-placeholder${className ? ` ${className}` : ""}`}
      data-tint={collectionTint(name)}
      aria-hidden="true"
    >
      <span className="astrid-collection-placeholder__initial">{collectionInitial(name)}</span>
      {showGlyph ? (
        <span className="astrid-collection-placeholder__glyph">
          <Icon name="collection" size={14} />
        </span>
      ) : null}
    </span>
  );
}
