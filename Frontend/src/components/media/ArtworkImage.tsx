import { useEffect, useRef, useState } from "react";
import { artworkSource } from "../../utils/artworkSource";
import { pulseWhileInView } from "../../utils/placeholderPulse";

/**
 * An `<img>` for artwork that can change in place (a poster replaced through
 * the metadata editor's Images tab).
 *
 * When `src` changes — including a re-issued URL whose path is byte-for-byte
 * the same but carries a new cache-busting revision token — the browser cannot
 * reuse the decoded image and may paint an empty frame while the new one
 * loads. This component keeps painting the previous image underneath (styled
 * to fill the same positioned box the caller's own `img` styles fill) until
 * the new one has finished loading, then drops the old layer. So the poster
 * never blinks, empties, or shows a broken-image glyph during the transition.
 *
 * `imageKey` (the item's artwork revision) forces a fresh load even when the
 * URL string did not change. `loading`, `draggable`, `width`, `height` and
 * `className` keep the caller's existing image-loading behaviour.
 */
export function ArtworkImage({
  src,
  imageKey,
  alt = "",
  loading,
  draggable,
  width,
  height,
  className,
  onLoad,
  onError,
  kind,
  mediaID,
}: {
  src: string | undefined;
  /** A stable token for the artwork revision: a change re-requests `src`. */
  imageKey?: number | string;
  alt?: string;
  loading?: "lazy" | "eager";
  draggable?: boolean;
  width?: number;
  height?: number;
  className?: string;
  /** Called once the image currently shown has loaded. */
  onLoad?: () => void;
  /** Called when loading the image fails. */
  onError?: () => void;
  /** Artwork type and media identifier, recorded in native diagnostics. */
  kind?: string;
  mediaID?: string;
}) {
  const [settled, setSettled] = useState<string>();
  const [shown, setShown] = useState(src);
  const [under, setUnder] = useState<string | undefined>(undefined);
  const keyRef = useRef(imageKey);
  const imageRef = useRef<HTMLImageElement>(null);
  const waiting = shown !== undefined && !under && settled !== shown;

  useEffect(() => {
    if (waiting && imageRef.current) return pulseWhileInView(imageRef.current);
  }, [waiting, imageKey]);

  useEffect(() => {
    if (src === undefined) {
      keyRef.current = imageKey;
      setSettled(undefined);
      setShown(undefined);
      setUnder(undefined);
      return;
    }
    if (src === shown && imageKey === keyRef.current) return;
    keyRef.current = imageKey;
    // Keep the old image painted underneath until the new one arrives. Only a
    // real URL change is worth keeping; a same-URL revision reload keeps the
    // old decoded frame on screen while the fresh bytes are fetched.
    if (src !== shown) setUnder(shown && shown !== src ? shown : undefined);
    setShown(src);
    // `shown` is deliberately excluded: the incoming artwork drives this.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [src, imageKey]);

  if (!shown) return null;
  return (
    <>
      {under ? (
        <img
          src={artworkSource(under, kind, mediaID)}
          alt=""
          aria-hidden="true"
          draggable={false}
          className={className}
          style={{
            position: "absolute",
            inset: 0,
            width: "100%",
            height: "100%",
            objectFit: "cover",
          }}
        />
      ) : null}
      <img
        key={`${imageKey ?? 0}`}
        ref={imageRef}
        src={artworkSource(shown, kind, mediaID)}
        alt={alt}
        loading={loading}
        draggable={draggable}
        width={width}
        height={height}
        className={className}
        data-artwork-loading={waiting || undefined}
        onLoad={() => {
          setSettled(shown);
          setUnder(undefined);
          onLoad?.();
        }}
        onError={() => {
          // Never replace a working poster with a broken-image glyph: if the
          // reloaded bytes fail, fall back to the previous frame while keeping
          // the URL cached; otherwise leave the browser's own error state.
          setSettled(under ?? shown);
          if (under) {
            setShown(under);
            setUnder(undefined);
          }
          onError?.();
        }}
      />
    </>
  );
}
