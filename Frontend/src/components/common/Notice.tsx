import type { ReactNode } from "react";
import { Icon, type IconName } from "./Icon";

const ICONS = { error: "warningCircle", warning: "warning", success: "checkCircle" } as const;

/** An inline problem or outcome inside a page, sheet or dialog. Errors and
 * warnings are announced at once unless `role` says otherwise. */
export function Notice({
  tone,
  children,
  icon = ICONS[tone],
  action,
  role = tone === "success" ? "status" : "alert",
}: {
  tone: keyof typeof ICONS;
  children: ReactNode;
  icon?: IconName;
  /** One button at the trailing edge. */
  action?: ReactNode;
  role?: "alert" | "status";
}) {
  return (
    <div className="astrid-notice" data-tone={tone} role={role}>
      <Icon name={icon} size={15} />
      <span className="astrid-notice__text">{children}</span>
      {action}
    </div>
  );
}
