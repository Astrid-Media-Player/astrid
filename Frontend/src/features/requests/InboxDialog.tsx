// The notification inbox: new episodes of followed shows, and what became of
// requests.
import { useEffect } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { InboxPayload } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { DialogFrame } from "../../components/common/DialogFrame";
import { Notice } from "../../components/common/Notice";
import { SkeletonText } from "../../components/common/Skeleton";
import { useCommandState } from "../../hooks/useCommandState";
import { formatInstant, t } from "../../i18n";

/** Silo names each kind `area.event`. One this version does not know still
 * reads sensibly. */
export function inboxLabel(type: string): string {
  switch (type) {
    case "request.approved":
      return t("Your request was approved");
    case "request.declined":
      return t("Your request was declined");
    // Also sent to profiles that followed the title without requesting it.
    case "request.fulfilled":
      return t("A requested title is available");
    case "watchlist.available":
      return t("A title on your watchlist is available");
    case "issue.reply":
      return t("New reply to your issue report");
    case "issue.resolved":
      return t("Your issue report was resolved");
    case "issue.dismissed":
      return t("Your issue report was dismissed");
    default:
      return type.includes("episode") ? t("New episode") : t("Notification from your server");
  }
}

export function InboxDialog({
  onClose,
  openTitle,
}: {
  onClose: () => void;
  openTitle: (itemID: string) => void;
}) {
  const bridge = useBridge();
  const inbox = useCommandState<InboxPayload>(Commands.personalInbox, {});
  const cutoff = inbox.data?.cutoff;
  const hasUnread = inbox.data?.items.some((item) => !item.isRead) ?? false;
  // Opening the inbox is reading it. The cutoff leaves later arrivals unread.
  useEffect(() => {
    if (cutoff && hasUnread)
      void bridge.send(Commands.personalInboxRead, { cutoff }).catch(() => {});
  }, [bridge, cutoff, hasUnread]);

  return (
    <DialogFrame
      className="astrid-edit-profile astrid-requests"
      titleID="astrid-inbox-title"
      busy={false}
      onCancel={onClose}
    >
      <h2 id="astrid-inbox-title" className="astrid-confirm__title">
        {t("Notifications")}
      </h2>
      <ul className="astrid-requests__list" aria-label={t("Notifications")}>
        {!inbox.data && !inbox.error ? (
          <li role="status" aria-label={t("Loading…")}>
            <SkeletonText lines={3} />
          </li>
        ) : null}
        {inbox.error ? (
          <li>
            <Notice
              tone="error"
              action={
                <Button type="button" size="sm" onClick={() => void inbox.reload()}>
                  {t("Try again")}
                </Button>
              }
            >
              {inbox.error.message}
            </Notice>
          </li>
        ) : null}
        {inbox.data?.items.length === 0 ? <li>{t("You're all caught up.")}</li> : null}
        {inbox.data?.items.map((item) => (
          <li key={item.id} data-unread={!item.isRead || undefined}>
            <div>
              <strong>
                {item.isRead ? null : (
                  <span className="astrid-visually-hidden">{t("Unread")}: </span>
                )}
                {inboxLabel(item.type)}
              </strong>
              <p>{[item.subject, formatInstant(item.createdAt)].filter(Boolean).join(" · ")}</p>
            </div>
            {item.itemID ? (
              <Button
                type="button"
                size="sm"
                aria-label={item.subject ? t("Open {title}", { title: item.subject }) : undefined}
                onClick={() => {
                  onClose();
                  openTitle(item.itemID as string);
                }}
              >
                {t("Open")}
              </Button>
            ) : null}
          </li>
        ))}
      </ul>
      <Button type="button" onClick={onClose}>
        {t("Done")}
      </Button>
    </DialogFrame>
  );
}
