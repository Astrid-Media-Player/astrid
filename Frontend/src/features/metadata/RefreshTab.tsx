// The editor's Refresh tab: the three ways Silo can fetch a title's metadata
// again. Each runs as a job on the server; the shell starts and follows it, so
// it carries on, and reports its outcome, after the editor is closed.
import { type LibraryTerms, useLibraryTerms } from "../../libraryTerms";
import { useState } from "react";
import type { MetadataItemPayload } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { t } from "../../i18n";
import type { ItemRefreshMode } from "./useItemMetadataRefresh";

/** What a reset replaces. Silo keeps each season's and episode's locks apart
 * from the series'. */
function resetMessage(kind: string, terms: LibraryTerms): string {
  switch (kind) {
    case "series":
      return t(
        "This unlocks every field of the {library} and replaces your edits with the details from your providers. Seasons and episodes keep their own edits.",
        { library: terms.shows.singular },
      );
    case "season":
    case "episode":
      return t(
        "This unlocks its fields and replaces your edits with the details from your providers.",
      );
    default:
      return t(
        "This unlocks every field and replaces your edits with the details from your providers.",
      );
  }
}

export function RefreshTab({
  item,
  offersReset,
  running,
  disabled,
  onRefresh,
}: {
  item: MetadataItemPayload;
  offersReset: boolean;
  /** What is running on this title now, if anything. */
  running?: ItemRefreshMode;
  disabled: boolean;
  onRefresh: (mode: ItemRefreshMode) => void;
}) {
  const terms = useLibraryTerms();
  const [confirmingReset, setConfirmingReset] = useState(false);
  const actions: { mode: ItemRefreshMode; title: string; detail: string; busy: string }[] = [
    {
      mode: "quick",
      title: t("Refresh Metadata"),
      detail: t("Check the title's folder for changes and fetch its latest details."),
      busy: t("Refreshing…"),
    },
    {
      mode: "complete",
      title: t("Rebuild from Files"),
      detail: t("Match the title's files again from the start, then fetch its details."),
      busy: t("Rebuilding…"),
    },
  ];
  // Silo resets films and television only.
  if (offersReset && ["movie", "series", "season", "episode"].includes(item.kind)) {
    actions.push({
      mode: "reset",
      title: t("Reset to Provider"),
      detail: t("Undo every edit, unlock the fields and use your providers' details."),
      busy: t("Resetting…"),
    });
  }
  return (
    <div className="astrid-metadata-refresh">
      <p className="astrid-metadata-refresh__hint">
        {t("Locked fields keep their values when a title is refreshed or rebuilt.")}
      </p>
      {actions.map((action) => (
        <div key={action.mode} className="astrid-metadata-refresh__row">
          <div className="astrid-metadata-refresh__text">
            <h3>{action.title}</h3>
            <p>{action.detail}</p>
          </div>
          <Button
            variant={action.mode === "reset" ? "destructive" : undefined}
            disabled={disabled || running !== undefined}
            aria-label={running === action.mode ? undefined : action.title}
            onClick={() =>
              action.mode === "reset" ? setConfirmingReset(true) : onRefresh(action.mode)
            }
          >
            {running === action.mode
              ? action.busy
              : action.mode === "reset"
                ? t("Reset…")
                : action.mode === "complete"
                  ? t("Rebuild")
                  : t("Refresh")}
          </Button>
        </div>
      ))}
      {confirmingReset ? (
        <ConfirmDialog
          title={t("Reset “{title}” to its provider?", { title: item.title })}
          message={resetMessage(item.kind, terms)}
          destructive
          confirmLabel={t("Reset")}
          onCancel={() => setConfirmingReset(false)}
          onConfirm={() => {
            setConfirmingReset(false);
            onRefresh("reset");
          }}
        />
      ) : null}
    </div>
  );
}
