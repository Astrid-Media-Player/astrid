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

// High contrast is on when either the profile or macOS Increase Contrast asks
// for it. The Mac's setting also covers the screens before a profile is chosen.
let profileContrast = false;
let systemContrast = false;

function applyContrast() {
  document.documentElement.dataset.contrast = profileContrast || systemContrast ? "high" : "normal";
}

export function setProfileContrast(high: boolean) {
  profileContrast = high;
  applyContrast();
}

export function followSystemContrast() {
  const query = window.matchMedia?.("(prefers-contrast: more)");
  if (!query) return () => {};
  const update = () => {
    systemContrast = query.matches;
    applyContrast();
  };
  update();
  query.addEventListener("change", update);
  return () => query.removeEventListener("change", update);
}

export function useProfileAppearance(profileID?: string) {
  const request = useCommandState<Appearance>(Commands.appearance, {}, profileID);
  useBridgeEvent(Events.appearanceChanged, () => void request.refresh());
  const [active, setActive] = useState(empty);
  useLayoutEffect(() => {
    const settings = request.data ?? empty;
    const root = document.documentElement.dataset;
    root.textScale = settings["ui.text_scale"] ?? "default";
    root.textWeight = settings["ui.text_weight"] ?? "default";
    setProfileContrast(settings["ui.high_contrast"] === true);
    root.posterSize = settings["ui.card_presentation"]?.poster_size ?? "standard";
    root.dateFormat = settings["ui.date_format"] ?? "auto";
    root.timeFormat = settings["ui.time_format"] ?? "auto";
    setActive(settings);
    return () => {
      setProfileContrast(false);
      for (const key of ["textScale", "textWeight", "posterSize", "dateFormat", "timeFormat"])
        delete root[key];
    };
  }, [request.data, profileID]);
  return active;
}
