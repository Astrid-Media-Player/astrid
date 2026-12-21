import type { ReactNode } from "react";

export interface ToolbarProps {
  leading: ReactNode;
  search: ReactNode;
  /** Trailing content (activity, account). */
  trailing?: ReactNode;
}

export function Toolbar({ leading, search, trailing }: ToolbarProps) {
  return (
    <header className="astrid-toolbar">
      <div className="astrid-toolbar__leading">{leading}</div>
      {search}
      <div className="astrid-toolbar__trailing">{trailing}</div>
    </header>
  );
}
