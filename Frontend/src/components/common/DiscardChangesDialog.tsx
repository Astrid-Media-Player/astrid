import { t } from "../../i18n";
import { ConfirmDialog } from "./ConfirmDialog";

/** Asks before a form that has unsaved changes closes. */
export function DiscardChangesDialog({
  message = t("Your unsaved changes will be lost."),
  onKeep,
  onDiscard,
}: {
  message?: string;
  onKeep: () => void;
  onDiscard: () => void;
}) {
  return (
    <ConfirmDialog
      title={t("Discard changes?")}
      message={message}
      destructive
      cancelLabel={t("Keep editing")}
      confirmLabel={t("Discard")}
      onCancel={onKeep}
      onConfirm={onDiscard}
    />
  );
}
