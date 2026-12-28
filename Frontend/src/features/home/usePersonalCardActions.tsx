import { capitalizeTerm, useLibraryTerms } from "../../libraryTerms";
import { useState } from "react";
import type { ReactNode } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { CatalogCardPayload, PersonalSupport } from "../../bridge/types";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { cardActionName, reasonFrom, withReason } from "../../components/common/toastMessages";
import { showToast } from "../../components/common/toasts";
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
  const terms = useLibraryTerms();
  const support = useCommandState<PersonalSupport>(Commands.personalSupport, {}).data;
  const [removing, setRemoving] = useState<{ card: CatalogCardPayload; wholeShow: boolean }>();
  const [busy, setBusy] = useState(false);

  const fail = (summary: string) => (error: unknown) =>
    showToast({ message: withReason(summary, reasonFrom(error)), tone: "error" });
  const remove = () => {
    if (!removing || busy) return;
    setBusy(true);
    bridge
      .send(Commands.personalRemoveHistory, {
        itemID: removing.card.id,
        wholeShow: removing.wholeShow,
      })
      .catch(
        fail(
          removing.wholeShow
            ? t("Could not remove every episode of “{title}” from your history.", {
                title: removing.card.headline,
              })
            : t("Could not remove “{title}” from your history.", {
                title: cardActionName(removing.card),
              }),
        ),
      )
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
                  label: t("Remove Whole {library} from History", {
                    library: capitalizeTerm(terms.shows.singular),
                  }),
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
        bridge
          .send(Commands.personalNotInterested, { itemID: card.id })
          .catch(fail(t("Could not mark “{title}” as not interested.", { title: card.headline })));
    },
    dialogs: (
      <>
        {removing ? (
          <ConfirmDialog
            title={
              removing.wholeShow
                ? t("Remove the whole {library} from History?", { library: terms.shows.singular })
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
      </>
    ),
  };
}
