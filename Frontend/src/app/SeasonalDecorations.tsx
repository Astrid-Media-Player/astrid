import { memo, useEffect, useState } from "react";
import type { CSSProperties } from "react";
import type { SeasonalDecoration } from "../bridge/types";

const PARTICLE_COUNTS: Record<SeasonalDecoration, number> = {
  christmas: 26,
  newYear: 22,
  halloween: 6,
};

/** Where a particle rests, and how it moves from there. Spread by irrational
 * steps, so the scatter looks random but is the same on every render. */
function particleStyle(index: number): CSSProperties {
  const spread = (step: number) => ((index + 1) * step) % 1;
  const y = spread(0.5698);
  const duration = 18 + spread(0.4143) * 14;
  return {
    "--x": `${(spread(0.7549) * 100).toFixed(2)}%`,
    "--y": `${(y * 100).toFixed(2)}vh`,
    "--scale": (0.6 + spread(0.3247) * 0.8).toFixed(2),
    "--drift": `${(spread(0.618) * 60 - 30).toFixed(1)}px`,
    "--duration": `${duration.toFixed(1)}s`,
    // Start each particle part-way through, so they never move in step.
    "--delay": `${(-y * duration).toFixed(1)}s`,
  } as CSSProperties;
}

/**
 * The seasonal decoration behind the whole interface. Swift decides which one
 * is due, if any; without one nothing is mounted. The season stays mounted
 * across preference changes so the same particles can fade in and out.
 */
export const SeasonalDecorations = memo(function SeasonalDecorations({
  decoration,
  enabled = true,
}: {
  decoration?: SeasonalDecoration;
  enabled?: boolean;
}) {
  return decoration ? <DecorationLayer decoration={decoration} enabled={enabled} /> : null;
});

function DecorationLayer({
  decoration,
  enabled,
}: {
  decoration: SeasonalDecoration;
  enabled: boolean;
}) {
  const hidden = usePageHidden();
  return (
    <div
      className="astrid-seasonal"
      data-decoration={decoration}
      data-disabled={!enabled || undefined}
      data-paused={hidden || undefined}
      aria-hidden="true"
    >
      {Array.from({ length: PARTICLE_COUNTS[decoration] ?? 0 }, (_, index) => (
        <span key={index} style={particleStyle(index)} />
      ))}
    </div>
  );
}

/** Whether the window is minimised, hidden or fully covered, which WebKit
 * reports as a hidden page. */
function usePageHidden(): boolean {
  const [hidden, setHidden] = useState(() => document.hidden);
  useEffect(() => {
    const update = () => setHidden(document.hidden);
    update();
    document.addEventListener("visibilitychange", update);
    return () => document.removeEventListener("visibilitychange", update);
  }, []);
  return hidden;
}
