import { type RefObject, useEffect, useRef, useState } from "react";
import { artworkSource } from "../../utils/artworkSource";
import { prefersReducedMotion } from "../../utils/reducedMotion";

/** Slow and even, since nobody asked for the change. Matched in `.astrid-crossfade`. */
const CROSSFADE_MS = 600;

interface Layer {
  /** The picture, whatever its signature: a renewed address is the same one. */
  id: string;
  src: string;
  isShown: boolean;
}

const layer = (src: string, isShown: boolean): Layer => ({
  id: src.split("?")[0] ?? src,
  src,
  isShown,
});

/**
 * Artwork that gives way to the next gradually: the old picture stays until the
 * new one has loaded, which then fades in over it. Without a next one it fades
 * out to what is underneath. The first picture is simply there.
 */
export function CrossfadeArtwork({
  src,
  kind,
  mediaID,
  onError,
}: {
  src: string | undefined;
  kind?: string;
  mediaID?: string;
  onError?: () => void;
}) {
  const [layers, setLayers] = useState<Layer[]>(() => (src ? [layer(src, true)] : []));
  const isLeaving = src === undefined;
  const top = layers[layers.length - 1];

  useEffect(() => {
    if (src === undefined) return;
    setLayers((current) => {
      const next = layer(src, false);
      const last = current[current.length - 1];
      if (last?.id === next.id) {
        return last.src === src ? current : [...current.slice(0, -1), { ...last, src }];
      }
      // One that never got to be seen makes way at once.
      return [...current.filter((each) => each.isShown), next];
    });
  }, [src]);

  // What was faded over, or away, goes once that is done.
  const isSettled = isLeaving ? layers.length === 0 : layers.length < 2 || !top?.isShown;
  useEffect(() => {
    if (isSettled) return;
    const timer = window.setTimeout(
      () => setLayers((current) => (isLeaving ? [] : current.slice(-1))),
      prefersReducedMotion() ? 0 : CROSSFADE_MS,
    );
    return () => window.clearTimeout(timer);
  }, [isSettled, isLeaving, top?.id]);

  return (
    <>
      {layers.map(({ id, src: address, isShown }) => (
        <img
          key={id}
          className="astrid-crossfade"
          src={artworkSource(address, kind, mediaID)}
          alt=""
          loading="lazy"
          draggable={false}
          data-shown={(isShown && !isLeaving) || undefined}
          onLoad={() =>
            setLayers((current) =>
              current.map((each) => (each.id === id ? { ...each, isShown: true } : each)),
            )
          }
          onError={() => {
            // Gone at once: a broken picture is nothing to fade.
            setLayers((current) => current.filter((each) => each.id !== id));
            if (id === top?.id) onError?.();
          }}
        />
      ))}
    </>
  );
}

/** Fades an element in when what it says changes, without replacing it. */
export function useFadeOnChange(element: RefObject<HTMLElement | null>, id: string | undefined) {
  const shown = useRef(id);
  useEffect(() => {
    if (shown.current === id) return;
    shown.current = id;
    if (prefersReducedMotion()) return;
    element.current?.animate?.([{ opacity: 0 }, { opacity: 1 }], {
      duration: CROSSFADE_MS,
      easing: "ease-in-out",
    });
  }, [element, id]);
}
