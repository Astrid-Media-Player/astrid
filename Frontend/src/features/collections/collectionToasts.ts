import type { CollectionDetailState } from "../../bridge/types";
import { withReason } from "../../components/common/toastMessages";
import { showToast } from "../../components/common/toasts";
import { t } from "../../i18n";

/** Shows what native reported about a change to a collection. A refused change
 * answers with the reason alone, so `failure` says what was attempted. */
export function showCollectionOutcome(
  state: CollectionDetailState | undefined,
  failure: string,
): void {
  if (state?.errorMessage) {
    showToast({ message: withReason(failure, state.errorMessage), tone: "error" });
  } else if (state?.notice) {
    showToast({ message: state.notice, tone: state.noticeIsWarning ? "warning" : "success" });
  }
}

export function showSyncFailure(name: string, reason?: string): void {
  showToast({
    message: withReason(t("Could not sync “{name}”.", { name }), reason),
    tone: "error",
  });
}

export function showCollectionSync(name: string, state: CollectionDetailState): void {
  showCollectionOutcome(state, t("Could not sync “{name}”.", { name }));
}
