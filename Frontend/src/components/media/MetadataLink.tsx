import type { ReactNode } from "react";

/** A metadata value, such as a genre or year, that opens the titles sharing
 * it. It keeps the type and spacing of the text around it. */
export function MetadataLink({
  label,
  onSelect,
  children,
}: {
  /** What activating it does, when the value alone does not say. */
  label?: string;
  onSelect: () => void;
  children: ReactNode;
}) {
  return (
    <button type="button" className="astrid-metadata-link" aria-label={label} onClick={onSelect}>
      {children}
    </button>
  );
}
