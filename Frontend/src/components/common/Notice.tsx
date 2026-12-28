import { Spinner } from "./Spinner";
import type { ReactNode } from "react";
import { Icon, type IconName } from "./Icon";

export const noticeIcons = {
  neutral: "info",
  progress: undefined,
  error: "warningCircle",
  warning: "warning",
  success: "checkCircle",
} as const;

/** An inline problem or outcome inside a page, sheet or dialog. Errors and
 * warnings are announced at once unless `role` says otherwise. */
export function Notice({
  tone,
  children,
  icon = noticeIcons[tone],
  action,
  role = tone === "warning" || tone === "error" ? "alert" : "status",
}: {
  tone: keyof typeof noticeIcons;
  children: ReactNode;
  icon?: IconName;
  /** One button at the trailing edge. */
  action?: ReactNode;
  role?: "alert" | "status";
}) {
  return (
    <div className="astrid-notice" data-tone={tone} role={role}>
      {icon ? <Icon name={icon} size={15} /> : <Spinner />}
      <span className="astrid-notice__text">{children}</span>
      {action}
    </div>
  );
}
