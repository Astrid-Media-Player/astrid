import { useState, type ReactNode } from "react";
import { useBridge } from "../../app/BridgeContext";
import { isBridgeError } from "../../bridge/client";
import {
  Commands,
  type LiveTVChannel,
  type LiveTVFilter,
  type LiveTVItem,
  type LiveTVProgram,
} from "../../bridge/types";
import { t } from "../../i18n";
import type { LiveTVActions } from "./LiveTVCard";
import { ProgramDialog } from "./ProgramDialog";

/** By then the lists have read the change back from the server. */
const SETTLED_MS = 5_000;

export type LiveTVNotice = (message: string, tone: "success" | "error") => void;

/** What pressing a channel or a programme does, on every page that shows one. */
export function useChannelActions({
  nowMs,
  timeZone,
  openTitle,
  onNotice,
}: {
  nowMs: number;
  timeZone?: string;
  openTitle: (itemID: string) => void;
  onNotice?: LiveTVNotice;
}) {
  const bridge = useBridge();
  const [favorites, setFavorites] = useState<Record<string, boolean>>({});
  const [opened, setOpened] = useState<{
    channel: LiveTVChannel;
    program: LiveTVProgram;
    watch: (channelID: string) => void;
  }>();

  const forget = (channelID: string) =>
    setFavorites(({ [channelID]: _settled, ...others }) => others);
  // Said in the words a poster's heart uses.
  const toggleFavorite = ({ id: channelID, name: title }: LiveTVChannel, favorite: boolean) => {
    setFavorites((current) => ({ ...current, [channelID]: favorite }));
    bridge
      .send(Commands.liveTVSetFavorite, { channelID, favorite })
      .then(() => {
        window.setTimeout(() => forget(channelID), SETTLED_MS);
        onNotice?.(
          favorite
            ? t("Added “{title}” to favourites", { title })
            : t("Removed “{title}” from favourites", { title }),
          "success",
        );
      })
      .catch(() => {
        forget(channelID);
        onNotice?.(
          favorite
            ? t("Unable to add “{title}” to favourites", { title })
            : t("Unable to remove “{title}” from favourites", { title }),
          "error",
        );
      });
  };

  /** The actions for one list. Its filter is the lineup the player zaps through. */
  const actionsFor = (filter: LiveTVFilter): LiveTVActions => {
    const watch = (channelID: string) => {
      bridge
        .send(Commands.liveTVWatch, { ...filter, channelID })
        .catch((error: unknown) =>
          onNotice?.(
            isBridgeError(error) ? error.message : t("Couldn't open the channel."),
            "error",
          ),
        );
    };
    return {
      watch,
      toggleFavorite,
      openProgram: ({ channel, now }: LiveTVItem) => {
        if (now && !now.isUnlisted) setOpened({ channel, program: now, watch });
      },
    };
  };

  /** Shows a pressed heart at once, before the lists are read again. */
  const withFavorite = <Row extends { channel: LiveTVChannel }>(row: Row): Row => {
    const isFavorite = favorites[row.channel.id];
    return isFavorite === undefined || isFavorite === row.channel.isFavorite
      ? row
      : { ...row, channel: { ...row.channel, isFavorite } };
  };

  const dialog: ReactNode = opened ? (
    <ProgramDialog
      key={opened.program.id}
      channel={opened.channel}
      program={opened.program}
      nowMs={nowMs}
      timeZone={timeZone}
      onWatch={() => opened.watch(opened.channel.id)}
      onOpenTitle={openTitle}
      onClose={() => setOpened(undefined)}
    />
  ) : null;

  return { actionsFor, withFavorite, dialog };
}
