import { useId } from "react";
import { Button } from "../../components/common/Button";
import { DialogFrame } from "../../components/common/DialogFrame";
import { Notice } from "../../components/common/Notice";
import { Commands } from "../../bridge/types";
import type { CollectionPayload, CollectionsState } from "../../bridge/types";
import { useCommandState } from "../../hooks/useCommandState";
import { t } from "../../i18n";
import { countLabel } from "../collections/CollectionsScreen";

/** Picks one of the profile's own manual collections, the only kind Silo lets
 * a viewer add titles to. */
export function CollectionPickerDialog({
  onPick,
  onCancel,
}: {
  onPick: (collection: CollectionPayload) => void;
  onCancel: () => void;
}) {
  const titleID = useId();
  const collections = useCommandState<CollectionsState>(Commands.collectionsList, {});
  const failure = collections.error?.message ?? collections.data?.failure?.message;
  const choices = (collections.data?.own ?? []).filter(
    (collection) => collection.isOwned && collection.collectionType === "manual",
  );
  return (
    <DialogFrame
      className="astrid-collection-picker"
      titleID={titleID}
      busy={false}
      onCancel={onCancel}
    >
      <h2 id={titleID}>{t("Add to collection")}</h2>
      {failure ? (
        <Notice tone="error">{failure}</Notice>
      ) : !collections.data ? (
        <p role="status">{t("Loading collections…")}</p>
      ) : choices.length === 0 ? (
        <p>{t("You have no manual collections. Create one on the Collections page first.")}</p>
      ) : (
        <ul className="astrid-collection-picker__list">
          {choices.map((collection) => (
            <li key={collection.id}>
              <button type="button" className="astrid-menu-item" onClick={() => onPick(collection)}>
                <span>{collection.name}</span>
                <small>{countLabel(collection.itemCount)}</small>
              </button>
            </li>
          ))}
        </ul>
      )}
      <div className="astrid-dialog__actions">
        <Button type="button" onClick={onCancel}>
          {t("Cancel")}
        </Button>
      </div>
    </DialogFrame>
  );
}
