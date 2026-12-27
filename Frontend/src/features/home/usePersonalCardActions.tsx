import { useState } from "react";
import type { ReactNode } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { CatalogCardPayload, PersonalSupport } from "../../bridge/types";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Toast, ToastRegion } from "../../components/common/Toast";
import type { ContextMenuItem } from "../../components/menus/ContextMenu";
import { useCommandState } from "../../hooks/useCommandState";
import { t } from "../../i18n";
import type { BrowsePageKind } from "./BrowseScreen";

/** The menu actions only one of the profile's own pages offers: removing a
 * title from History, and Not Interested in For You. The native side announces
 * the change, which re-reads the page. */
export function usePersonalCardActions(kind: BrowsePageKind): {
  menuItems?: (card: CatalogCardPayload) => ContextMenuItem[];
  onMenuItem: (id: string, card: CatalogCardPayload) => void;
  dialogs: ReactNode;
} {
  const bridge = useBridge();
  const support = useCommandState<PersonalSupport>(Commands.personalSupport, {}).data;
  const [removing, setRemoving] = useState<{ card: CatalogCardPayload; wholeShow: boolean }>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();

  const fail = (reason: unknown) =>
    setError(
      reason && typeof reason === "object" && "message" in reason
        ? String((reason as { message: unknown }).message)
        : t("That didn't work. Try again."),
    );
  const remove = () => {
    if (!removing || busy) return;
    setBusy(true);
    bridge
      .send(Commands.personalRemoveHistory, {
        itemID: removing.card.id,
        wholeShow: removing.wholeShow,
      })
      .catch(fail)
      .finally(() => {
        setBusy(false);
        setRemoving(undefined);
      });
  };

  const menuItems =
    kind === "history"
      ? (card: CatalogCardPayload): ContextMenuItem[] => [
          {
            id: "removeHistory",
            label: t("Remove from History"),
            icon: "trash",
            destructive: true,
            separatorBefore: true,
          },
          ...(card.kind === "episode"
            ? [
                {
                  id: "removeShowHistory",
                  label: t("Remove Whole Show from History"),
                  icon: "trash" as const,
                  destructive: true,
                },
              ]
            : []),
        ]
      : kind === "forYou" && support?.notInterested
        ? (card: CatalogCardPayload): ContextMenuItem[] =>
            card.kind === "movie" || card.kind === "series"
              ? [
                  {
                    id: "notInterested",
                    label: t("Not Interested"),
                    icon: "eyeSlash",
                    separatorBefore: true,
                  },
                ]
              : []
        : undefined;

  return {
    menuItems,
    onMenuItem: (id, card) => {
      if (id === "removeHistory") setRemoving({ card, wholeShow: false });
      if (id === "removeShowHistory") setRemoving({ card, wholeShow: true });
      if (id === "notInterested")
        bridge.send(Commands.personalNotInterested, { itemID: card.id }).catch(fail);
    },
    dialogs: (
      <>
        {removing ? (
          <ConfirmDialog
            title={
              removing.wholeShow
                ? t("Remove the whole show from History?")
                : t("Remove “{title}” from History?", { title: removing.card.headline })
            }
            message={t("This can't be undone.")}
            icon="trash"
            destructive
            confirmLabel={t("Remove")}
            busy={busy}
            onCancel={() => setRemoving(undefined)}
            onConfirm={remove}
          />
        ) : null}
        {error ? (
          <ToastRegion>
            <Toast
              message={error}
              tone="error"
              icon="warningCircle"
              dismissAfter={6000}
              onDismiss={() => setError(undefined)}
            />
          </ToastRegion>
        ) : null}
      </>
    ),
  };
}
