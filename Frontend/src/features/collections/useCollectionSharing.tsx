// Sharing a collection with the login's other profiles ("Show to other
// profiles" / "Stop sharing"): one flow shared by the Collections page's card
// menu and the collection page's ⋯ menu — a confirmation dialog, the guarded
// `collections.setShared` write, and the toast. The caller renders the
// returned `dialog` and calls `requestToggle` from its menu.
import { useCallback, useState } from "react";
import type { ReactNode } from "react";
import { Commands } from "../../bridge/types";
import type { CollectionsState } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { t } from "../../i18n";

/** The collection being shared or unshared. */
export interface ShareTarget {
  id: string;
  name: string;
  isShared: boolean;
}

export interface CollectionSharingOptions {
  /** Shows the confirmation or failure toast. */
  onNotice: (message: string, tone: "success" | "error") => void;
  /** The server answered with the refreshed Collections page. */
  onChanged?: (state: CollectionsState, target: ShareTarget, shared: boolean) => void;
}

interface PendingShare {
  target: ShareTarget;
  /** The sharing state the confirmation will apply. */
  shared: boolean;
}

export function useCollectionSharing({ onNotice, onChanged }: CollectionSharingOptions): {
  busy: boolean;
  /** Asks to toggle the collection's sharing: opens the confirmation dialog. */
  requestToggle: (target: ShareTarget) => void;
  /** The confirmation dialog (null when no change is pending). */
  dialog: ReactNode;
} {
  const bridge = useBridge();
  const [pending, setPending] = useState<PendingShare | null>(null);
  const [busy, setBusy] = useState(false);

  const requestToggle = useCallback((target: ShareTarget) => {
    setPending({ target, shared: !target.isShared });
  }, []);

  const close = () => setPending(null);

  const confirm = () => {
    if (!pending || busy) return;
    const { target, shared } = pending;
    setPending(null);
    setBusy(true);
    bridge
      .send<CollectionsState>(Commands.collectionsSetShared, { collectionID: target.id, shared })
      .then((next) => {
        onChanged?.(next, target, shared);
        onNotice(
          shared
            ? t("Shared “{name}” with other profiles", { name: target.name })
            : t("Stopped sharing “{name}”", { name: target.name }),
          "success",
        );
      })
      .catch((error: unknown) => {
        const message =
          error && typeof error === "object" && "message" in error
            ? String((error as { message: unknown }).message)
            : "";
        onNotice(
          message ||
            (shared
              ? t("Unable to share “{name}”", { name: target.name })
              : t("Unable to stop sharing “{name}”", { name: target.name })),
          "error",
        );
      })
      .finally(() => setBusy(false));
  };

  const dialog = pending ? (
    <ConfirmDialog
      title={
        pending.shared
          ? t("Show “{name}” to other profiles?", { name: pending.target.name })
          : t("Stop sharing “{name}”?", { name: pending.target.name })
      }
      message={
        pending.shared
          ? t("Other profiles on this account can see it, but only you can make changes.")
          : t("Other profiles on this account will no longer see “{name}”.", {
              name: pending.target.name,
            })
      }
      icon="share"
      confirmLabel={pending.shared ? t("Show to other profiles") : t("Stop sharing")}
      busy={busy}
      onCancel={close}
      onConfirm={confirm}
    />
  ) : null;

  return { busy, requestToggle, dialog };
}
