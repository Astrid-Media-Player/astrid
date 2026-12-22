import { createContext, useContext, useLayoutEffect, useState } from "react";
import { Commands, Events } from "./bridge/types";
import { useCommandState } from "./hooks/useCommandState";
import { useBridgeEvent } from "./hooks/useBridgeEvent";

export interface BadgeConfig {
  preset?: string;
  order?: string[];
  items?: Record<string, { enabled: boolean; position: string; accentColor?: string }>;
  style?: {
    size?: number;
    shape?: string;
    background?: string;
    textColor?: string;
    uppercase?: boolean;
  };
}

export interface Appearance {
  "search.media_scope"?: "all" | "video";
  "ui.text_scale"?: string;
  "ui.text_weight"?: string;
  "ui.high_contrast"?: boolean;
  "ui.date_format"?: string;
  "ui.time_format"?: string;
  "ui.title_art"?: boolean;
  "ui.card_presentation"?: { poster_size?: string };
  "ui.card_unstarted_episode_counts"?: boolean;
  "ui.card_overlays"?: BadgeConfig;
  "ui.card_overlays_enabled"?: boolean;
  "ui.card_quick_actions"?: string;
  "ui.card_quick_actions_enabled"?: boolean;
  "catalog.show_advisory_age"?: boolean;
  "catalog.hide_unwatched_episode_images"?: boolean;
  "catalog.hide_unwatched_episode_overviews"?: boolean;
  defaults?: BadgeConfig;
  enabled?: boolean;
  quick_actions_default?: string;
  quick_actions_enabled?: boolean;
}

const empty: Appearance = {};
export const AppearanceContext = createContext<Appearance>(empty);
export const useAppearance = () => useContext(AppearanceContext);

export function useProfileAppearance(profileID?: string) {
  const request = useCommandState<Appearance>(Commands.appearance, {}, profileID);
  useBridgeEvent(Events.appearanceChanged, () => void request.refresh());
  const [active, setActive] = useState(empty);
  useLayoutEffect(() => {
    const settings = request.data ?? empty;
    const root = document.documentElement.dataset;
    root.textScale = settings["ui.text_scale"] ?? "default";
    root.textWeight = settings["ui.text_weight"] ?? "default";
    root.contrast = settings["ui.high_contrast"] === true ? "high" : "normal";
    root.posterSize = settings["ui.card_presentation"]?.poster_size ?? "standard";
    root.dateFormat = settings["ui.date_format"] ?? "auto";
    root.timeFormat = settings["ui.time_format"] ?? "auto";
    setActive(settings);
    return () => {
      for (const key of [
        "textScale",
        "textWeight",
        "contrast",
        "posterSize",
        "dateFormat",
        "timeFormat",
      ])
        delete root[key];
    };
  }, [request.data, profileID]);
  return active;
}
