import type { BridgeClient } from "../../bridge/client";
import { Commands } from "../../bridge/types";
import type { DownloadPlaybackSource, DownloadPlayRequest } from "../../bridge/types";
import type { ContextMenuItem } from "../../components/menus/ContextMenu";
import { t } from "../../i18n";

/** The shared contextual action used wherever a downloaded title can be
 * played explicitly from Silo instead of the local copy. */
export const PLAY_FROM_SERVER_MENU_ID = "online";

export function playFromServerMenuItem(
  options: { disabled?: boolean; separatorBefore?: boolean } = {},
): ContextMenuItem {
  return {
    id: PLAY_FROM_SERVER_MENU_ID,
    label: t("Play from server"),
    icon: "play",
    ...(options.disabled ? { disabled: true } : {}),
    ...(options.separatorBefore ? { separatorBefore: true } : {}),
  };
}

/** The typed bridge payload for a downloaded playback request. The local
 * source omits the field so existing local-first traffic stays unchanged; an
 * explicit server choice is resolved natively. */
export function downloadPlayRequest(
  downloadID: string,
  source: DownloadPlaybackSource = "local",
): DownloadPlayRequest {
  return source === "local" ? { downloadID } : { downloadID, source };
}

export async function playDownload(
  bridge: BridgeClient,
  downloadID: string,
  source: DownloadPlaybackSource = "local",
): Promise<void> {
  await bridge.send(Commands.downloadsPlay, downloadPlayRequest(downloadID, source));
}
