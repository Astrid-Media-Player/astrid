import type { ReactNode } from "react";

/** One value in a set of filters, on or off. */
export function FilterChip({
  selected,
  onClick,
  children,
  count,
  size = "md",
}: {
  selected: boolean;
  onClick: () => void;
  children: ReactNode;
  /** How many results the value has. */
  count?: number;
  size?: "sm" | "md";
}) {
  return (
    <button
      type="button"
      className="astrid-chip"
      data-size={size}
      aria-pressed={selected}
      onClick={onClick}
    >
      {children}
      {count !== undefined ? <span className="astrid-chip__count">{count}</span> : null}
    </button>
  );
}
