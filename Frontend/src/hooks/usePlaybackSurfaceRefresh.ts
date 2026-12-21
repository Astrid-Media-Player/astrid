import { useEffect, useRef } from "react";
import { Events } from "../bridge/types";
import type { PlaybackProgressChangedPayload, PlaybackStoppedPayload } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";

/**
 * The window event dispatched when a playback stop's watch-state writes have
 * landed on the server and the playback-derived surfaces (Continue Watching,
 * Next Up, browse listings' progress) should be re-read quietly.
 */
export const PLAYBACK_SURFACE_CHANGED_EVENT = "astrid:playback-surface-changed";

/**
 * Re-reads playback-derived data whenever playback stops, mirroring Silo
 * Web's playback-surface refresh:
 *
 *  - `playback.stopped` (native, this session): the stopped session's final
 *    progress sample was written to Silo by its `DELETE /playback/{session_id}`
 *    request — the page read its watch state before those writes landed, so
 *    it re-reads now.
 *  - `playback.progressChanged` (native, from Silo's realtime events socket):
 *    another client's playback stop wrote watch state on the server
 *    (`user_state.changed` with `playback_stopped`).
 *
 * The same signals run the `astrid:playback-surface-changed` window event so
 * screens that own their own command state (browse, section browser, library,
 * search, collections, title) can re-read along with Home.
 */
export function usePlaybackSurfaceRefresh(refresh: () => unknown): void {
  const refreshRef = useRef(refresh);
  refreshRef.current = refresh;

  const run = () => {
    void refreshRef.current();
    window.dispatchEvent(new CustomEvent(PLAYBACK_SURFACE_CHANGED_EVENT));
  };

  useBridgeEvent<PlaybackStoppedPayload | undefined>(Events.playbackStopped, run);
  useBridgeEvent<PlaybackProgressChangedPayload | undefined>(Events.playbackProgressChanged, run);
}

/**
 * Re-reads a screen's own command state quietly whenever the shell's
 * playback-surface refresh runs (a local playback stop settled, or another
 * client's stop landed). `refresh` must be the command state's quiet re-read
 * so the screen keeps its current content and scroll position until the
 * fresh answer arrives.
 */
export function usePlaybackChangeRefresh(refresh: () => unknown): void {
  const refreshRef = useRef(refresh);
  refreshRef.current = refresh;
  useEffect(() => {
    const listener = () => {
      void refreshRef.current();
    };
    window.addEventListener(PLAYBACK_SURFACE_CHANGED_EVENT, listener);
    return () => window.removeEventListener(PLAYBACK_SURFACE_CHANGED_EVENT, listener);
  }, []);
}
