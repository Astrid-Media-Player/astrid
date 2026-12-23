import { useEffect, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { DownloadArtworkPayload } from "../../bridge/types";

const artworkCache = new Map<string, string>();

/** Clears cached artwork (tests). */
export function clearDownloadArtworkCache() {
  artworkCache.clear();
}

/**
 * Reads cached local artwork for one download through the typed bridge. A
 * missing artwork kind resolves to undefined so the card can draw its own
 * placeholder; a second kind can be supplied as a fallback.
 */
export function useDownloadArtwork(
  downloadID: string | undefined,
  kind: string,
  fallbackKind?: string,
): string | undefined {
  const bridge = useBridge();
  const key = downloadID ? `${downloadID}:${kind}` : "";
  const [source, setSource] = useState<string | undefined>(() =>
    key ? artworkCache.get(key) : undefined,
  );

  useEffect(() => {
    if (!downloadID) {
      setSource(undefined);
      return;
    }
    if (artworkCache.has(key)) {
      setSource(artworkCache.get(key));
      return;
    }
    let cancelled = false;
    setSource(undefined);
    const load = async (targetKind: string): Promise<string | undefined> => {
      const cacheKey = `${downloadID}:${targetKind}`;
      const cached = artworkCache.get(cacheKey);
      if (cached) return cached;
      try {
        const payload = await bridge.send<DownloadArtworkPayload>(Commands.downloadsArtwork, {
          downloadID,
          kind: targetKind,
        });
        if (payload?.dataURL) {
          artworkCache.set(cacheKey, payload.dataURL);
          return payload.dataURL;
        }
      } catch {
        // Artwork is optional: the card falls back to its placeholder.
      }
      return undefined;
    };
    void (async () => {
      let value = await load(kind);
      if (!value && fallbackKind) value = await load(fallbackKind);
      if (!cancelled) setSource(value);
    })();
    return () => {
      cancelled = true;
    };
  }, [bridge, downloadID, fallbackKind, key, kind]);

  return source;
}
