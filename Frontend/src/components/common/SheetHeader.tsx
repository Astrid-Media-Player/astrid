import type { ReactNode } from "react";

export function SheetHeader({
  title,
  description,
  actions,
  heading: Heading = "h3",
}: {
  title: string;
  description?: string;
  actions?: ReactNode;
  heading?: "h2" | "h3";
}) {
  return (
    <header className="astrid-settings__header">
      <div className="astrid-settings__heading">
        <Heading className="astrid-settings__section-title">{title}</Heading>
        {description && <p className="astrid-settings__section-desc">{description}</p>}
      </div>
      {actions && <div className="astrid-settings__header-actions">{actions}</div>}
    </header>
  );
}
