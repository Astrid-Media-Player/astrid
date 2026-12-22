import { useEffect, useRef } from "react";
import { Events } from "../bridge/types";
import type { TitleChangedPayload } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";

/** Runs `refresh` whenever a title changes on the server through the bridge
 * (`catalog.titleChanged`), when the profile's metadata language changes
 * (`catalog.localizationChanged`), or when this window is told a title
 * changed by an in-app flow (`astrid:title-changed`, dispatched after a Match
 * or Edit Metadata save). Screens that show catalog cards or one title
 * subscribe so the facts they display follow the server without the viewer
 * reopening the page. */
export function useTitleChangeRefresh(refresh: () => unknown): void {
  const refreshRef = useRef(refresh);
  refreshRef.current = refresh;

  useBridgeEvent<TitleChangedPayload | undefined>(Events.titleChanged, () => {
    void refreshRef.current();
  });
  useBridgeEvent<unknown>(Events.localizationChanged, () => {
    void refreshRef.current();
  });

  useEffect(() => {
    const onLocal = () => {
      void refreshRef.current();
    };
    window.addEventListener("astrid:title-changed", onLocal);
    return () => window.removeEventListener("astrid:title-changed", onLocal);
  }, []);
}
