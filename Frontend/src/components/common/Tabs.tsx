import type { ReactNode } from "react";

export interface TabItem<ID extends string> {
  id: ID;
  label: ReactNode;
  /** The tab's own element id, and the id of the panel it shows. */
  tabID?: string;
  panelID?: string;
}

/** Peer views of one page or panel. It looks like `SegmentedControl`, which
 * sets a value; this one switches what is on screen. */
export function Tabs<ID extends string>({
  items,
  value,
  onChange,
  ariaLabel,
}: {
  items: readonly TabItem<ID>[];
  value: ID | undefined;
  onChange: (next: ID) => void;
  ariaLabel: string;
}) {
  return (
    <div className="astrid-segmented" role="tablist" aria-label={ariaLabel}>
      {items.map((item) => (
        <button
          key={item.id}
          type="button"
          role="tab"
          id={item.tabID}
          aria-controls={item.panelID}
          aria-selected={item.id === value}
          className="astrid-segmented__option"
          onClick={() => onChange(item.id)}
        >
          {item.label}
        </button>
      ))}
    </div>
  );
}
