import { SegmentIndicator } from "./SegmentedControl";
import type { KeyboardEvent, ReactNode } from "react";

export interface TabItem<ID extends string> {
  id: ID;
  label: ReactNode;
  /** The tab's own element id, and the id of the panel it shows. */
  tabID?: string;
  panelID?: string;
}

/** Arrow keys, Home and End move between the tabs of a `tablist`. */
export function moveTabFocus(event: KeyboardEvent<HTMLElement>): HTMLElement | undefined {
  const tabs = Array.from(
    event.currentTarget.querySelectorAll<HTMLElement>('[role="tab"]:not(:disabled)'),
  );
  const at = tabs.indexOf(event.target as HTMLElement);
  if (at < 0) return undefined;
  const last = tabs.length - 1;
  let next: HTMLElement | undefined;
  if (event.key === "ArrowRight" || event.key === "ArrowDown") next = tabs[at < last ? at + 1 : 0];
  else if (event.key === "ArrowLeft" || event.key === "ArrowUp") next = tabs[at ? at - 1 : last];
  else if (event.key === "Home") next = tabs[0];
  else if (event.key === "End") next = tabs[last];
  else return undefined;
  event.preventDefault();
  next?.focus();
  return next;
}

/** Peer views of one page or panel. It looks like `SegmentedControl`, which
 * sets a value; this one switches what is on screen. The strip is one tab stop:
 * arrows move along it, and Space or Return shows the focused view. */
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
  const stop = items.find((item) => item.id === value) ?? items[0];
  return (
    <div
      className="astrid-segmented"
      role="tablist"
      aria-label={ariaLabel}
      onKeyDown={moveTabFocus}
    >
      <SegmentIndicator />
      {items.map((item) => (
        <button
          key={item.id}
          type="button"
          role="tab"
          id={item.tabID}
          // Only the panel on screen exists.
          aria-controls={item.id === value ? item.panelID : undefined}
          aria-selected={item.id === value}
          tabIndex={item === stop ? 0 : -1}
          className="astrid-segmented__option"
          onClick={() => onChange(item.id)}
        >
          {item.label}
        </button>
      ))}
    </div>
  );
}

/** The selected view, keyed by the caller so its enter motion runs on selection. */
export function TabPanel({
  id,
  labelledBy,
  enter,
  className,
  children,
}: {
  id: string;
  labelledBy: string;
  enter?: boolean;
  className?: string;
  children: ReactNode;
}) {
  return (
    <div
      className={[className, enter && "astrid-page__transition"].filter(Boolean).join(" ")}
      role="tabpanel"
      id={id}
      aria-labelledby={labelledBy}
    >
      {children}
    </div>
  );
}
