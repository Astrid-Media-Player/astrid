import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { useCommandState } from "../../hooks/useCommandState";
import { Commands } from "../../bridge/types";
import type { CollectionsState } from "../../bridge/types";

/**
 * The Collections page's state: `collections.list` with the same convenience
 * shape as the other `useCommandState`-backed screens. The hook returns the
 * state plus `replace` so a mutation's answer (delete, reorder, set shared)
 * can update the page without a second request.
 */
export function useCollections(key?: unknown) {
  const command = useCommandState<CollectionsState>(Commands.collectionsList, {}, key);
  useTitleChangeRefresh(() => command.refresh());
  usePlaybackChangeRefresh(() => command.refresh());
  return {
    state: command.data,
    error: command.error,
    loading: command.loading,
    reload: async () => {
      const next = await command.reload({ force: true });
      return next;
    },
    replace: command.replace,
  };
}
