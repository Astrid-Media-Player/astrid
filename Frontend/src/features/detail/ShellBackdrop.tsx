import { useEffect, useRef, useState } from "react";
import { artworkSource } from "../../utils/artworkSource";

const FADE_MS = 650;

export interface ShellBackdropSource {
  url: string;
  glow: boolean;
  headerHeight?: number;
  scrim?: number;
}

/**
 * The shell-level artwork wash behind a title page, or the poster glow that
 * fills the window in its place. A changed backdrop keeps
 * the previous image painted until the new one has decoded, then crossfades
 * between them; a title without artwork (or leaving a title) fades the wash
 * out rather than blanking it.
 */
export function ShellBackdrop({ source }: { source?: ShellBackdropSource }) {
  const sourceURL = source?.url;
  const [current, setCurrent] = useState<string | undefined>(sourceURL);
  const [previous, setPrevious] = useState<string | undefined>(undefined);
  const [loaded, setLoaded] = useState<Record<string, boolean>>({});
  const [leaving, setLeaving] = useState(false);
  const [meta, setMeta] = useState({
    glow: source?.glow ?? false,
    headerHeight: source?.headerHeight,
    scrim: source?.scrim,
  });
  const currentRef = useRef<string | undefined>(sourceURL);

  useEffect(() => {
    if (!source) return;
    setMeta((existing) =>
      existing.glow === source.glow &&
      existing.headerHeight === source.headerHeight &&
      existing.scrim === source.scrim
        ? existing
        : { glow: source.glow, headerHeight: source.headerHeight, scrim: source.scrim },
    );
  }, [source?.glow, source?.headerHeight, source?.scrim]);

  useEffect(() => {
    const next = sourceURL;
    const prior = currentRef.current;
    if (next === prior) {
      if (next !== undefined) setLeaving(false);
      return;
    }
    currentRef.current = next;
    if (next === undefined) {
      setLeaving(true);
      return;
    }
    setLeaving(false);
    if (prior && prior !== next) setPrevious(prior);
    setCurrent(next);
  }, [sourceURL]);

  useEffect(() => {
    if (!leaving) return;
    const timer = window.setTimeout(() => {
      setCurrent(undefined);
      setPrevious(undefined);
      setLoaded({});
      setLeaving(false);
      currentRef.current = undefined;
    }, FADE_MS);
    return () => window.clearTimeout(timer);
  }, [leaving]);

  if (!current) return null;
  const markLoaded = (url: string) =>
    setLoaded((existing) => (existing[url] ? existing : { ...existing, [url]: true }));
  const currentLoaded = Boolean(loaded[current]);
  const showPrevious = previous !== undefined && previous !== current;
  const glow = source?.glow ?? meta.glow;
  const headerHeight = source?.headerHeight ?? meta.headerHeight;
  const scrim = source?.scrim ?? meta.scrim;

  return (
    <div
      className="astrid-shell-backdrop"
      data-glow={glow || undefined}
      aria-hidden="true"
      style={headerHeight && !glow ? { height: headerHeight } : undefined}
    >
      {showPrevious ? (
        <img
          key={previous}
          src={artworkSource(previous, "backdrop")}
          alt=""
          data-loaded={loaded[previous] || undefined}
          data-leaving={currentLoaded || leaving ? true : undefined}
          decoding="async"
          onLoad={() => markLoaded(previous)}
        />
      ) : null}
      <img
        key={current}
        src={artworkSource(current, "backdrop")}
        alt=""
        data-loaded={currentLoaded || undefined}
        data-leaving={leaving || undefined}
        decoding="async"
        onLoad={() => markLoaded(current)}
      />
      {/* A constant wash of the page background under the text keeps muted
          copy legible over any artwork; the measured scrim adds more when the
          region behind the lettering is especially bright. It stays mounted so
          it fades with the artwork. */}
      {!glow ? <div className="astrid-shell-backdrop__wash" /> : null}
      <div
        className="astrid-shell-backdrop__scrim"
        style={{ opacity: leaving ? 0 : (scrim ?? 0) }}
      />
    </div>
  );
}
