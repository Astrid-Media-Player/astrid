import { capitalizeTerm, useLibraryTerms } from "../../libraryTerms";
import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type ReactNode,
} from "react";
import { createPortal } from "react-dom";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { WrappedReport, WrappedReportState, WrappedTitle } from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { useCommandState } from "../../hooks/useCommandState";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { formatCount, t } from "../../i18n";
import { artworkSource } from "../../utils/artworkSource";
import { Gift } from "./Gift";
import { buildScenes, castOf, Confetti, fill, Poster, type Tone } from "./scenes";
import { duration, prefersReducedMotion } from "./wrappedText";

/** The point the takeover bursts out of: the present that was clicked. */
export interface TakeoverOrigin {
  x: number;
  y: number;
}

/** Long enough for the present to rattle when the report is instant. */
const RATTLE_MS = 1300;
const CLOSE_MS = 260;
const OPENING_SECONDS = 6;

const vars = (values: Record<`--${string}`, string | number>) => values as CSSProperties;

/** Silo Wrapped as a full-window story: a present, a run of scenes, a finale. */
export function WrappedTakeover({
  year: openedYear,
  origin,
  onClose,
}: {
  year: number;
  origin: TakeoverOrigin;
  onClose: () => void;
}) {
  const bridge = useBridge();
  const root = useRef<HTMLDivElement>(null);
  useFocusTrap(root);
  const [year, setYear] = useState(openedYear);
  const result = useCommandState<WrappedReportState>(Commands.wrappedReport, { year }, year);
  const state = result.data;
  const [rattled, setRattled] = useState(prefersReducedMotion);
  const [index, setIndex] = useState(0);
  const [paused, setPaused] = useState(false);
  const [closing, setClosing] = useState(false);
  const [autoplay] = useState(() => !prefersReducedMotion());

  const cast = useMemo(() => (state ? castOf(state.report) : []), [state]);
  const terms = useLibraryTerms();
  const { movies, shows } = terms;
  const scenes = useMemo(
    () => (state ? buildScenes(state.report, cast, { movies, shows }) : []),
    [state, cast, movies, shows],
  );
  const unwrapped = rattled && state !== undefined;
  const empty = unwrapped && state.report.watchSeconds <= 0;
  const last = scenes.length + 1;
  const playable = unwrapped && !empty;

  // Opening the recap answers the season's invitation, if there is one.
  useEffect(() => {
    void bridge.send(Commands.wrappedDismissInvitation, {}).catch(() => {});
  }, [bridge]);

  useEffect(() => {
    if (rattled) return;
    const timer = window.setTimeout(() => setRattled(true), RATTLE_MS);
    return () => window.clearTimeout(timer);
  }, [rattled]);

  // Later scenes should never pop their posters in late.
  useEffect(() => {
    for (const title of cast) {
      const source = artworkSource(title.posterUrl, "poster");
      if (source) new Image().src = source;
    }
  }, [cast]);

  useEffect(() => {
    const previous = document.activeElement;
    root.current?.focus({ preventScroll: true });
    return () => {
      if (previous instanceof HTMLElement) previous.focus({ preventScroll: true });
    };
  }, []);

  const close = useCallback(() => setClosing(true), []);
  useEffect(() => {
    if (!closing) return;
    const timer = window.setTimeout(onClose, prefersReducedMotion() ? 0 : CLOSE_MS);
    return () => window.clearTimeout(timer);
  }, [closing, onClose]);

  const move = useCallback(
    (step: number) => {
      if (playable) setIndex((now) => Math.max(0, Math.min(last, now + step)));
    },
    [playable, last],
  );

  const unwrap = (next: number) => {
    setRattled(prefersReducedMotion());
    setIndex(0);
    setPaused(false);
    setYear(next);
    root.current?.focus({ preventScroll: true });
  };

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.metaKey || event.ctrlKey || event.altKey) return;
      if (event.key === "Escape") close();
      else if (event.key === "ArrowRight") move(1);
      else if (event.key === "ArrowLeft") move(-1);
      else if (event.key === " " && !(event.target instanceof HTMLButtonElement))
        setPaused((now) => !now);
      else return;
      event.preventDefault();
      event.stopPropagation();
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [close, move]);

  const scene = index > 0 ? scenes[index - 1] : undefined;
  const finale = playable && index === last;
  const tone: Tone = scene?.tone ?? "pink";
  const previousTone = useRef<Tone>(tone);
  const [under, setUnder] = useState<Tone>(tone);
  // The scene before stays as the colour underneath while the next wipes in.
  useLayoutEffect(() => {
    setUnder(previousTone.current);
    previousTone.current = tone;
  }, [index, tone]);

  let content: ReactNode;
  if (scene) content = scene.content;
  else if (finale) {
    content = (
      <Finale
        state={state}
        cast={cast}
        onAgain={() => unwrap(year)}
        onYear={unwrap}
        onClose={close}
      />
    );
  } else {
    content = (
      <Opening
        year={year}
        cast={empty ? [] : cast}
        unwrapped={unwrapped}
        empty={empty}
        error={result.error?.message}
        onRetry={() => void result.reload()}
        onEarlier={state?.hasEarlierYear ? () => unwrap(year - 1) : undefined}
      />
    );
  }

  return createPortal(
    <div
      ref={root}
      className="wrapped"
      role="dialog"
      aria-modal="true"
      aria-label={t("Silo Wrapped {year}", { year: String(year) })}
      tabIndex={-1}
      data-tone={under}
      data-paused={paused || undefined}
      data-closing={closing || undefined}
      style={vars({ "--from-x": `${origin.x}px`, "--from-y": `${origin.y}px` })}
    >
      <div
        key={`${year}-${index}`}
        className="wrapped-scene"
        data-scene={scene?.id ?? (finale ? "finale" : "opening")}
        data-tone={tone}
        data-wipe={index % 3}
        aria-live="polite"
      >
        {content}
      </div>

      {playable ? (
        <>
          {index > 0 ? (
            <button
              type="button"
              className="wrapped-step wrapped-step--back"
              aria-label={t("Previous scene")}
              onClick={() => move(-1)}
            >
              <Icon name="chevronLeft" size={26} weight="bold" />
            </button>
          ) : null}
          {finale ? null : (
            <button
              type="button"
              className="wrapped-step wrapped-step--next"
              aria-label={t("Next scene")}
              onClick={() => move(1)}
            >
              <Icon name="chevronRight" size={26} weight="bold" />
            </button>
          )}
          <div className="wrapped-progress" aria-hidden="true">
            {Array.from({ length: last + 1 }, (_, i) => (
              <span key={i} data-done={i < index || (i === index && !autoplay) || undefined}>
                {i === index && autoplay ? (
                  // The bar is the timer, so pausing one pauses the other.
                  <i
                    key={`${year}-${index}`}
                    style={{ animationDuration: `${scene?.seconds ?? OPENING_SECONDS}s` }}
                    onAnimationEnd={() => move(1)}
                  />
                ) : null}
              </span>
            ))}
          </div>
        </>
      ) : null}
      <div className="wrapped-controls">
        {playable && autoplay && !finale ? (
          <button
            type="button"
            aria-label={paused ? t("Play") : t("Pause")}
            onClick={() => setPaused((now) => !now)}
          >
            <Icon name={paused ? "play" : "pause"} size={18} weight="fill" />
          </button>
        ) : null}
        <button type="button" aria-label={t("Close")} onClick={close}>
          <Icon name="close" size={18} weight="bold" />
        </button>
      </div>
    </div>,
    document.body,
  );
}

function Opening({
  year,
  cast,
  unwrapped,
  empty,
  error,
  onRetry,
  onEarlier,
}: {
  year: number;
  cast: WrappedTitle[];
  unwrapped: boolean;
  empty: boolean;
  error?: string;
  onRetry: () => void;
  onEarlier?: () => void;
}) {
  const burst = unwrapped ? fill(cast, 14) : [];
  return (
    <div className="wrapped-opening" data-open={unwrapped || undefined}>
      <span className="wrapped-rays" aria-hidden="true" />
      {burst.map((title, i) => {
        // Around the box in an oval, clear of the words in the middle.
        const angle = (i / burst.length) * Math.PI * 2 + 0.22;
        const reach = i % 2 ? 1 : 0.84;
        return (
          <Poster
            key={i}
            title={title}
            className="wrapped-burst"
            vars={{
              "--x": `${Math.cos(angle) * 43 * reach}vw`,
              "--y": `${Math.sin(angle) * 41 * reach}vh`,
              "--lean": `${((i * 47) % 40) - 20}deg`,
              "--order": i % 5,
            }}
          />
        );
      })}
      {unwrapped && !empty ? <Confetti /> : null}
      <Gift className="wrapped-opening__gift" />
      <div className="wrapped-opening__words">
        {error ? (
          <>
            <p className="wrapped-big">{t("The ribbon is stuck")}</p>
            <p className="wrapped-line">{error}</p>
            <button type="button" className="wrapped-action" onClick={onRetry}>
              {t("Try again")}
            </button>
          </>
        ) : empty ? (
          <>
            <p className="wrapped-big">{t("Nothing in {year} yet", { year: String(year) })}</p>
            <p className="wrapped-line">
              {t("Stream something from this server and look in here again.")}
            </p>
            {onEarlier ? (
              <button type="button" className="wrapped-action" onClick={onEarlier}>
                {t("Unwrap {year}", { year: String(year - 1) })}
              </button>
            ) : null}
          </>
        ) : unwrapped ? (
          <>
            <p className="wrapped-giant">{String(year)}</p>
            <p className="wrapped-big">{t("Unwrapped")}</p>
          </>
        ) : (
          <p className="wrapped-line" role="status">
            {t("Something is in here…")}
          </p>
        )}
      </div>
    </div>
  );
}

function Finale({
  state,
  cast,
  onAgain,
  onYear,
  onClose,
}: {
  state: WrappedReportState;
  cast: WrappedTitle[];
  onAgain: () => void;
  onYear: (year: number) => void;
  onClose: () => void;
}) {
  const terms = useLibraryTerms();
  const report: WrappedReport = state.report;
  const { year } = report;
  const rows: [string, string | undefined][] = [
    [capitalizeTerm(terms.movies.plural), formatCount(report.movies)],
    [t("Episodes"), formatCount(report.episodes)],
    [t("Active days"), formatCount(report.activeDays)],
    [t("Top {library}", { library: terms.movies.singular }), report.topMovies?.[0]?.title],
    [t("Top {library}", { library: terms.shows.singular }), report.topSeries?.[0]?.title],
    [t("Top genre"), report.genre],
  ];
  const strip = fill(cast, 9);
  return (
    <div className="wrapped-finale">
      <Confetti pieces={90} />
      {[strip, [...strip].reverse()].map((posters, side) => (
        <span key={side} className="wrapped-reel" aria-hidden="true">
          <span>
            {[...posters, ...posters].map((title, i) => (
              <Poster key={i} title={title} />
            ))}
          </span>
        </span>
      ))}
      <div className="wrapped-ticket">
        <p className="wrapped-line">{t("That was your {year}", { year: String(year) })}</p>
        <p className="wrapped-big">{duration(report.watchSeconds)}</p>
        <dl>
          {rows.map(([label, value]) =>
            value ? (
              <div key={label}>
                <dt>{label}</dt>
                <dd>{value}</dd>
              </div>
            ) : null,
          )}
        </dl>
        <div className="wrapped-actions">
          <button type="button" className="wrapped-action" onClick={onAgain}>
            {t("Unwrap it again")}
          </button>
          {state.hasEarlierYear ? (
            <button type="button" className="wrapped-action" onClick={() => onYear(year - 1)}>
              {t("Unwrap {year}", { year: String(year - 1) })}
            </button>
          ) : null}
          {state.hasLaterYear ? (
            <button type="button" className="wrapped-action" onClick={() => onYear(year + 1)}>
              {t("Unwrap {year}", { year: String(year + 1) })}
            </button>
          ) : null}
          <button type="button" className="wrapped-action" onClick={onClose}>
            {t("Done")}
          </button>
        </div>
        <small>
          {report.estimated ? `${t("Some watch time is estimated.")} ` : null}
          {t(
            "Counts {movies} and episodes streamed from this server. Imported history, offline viewing, titles marked as watched and anything removed from History are not included.",
            { movies: terms.movies.plural },
          )}
        </small>
      </div>
    </div>
  );
}
